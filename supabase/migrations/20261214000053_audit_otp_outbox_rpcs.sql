CREATE OR REPLACE FUNCTION public.rpc_register_otp_action(p_action text, p_token text DEFAULT NULL::text, p_payload jsonb DEFAULT '{}'::jsonb)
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
  v_global_rl jsonb;
  v_bytes bytea;
  v_num bigint;
  v_phone text;
  v_norm_phone text;
  v_store_name text;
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

    v_phone := btrim(COALESCE(NULLIF(p_payload->>'whatsapp_number', ''), p_payload->>'phone', ''));
    IF v_phone <> '' THEN
      v_norm_phone := public.normalize_phone_id(v_phone);
      IF length(v_norm_phone) < 9 OR length(v_norm_phone) > 15 THEN
        RAISE EXCEPTION 'Nomor HP / WhatsApp wajib valid (9 sampai 15 digit).';
      END IF;
      IF EXISTS (SELECT 1 FROM public.users WHERE deleted_at IS NULL AND public.normalize_phone_id(phone) = v_norm_phone)
         OR EXISTS (SELECT 1 FROM public.vendors v JOIN public.users u ON u.id = v.owner_user_id WHERE u.deleted_at IS NULL AND public.normalize_phone_id(v.whatsapp_number) = v_norm_phone) THEN
        RAISE EXCEPTION 'Nomor HP / WhatsApp ini sudah digunakan akun lain.';
      END IF;
    END IF;

    v_store_name := btrim(COALESCE(p_payload->>'store_name', ''));
    IF v_store_name <> '' THEN
      IF length(v_store_name) < 3 THEN
        RAISE EXCEPTION 'Nama toko preloved minimal 3 karakter.';
      END IF;
      IF EXISTS (SELECT 1 FROM public.vendors WHERE lower(store_name) = lower(v_store_name)) THEN
        RAISE EXCEPTION 'Nama toko sudah digunakan. Silakan pilih nama toko lain.';
      END IF;
    END IF;

    v_global_rl := public.internal_check_rate_limit('global:otp', 'issue_otp', 45, 60, 15);
    IF NOT COALESCE((v_global_rl->>'allowed')::boolean, false) THEN
      RAISE EXCEPTION 'Layanan pengiriman OTP sedang sibuk. Silakan coba lagi dalam beberapa menit.';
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

    v_bytes := extensions.gen_random_bytes(4);
    v_num := ((
      (get_byte(v_bytes, 0)::bigint << 24)
      | (get_byte(v_bytes, 1)::bigint << 16)
      | (get_byte(v_bytes, 2)::bigint << 8)
      | get_byte(v_bytes, 3)::bigint
    ) & 2147483647) % 900000;
    v_otp := (100000 + v_num)::text;

    INSERT INTO public.email_otps (email, purpose, otp_hash, attempt_count, expires_at)
    VALUES (
      v_email,
      'register_verify',
      crypt(v_otp, gen_salt('bf', 8)),
      0,
      now() + interval '10 minutes'
    );

    v_subject := '[Prelovedia] Kode Verifikasi Pendaftaran';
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
      v_email, v_subject, 'register_otp', 'queued', NULL, 0, now(), now()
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
      RETURN jsonb_build_object('success', false, 'verified', false, 'message', 'Kode OTP tidak ditemukan atau sudah kedaluwarsa. Silakan kirim ulang kode baru.');
    END IF;

    IF v_otp_rec.attempt_count >= 5 THEN
      UPDATE public.email_otps SET consumed_at = now() WHERE id = v_otp_rec.id;
      RETURN jsonb_build_object('success', false, 'verified', false, 'message', 'Terlalu banyak percobaan salah. Silakan kirim ulang kode OTP baru.');
    END IF;

    IF crypt(v_code, v_otp_rec.otp_hash) <> v_otp_rec.otp_hash THEN
      UPDATE public.email_otps
      SET attempt_count = attempt_count + 1
      WHERE id = v_otp_rec.id;
      IF (v_otp_rec.attempt_count + 1) >= 5 THEN
        UPDATE public.email_otps SET consumed_at = now() WHERE id = v_otp_rec.id;
        RETURN jsonb_build_object('success', false, 'verified', false, 'message', 'Kode OTP salah sebanyak 5 kali. Silakan kirim ulang kode baru.');
      END IF;
      RETURN jsonb_build_object('success', false, 'verified', false, 'message', format('Kode OTP tidak sesuai. Sisa percobaan: %s.', GREATEST(0, 4 - v_otp_rec.attempt_count)));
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

CREATE OR REPLACE FUNCTION public.reconcile_email_outbox(p_max_retries integer DEFAULT 3)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public', 'extensions', 'net'
AS $function$
DECLARE
  v_row RECORD;
  v_resp RECORD;
  v_webhook_url TEXT;
  v_webhook_secret TEXT;
  v_notif RECORD;
  v_user RECORD;
  v_badge_color TEXT;
  v_badge_label TEXT;
  v_html TEXT;
  v_new_req_id BIGINT;
  v_marked_sent INT := 0;
  v_retried INT := 0;
  v_marked_failed INT := 0;
  v_err TEXT;
  v_json_ok BOOLEAN;
  v_resp_json JSONB;
  v_json_err TEXT;
BEGIN
  SELECT btrim(COALESCE(value, '')) INTO v_webhook_url FROM public.private_system_secrets WHERE key = 'gas_otp_webhook_url';
  SELECT btrim(COALESCE(value, '')) INTO v_webhook_secret FROM public.private_system_secrets WHERE key = 'gas_otp_webhook_secret';

  FOR v_row IN
    SELECT *
    FROM public.email_outbox
    WHERE status IN ('queued', 'retrying')
      AND pg_net_request_id IS NOT NULL
    ORDER BY id ASC
    LIMIT 100
  LOOP
    SELECT id, status_code, error_msg, content
    INTO v_resp
    FROM net._http_response
    WHERE id = v_row.pg_net_request_id
    LIMIT 1;

    IF NOT FOUND THEN
      IF v_row.created_at < now() - interval '15 minutes' THEN
        UPDATE public.email_outbox
        SET status = 'failed',
            last_error = 'pg_net response timeout (>15m)',
            updated_at = now()
        WHERE id = v_row.id;
        v_marked_failed := v_marked_failed + 1;
      END IF;
      CONTINUE;
    END IF;

    v_json_ok := true;
    v_json_err := '';
    IF COALESCE(v_resp.content, '') ~ '^\s*\{' THEN
      BEGIN
        v_resp_json := v_resp.content::jsonb;
        IF (v_resp_json ? 'ok') AND lower(COALESCE(v_resp_json->>'ok', 'true')) = 'false' THEN
          v_json_ok := false;
          v_json_err := COALESCE(NULLIF(v_resp_json->>'error', ''), 'Webhook returned ok=false');
        END IF;
      EXCEPTION WHEN OTHERS THEN
        v_json_ok := true;
      END;
    END IF;

    IF COALESCE(v_resp.status_code, 0) BETWEEN 200 AND 299 AND COALESCE(v_resp.error_msg, '') = '' AND v_json_ok THEN
      UPDATE public.email_outbox
      SET status = 'sent',
          last_error = NULL,
          updated_at = now()
      WHERE id = v_row.id;
      v_marked_sent := v_marked_sent + 1;
    ELSE
      v_err := COALESCE(NULLIF(v_json_err, ''), NULLIF(v_resp.error_msg, ''), 'HTTP ' || COALESCE(v_resp.status_code::text, '0'));
      IF COALESCE(v_row.retry_count, 0) < p_max_retries
         AND COALESCE(v_webhook_url, '') <> ''
         AND COALESCE(v_row.email_type, '') <> 'register_otp'
         AND (v_row.notification_id IS NOT NULL OR (COALESCE(v_row.email_type, '') = 'order_receipt' AND COALESCE(v_row.html_body, '') <> '')) THEN
        IF v_row.notification_id IS NULL THEN
          SELECT net.http_post(
            url := v_webhook_url,
            body := jsonb_build_object(
              'secret', COALESCE(v_webhook_secret, ''),
              'to', v_row.recipient_email,
              'subject', v_row.subject,
              'html', v_row.html_body
            ),
            headers := '{"Content-Type": "application/json"}'::jsonb
          ) INTO v_new_req_id;

          UPDATE public.email_outbox
          SET pg_net_request_id = v_new_req_id,
              retry_count = COALESCE(retry_count, 0) + 1,
              status = 'retrying',
              last_error = v_err,
              updated_at = now()
          WHERE id = v_row.id;
          v_retried := v_retried + 1;
          CONTINUE;
        END IF;
        SELECT * INTO v_notif FROM public.notifications WHERE id = v_row.notification_id LIMIT 1;
        IF FOUND THEN
          SELECT COALESCE(name, 'Pengguna Prelovedia') AS name INTO v_user
          FROM public.users WHERE id = v_notif.user_id LIMIT 1;

          v_badge_color := '#2563EB';
          v_badge_label := 'INFO';
          IF v_notif.type ILIKE '%warn%' OR v_notif.type ILIKE '%low_stock%' OR v_notif.type ILIKE '%reject%' OR v_notif.type ILIKE '%refund%' OR v_notif.type ILIKE '%suspend%' THEN
            v_badge_color := '#D97706';
            v_badge_label := 'PERHATIAN';
          ELSIF v_notif.type ILIKE '%paid%' OR v_notif.type ILIKE '%release%' OR v_notif.type ILIKE '%approv%' OR v_notif.type ILIKE '%complet%' OR v_notif.type ILIKE '%welcome%' THEN
            v_badge_color := '#059669';
            v_badge_label := 'BERHASIL';
          END IF;

          v_html :=
            '<div style="font-family:Arial,Helvetica,sans-serif;max-width:560px;margin:0 auto;padding:24px;background:#F8FAFC;color:#0F172A;">'
            || '<div style="background:#FFFFFF;border:1px solid #E2E8F0;border-radius:16px;padding:24px;">'
            || '<div style="display:inline-block;background:' || v_badge_color || ';color:#FFFFFF;font-size:11px;font-weight:700;padding:4px 10px;border-radius:999px;letter-spacing:0.04em;margin-bottom:12px;">' || v_badge_label || '</div>'
            || '<h2 style="margin:0 0 8px;font-size:18px;color:#0F172A;">' || replace(replace(COALESCE(v_notif.title, 'Notifikasi Prelovedia'), '<', '&lt;'), '>', '&gt;') || '</h2>'
            || '<p style="margin:0 0 14px;font-size:13px;color:#64748B;">Halo <strong>' || replace(replace(COALESCE(v_user.name, 'Pengguna Prelovedia'), '<', '&lt;'), '>', '&gt;') || '</strong>,</p>'
            || '<div style="background:#F8FAFC;border:1px solid #E2E8F0;border-radius:12px;padding:14px 16px;font-size:14px;line-height:1.6;color:#1E293B;margin-bottom:16px;">'
            || replace(replace(COALESCE(v_notif.body, ''), '<', '&lt;'), '>', '&gt;')
            || '</div>'
            || '<p style="margin:0;font-size:12px;color:#64748B;">Email ini dikirim otomatis oleh sistem Prelovedia. Silakan buka dashboard Prelovedia untuk menindaklanjuti.</p>'
            || '</div></div>';

          SELECT net.http_post(
            url := v_webhook_url,
            body := jsonb_build_object(
              'secret', COALESCE(v_webhook_secret, ''),
              'to', v_row.recipient_email,
              'subject', v_row.subject,
              'html', v_html
            ),
            headers := '{"Content-Type": "application/json"}'::jsonb
          ) INTO v_new_req_id;

          UPDATE public.email_outbox
          SET pg_net_request_id = v_new_req_id,
              retry_count = COALESCE(retry_count, 0) + 1,
              status = 'retrying',
              last_error = v_err,
              updated_at = now()
          WHERE id = v_row.id;
          v_retried := v_retried + 1;
          CONTINUE;
        END IF;
      END IF;

      UPDATE public.email_outbox
      SET status = 'failed',
          last_error = v_err,
          updated_at = now()
      WHERE id = v_row.id;
      v_marked_failed := v_marked_failed + 1;
    END IF;
  END LOOP;

  RETURN jsonb_build_object(
    'success', true,
    'marked_sent', v_marked_sent,
    'retried', v_retried,
    'marked_failed', v_marked_failed
  );
END;
$function$;

