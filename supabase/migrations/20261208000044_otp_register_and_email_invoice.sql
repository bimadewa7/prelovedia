-- ============================================================================
-- Migration 044: Mandatory Pre-Register Email OTP & Automated/Manual Email Invoice
-- ============================================================================

ALTER TABLE public.marketplace_config
  ADD COLUMN IF NOT EXISTS require_register_otp boolean NOT NULL DEFAULT true,
  ADD COLUMN IF NOT EXISTS auto_email_receipt boolean NOT NULL DEFAULT true;

ALTER TABLE public.email_outbox
  ADD COLUMN IF NOT EXISTS order_id bigint NULL,
  ADD COLUMN IF NOT EXISTS html_body text NULL;

CREATE INDEX IF NOT EXISTS idx_email_outbox_order_type
  ON public.email_outbox(order_id, email_type, created_at DESC);

CREATE OR REPLACE FUNCTION public.internal_escape_html(p_text text)
RETURNS text
LANGUAGE sql
IMMUTABLE
AS $function$
  SELECT replace(
    replace(
      replace(
        replace(
          replace(COALESCE(p_text, ''), '&', '&amp;'),
          '<', '&lt;'
        ),
        '>', '&gt;'
      ),
      '"', '&quot;'
    ),
    '''', '&#39;'
  );
$function$;

CREATE OR REPLACE FUNCTION public.internal_format_rupiah(p_amount numeric)
RETURNS text
LANGUAGE plpgsql
IMMUTABLE
AS $function$
DECLARE
  v_num bigint := ROUND(COALESCE(p_amount, 0))::bigint;
  v_sign text := '';
  v_raw text;
BEGIN
  IF v_num < 0 THEN
    v_sign := '-';
    v_num := ABS(v_num);
  END IF;
  v_raw := v_num::text;
  RETURN v_sign || 'Rp ' || regexp_replace(v_raw, '(\d)(?=(\d{3})+$)', '\1.', 'g');
END;
$function$;

CREATE OR REPLACE FUNCTION public.internal_build_invoice_email_html(
  p_order_id bigint,
  p_stage text DEFAULT 'escrow'
)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public', 'extensions'
AS $function$
DECLARE
  v_o RECORD;
  v_item RECORD;
  v_items_html text := '';
  v_item_count int := 0;
  v_total_units int := 0;
  v_stage text := CASE WHEN lower(COALESCE(p_stage, '')) = 'completed' THEN 'completed' ELSE 'escrow' END;
  v_pill_bg text;
  v_pill_border text;
  v_pill_color text;
  v_pill_label text;
  v_headline text;
  v_subcopy text;
  v_box_title text;
  v_box_desc text;
  v_inv_no text;
  v_inv_time text;
  v_subject text;
  v_html text;
  v_var_line text;
BEGIN
  SELECT
    o.*,
    u.name AS buyer_name,
    u.email AS buyer_email,
    v.store_name AS store_name
  INTO v_o
  FROM public.orders o
  JOIN public.users u ON u.id = o.buyer_user_id
  JOIN public.vendors v ON v.id = o.vendor_id
  WHERE o.id = p_order_id
  LIMIT 1;

  IF NOT FOUND THEN
    RAISE EXCEPTION 'Pesanan #% tidak ditemukan.', p_order_id;
  END IF;

  FOR v_item IN
    SELECT
      oi.product_name_snapshot,
      oi.variant_name_snapshot,
      oi.unit_price_snapshot,
      oi.quantity,
      oi.line_total,
      COALESCE(p.condition_desc, 'Preloved Terkurasi') AS condition_desc
    FROM public.order_items oi
    LEFT JOIN public.products p ON p.id = oi.product_id
    WHERE oi.order_id = p_order_id
    ORDER BY oi.id ASC
  LOOP
    v_item_count := v_item_count + 1;
    v_total_units := v_total_units + COALESCE(v_item.quantity, 1);
    v_var_line := CASE
      WHEN COALESCE(btrim(v_item.variant_name_snapshot), '') <> ''
        THEN 'Varian: ' || public.internal_escape_html(v_item.variant_name_snapshot) || ' &bull; Kondisi: ' || public.internal_escape_html(v_item.condition_desc)
      ELSE 'Kondisi: ' || public.internal_escape_html(v_item.condition_desc)
    END;

    v_items_html := v_items_html
      || '<tr>'
      || '<td style="padding:12px 14px; border-bottom:1px solid #F1F5F9; vertical-align:top;">'
      || '<div style="font-size:13.5px; font-weight:700; color:#0F172A; margin-bottom:3px;">' || public.internal_escape_html(v_item.product_name_snapshot) || '</div>'
      || '<div style="font-size:12px; color:#64748B;">' || v_var_line || '</div>'
      || '<div style="font-size:12px; color:#64748B; margin-top:2px;">@ ' || public.internal_format_rupiah(v_item.unit_price_snapshot) || '</div>'
      || '</td>'
      || '<td align="center" style="padding:12px 8px; border-bottom:1px solid #F1F5F9; vertical-align:top; font-size:13px; font-weight:600; color:#334155;">' || COALESCE(v_item.quantity, 1)::text || '</td>'
      || '<td align="right" style="padding:12px 14px; border-bottom:1px solid #F1F5F9; vertical-align:top; font-size:13.5px; font-weight:700; color:#0F172A; white-space:nowrap;">' || public.internal_format_rupiah(v_item.line_total) || '</td>'
      || '</tr>';
  END LOOP;

  v_inv_no := 'INV/' || to_char(COALESCE(v_o.paid_at, v_o.created_at) AT TIME ZONE 'Asia/Jakarta', 'YYYYMMDD') || '/' || lpad(v_o.id::text, 4, '0');
  v_inv_time := to_char(COALESCE(v_o.completed_at, v_o.paid_at, v_o.created_at) AT TIME ZONE 'Asia/Jakarta', 'DD Mon YYYY, HH24:MI') || ' WIB';

  IF v_stage = 'completed' THEN
    v_pill_bg := '#ECFDF5';
    v_pill_border := '#A7F3D0';
    v_pill_color := '#047857';
    v_pill_label := 'TRANSAKSI SELESAI';
    v_headline := 'Bukti Transaksi Selesai (Lunas)';
    v_subcopy := 'Pesanan Anda telah dikonfirmasi diterima dan diselesaikan. Dana transaksi telah resmi diteruskan dari Rekening Escrow ke penjual <strong>' || public.internal_escape_html(v_o.store_name) || '</strong>.';
    v_box_title := 'Transaksi Selesai &amp; Tercatat Otomatis';
    v_box_desc := 'Terima kasih telah berbelanja barang preloved berkualitas di Prelovedia. Anda tetap dapat melihat detail pesanan kapan saja melalui halaman Pesanan Saya.';
    v_subject := '[Prelovedia] Bukti Transaksi Selesai #' || COALESCE(v_o.order_number, v_o.id::text);
  ELSE
    v_pill_bg := '#EFF6FF';
    v_pill_border := '#BFDBFE';
    v_pill_color := '#1D4ED8';
    v_pill_label := 'ESCROW AMAN';
    v_headline := 'Bukti Pembayaran Resmi';
    v_subcopy := 'Pembayaran Anda telah diverifikasi dan diamankan di <strong>Rekening Escrow Prelovedia</strong>. Dana akan diteruskan ke penjual setelah barang Anda terima dengan baik.';
    v_box_title := 'Dilindungi Rekening Escrow Prelovedia';
    v_box_desc := 'Jika barang tidak sesuai deskripsi kondisi atau tidak dikirim oleh penjual, Anda dapat mengajukan komplain atau pengembalian dana sebelum pesanan diselesaikan.';
    v_subject := '[Prelovedia] Bukti Pembayaran & Escrow #' || COALESCE(v_o.order_number, v_o.id::text);
  END IF;

  v_html := '<div style="margin:0; padding:0; background-color:#F1F5F9; font-family:''Inter Tight'', -apple-system, BlinkMacSystemFont, ''Segoe UI'', Roboto, Helvetica, Arial, sans-serif;">'
    || '<table role="presentation" cellpadding="0" cellspacing="0" border="0" width="100%" style="background-color:#F1F5F9; padding:24px 12px;">'
    || '<tr><td align="center">'
    || '<table role="presentation" cellpadding="0" cellspacing="0" border="0" width="100%" style="max-width:600px; background-color:#FFFFFF; border:1px solid #E2E8F0; border-radius:16px; overflow:hidden;">'
    || '<tr><td style="height:4px; background-color:#2563EB; font-size:0; line-height:0;">&nbsp;</td></tr>'
    || '<tr><td style="padding:22px 24px 18px; border-bottom:1px solid #F1F5F9;">'
    || '<table role="presentation" cellpadding="0" cellspacing="0" border="0" width="100%"><tr>'
    || '<td align="left" valign="middle">'
    || '<table role="presentation" cellpadding="0" cellspacing="0" border="0"><tr>'
    || '<td valign="middle" style="width:32px; height:32px; background-color:#2563EB; border-radius:9px; text-align:center; color:#FFFFFF; font-size:16px; font-weight:800; line-height:32px;">P</td>'
    || '<td valign="middle" style="padding-left:10px; font-size:19px; font-weight:800; color:#0F172A; letter-spacing:-0.02em;">Prelovedia</td>'
    || '</tr></table></td>'
    || '<td align="right" valign="middle"><span style="display:inline-block; padding:6px 12px; border-radius:9999px; background-color:' || v_pill_bg || '; border:1px solid ' || v_pill_border || '; color:' || v_pill_color || '; font-size:11.5px; font-weight:700; letter-spacing:0.02em;">' || v_pill_label || '</span></td>'
    || '</tr></table></td></tr>'
    || '<tr><td style="padding:22px 24px 18px;">'
    || '<div style="font-size:22px; font-weight:800; color:#0F172A; letter-spacing:-0.02em; line-height:1.25; margin:0 0 6px;">' || v_headline || '</div>'
    || '<div style="font-size:13.5px; color:#475569; line-height:1.5; margin:0 0 18px;">' || v_subcopy || '</div>'
    || '<table role="presentation" cellpadding="0" cellspacing="0" border="0" width="100%" style="background-color:#F8FAFC; border:1px solid #E2E8F0; border-radius:12px;">'
    || '<tr><td style="padding:16px 18px;"><table role="presentation" cellpadding="0" cellspacing="0" border="0" width="100%"><tr>'
    || '<td width="55%" valign="top" style="padding-right:10px;">'
    || '<div style="font-size:11px; font-weight:700; text-transform:uppercase; letter-spacing:0.05em; color:#64748B; margin-bottom:4px;">Nomor Invoice</div>'
    || '<div style="font-size:15px; font-weight:800; color:#0F172A; margin-bottom:4px;">' || public.internal_escape_html(v_inv_no) || '</div>'
    || '<div style="font-size:12px; color:#64748B;">' || public.internal_escape_html(v_inv_time) || '</div>'
    || '</td>'
    || '<td width="45%" valign="top" align="right" style="padding-left:10px;">'
    || '<div style="font-size:11px; font-weight:700; text-transform:uppercase; letter-spacing:0.05em; color:#64748B; margin-bottom:4px;">Total Dibayar</div>'
    || '<div style="font-size:22px; font-weight:800; color:#1D4ED8; letter-spacing:-0.02em; margin-bottom:2px;">' || public.internal_format_rupiah(v_o.total) || '</div>'
    || '<div style="font-size:11.5px; font-weight:600; color:#047857;">Pembayaran Escrow Terverifikasi</div>'
    || '</td></tr></table></td></tr></table>'
    || '</td></tr>'
    || '<tr><td style="padding:4px 24px 18px;"><table role="presentation" cellpadding="0" cellspacing="0" border="0" width="100%" style="border-top:1px solid #F1F5F9; padding-top:16px;"><tr>'
    || '<td width="50%" valign="top" style="padding-right:12px;">'
    || '<div style="font-size:11px; font-weight:700; text-transform:uppercase; letter-spacing:0.05em; color:#64748B; margin-bottom:6px;">Data Penerima</div>'
    || '<div style="font-size:13.5px; font-weight:700; color:#0F172A; margin-bottom:2px;">' || public.internal_escape_html(COALESCE(NULLIF(v_o.recipient_name, ''), v_o.buyer_name)) || '</div>'
    || '<div style="font-size:12.5px; color:#475569; margin-bottom:2px;">' || public.internal_escape_html(COALESCE(v_o.recipient_phone, '-')) || '</div>'
    || '<div style="font-size:12.5px; color:#475569; line-height:1.45;">' || public.internal_escape_html(COALESCE(v_o.shipping_address, '-')) || '</div>'
    || '</td>'
    || '<td width="50%" valign="top" style="padding-left:12px;">'
    || '<div style="font-size:11px; font-weight:700; text-transform:uppercase; letter-spacing:0.05em; color:#64748B; margin-bottom:6px;">Informasi Toko &amp; Pesanan</div>'
    || '<div style="font-size:13.5px; font-weight:700; color:#0F172A; margin-bottom:2px;">' || public.internal_escape_html(v_o.store_name) || '</div>'
    || '<div style="font-size:12.5px; color:#475569; margin-bottom:2px;">No. Pesanan: <strong style="color:#0F172A;">#' || public.internal_escape_html(COALESCE(v_o.order_number, v_o.id::text)) || '</strong></div>'
    || '<div style="font-size:12.5px; color:#475569;">Kurir: ' || public.internal_escape_html(COALESCE(NULLIF(v_o.courier_name, ''), 'Pengiriman Terkurasi')) || CASE WHEN COALESCE(v_o.tracking_number, '') <> '' THEN ' (Resi: ' || public.internal_escape_html(v_o.tracking_number) || ')' ELSE '' END || '</div>'
    || '</td></tr></table></td></tr>'
    || '<tr><td style="padding:0 24px 18px;">'
    || '<div style="font-size:11px; font-weight:700; text-transform:uppercase; letter-spacing:0.05em; color:#64748B; margin-bottom:8px;">Rincian Barang (' || v_item_count::text || ' Item)</div>'
    || '<table role="presentation" cellpadding="0" cellspacing="0" border="0" width="100%" style="border:1px solid #E2E8F0; border-radius:12px; border-collapse:separate; overflow:hidden;">'
    || '<thead><tr style="background-color:#F8FAFC;">'
    || '<th align="left" style="padding:10px 14px; font-size:11.5px; font-weight:700; color:#475569; border-bottom:1px solid #E2E8F0;">Produk</th>'
    || '<th align="center" style="padding:10px 8px; font-size:11.5px; font-weight:700; color:#475569; border-bottom:1px solid #E2E8F0;">Qty</th>'
    || '<th align="right" style="padding:10px 14px; font-size:11.5px; font-weight:700; color:#475569; border-bottom:1px solid #E2E8F0;">Subtotal</th>'
    || '</tr></thead><tbody>' || v_items_html || '</tbody></table>'
    || '<table role="presentation" cellpadding="0" cellspacing="0" border="0" width="100%" style="margin-top:12px;">'
    || '<tr><td align="left" style="padding:4px 0; font-size:13px; color:#64748B;">Subtotal Barang (' || v_total_units::text || ' unit)</td><td align="right" style="padding:4px 0; font-size:13px; font-weight:600; color:#0F172A;">' || public.internal_format_rupiah(v_o.subtotal) || '</td></tr>'
    || '<tr><td align="left" style="padding:4px 0; font-size:13px; color:#64748B;">Ongkos Kirim</td><td align="right" style="padding:4px 0; font-size:13px; font-weight:700; color:#047857;">Bebas Ongkir</td></tr>'
    || '<tr><td align="left" style="padding:4px 0 10px; font-size:13px; color:#64748B;">Biaya Proteksi Escrow</td><td align="right" style="padding:4px 0 10px; font-size:13px; font-weight:600; color:#0F172A;">Rp 0</td></tr>'
    || '<tr><td align="left" style="padding:12px 0 0; border-top:2px solid #0F172A; font-size:15px; font-weight:800; color:#0F172A;">Total Dibayar</td><td align="right" style="padding:12px 0 0; border-top:2px solid #0F172A; font-size:18px; font-weight:800; color:#1D4ED8;">' || public.internal_format_rupiah(v_o.total) || '</td></tr>'
    || '</table></td></tr>'
    || '<tr><td style="padding:0 24px 24px;"><table role="presentation" cellpadding="0" cellspacing="0" border="0" width="100%" style="background-color:#EFF6FF; border:1px solid #BFDBFE; border-radius:12px;"><tr><td style="padding:16px 18px;">'
    || '<div style="font-size:13.5px; font-weight:700; color:#1E3A8A; margin-bottom:4px;">' || v_box_title || '</div>'
    || '<div style="font-size:12.5px; color:#1E40AF; line-height:1.5; margin-bottom:14px;">' || v_box_desc || '</div>'
    || '<a href="https://prelovedia.vercel.app/#orders" style="display:inline-block; padding:11px 22px; background-color:#2563EB; color:#FFFFFF; text-decoration:none; border-radius:9999px; font-size:13.5px; font-weight:700;">Lihat Detail &amp; Lacak Pesanan &rarr;</a>'
    || '</td></tr></table></td></tr>'
    || '<tr><td style="padding:16px 24px; background-color:#F8FAFC; border-top:1px solid #E2E8F0; text-align:center;">'
    || '<div style="font-size:12px; color:#64748B; line-height:1.5; margin-bottom:4px;">Email ini merupakan bukti transaksi sah yang diterbitkan otomatis oleh sistem <strong>Prelovedia</strong>. Simpan email ini sebagai arsip pembukuan Anda.</div>'
    || '<div style="font-size:11.5px; color:#94A3B8;">&copy; 2026 Prelovedia. Marketplace Preloved Terkurasi.</div>'
    || '</td></tr></table></td></tr></table></div>';

  RETURN jsonb_build_object(
    'recipient_email', v_o.buyer_email,
    'subject', v_subject,
    'html', v_html,
    'order_number', COALESCE(v_o.order_number, v_o.id::text)
  );
END;
$function$;

CREATE OR REPLACE FUNCTION public.internal_send_order_receipt_email(
  p_order_id bigint,
  p_stage text DEFAULT 'escrow'
)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public', 'extensions'
AS $function$
DECLARE
  v_webhook_url text;
  v_webhook_secret text;
  v_doc jsonb;
  v_to text;
  v_subject text;
  v_html text;
  v_outbox_id bigint;
  v_req_id bigint;
BEGIN
  SELECT btrim(COALESCE(value, '')) INTO v_webhook_url FROM public.private_system_secrets WHERE key = 'gas_otp_webhook_url';
  SELECT btrim(COALESCE(value, '')) INTO v_webhook_secret FROM public.private_system_secrets WHERE key = 'gas_otp_webhook_secret';

  IF COALESCE(v_webhook_url, '') = '' OR COALESCE(v_webhook_secret, '') = '' THEN
    RETURN jsonb_build_object('success', false, 'skipped', true, 'reason', 'webhook_unconfigured');
  END IF;

  v_doc := public.internal_build_invoice_email_html(p_order_id, p_stage);
  v_to := v_doc->>'recipient_email';
  v_subject := v_doc->>'subject';
  v_html := v_doc->>'html';

  IF COALESCE(btrim(v_to), '') = '' THEN
    RETURN jsonb_build_object('success', false, 'skipped', true, 'reason', 'missing_recipient_email');
  END IF;

  INSERT INTO public.email_outbox (
    recipient_email, subject, email_type, status, order_id, html_body, retry_count, created_at, updated_at
  ) VALUES (
    v_to, v_subject, 'order_receipt', 'queued', p_order_id, v_html, 0, now(), now()
  )
  RETURNING id INTO v_outbox_id;

  SELECT net.http_post(
    url := v_webhook_url,
    headers := '{"Content-Type":"application/json"}'::jsonb,
    body := jsonb_build_object(
      'secret', v_webhook_secret,
      'to', v_to,
      'subject', v_subject,
      'html', v_html
    )
  ) INTO v_req_id;

  UPDATE public.email_outbox
  SET pg_net_request_id = v_req_id,
      updated_at = now()
  WHERE id = v_outbox_id;

  RETURN jsonb_build_object(
    'success', true,
    'sent_to', v_to,
    'outbox_id', v_outbox_id
  );
END;
$function$;

CREATE OR REPLACE FUNCTION public.rpc_register_otp_action(
  p_action text,
  p_token text DEFAULT NULL::text,
  p_payload jsonb DEFAULT '{}'::jsonb
)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public', 'extensions'
AS $function$
DECLARE
  v_req_otp boolean;
  v_auto_rec boolean;
  v_wurl text;
  v_wsec text;
  v_ready boolean;
  v_email text;
  v_name text;
  v_recent_count int;
  v_otp text;
  v_code text;
  v_otp_rec RECORD;
  v_html text;
  v_subject text;
  v_outbox_id bigint;
  v_req_id bigint;
BEGIN
  SELECT
    COALESCE(require_register_otp, true),
    COALESCE(auto_email_receipt, true)
  INTO v_req_otp, v_auto_rec
  FROM public.marketplace_config
  WHERE id = 1;

  SELECT btrim(COALESCE(value, '')) INTO v_wurl FROM public.private_system_secrets WHERE key = 'gas_otp_webhook_url';
  SELECT btrim(COALESCE(value, '')) INTO v_wsec FROM public.private_system_secrets WHERE key = 'gas_otp_webhook_secret';
  v_ready := (COALESCE(v_wurl, '') <> '' AND COALESCE(v_wsec, '') <> '');

  IF p_action = 'get_config' THEN
    RETURN jsonb_build_object(
      'success', true,
      'require_register_otp', COALESCE(v_req_otp, true),
      'auto_email_receipt', COALESCE(v_auto_rec, true),
      'otp_ready', v_ready
    );
  END IF;

  v_email := lower(btrim(COALESCE(p_payload->>'email', '')));

  IF p_action = 'request' THEN
    v_name := COALESCE(NULLIF(left(btrim(COALESCE(p_payload->>'name', '')), 60), ''), 'Pengguna');
    IF v_email !~* '^[a-z0-9._%+-]+@gmail\.com$' THEN
      RAISE EXCEPTION 'Pendaftaran wajib menggunakan alamat @gmail.com yang valid.';
    END IF;

    IF EXISTS (SELECT 1 FROM public.users WHERE lower(email) = v_email AND deleted_at IS NULL) THEN
      RAISE EXCEPTION 'Email ini sudah terdaftar. Silakan masuk menggunakan akun Anda.';
    END IF;

    IF NOT v_ready OR NOT COALESCE(v_req_otp, true) THEN
      RETURN jsonb_build_object(
        'success', true,
        'delivery', 'unconfigured',
        'otp_ready', v_ready,
        'message', 'Verifikasi OTP email sedang nonaktif. Pendaftaran dapat langsung dilanjutkan.'
      );
    END IF;

    IF EXISTS (
      SELECT 1 FROM public.email_otps
      WHERE lower(email) = v_email
        AND purpose = 'register_verify'
        AND created_at > now() - interval '60 seconds'
    ) THEN
      RAISE EXCEPTION 'Tunggu 60 detik sebelum mengirim ulang kode OTP baru.';
    END IF;

    SELECT COUNT(*)::int INTO v_recent_count
    FROM public.email_otps
    WHERE lower(email) = v_email
      AND purpose = 'register_verify'
      AND created_at > now() - interval '1 hour';

    IF v_recent_count >= 5 THEN
      RAISE EXCEPTION 'Terlalu banyak permintaan OTP untuk email ini. Silakan coba lagi 1 jam kemudian.';
    END IF;

    UPDATE public.email_otps
    SET consumed_at = now()
    WHERE lower(email) = v_email
      AND purpose IN ('register_verify', 'register_verified_grant')
      AND consumed_at IS NULL;

    v_otp := lpad((floor(random() * 900000) + 100000)::int::text, 6, '0');

    INSERT INTO public.email_otps (email, purpose, otp_hash, attempt_count, expires_at)
    VALUES (
      v_email,
      'register_verify',
      crypt(v_otp, gen_salt('bf', 8)),
      0,
      now() + interval '10 minutes'
    );

    v_subject := '[Prelovedia] Kode Verifikasi Pendaftaran (' || v_otp || ')';
    v_html := '<div style="margin:0; padding:24px 12px; background-color:#F1F5F9; font-family:''Inter Tight'', -apple-system, BlinkMacSystemFont, ''Segoe UI'', Roboto, Arial, sans-serif;">'
      || '<table role="presentation" cellpadding="0" cellspacing="0" border="0" width="100%" style="max-width:520px; margin:0 auto; background-color:#FFFFFF; border:1px solid #E2E8F0; border-radius:16px; overflow:hidden;">'
      || '<tr><td style="height:4px; background-color:#2563EB;">&nbsp;</td></tr>'
      || '<tr><td style="padding:24px;">'
      || '<div style="font-size:18px; font-weight:800; color:#0F172A; margin-bottom:12px;">Prelovedia</div>'
      || '<div style="font-size:20px; font-weight:800; color:#0F172A; margin-bottom:8px;">Verifikasi Email Pendaftaran</div>'
      || '<p style="font-size:13.5px; color:#475569; line-height:1.5; margin:0 0 18px;">Halo <strong>' || public.internal_escape_html(v_name) || '</strong>, masukkan kode 6 digit berikut untuk menyelesaikan pembuatan akun Prelovedia Anda:</p>'
      || '<div style="background-color:#EFF6FF; border:1px solid #BFDBFE; border-radius:12px; padding:18px; text-align:center; margin-bottom:18px;">'
      || '<div style="font-size:32px; font-weight:800; letter-spacing:8px; color:#1D4ED8; font-family:monospace;">' || v_otp || '</div>'
      || '<div style="font-size:12px; color:#1E40AF; margin-top:6px;">Berlaku selama 10 menit (maks. 5 percobaan)</div>'
      || '</div>'
      || '<p style="font-size:12px; color:#64748B; line-height:1.5; margin:0;">Jangan bagikan kode ini kepada siapa pun termasuk pihak yang mengaku dari Prelovedia. Jika Anda tidak merasa mendaftar, abaikan email ini.</p>'
      || '</td></tr></table></div>';

    INSERT INTO public.email_outbox (
      recipient_email, subject, email_type, status, html_body, retry_count, created_at, updated_at
    ) VALUES (
      v_email, v_subject, 'register_otp', 'queued', v_html, 0, now(), now()
    )
    RETURNING id INTO v_outbox_id;

    SELECT net.http_post(
      url := v_wurl,
      headers := '{"Content-Type":"application/json"}'::jsonb,
      body := jsonb_build_object(
        'secret', v_wsec,
        'to', v_email,
        'subject', v_subject,
        'html', v_html
      )
    ) INTO v_req_id;

    UPDATE public.email_outbox
    SET pg_net_request_id = v_req_id,
        updated_at = now()
    WHERE id = v_outbox_id;

    RETURN jsonb_build_object(
      'success', true,
      'delivery', 'sent',
      'otp_ready', true,
      'cooldown_seconds', 60,
      'expires_in_minutes', 10,
      'message', 'Kode OTP 6 digit telah dikirim ke ' || v_email || '.'
    );
  END IF;

  IF p_action = 'verify_and_consume' THEN
    v_code := regexp_replace(COALESCE(p_payload->>'otp_code', ''), '[^0-9]', '', 'g');
    IF length(v_code) <> 6 THEN
      RAISE EXCEPTION 'Masukkan 6 digit kode OTP yang valid.';
    END IF;

    SELECT * INTO v_otp_rec
    FROM public.email_otps
    WHERE lower(email) = v_email
      AND purpose = 'register_verify'
      AND consumed_at IS NULL
      AND expires_at > now()
    ORDER BY id DESC
    LIMIT 1
    FOR UPDATE;

    IF NOT FOUND THEN
      RAISE EXCEPTION 'Kode OTP tidak ditemukan atau sudah kedaluwarsa. Silakan kirim ulang kode baru.';
    END IF;

    IF v_otp_rec.attempt_count >= 5 THEN
      UPDATE public.email_otps SET consumed_at = now() WHERE id = v_otp_rec.id;
      RAISE EXCEPTION 'Terlalu banyak percobaan salah. Silakan kirim ulang kode OTP baru.';
    END IF;

    IF crypt(v_code, v_otp_rec.otp_hash) <> v_otp_rec.otp_hash THEN
      UPDATE public.email_otps
      SET attempt_count = attempt_count + 1
      WHERE id = v_otp_rec.id;
      IF (v_otp_rec.attempt_count + 1) >= 5 THEN
        UPDATE public.email_otps SET consumed_at = now() WHERE id = v_otp_rec.id;
        RAISE EXCEPTION 'Kode OTP salah sebanyak 5 kali. Silakan kirim ulang kode baru.';
      END IF;
      RAISE EXCEPTION 'Kode OTP tidak sesuai. Sisa percobaan: %.', GREATEST(0, 4 - v_otp_rec.attempt_count);
    END IF;

    UPDATE public.email_otps
    SET consumed_at = now()
    WHERE id = v_otp_rec.id;

    UPDATE public.email_otps
    SET consumed_at = now()
    WHERE lower(email) = v_email
      AND purpose = 'register_verified_grant'
      AND consumed_at IS NULL;

    INSERT INTO public.email_otps (email, purpose, otp_hash, attempt_count, expires_at)
    VALUES (v_email, 'register_verified_grant', 'verified', 0, now() + interval '5 minutes');

    RETURN jsonb_build_object('success', true, 'verified', true);
  END IF;

  RAISE EXCEPTION 'Aksi OTP registrasi tidak dikenali: %', p_action;
END;
$function$;

CREATE OR REPLACE FUNCTION public.trg_users_require_register_otp()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public', 'extensions'
AS $function$
DECLARE
  v_req_otp boolean;
  v_wurl text;
  v_wsec text;
  v_grant RECORD;
BEGIN
  IF COALESCE(NEW.role::text, '') = 'admin' THEN
    RETURN NEW;
  END IF;
  IF current_setting('app.bypass_register_otp', true) = '1' THEN
    RETURN NEW;
  END IF;

  SELECT COALESCE(require_register_otp, true) INTO v_req_otp FROM public.marketplace_config WHERE id = 1;
  SELECT btrim(COALESCE(value, '')) INTO v_wurl FROM public.private_system_secrets WHERE key = 'gas_otp_webhook_url';
  SELECT btrim(COALESCE(value, '')) INTO v_wsec FROM public.private_system_secrets WHERE key = 'gas_otp_webhook_secret';

  IF COALESCE(v_req_otp, true) = false OR COALESCE(v_wurl, '') = '' OR COALESCE(v_wsec, '') = '' THEN
    RETURN NEW;
  END IF;

  SELECT * INTO v_grant
  FROM public.email_otps
  WHERE lower(email) = lower(NEW.email)
    AND purpose = 'register_verified_grant'
    AND consumed_at IS NULL
    AND expires_at > now()
  ORDER BY id DESC
  LIMIT 1
  FOR UPDATE;

  IF NOT FOUND THEN
    RAISE EXCEPTION 'Verifikasi kode OTP email wajib diselesaikan sebelum mendaftar akun.';
  END IF;

  UPDATE public.email_otps SET consumed_at = now() WHERE id = v_grant.id;
  NEW.email_verified_at := now();
  RETURN NEW;
END;
$function$;

CREATE OR REPLACE TRIGGER trg_users_enforce_register_otp
  BEFORE INSERT ON public.users
  FOR EACH ROW
  EXECUTE FUNCTION public.trg_users_require_register_otp();

CREATE OR REPLACE FUNCTION public.trg_orders_send_email_receipt()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public', 'extensions'
AS $function$
DECLARE
  v_auto_rec boolean;
BEGIN
  SELECT COALESCE(auto_email_receipt, true)
  INTO v_auto_rec
  FROM public.marketplace_config
  WHERE id = 1;

  IF COALESCE(v_auto_rec, true) = false THEN
    RETURN NEW;
  END IF;

  IF NEW.order_status::text = 'selesai'
     AND OLD.order_status::text IS DISTINCT FROM 'selesai' THEN
    BEGIN
      PERFORM public.internal_send_order_receipt_email(NEW.id, 'completed');
    EXCEPTION WHEN OTHERS THEN
      NULL;
    END;
  ELSIF (NEW.payment_status::text = 'diterima' AND OLD.payment_status::text IS DISTINCT FROM 'diterima')
     OR (COALESCE(NEW.escrow_status, '') = 'held' AND COALESCE(OLD.escrow_status, '') IS DISTINCT FROM 'held') THEN
    BEGIN
      PERFORM public.internal_send_order_receipt_email(NEW.id, 'escrow');
    EXCEPTION WHEN OTHERS THEN
      NULL;
    END;
  END IF;

  RETURN NEW;
END;
$function$;

CREATE OR REPLACE TRIGGER trg_orders_auto_email_receipt
  AFTER UPDATE OF payment_status, escrow_status, order_status ON public.orders
  FOR EACH ROW
  EXECUTE FUNCTION public.trg_orders_send_email_receipt();

CREATE OR REPLACE FUNCTION public.rpc_email_invoice_action(
  p_action text,
  p_token text DEFAULT NULL::text,
  p_payload jsonb DEFAULT '{}'::jsonb
)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public', 'extensions'
AS $function$
DECLARE
  v_user jsonb;
  v_uid bigint;
  v_role text;
  v_order_id bigint;
  v_o RECORD;
  v_stage text;
  v_send_res jsonb;
  v_req_otp boolean;
  v_auto_rec boolean;
  v_wurl text;
  v_wsec text;
  v_ready boolean;
  v_logs jsonb;
BEGIN
  v_user := public.get_session_user(p_token);
  v_uid := NULLIF(COALESCE(v_user->>'id', ''), '')::bigint;
  v_role := COALESCE(v_user->>'role', '');

  IF v_uid IS NULL THEN
    RAISE EXCEPTION 'Sesi login telah berakhir. Silakan masuk kembali.';
  END IF;

  IF p_action = 'resend_receipt' THEN
    v_order_id := NULLIF(COALESCE(p_payload->>'order_id', ''), '')::bigint;
    IF v_order_id IS NULL OR v_order_id <= 0 THEN
      RAISE EXCEPTION 'ID pesanan tidak valid.';
    END IF;

    SELECT * INTO v_o FROM public.orders WHERE id = v_order_id LIMIT 1;
    IF NOT FOUND THEN
      RAISE EXCEPTION 'Pesanan tidak ditemukan.';
    END IF;

    IF v_o.buyer_user_id <> v_uid AND v_role <> 'admin' THEN
      RAISE EXCEPTION 'Anda tidak memiliki akses untuk mengirim bukti transaksi pesanan ini.';
    END IF;

    IF NOT (
      v_o.payment_status::text = 'diterima'
      OR v_o.order_status::text IN ('diproses', 'dikirim', 'selesai')
      OR COALESCE(v_o.escrow_status, '') IN ('held', 'released')
    ) THEN
      RAISE EXCEPTION 'Bukti transaksi hanya tersedia untuk pesanan yang pembayarannya sudah diverifikasi.';
    END IF;

    IF EXISTS (
      SELECT 1 FROM public.email_outbox
      WHERE order_id = v_o.id
        AND email_type = 'order_receipt'
        AND created_at > now() - interval '2 minutes'
    ) THEN
      RAISE EXCEPTION 'Bukti transaksi baru saja dikirim ke email Anda. Tunggu 2 menit sebelum mengirim ulang.';
    END IF;

    v_stage := CASE WHEN v_o.order_status::text = 'selesai' THEN 'completed' ELSE 'escrow' END;
    v_send_res := public.internal_send_order_receipt_email(v_o.id, v_stage);

    IF COALESCE((v_send_res->>'success')::boolean, false) = false THEN
      RAISE EXCEPTION 'Layanan pengiriman email belum dikonfigurasi oleh administrator.';
    END IF;

    RETURN jsonb_build_object(
      'success', true,
      'sent_to', v_send_res->>'sent_to',
      'message', 'Bukti transaksi resmi telah dikirim ke ' || COALESCE(v_send_res->>'sent_to', 'email Anda') || '.'
    );
  END IF;

  IF v_role <> 'admin' THEN
    RAISE EXCEPTION 'Akses ditolak. Hanya Administrator yang dapat mengelola pengaturan email.';
  END IF;

  IF p_action = 'get_email_settings' THEN
    SELECT
      COALESCE(require_register_otp, true),
      COALESCE(auto_email_receipt, true)
    INTO v_req_otp, v_auto_rec
    FROM public.marketplace_config
    WHERE id = 1;

    SELECT btrim(COALESCE(value, '')) INTO v_wurl FROM public.private_system_secrets WHERE key = 'gas_otp_webhook_url';
    SELECT btrim(COALESCE(value, '')) INTO v_wsec FROM public.private_system_secrets WHERE key = 'gas_otp_webhook_secret';
    v_ready := (COALESCE(v_wurl, '') <> '' AND COALESCE(v_wsec, '') <> '');

    SELECT COALESCE(jsonb_agg(row_to_json(t)), '[]'::jsonb)
    INTO v_logs
    FROM (
      SELECT id, recipient_email, email_type, subject, status, order_id, last_error, created_at
      FROM public.email_outbox
      ORDER BY id DESC
      LIMIT 12
    ) t;

    RETURN jsonb_build_object(
      'success', true,
      'require_register_otp', COALESCE(v_req_otp, true),
      'auto_email_receipt', COALESCE(v_auto_rec, true),
      'otp_ready', v_ready,
      'recent_logs', v_logs
    );
  END IF;

  IF p_action = 'save_email_settings' THEN
    v_req_otp := CASE WHEN jsonb_typeof(p_payload->'require_register_otp') = 'boolean' THEN (p_payload->>'require_register_otp')::boolean ELSE true END;
    v_auto_rec := CASE WHEN jsonb_typeof(p_payload->'auto_email_receipt') = 'boolean' THEN (p_payload->>'auto_email_receipt')::boolean ELSE true END;

    UPDATE public.marketplace_config
    SET require_register_otp = v_req_otp,
        auto_email_receipt = v_auto_rec,
        updated_at = now()
    WHERE id = 1;

    PERFORM public.internal_log_admin_action(
      v_uid,
      'save_email_settings',
      'marketplace_config',
      '1',
      jsonb_build_object('require_register_otp', v_req_otp, 'auto_email_receipt', v_auto_rec)
    );

    RETURN jsonb_build_object(
      'success', true,
      'require_register_otp', v_req_otp,
      'auto_email_receipt', v_auto_rec,
      'message', 'Pengaturan otomatisasi email berhasil disimpan.'
    );
  END IF;

  RAISE EXCEPTION 'Aksi email/invoice tidak dikenali: %', p_action;
END;
$function$;

GRANT EXECUTE ON FUNCTION public.rpc_register_otp_action(text, text, jsonb) TO anon, authenticated, service_role;
GRANT EXECUTE ON FUNCTION public.rpc_email_invoice_action(text, text, jsonb) TO anon, authenticated, service_role;
NOTIFY pgrst, 'reload schema';
