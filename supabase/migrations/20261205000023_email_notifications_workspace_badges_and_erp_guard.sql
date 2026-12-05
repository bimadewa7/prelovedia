-- Migration: 20261205000023_email_notifications_workspace_badges_and_erp_guard.sql
-- 1. Fix notifications column names (body instead of message) in escrow triggers/RPC
-- 2. Guard auto_post_inventory_journal against negative Cash (1101) when vendor has empty/low cash
-- 3. Automatic pg_net email dispatch on public.notifications + full lifecycle triggers
-- 4. rpc_workspace_badges for index.html CMS & ERP navbar notification counters

-- 1. Fix fn_orders_escrow_on_complete (use body column + notify buyer & vendor)
CREATE OR REPLACE FUNCTION public.fn_orders_escrow_on_complete()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public', 'extensions'
AS $function$
DECLARE
  v_net NUMERIC(14,2);
  v_comm NUMERIC(14,2);
  v_owner_uid BIGINT;
BEGIN
  IF NEW.order_status = 'selesai' AND OLD.order_status <> 'selesai' AND COALESCE(NEW.escrow_status, '') = 'held' THEN
    v_comm := GREATEST(0, COALESCE(NEW.commission_amount, 0));
    v_net := COALESCE(NEW.vendor_net_amount, GREATEST(0, COALESCE(NEW.total, 0) - v_comm));

    UPDATE public.orders
    SET escrow_status = 'released', updated_at = now()
    WHERE id = NEW.id;

    UPDATE public.vendors
    SET wallet_balance = COALESCE(wallet_balance, 0) + v_net, updated_at = now()
    WHERE id = NEW.vendor_id
    RETURNING owner_user_id INTO v_owner_uid;

    IF v_comm > 0 AND NOT EXISTS (
      SELECT 1 FROM public.platform_journal_entries
      WHERE source_type = 'order_commission' AND reference_code = NEW.order_number
    ) THEN
      PERFORM public.internal_post_platform_journal(
        'COM-' || NEW.order_number,
        'Pendapatan Komisi Platform #' || NEW.order_number,
        'order_commission',
        NEW.order_number,
        '2103',
        '4102',
        v_comm,
        NULL
      );
    END IF;

    IF v_owner_uid IS NOT NULL THEN
      INSERT INTO public.notifications (user_id, type, title, body, target_type, target_id)
      VALUES (
        v_owner_uid,
        'escrow_released',
        'Dana Pesanan Masuk Dompet',
        format('Pesanan #%s selesai. Dana bersih Rp %s telah masuk ke Saldo Dompet Toko dan siap dicairkan.', NEW.order_number, to_char(v_net, 'FM999G999G999')),
        'order',
        NEW.id
      );
    END IF;

    IF NEW.buyer_user_id IS NOT NULL THEN
      INSERT INTO public.notifications (user_id, type, title, body, target_type, target_id)
      VALUES (
        NEW.buyer_user_id,
        'order_completed',
        'Pesanan Selesai',
        format('Terima kasih! Pesanan #%s telah selesai dan dana diteruskan ke penjual.', NEW.order_number),
        'order',
        NEW.id
      );
    END IF;
  END IF;
  RETURN NEW;
END;
$function$;

-- 2. Patch rpc_escrow_action (fix notifications column names in admin_confirm_refund)
DO $$
DECLARE
  v_def TEXT;
BEGIN
  SELECT pg_get_functiondef('public.rpc_escrow_action(text,text,jsonb)'::regprocedure) INTO v_def;
  v_def := replace(
    v_def,
    'INSERT INTO public.notifications (user_id, title, message, type)
    VALUES (
      v_order.buyer_user_id,
      ''Refund Pesanan Diproses'',
      format(''Pengembalian dana untuk pesanan #%s sebesar Rp %s telah dikonfirmasi oleh Admin Prelovedia.'', v_order.order_number, to_char(v_order.total, ''FM999G999G999'')),
      ''info''
    );',
    'INSERT INTO public.notifications (user_id, type, title, body, target_type, target_id)
    VALUES (
      v_order.buyer_user_id,
      ''refund_processed'',
      ''Refund Pesanan Diproses'',
      format(''Pengembalian dana untuk pesanan #%s sebesar Rp %s telah dikonfirmasi oleh Admin Prelovedia.'', v_order.order_number, to_char(v_order.total, ''FM999G999G999'')),
      ''order'',
      v_order.id
    );'
  );
  EXECUTE v_def;
END $$;

-- 3. Guard auto_post_inventory_journal against negative Cash (1101)
CREATE OR REPLACE FUNCTION public.auto_post_inventory_journal(
  p_vendor_id BIGINT,
  p_user_id BIGINT,
  p_product_name TEXT,
  p_qty_delta INT,
  p_unit_cost NUMERIC,
  p_reason TEXT DEFAULT 'Stok masuk',
  p_funding_source TEXT DEFAULT 'kas'
)
RETURNS BIGINT
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, extensions
AS $$
DECLARE
  v_inv_acc BIGINT;
  v_cash_acc BIGINT;
  v_ap_acc BIGINT;
  v_cap_acc BIGINT;
  v_hpp_acc BIGINT;
  v_credit_acc BIGINT;
  v_amount NUMERIC(14, 2);
  v_cash_bal NUMERIC(14, 2) := 0;
  v_use_cash NUMERIC(14, 2) := 0;
  v_use_cap NUMERIC(14, 2) := 0;
  v_entry_num TEXT;
  v_jrn_id BIGINT;
  v_src TEXT;
  v_note_suffix TEXT := '';
BEGIN
  IF p_qty_delta IS NULL OR p_qty_delta = 0 OR COALESCE(p_unit_cost, 0) <= 0 THEN
    RETURN NULL;
  END IF;

  v_amount := ROUND(ABS(p_qty_delta) * p_unit_cost, 2);
  IF v_amount <= 0 THEN
    RETURN NULL;
  END IF;

  PERFORM public.seed_vendor_standard_accounts(p_vendor_id);

  SELECT id INTO v_inv_acc  FROM public.accounts WHERE vendor_id = p_vendor_id AND code = '1103' ORDER BY id ASC LIMIT 1;
  SELECT id INTO v_cash_acc FROM public.accounts WHERE vendor_id = p_vendor_id AND code = '1101' ORDER BY id ASC LIMIT 1;
  SELECT id INTO v_ap_acc   FROM public.accounts WHERE vendor_id = p_vendor_id AND code = '2101' ORDER BY id ASC LIMIT 1;
  SELECT id INTO v_cap_acc  FROM public.accounts WHERE vendor_id = p_vendor_id AND code = '3101' ORDER BY id ASC LIMIT 1;
  SELECT id INTO v_hpp_acc  FROM public.accounts WHERE vendor_id = p_vendor_id AND code = '5101' ORDER BY id ASC LIMIT 1;

  v_entry_num := 'JRN-' || to_char(CURRENT_DATE, 'YYYYMMDD') || '-A' || upper(encode(extensions.gen_random_bytes(3), 'hex'));
  v_src := lower(btrim(COALESCE(p_funding_source, 'kas')));

  IF p_qty_delta > 0 THEN
    IF v_inv_acc IS NULL THEN
      RETURN NULL;
    END IF;

    IF v_src = 'utang' THEN
      v_credit_acc := v_ap_acc;
      IF v_credit_acc IS NULL THEN RETURN NULL; END IF;

      INSERT INTO public.journal_entries (vendor_id, entry_number, entry_date, description, source_type, status, created_by)
      VALUES (
        p_vendor_id, v_entry_num, CURRENT_DATE,
        'Penambahan persediaan otomatis: ' || COALESCE(NULLIF(btrim(p_product_name), ''), 'Produk')
          || ' (+' || p_qty_delta || ' unit @ Rp' || to_char(p_unit_cost, 'FM999G999G999') || ') - '
          || COALESCE(NULLIF(btrim(p_reason), ''), 'Stok masuk'),
        'manual', 'posted', p_user_id
      )
      RETURNING id INTO v_jrn_id;

      INSERT INTO public.journal_lines (journal_entry_id, account_id, debit, credit)
      VALUES (v_jrn_id, v_inv_acc, v_amount, 0), (v_jrn_id, v_credit_acc, 0, v_amount);

    ELSIF v_src = 'modal' THEN
      v_credit_acc := v_cap_acc;
      IF v_credit_acc IS NULL THEN RETURN NULL; END IF;

      INSERT INTO public.journal_entries (vendor_id, entry_number, entry_date, description, source_type, status, created_by)
      VALUES (
        p_vendor_id, v_entry_num, CURRENT_DATE,
        'Penambahan persediaan otomatis: ' || COALESCE(NULLIF(btrim(p_product_name), ''), 'Produk')
          || ' (+' || p_qty_delta || ' unit @ Rp' || to_char(p_unit_cost, 'FM999G999G999') || ') - '
          || COALESCE(NULLIF(btrim(p_reason), ''), 'Stok masuk'),
        'manual', 'posted', p_user_id
      )
      RETURNING id INTO v_jrn_id;

      INSERT INTO public.journal_lines (journal_entry_id, account_id, debit, credit)
      VALUES (v_jrn_id, v_inv_acc, v_amount, 0), (v_jrn_id, v_credit_acc, 0, v_amount);

    ELSE
      IF v_cash_acc IS NULL THEN RETURN NULL; END IF;

      SELECT COALESCE(SUM(jl.debit - jl.credit), 0) INTO v_cash_bal
      FROM public.journal_lines jl
      JOIN public.journal_entries je ON je.id = jl.journal_entry_id
      WHERE je.vendor_id = p_vendor_id AND je.status = 'posted' AND jl.account_id = v_cash_acc;

      IF v_cash_bal < v_amount AND v_cap_acc IS NOT NULL THEN
        v_use_cash := GREATEST(0, LEAST(v_amount, v_cash_bal));
        v_use_cap := v_amount - v_use_cash;
        v_note_suffix := ' [Penyesuaian otomatis Modal Pemilik Rp' || to_char(v_use_cap, 'FM999G999G999') || ' karena Saldo Kas belum mencukupi]';

        INSERT INTO public.journal_entries (vendor_id, entry_number, entry_date, description, source_type, status, created_by)
        VALUES (
          p_vendor_id, v_entry_num, CURRENT_DATE,
          'Penambahan persediaan otomatis: ' || COALESCE(NULLIF(btrim(p_product_name), ''), 'Produk')
            || ' (+' || p_qty_delta || ' unit @ Rp' || to_char(p_unit_cost, 'FM999G999G999') || ') - '
            || COALESCE(NULLIF(btrim(p_reason), ''), 'Stok masuk') || v_note_suffix,
          'manual', 'posted', p_user_id
        )
        RETURNING id INTO v_jrn_id;

        INSERT INTO public.journal_lines (journal_entry_id, account_id, debit, credit)
        VALUES (v_jrn_id, v_inv_acc, v_amount, 0);

        IF v_use_cash > 0 THEN
          INSERT INTO public.journal_lines (journal_entry_id, account_id, debit, credit)
          VALUES (v_jrn_id, v_cash_acc, 0, v_use_cash);
        END IF;

        IF v_use_cap > 0 THEN
          INSERT INTO public.journal_lines (journal_entry_id, account_id, debit, credit)
          VALUES (v_jrn_id, v_cap_acc, 0, v_use_cap);
        END IF;

        IF p_user_id IS NOT NULL THEN
          INSERT INTO public.notifications (user_id, type, title, body, target_type, target_id)
          VALUES (
            p_user_id,
            'warn_accounting',
            'Penyesuaian Modal Otomatis Mini ERP',
            format('Saldo Kas (1101) saat input produk "%s" belum mencukupi, sehingga Rp %s otomatis dicatat ke Modal Pemilik (3101) agar Kas tidak minus. Segera lengkapi Modal Kerja Awal di Mini ERP.', COALESCE(NULLIF(btrim(p_product_name), ''), 'Produk'), to_char(v_use_cap, 'FM999G999G999')),
            'erp',
            p_vendor_id
          );
        END IF;
      ELSE
        INSERT INTO public.journal_entries (vendor_id, entry_number, entry_date, description, source_type, status, created_by)
        VALUES (
          p_vendor_id, v_entry_num, CURRENT_DATE,
          'Penambahan persediaan otomatis: ' || COALESCE(NULLIF(btrim(p_product_name), ''), 'Produk')
            || ' (+' || p_qty_delta || ' unit @ Rp' || to_char(p_unit_cost, 'FM999G999G999') || ') - '
            || COALESCE(NULLIF(btrim(p_reason), ''), 'Stok masuk'),
          'manual', 'posted', p_user_id
        )
        RETURNING id INTO v_jrn_id;

        INSERT INTO public.journal_lines (journal_entry_id, account_id, debit, credit)
        VALUES (v_jrn_id, v_inv_acc, v_amount, 0), (v_jrn_id, v_cash_acc, 0, v_amount);
      END IF;
    END IF;
  ELSE
    IF v_hpp_acc IS NULL OR v_inv_acc IS NULL THEN
      RETURN NULL;
    END IF;

    INSERT INTO public.journal_entries (vendor_id, entry_number, entry_date, description, source_type, status, created_by)
    VALUES (
      p_vendor_id, v_entry_num, CURRENT_DATE,
      'Pengurangan persediaan opname otomatis: ' || COALESCE(NULLIF(btrim(p_product_name), ''), 'Produk')
        || ' (' || p_qty_delta || ' unit @ Rp' || to_char(p_unit_cost, 'FM999G999G999') || ') - '
        || COALESCE(NULLIF(btrim(p_reason), ''), 'Penyesuaian stok'),
      'manual', 'posted', p_user_id
    )
    RETURNING id INTO v_jrn_id;

    INSERT INTO public.journal_lines (journal_entry_id, account_id, debit, credit)
    VALUES (v_jrn_id, v_hpp_acc, v_amount, 0), (v_jrn_id, v_inv_acc, 0, v_amount);
  END IF;

  RETURN v_jrn_id;
END;
$$;

-- 4. Automatic pg_net email dispatcher on public.notifications
CREATE OR REPLACE FUNCTION public.fn_dispatch_notification_email()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public', 'extensions', 'net'
AS $function$
DECLARE
  v_webhook_url TEXT;
  v_webhook_secret TEXT;
  v_email TEXT;
  v_name TEXT;
  v_role TEXT;
  v_badge_color TEXT := '#2563EB';
  v_badge_label TEXT := 'INFO';
  v_html TEXT;
BEGIN
  SELECT btrim(COALESCE(value, '')) INTO v_webhook_url FROM public.private_system_secrets WHERE key = 'gas_otp_webhook_url';
  SELECT btrim(COALESCE(value, '')) INTO v_webhook_secret FROM public.private_system_secrets WHERE key = 'gas_otp_webhook_secret';

  IF COALESCE(v_webhook_url, '') = '' THEN
    RETURN NEW;
  END IF;

  SELECT lower(btrim(COALESCE(email, ''))), COALESCE(name, 'Pengguna Prelovedia'), COALESCE(role::text, 'buyer')
  INTO v_email, v_name, v_role
  FROM public.users
  WHERE id = NEW.user_id AND deleted_at IS NULL
  LIMIT 1;

  IF COALESCE(v_email, '') = '' OR v_email NOT LIKE '%@%'
     OR v_email LIKE '%.test' OR v_email LIKE '%@example.%' OR v_email LIKE '%@localhost' THEN
    RETURN NEW;
  END IF;

  IF NEW.type ILIKE '%warn%' OR NEW.type ILIKE '%low_stock%' OR NEW.type ILIKE '%reject%' OR NEW.type ILIKE '%refund%' OR NEW.type ILIKE '%suspend%' THEN
    v_badge_color := '#D97706';
    v_badge_label := 'PERHATIAN';
  ELSIF NEW.type ILIKE '%paid%' OR NEW.type ILIKE '%release%' OR NEW.type ILIKE '%approv%' OR NEW.type ILIKE '%complet%' OR NEW.type ILIKE '%welcome%' THEN
    v_badge_color := '#059669';
    v_badge_label := 'BERHASIL';
  END IF;

  v_html :=
    '<div style="font-family:Arial,Helvetica,sans-serif;max-width:560px;margin:0 auto;padding:24px;background:#F8FAFC;color:#0F172A;">'
    || '<div style="background:#FFFFFF;border:1px solid #E2E8F0;border-radius:16px;padding:24px;">'
    || '<div style="display:inline-block;background:' || v_badge_color || ';color:#FFFFFF;font-size:11px;font-weight:700;padding:4px 10px;border-radius:999px;letter-spacing:0.04em;margin-bottom:12px;">' || v_badge_label || '</div>'
    || '<h2 style="margin:0 0 8px;font-size:18px;color:#0F172A;">' || replace(replace(COALESCE(NEW.title, 'Notifikasi Prelovedia'), '<', '&lt;'), '>', '&gt;') || '</h2>'
    || '<p style="margin:0 0 14px;font-size:13px;color:#64748B;">Halo <strong>' || replace(replace(v_name, '<', '&lt;'), '>', '&gt;') || '</strong>,</p>'
    || '<div style="background:#F8FAFC;border:1px solid #E2E8F0;border-radius:12px;padding:14px 16px;font-size:14px;line-height:1.6;color:#1E293B;margin-bottom:16px;">'
    || replace(replace(COALESCE(NEW.body, ''), '<', '&lt;'), '>', '&gt;')
    || '</div>'
    || '<p style="margin:0;font-size:12px;color:#64748B;">Email ini dikirim otomatis oleh sistem Prelovedia. Silakan buka dashboard Prelovedia untuk menindaklanjuti.</p>'
    || '</div></div>';

  BEGIN
    PERFORM net.http_post(
      url := v_webhook_url,
      body := jsonb_build_object(
        'secret', COALESCE(v_webhook_secret, ''),
        'to', v_email,
        'subject', '[Prelovedia] ' || COALESCE(NEW.title, 'Notifikasi'),
        'html', v_html
      ),
      headers := '{"Content-Type": "application/json"}'::jsonb
    );
  EXCEPTION WHEN OTHERS THEN
    NULL;
  END;

  RETURN NEW;
END;
$function$;

DROP TRIGGER IF EXISTS trg_dispatch_notification_email ON public.notifications;
CREATE TRIGGER trg_dispatch_notification_email
  AFTER INSERT ON public.notifications
  FOR EACH ROW
  EXECUTE FUNCTION public.fn_dispatch_notification_email();

-- 5. Lifecycle notification triggers (Orders, Withdrawals, Low Stock, User Status)
CREATE OR REPLACE FUNCTION public.fn_orders_lifecycle_notifications()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public'
AS $function$
DECLARE
  v_owner_uid BIGINT;
  v_store_name TEXT;
  v_admin RECORD;
BEGIN
  SELECT owner_user_id, store_name INTO v_owner_uid, v_store_name
  FROM public.vendors WHERE id = NEW.vendor_id LIMIT 1;

  IF TG_OP = 'INSERT' THEN
    IF NEW.buyer_user_id IS NOT NULL THEN
      INSERT INTO public.notifications (user_id, type, title, body, target_type, target_id)
      VALUES (
        NEW.buyer_user_id,
        'order_created',
        'Pesanan Berhasil Dibuat',
        format('Pesanan #%s di %s senilai Rp %s menunggu pembayaran ke Rekening Escrow Prelovedia.', NEW.order_number, COALESCE(v_store_name, 'Toko'), to_char(COALESCE(NEW.total, 0), 'FM999G999G999')),
        'order',
        NEW.id
      );
    END IF;
    RETURN NEW;
  END IF;

  IF NEW.payment_status::text IS DISTINCT FROM OLD.payment_status::text THEN
    IF NEW.payment_status::text = 'menunggu_verifikasi' THEN
      FOR v_admin IN SELECT id FROM public.users WHERE role = 'admin' AND status = 'active' AND deleted_at IS NULL LOOP
        INSERT INTO public.notifications (user_id, type, title, body, target_type, target_id)
        VALUES (
          v_admin.id,
          'payment_proof_admin',
          'Bukti Pembayaran Escrow Baru',
          format('Pembeli mengunggah bukti pembayaran untuk pesanan #%s senilai Rp %s. Silakan verifikasi di CMS Admin.', NEW.order_number, to_char(COALESCE(NEW.total, 0), 'FM999G999G999')),
          'order',
          NEW.id
        );
      END LOOP;
    ELSIF NEW.payment_status::text = 'diterima' THEN
      IF NEW.buyer_user_id IS NOT NULL THEN
        INSERT INTO public.notifications (user_id, type, title, body, target_type, target_id)
        VALUES (
          NEW.buyer_user_id,
          'payment_approved_buyer',
          'Pembayaran Escrow Disetujui',
          format('Pembayaran pesanan #%s telah diverifikasi Admin. Penjual segera memproses pengiriman barang Anda.', NEW.order_number),
          'order',
          NEW.id
        );
      END IF;
      IF v_owner_uid IS NOT NULL THEN
        INSERT INTO public.notifications (user_id, type, title, body, target_type, target_id)
        VALUES (
          v_owner_uid,
          'payment_approved_vendor',
          'Pesanan Siap Dikirim',
          format('Pembayaran Escrow pesanan #%s telah disetujui Admin. Silakan kemas barang dan input nomor resi di CMS Penjual.', NEW.order_number),
          'order',
          NEW.id
        );
      END IF;
    ELSIF NEW.payment_status::text = 'ditolak' THEN
      IF NEW.buyer_user_id IS NOT NULL THEN
        INSERT INTO public.notifications (user_id, type, title, body, target_type, target_id)
        VALUES (
          NEW.buyer_user_id,
          'payment_rejected_buyer',
          'Bukti Pembayaran Ditolak',
          format('Bukti pembayaran pesanan #%s ditolak (%s). Silakan unggah ulang bukti transfer yang valid.', NEW.order_number, COALESCE(NULLIF(btrim(NEW.payment_reject_reason), ''), 'tidak sesuai')),
          'order',
          NEW.id
        );
      END IF;
    END IF;
  END IF;

  IF NEW.order_status::text IS DISTINCT FROM OLD.order_status::text THEN
    IF NEW.order_status::text = 'mengajukan_retur' AND v_owner_uid IS NOT NULL THEN
      INSERT INTO public.notifications (user_id, type, title, body, target_type, target_id)
      VALUES (
        v_owner_uid,
        'return_requested_vendor',
        'Pengajuan Retur Pembeli',
        format('Pembeli mengajukan retur untuk pesanan #%s. Segera tinjau di CMS Penjual.', NEW.order_number),
        'order',
        NEW.id
      );
    ELSIF NEW.order_status::text IN ('dibatalkan', 'retur') AND COALESCE(NEW.escrow_status, '') = 'held' THEN
      FOR v_admin IN SELECT id FROM public.users WHERE role = 'admin' AND status = 'active' AND deleted_at IS NULL LOOP
        INSERT INTO public.notifications (user_id, type, title, body, target_type, target_id)
        VALUES (
          v_admin.id,
          'refund_needed_admin',
          'Perlu Proses Refund Escrow',
          format('Pesanan #%s berstatus %s dengan dana Escrow ditahan sebesar Rp %s. Segera proses refund di CMS Admin.', NEW.order_number, NEW.order_status::text, to_char(COALESCE(NEW.total, 0), 'FM999G999G999')),
          'order',
          NEW.id
        );
      END LOOP;
    END IF;
  END IF;

  RETURN NEW;
END;
$function$;

DROP TRIGGER IF EXISTS trg_orders_lifecycle_notifications ON public.orders;
CREATE TRIGGER trg_orders_lifecycle_notifications
  AFTER INSERT OR UPDATE ON public.orders
  FOR EACH ROW
  EXECUTE FUNCTION public.fn_orders_lifecycle_notifications();

CREATE OR REPLACE FUNCTION public.fn_withdrawals_lifecycle_notifications()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public'
AS $function$
DECLARE
  v_owner_uid BIGINT;
  v_store_name TEXT;
  v_admin RECORD;
BEGIN
  SELECT owner_user_id, store_name INTO v_owner_uid, v_store_name
  FROM public.vendors WHERE id = NEW.vendor_id LIMIT 1;

  IF TG_OP = 'INSERT' AND NEW.status = 'pending' THEN
    IF v_owner_uid IS NOT NULL THEN
      INSERT INTO public.notifications (user_id, type, title, body, target_type, target_id)
      VALUES (
        v_owner_uid,
        'withdraw_requested_vendor',
        'Permintaan Withdraw Diajukan',
        format('Permintaan pencairan dana Rp %s ke %s telah dikirim dan menunggu persetujuan Admin.', to_char(COALESCE(NEW.amount, 0), 'FM999G999G999'), COALESCE(NEW.bank_name, 'Rekening Tujuan')),
        'withdrawal',
        NEW.id
      );
    END IF;
    FOR v_admin IN SELECT id FROM public.users WHERE role = 'admin' AND status = 'active' AND deleted_at IS NULL LOOP
      INSERT INTO public.notifications (user_id, type, title, body, target_type, target_id)
      VALUES (
        v_admin.id,
        'withdraw_requested_admin',
        'Permintaan Withdraw Vendor Baru',
        format('Toko %s mengajukan pencairan dana sebesar Rp %s. Silakan proses di tab Withdraw CMS Admin.', COALESCE(v_store_name, 'Vendor'), to_char(COALESCE(NEW.amount, 0), 'FM999G999G999')),
        'withdrawal',
        NEW.id
      );
    END LOOP;
  ELSIF TG_OP = 'UPDATE' AND NEW.status IS DISTINCT FROM OLD.status AND v_owner_uid IS NOT NULL THEN
    IF NEW.status = 'paid' THEN
      INSERT INTO public.notifications (user_id, type, title, body, target_type, target_id)
      VALUES (
        v_owner_uid,
        'withdraw_paid',
        'Dana Withdraw Sudah Ditransfer',
        format('Pencairan dana Rp %s ke %s telah ditransfer oleh Admin.%s', to_char(COALESCE(NEW.amount, 0), 'FM999G999G999'), COALESCE(NEW.bank_name, 'Rekening Tujuan'), CASE WHEN COALESCE(NEW.transfer_ref, '') <> '' THEN ' Ref: ' || NEW.transfer_ref ELSE '' END),
        'withdrawal',
        NEW.id
      );
    ELSIF NEW.status = 'rejected' THEN
      INSERT INTO public.notifications (user_id, type, title, body, target_type, target_id)
      VALUES (
        v_owner_uid,
        'withdraw_rejected',
        'Permintaan Withdraw Ditolak',
        format('Permintaan pencairan Rp %s ditolak (%s). Saldo dikembalikan ke Dompet Toko Anda.', to_char(COALESCE(NEW.amount, 0), 'FM999G999G999'), COALESCE(NULLIF(btrim(NEW.admin_note), ''), 'dibatalkan Admin')),
        'withdrawal',
        NEW.id
      );
    END IF;
  END IF;

  RETURN NEW;
END;
$function$;

DROP TRIGGER IF EXISTS trg_withdrawals_lifecycle_notifications ON public.vendor_withdrawals;
CREATE TRIGGER trg_withdrawals_lifecycle_notifications
  AFTER INSERT OR UPDATE ON public.vendor_withdrawals
  FOR EACH ROW
  EXECUTE FUNCTION public.fn_withdrawals_lifecycle_notifications();

CREATE OR REPLACE FUNCTION public.fn_products_low_stock_notifications()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public'
AS $function$
DECLARE
  v_owner_uid BIGINT;
BEGIN
  IF NEW.stock_quantity < OLD.stock_quantity AND NEW.status = 'aktif'
     AND ((COALESCE(NEW.low_stock_alert, false) = true AND NEW.stock_quantity <= 1) OR NEW.stock_quantity = 0) THEN
    SELECT owner_user_id INTO v_owner_uid FROM public.vendors WHERE id = NEW.vendor_id LIMIT 1;
    IF v_owner_uid IS NOT NULL THEN
      INSERT INTO public.notifications (user_id, type, title, body, target_type, target_id)
      VALUES (
        v_owner_uid,
        'low_stock_warn',
        CASE WHEN NEW.stock_quantity = 0 THEN 'Stok Produk Habis' ELSE 'Peringatan Stok Menipis' END,
        format('Stok produk "%s" kini tersisa %s unit. Perbarui persediaan di CMS Penjual jika masih tersedia.', NEW.name, NEW.stock_quantity),
        'product',
        NEW.id
      );
    END IF;
  END IF;
  RETURN NEW;
END;
$function$;

DROP TRIGGER IF EXISTS trg_products_low_stock_notifications ON public.products;
CREATE TRIGGER trg_products_low_stock_notifications
  AFTER UPDATE OF stock_quantity ON public.products
  FOR EACH ROW
  EXECUTE FUNCTION public.fn_products_low_stock_notifications();

CREATE OR REPLACE FUNCTION public.fn_users_status_notifications()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public'
AS $function$
BEGIN
  IF NEW.status IS DISTINCT FROM OLD.status AND NEW.deleted_at IS NULL THEN
    INSERT INTO public.notifications (user_id, type, title, body, target_type, target_id)
    VALUES (
      NEW.id,
      'account_status_changed',
      CASE WHEN NEW.status = 'suspended' THEN 'Akun Ditangguhkan' ELSE 'Status Akun Diaktifkan' END,
      CASE
        WHEN NEW.status = 'suspended' THEN format('Akun Anda ditangguhkan sementara%s. Hubungi Admin Prelovedia untuk informasi lanjut.', CASE WHEN COALESCE(NEW.ban_reason, '') <> '' THEN ': ' || NEW.ban_reason ELSE '' END)
        ELSE 'Akun Prelovedia Anda kini aktif kembali dan dapat digunakan seperti biasa.'
      END,
      'user',
      NEW.id
    );
  END IF;
  RETURN NEW;
END;
$function$;

DROP TRIGGER IF EXISTS trg_users_status_notifications ON public.users;
CREATE TRIGGER trg_users_status_notifications
  AFTER UPDATE OF status ON public.users
  FOR EACH ROW
  EXECUTE FUNCTION public.fn_users_status_notifications();

-- 6. Workspace Badges RPC for index.html navbar CMS & ERP notifications
CREATE OR REPLACE FUNCTION public.rpc_workspace_badges(p_token TEXT DEFAULT NULL::text)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public', 'extensions'
AS $function$
DECLARE
  v_session JSONB;
  v_role TEXT;
  v_vid BIGINT;
  v_cms_count INT := 0;
  v_erp_count INT := 0;
  v_jrn_count INT := 0;
  v_cash_bal NUMERIC(14,2) := 0;
  v_unrecorded_orders INT := 0;
  v_low_stock_count INT := 0;
  v_pending_orders INT := 0;
  v_pending_verif INT := 0;
  v_pending_wd INT := 0;
  v_pending_refund INT := 0;
  v_acct_empty BOOLEAN := false;
BEGIN
  v_session := public.get_session_user(p_token);
  IF v_session IS NULL THEN
    RETURN jsonb_build_object(
      'success', true, 'role', 'guest',
      'cms_badge', 0, 'erp_badge', 0,
      'accounting_empty', false, 'cash_balance', 0, 'journal_count', 0
    );
  END IF;

  v_role := COALESCE(v_session->>'role', 'buyer');
  v_vid := NULLIF(v_session->>'vendor_id', '')::bigint;

  IF v_role = 'vendor' AND v_vid IS NOT NULL THEN
    SELECT COUNT(*)::int INTO v_pending_orders
    FROM public.orders
    WHERE vendor_id = v_vid AND order_status::text IN ('diproses', 'mengajukan_retur');

    SELECT COUNT(*)::int INTO v_low_stock_count
    FROM public.products
    WHERE vendor_id = v_vid AND status = 'aktif' AND COALESCE(low_stock_alert, false) = true AND stock_quantity <= 1;

    v_cms_count := v_pending_orders + v_low_stock_count;

    SELECT COUNT(*)::int INTO v_jrn_count
    FROM public.journal_entries
    WHERE vendor_id = v_vid AND status = 'posted';

    SELECT COALESCE(SUM(jl.debit - jl.credit), 0) INTO v_cash_bal
    FROM public.journal_lines jl
    JOIN public.journal_entries je ON je.id = jl.journal_entry_id
    JOIN public.accounts a ON a.id = jl.account_id
    WHERE je.vendor_id = v_vid AND je.status = 'posted' AND a.code = '1101';

    SELECT COUNT(*)::int INTO v_unrecorded_orders
    FROM public.orders o
    WHERE o.vendor_id = v_vid
      AND o.order_status::text = 'selesai'
      AND NOT EXISTS (
        SELECT 1 FROM public.journal_entries je
        WHERE je.vendor_id = v_vid AND je.order_reference_number = o.order_number
      );

    v_acct_empty := (v_jrn_count = 0);
    v_erp_count := (CASE WHEN v_acct_empty THEN 1 ELSE 0 END) + v_unrecorded_orders;

    RETURN jsonb_build_object(
      'success', true,
      'role', 'vendor',
      'cms_badge', v_cms_count,
      'erp_badge', v_erp_count,
      'cms_hint', CASE WHEN v_cms_count > 0 THEN format('%s tugas pesanan/stok menunggu di CMS', v_cms_count) ELSE '' END,
      'erp_hint', CASE
        WHEN v_acct_empty THEN 'Pembukuan awal Mini ERP masih kosong'
        WHEN v_unrecorded_orders > 0 THEN format('%s transaksi selesai belum dijurnal', v_unrecorded_orders)
        ELSE ''
      END,
      'accounting_empty', v_acct_empty,
      'cash_balance', v_cash_bal::float8,
      'journal_count', v_jrn_count
    );
  ELSIF v_role = 'admin' THEN
    SELECT COUNT(*)::int INTO v_pending_verif
    FROM public.orders WHERE payment_status::text = 'menunggu_verifikasi';

    SELECT COUNT(*)::int INTO v_pending_wd
    FROM public.vendor_withdrawals WHERE status = 'pending';

    SELECT COUNT(*)::int INTO v_pending_refund
    FROM public.orders WHERE escrow_status = 'held' AND order_status::text IN ('dibatalkan', 'retur');

    v_cms_count := v_pending_verif + v_pending_wd + v_pending_refund;
    v_erp_count := v_pending_wd + v_pending_refund;

    RETURN jsonb_build_object(
      'success', true,
      'role', 'admin',
      'cms_badge', v_cms_count,
      'erp_badge', v_erp_count,
      'cms_hint', CASE WHEN v_cms_count > 0 THEN format('%s verifikasi/withdraw/refund menunggu', v_cms_count) ELSE '' END,
      'erp_hint', CASE WHEN v_erp_count > 0 THEN format('%s mutasi withdraw/refund perlu diproses', v_erp_count) ELSE '' END,
      'accounting_empty', false,
      'cash_balance', 0,
      'journal_count', 0
    );
  END IF;

  RETURN jsonb_build_object(
    'success', true, 'role', v_role,
    'cms_badge', 0, 'erp_badge', 0,
    'accounting_empty', false, 'cash_balance', 0, 'journal_count', 0
  );
END;
$function$;

GRANT EXECUTE ON FUNCTION public.rpc_workspace_badges(TEXT) TO anon, authenticated;
