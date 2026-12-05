-- Tahap 2A: Critical Hotfixes (Withdraw Crash, Upgrade Vendor Crash, State Machine, AppSec & Privacy Gate)
CREATE OR REPLACE FUNCTION public.expire_unpaid_orders()
RETURNS integer
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $function$
DECLARE
  v_ord RECORD;
  v_oi RECORD;
  v_prod RECORD;
  v_new_variants JSONB;
  v_expired_count INT := 0;
BEGIN
  FOR v_ord IN
    SELECT *
    FROM public.orders
    WHERE order_status = 'menunggu_pembayaran'
      AND (
        (payment_status = 'belum_dibayar' AND created_at < NOW() - INTERVAL '24 hours')
        OR (payment_status = 'ditolak' AND COALESCE(updated_at, created_at) < NOW() - INTERVAL '24 hours')
      )
    FOR UPDATE SKIP LOCKED
  LOOP
    UPDATE public.orders
    SET
      order_status = 'dibatalkan',
      payment_status = 'kadaluarsa'::public.payment_status_type,
      cancellation_reason = COALESCE(NULLIF(cancellation_reason, ''), 'Kedaluwarsa: melewati batas waktu pembayaran 24 jam'),
      updated_at = NOW()
    WHERE id = v_ord.id;

    FOR v_oi IN SELECT * FROM public.order_items WHERE order_id = v_ord.id
    LOOP
      SELECT * INTO v_prod FROM public.products WHERE id = v_oi.product_id FOR UPDATE;
      IF FOUND THEN
        v_new_variants := v_prod.variants;
        IF COALESCE(v_oi.variant_name_snapshot, '') <> '' AND v_prod.has_variants = true AND jsonb_typeof(v_prod.variants) = 'array' THEN
          SELECT COALESCE(jsonb_agg(
            CASE
              WHEN (elem->>'name') = v_oi.variant_name_snapshot
              THEN jsonb_set(elem, '{stock}', to_jsonb(COALESCE((elem->>'stock')::int, 0) + v_oi.quantity))
              ELSE elem
            END
          ), '[]'::jsonb)
          INTO v_new_variants
          FROM jsonb_array_elements(v_prod.variants) AS elem;
        END IF;

        UPDATE public.products
        SET
          stock_quantity = stock_quantity + v_oi.quantity,
          variants = v_new_variants,
          updated_at = NOW()
        WHERE id = v_oi.product_id;
      END IF;

      INSERT INTO public.stock_movements (
        vendor_id, product_id, movement_type, quantity,
        reference_type, reference_id, reason, created_by
      )
      VALUES (
        v_ord.vendor_id,
        v_oi.product_id,
        'pembatalan',
        v_oi.quantity,
        'order',
        v_ord.id,
        'Pemulihan stok otomatis pesanan #' || v_ord.order_number || ' kedaluwarsa (>24 jam)',
        v_ord.buyer_user_id
      );
    END LOOP;

    INSERT INTO public.notifications (user_id, type, title, body, target_type, target_id)
    VALUES (
      v_ord.buyer_user_id,
      'order_cancelled',
      'Pesanan Kedaluwarsa (24 Jam)',
      'Pesanan #' || v_ord.order_number || ' dibatalkan otomatis karena melewati batas waktu pembayaran 24 jam. Stok barang telah dikembalikan.',
      'order',
      v_ord.id
    );

    v_expired_count := v_expired_count + 1;
  END LOOP;

  RETURN v_expired_count;
END;
$function$;

REVOKE ALL ON FUNCTION public.expire_unpaid_orders() FROM PUBLIC;
REVOKE ALL ON FUNCTION public.expire_unpaid_orders() FROM anon;
REVOKE ALL ON FUNCTION public.expire_unpaid_orders() FROM authenticated;
GRANT EXECUTE ON FUNCTION public.expire_unpaid_orders() TO service_role;

CREATE OR REPLACE FUNCTION public.rpc_escrow_action(p_action text, p_token text DEFAULT NULL::text, p_payload jsonb DEFAULT '{}'::jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public', 'extensions'
AS $function$
DECLARE
  v_session JSONB;
  v_uid BIGINT;
  v_role TEXT;
  v_vendor_id BIGINT;
  v_cfg RECORD;
  v_order RECORD;
  v_vendor RECORD;
  v_wd RECORD;
  v_amt NUMERIC(14, 2);
  v_start_date DATE;
  v_qris_url TEXT;
  v_proof_url TEXT;
  v_v_kas_acc BIGINT;
  v_v_piutang_acc BIGINT;
  v_v_jrn_id BIGINT;
BEGIN
  IF p_action = 'get_platform_settings' THEN
    SELECT * INTO v_cfg FROM public.marketplace_config WHERE id = 1 LIMIT 1;
    RETURN jsonb_build_object(
      'success', true,
      'settings', jsonb_build_object(
        'commission_threshold', COALESCE(v_cfg.commission_threshold, 100000)::float8,
        'commission_flat_fee', COALESCE(v_cfg.commission_flat_fee, 3000)::float8,
        'commission_rate', COALESCE(v_cfg.commission_value, 5.0)::float8,
        'commission_cap', COALESCE(v_cfg.commission_cap, 50000)::float8,
        'min_withdraw_amount', COALESCE(v_cfg.min_withdraw_amount, 20000)::float8,
        'escrow_bank_name', COALESCE(v_cfg.escrow_bank_name, ''),
        'escrow_account_number', COALESCE(v_cfg.escrow_account_number, ''),
        'escrow_account_holder', COALESCE(v_cfg.escrow_account_holder, ''),
        'escrow_instructions', COALESCE(v_cfg.escrow_instructions, ''),
        'escrow_admin_whatsapp', COALESCE(v_cfg.escrow_admin_whatsapp, '6281234567890')
      )
    );
  END IF;

  v_session := public.get_session_user(p_token);
  IF v_session IS NULL THEN
    RETURN jsonb_build_object('success', false, 'message', 'Sesi tidak valid. Silakan masuk kembali.');
  END IF;
  v_uid := (v_session->>'id')::bigint;
  v_role := v_session->>'role';
  v_vendor_id := NULLIF(v_session->>'vendor_id', '')::bigint;

  IF p_action = 'vendor_get_wallet' THEN
    IF v_vendor_id IS NULL THEN
      RETURN jsonb_build_object('success', false, 'message', 'Akses khusus penjual (Vendor).');
    END IF;
    SELECT * INTO v_vendor FROM public.vendors WHERE id = v_vendor_id;
    SELECT * INTO v_cfg FROM public.marketplace_config WHERE id = 1;

    RETURN jsonb_build_object(
      'success', true,
      'wallet', jsonb_build_object(
        'wallet_balance', COALESCE(v_vendor.wallet_balance, 0)::float8,
        'escrow_held_total', COALESCE((SELECT SUM(vendor_net_amount) FROM public.orders WHERE vendor_id = v_vendor_id AND escrow_status = 'held'), 0)::float8,
        'total_commission_paid', COALESCE((SELECT SUM(commission_amount) FROM public.orders WHERE vendor_id = v_vendor_id AND order_status::text = 'selesai'), 0)::float8,
        'total_withdrawn', COALESCE((SELECT SUM(amount) FROM public.vendor_withdrawals WHERE vendor_id = v_vendor_id AND status = 'paid'), 0)::float8,
        'pending_withdraw', COALESCE((SELECT SUM(amount) FROM public.vendor_withdrawals WHERE vendor_id = v_vendor_id AND status = 'pending'), 0)::float8,
        'min_withdraw_amount', COALESCE(v_cfg.min_withdraw_amount, 20000)::float8,
        'payout_bank_name', COALESCE(v_vendor.payout_bank_name, ''),
        'payout_account_number', COALESCE(v_vendor.payout_account_number, ''),
        'payout_method_type', COALESCE(v_vendor.payout_method_type, 'bank'),
        'payout_qris_url', COALESCE(v_vendor.payout_qris_url, ''),
        'payout_account_holder', COALESCE(v_vendor.payout_account_holder, '')
      ),
      'withdrawals', COALESCE((
        SELECT jsonb_agg(jsonb_build_object(
          'id', w.id, 'amount', w.amount::float8, 'bank_name', w.bank_name,
          'account_number', w.account_number, 'account_holder', w.account_holder,
          'status', w.status, 'payout_method_type', COALESCE(w.payout_method_type, 'bank'),
          'qris_image_url', COALESCE(w.qris_image_url, ''),
          'transfer_proof_url', COALESCE(w.transfer_proof_url, ''),
          'transfer_ref', COALESCE(w.transfer_ref, ''),
          'admin_note', COALESCE(w.admin_note, ''), 'requested_at', w.requested_at, 'processed_at', w.processed_at
        ) ORDER BY w.id DESC)
        FROM public.vendor_withdrawals w WHERE w.vendor_id = v_vendor_id
      ), '[]'::jsonb)
    );
  END IF;

  IF p_action = 'vendor_save_payout_account' THEN
    IF v_vendor_id IS NULL THEN RETURN jsonb_build_object('success', false, 'message', 'Akses khusus penjual (Vendor).'); END IF;
    v_qris_url := btrim(COALESCE(p_payload->>'qris_image_url', ''));
    IF v_qris_url <> '' AND v_qris_url !~* '^(https?://[^\s"''<>]+|assets/[A-Za-z0-9._/\-]+|data:image/(png|jpeg|jpg|webp|gif);base64,[A-Za-z0-9+/=\s]+)$' THEN
      RETURN jsonb_build_object('success', false, 'message', 'URL gambar QRIS tidak valid.');
    END IF;
    UPDATE public.vendors
    SET payout_method_type = COALESCE(NULLIF(lower(btrim(p_payload->>'payout_method_type')), ''), 'bank'),
        payout_bank_name = btrim(COALESCE(p_payload->>'bank_name', '')),
        payout_account_number = btrim(COALESCE(p_payload->>'account_number', '')),
        payout_account_holder = btrim(COALESCE(p_payload->>'account_holder', '')),
        payout_qris_url = CASE
          WHEN p_payload ? 'qris_image_url' THEN NULLIF(btrim(COALESCE(p_payload->>'qris_image_url', '')), '')
          ELSE payout_qris_url
        END,
        updated_at = now()
    WHERE id = v_vendor_id;
    RETURN jsonb_build_object('success', true, 'message', 'Rekening tujuan pencairan berhasil disimpan.');
  END IF;

  IF p_action = 'vendor_request_withdraw' THEN
    IF v_vendor_id IS NULL THEN RETURN jsonb_build_object('success', false, 'message', 'Akses khusus penjual (Vendor).'); END IF;
    SELECT * INTO v_cfg FROM public.marketplace_config WHERE id = 1;
    SELECT * INTO v_vendor FROM public.vendors WHERE id = v_vendor_id FOR UPDATE;
    v_amt := COALESCE(NULLIF(p_payload->>'amount', '')::numeric, 0);
    IF v_amt < COALESCE(v_cfg.min_withdraw_amount, 20000) THEN
      RETURN jsonb_build_object('success', false, 'message', 'Nominal penarikan minimal Rp ' || COALESCE(v_cfg.min_withdraw_amount, 20000)::bigint || '.');
    END IF;
    IF v_amt > COALESCE(v_vendor.wallet_balance, 0) THEN
      RETURN jsonb_build_object('success', false, 'message', 'Saldo siap tarik tidak mencukupi.');
    END IF;
    IF COALESCE(v_vendor.payout_method_type, 'bank') = 'qris' THEN
      IF btrim(COALESCE(v_vendor.payout_qris_url, '')) = '' OR btrim(COALESCE(v_vendor.payout_account_holder, '')) = '' THEN
        RETURN jsonb_build_object('success', false, 'message', 'Lengkapi gambar QRIS dan nama pemilik terlebih dahulu.');
      END IF;
    ELSE
      IF btrim(COALESCE(v_vendor.payout_bank_name, '')) = '' OR btrim(COALESCE(v_vendor.payout_account_number, '')) = '' OR btrim(COALESCE(v_vendor.payout_account_holder, '')) = '' THEN
        RETURN jsonb_build_object('success', false, 'message', 'Lengkapi rekening bank / e-wallet pencairan terlebih dahulu.');
      END IF;
    END IF;

    UPDATE public.vendors SET wallet_balance = wallet_balance - v_amt, updated_at = now() WHERE id = v_vendor_id;
    INSERT INTO public.vendor_withdrawals (
      vendor_id, amount, payout_method_type, bank_name, account_number, account_holder, qris_image_url, status
    )
    VALUES (
      v_vendor_id,
      v_amt,
      COALESCE(v_vendor.payout_method_type, 'bank'),
      CASE WHEN COALESCE(v_vendor.payout_method_type, 'bank') = 'qris' THEN COALESCE(NULLIF(btrim(v_vendor.payout_bank_name), ''), 'QRIS') ELSE v_vendor.payout_bank_name END,
      CASE WHEN COALESCE(v_vendor.payout_method_type, 'bank') = 'qris' THEN COALESCE(NULLIF(btrim(v_vendor.payout_account_number), ''), '-') ELSE v_vendor.payout_account_number END,
      v_vendor.payout_account_holder,
      v_vendor.payout_qris_url,
      'pending'
    );
    RETURN jsonb_build_object('success', true, 'message', 'Permintaan withdraw berhasil diajukan dan menunggu transfer Admin.');
  END IF;

  IF v_role <> 'admin' THEN
    RETURN jsonb_build_object('success', false, 'message', 'Akses khusus Administrator.');
  END IF;

  IF p_action = 'admin_update_platform_settings' THEN
    UPDATE public.marketplace_config
    SET commission_threshold = COALESCE(NULLIF(p_payload->>'commission_threshold', '')::numeric, commission_threshold),
        commission_flat_fee = COALESCE(NULLIF(p_payload->>'commission_flat_fee', '')::numeric, commission_flat_fee),
        commission_value = COALESCE(NULLIF(p_payload->>'commission_rate', '')::numeric, commission_value),
        commission_cap = COALESCE(NULLIF(p_payload->>'commission_cap', '')::numeric, commission_cap),
        min_withdraw_amount = COALESCE(NULLIF(p_payload->>'min_withdraw_amount', '')::numeric, min_withdraw_amount),
        escrow_bank_name = COALESCE(NULLIF(btrim(p_payload->>'escrow_bank_name'), ''), escrow_bank_name),
        escrow_account_number = COALESCE(NULLIF(btrim(p_payload->>'escrow_account_number'), ''), escrow_account_number),
        escrow_account_holder = COALESCE(NULLIF(btrim(p_payload->>'escrow_account_holder'), ''), escrow_account_holder),
        escrow_instructions = COALESCE(NULLIF(btrim(p_payload->>'escrow_instructions'), ''), escrow_instructions),
        escrow_admin_whatsapp = COALESCE(NULLIF(btrim(p_payload->>'escrow_admin_whatsapp'), ''), escrow_admin_whatsapp),
        updated_at = now()
    WHERE id = 1;
    RETURN jsonb_build_object('success', true, 'message', 'Pengaturan komisi & rekening Escrow berhasil diperbarui.');
  END IF;

  IF p_action = 'admin_list_orders' THEN
    PERFORM public.expire_unpaid_orders();
    RETURN jsonb_build_object(
      'success', true,
      'counts', jsonb_build_object(
        'all', (SELECT COUNT(*) FROM public.orders),
        'waiting_approval', (SELECT COUNT(*) FROM public.orders WHERE payment_status::text = 'menunggu_verifikasi'),
        'ongoing', (SELECT COUNT(*) FROM public.orders WHERE order_status::text IN ('diproses', 'dikirim', 'menunggu_pembayaran', 'menunggu_konfirmasi')),
        'completed', (SELECT COUNT(*) FROM public.orders WHERE order_status::text = 'selesai'),
        'cancelled', (SELECT COUNT(*) FROM public.orders WHERE order_status::text IN ('dibatalkan', 'retur'))
      ),
      'orders', COALESCE((
        SELECT jsonb_agg(jsonb_build_object(
          'id', o.id, 'order_number', o.order_number,
          'buyer_name', u.name, 'buyer_email', u.email,
          'recipient_name', o.recipient_name, 'recipient_phone', o.recipient_phone,
          'shipping_address', o.shipping_address, 'store_name', v.store_name, 'vendor_id', o.vendor_id,
          'subtotal', o.subtotal::float8, 'total', o.total::float8,
          'commission_type', COALESCE(o.commission_type, o.commission_type_snapshot), 'commission_rate', o.commission_rate_snapshot::float8,
          'commission_amount', o.commission_amount::float8,
          'vendor_net_amount', COALESCE(o.vendor_net_amount, GREATEST(0, o.total - o.commission_amount))::float8,
          'order_status', o.order_status::text, 'payment_status', o.payment_status::text,
          'escrow_status', o.escrow_status,
          'courier_name', COALESCE(o.courier_name, ''), 'tracking_number', COALESCE(o.tracking_number, ''),
          'payment_reject_reason', COALESCE(o.payment_reject_reason, ''),
          'created_at', o.created_at, 'paid_at', o.paid_at, 'shipped_at', o.shipped_at, 'completed_at', o.completed_at,
          'payment_proof', (
            SELECT jsonb_build_object('id', ps.id, 'method_snapshot', ps.method_snapshot, 'proof_path', ps.proof_path, 'notes', ps.notes, 'status', ps.status::text, 'created_at', ps.created_at)
            FROM public.payment_submissions ps WHERE ps.order_id = o.id ORDER BY ps.id DESC LIMIT 1
          ),
          'items', COALESCE((
            SELECT jsonb_agg(jsonb_build_object('product_name', oi.product_name_snapshot, 'variant', COALESCE(oi.variant_name_snapshot, ''), 'quantity', oi.quantity, 'unit_price', oi.unit_price_snapshot::float8, 'line_total', oi.line_total::float8))
            FROM public.order_items oi WHERE oi.order_id = o.id
          ), '[]'::jsonb)
        ) ORDER BY o.id DESC)
        FROM public.orders o
        JOIN public.users u ON u.id = o.buyer_user_id
        JOIN public.vendors v ON v.id = o.vendor_id
      ), '[]'::jsonb)
    );
  END IF;

  IF p_action = 'admin_approve_payment' THEN
    SELECT * INTO v_order FROM public.orders WHERE id = (p_payload->>'order_id')::bigint FOR UPDATE;
    IF NOT FOUND THEN RETURN jsonb_build_object('success', false, 'message', 'Pesanan tidak ditemukan.'); END IF;
    IF v_order.order_status::text NOT IN ('menunggu_pembayaran', 'menunggu_konfirmasi')
       OR COALESCE(v_order.escrow_status, 'unpaid') NOT IN ('unpaid', 'waiting_approval') THEN
      RETURN jsonb_build_object('success', false, 'message', 'Status pesanan/Escrow saat ini tidak dapat diverifikasi ulang.');
    END IF;

    IF (p_payload->>'decision') = 'approve' THEN
      UPDATE public.orders
      SET payment_status = 'diterima'::public.payment_status_type,
          order_status = CASE WHEN order_status::text IN ('menunggu_pembayaran', 'menunggu_konfirmasi', 'menunggu_verifikasi') THEN 'diproses'::public.order_status_type ELSE order_status END,
          escrow_status = 'held',
          paid_at = COALESCE(paid_at, now()),
          payment_approved_at = now(),
          payment_approved_by = v_uid,
          payment_reject_reason = NULL,
          updated_at = now()
      WHERE id = v_order.id;

      UPDATE public.payment_submissions
      SET status = 'diterima'::public.payment_status_type, reviewed_by = v_uid, reviewed_at = now(), review_note = COALESCE(p_payload->>'note', 'Disetujui Admin Escrow')
      WHERE order_id = v_order.id AND status::text = 'menunggu_verifikasi';

      IF NOT EXISTS (SELECT 1 FROM public.platform_journal_entries WHERE source_type = 'escrow_hold' AND reference_code = v_order.order_number) THEN
        PERFORM public.internal_post_platform_journal(
          'ESC-' || v_order.order_number,
          'Penerimaan Dana Escrow Pesanan #' || v_order.order_number,
          'escrow_hold',
          v_order.order_number,
          '1101',
          '2103',
          v_order.total,
          v_uid
        );
      END IF;
      RETURN jsonb_build_object('success', true, 'message', 'Pembayaran buyer disetujui. Dana masuk Escrow dan penjual dapat memproses pengiriman.');
    ELSIF (p_payload->>'decision') = 'reject' THEN
      UPDATE public.orders
      SET payment_status = 'ditolak',
          order_status = 'menunggu_pembayaran',
          escrow_status = 'unpaid',
          payment_reject_reason = COALESCE(NULLIF(btrim(p_payload->>'reason'), ''), 'Bukti transfer tidak sesuai'),
          updated_at = now()
      WHERE id = v_order.id;

      UPDATE public.payment_submissions
      SET status = 'ditolak', reviewed_by = v_uid, reviewed_at = now(), review_note = COALESCE(p_payload->>'reason', 'Bukti transfer ditolak Admin')
      WHERE order_id = v_order.id AND status::text = 'menunggu_verifikasi';

      RETURN jsonb_build_object('success', true, 'message', 'Pembayaran ditolak. Pembeli dapat mengunggah ulang bukti transfer.');
    END IF;
    RETURN jsonb_build_object('success', false, 'message', 'Keputusan tidak valid.');
  END IF;

  IF p_action = 'admin_confirm_refund' THEN
    IF v_role <> 'admin' THEN
      RETURN jsonb_build_object('success', false, 'message', 'Akses khusus Admin.');
    END IF;
    SELECT * INTO v_order FROM public.orders WHERE id = (p_payload->>'order_id')::bigint FOR UPDATE;
    IF NOT FOUND THEN
      RETURN jsonb_build_object('success', false, 'message', 'Pesanan tidak ditemukan.');
    END IF;
    IF COALESCE(v_order.escrow_status, '') <> 'held' THEN
      RETURN jsonb_build_object('success', false, 'message', 'Pesanan ini tidak memiliki dana Escrow yang sedang ditahan.');
    END IF;
    IF v_order.order_status::text NOT IN ('dibatalkan', 'retur') THEN
      RETURN jsonb_build_object('success', false, 'message', 'Refund hanya dapat dikonfirmasi untuk pesanan berstatus dibatalkan atau retur.');
    END IF;

    UPDATE public.orders
    SET
      escrow_status = 'refunded',
      refunded_at = now(),
      refund_reference = btrim(COALESCE(p_payload->>'refund_reference', '')),
      refund_note = btrim(COALESCE(p_payload->>'refund_note', 'Refund disetujui Admin Escrow')),
      updated_at = now()
    WHERE id = v_order.id;

    IF NOT EXISTS (SELECT 1 FROM public.platform_journal_entries WHERE source_type = 'escrow_refund' AND reference_code = v_order.order_number) THEN
      PERFORM public.internal_post_platform_journal(
        'REF-' || v_order.order_number,
        'Pengembalian Dana (Refund) Pesanan #' || v_order.order_number,
        'escrow_refund',
        v_order.order_number,
        '2103',
        '1101',
        v_order.total,
        v_uid
      );
    END IF;

    INSERT INTO public.notifications (user_id, type, title, body, target_type, target_id)
    VALUES (
      v_order.buyer_user_id,
      'refund_processed',
      'Refund Pesanan Diproses',
      format('Pengembalian dana untuk pesanan #%s sebesar Rp %s telah dikonfirmasi oleh Admin Prelovedia.', v_order.order_number, to_char(v_order.total, 'FM999G999G999')),
      'order',
      v_order.id
    );

    RETURN jsonb_build_object('success', true, 'message', 'Refund pembeli berhasil dikonfirmasi dan dicatat di Mini ERP Admin.');
  END IF;

  IF p_action = 'admin_list_withdrawals' THEN
    RETURN jsonb_build_object(
      'success', true,
      'withdrawals', COALESCE((
        SELECT jsonb_agg(jsonb_build_object(
          'id', w.id, 'vendor_id', w.vendor_id, 'store_name', v.store_name, 'owner_name', u.name, 'vendor_whatsapp', COALESCE(v.whatsapp_number, ''),
          'payout_method_type', COALESCE(w.payout_method_type, 'bank'),
          'qris_image_url', COALESCE(w.qris_image_url, ''),
          'transfer_proof_url', COALESCE(w.transfer_proof_url, ''),
          'amount', w.amount::float8, 'bank_name', w.bank_name, 'account_number', w.account_number,
          'account_holder', w.account_holder, 'status', w.status,
          'transfer_ref', COALESCE(w.transfer_ref, ''), 'admin_note', COALESCE(w.admin_note, ''),
          'requested_at', w.requested_at, 'processed_at', w.processed_at
        ) ORDER BY CASE WHEN w.status = 'pending' THEN 0 ELSE 1 END, w.id DESC)
        FROM public.vendor_withdrawals w
        JOIN public.vendors v ON v.id = w.vendor_id
        JOIN public.users u ON u.id = v.owner_user_id
      ), '[]'::jsonb)
    );
  END IF;

  IF p_action = 'admin_process_withdraw' THEN
    SELECT * INTO v_wd FROM public.vendor_withdrawals WHERE id = (p_payload->>'withdrawal_id')::bigint FOR UPDATE;
    IF NOT FOUND OR v_wd.status <> 'pending' THEN
      RETURN jsonb_build_object('success', false, 'message', 'Permintaan withdraw tidak ditemukan atau sudah diproses.');
    END IF;

    IF (p_payload->>'decision') = 'paid' THEN
      v_proof_url := btrim(COALESCE(p_payload->>'transfer_proof_url', ''));
      IF v_proof_url <> '' AND v_proof_url !~* '^(https?://[^\s"''<>]+|assets/[A-Za-z0-9._/\-]+|data:image/(png|jpeg|jpg|webp|gif);base64,[A-Za-z0-9+/=\s]+)$' THEN
        RETURN jsonb_build_object('success', false, 'message', 'URL bukti transfer tidak valid.');
      END IF;

      UPDATE public.vendor_withdrawals
      SET status = 'paid', transfer_ref = btrim(COALESCE(p_payload->>'transfer_ref', '')),
          transfer_proof_url = NULLIF(v_proof_url, ''),
          admin_note = btrim(COALESCE(p_payload->>'admin_note', '')), processed_at = now(), processed_by = v_uid
      WHERE id = v_wd.id;

      PERFORM public.internal_post_platform_journal(
        'WD-' || v_wd.id::text,
        'Pencairan Withdraw Vendor #' || v_wd.vendor_id::text || ' (' || v_wd.bank_name || ')',
        'withdraw_paid', 'WD-' || v_wd.id::text, '2103', '1101', v_wd.amount, v_uid
      );

      IF v_wd.amount > 0 AND NOT EXISTS (
        SELECT 1 FROM public.journal_entries
        WHERE vendor_id = v_wd.vendor_id
          AND entry_number = 'JRN-WD-' || v_wd.id::text
      ) THEN
        PERFORM public.seed_vendor_standard_accounts(v_wd.vendor_id);
        SELECT id INTO v_v_kas_acc FROM public.accounts WHERE vendor_id = v_wd.vendor_id AND code = '1101' ORDER BY id ASC LIMIT 1;
        SELECT id INTO v_v_piutang_acc FROM public.accounts WHERE vendor_id = v_wd.vendor_id AND code = '1102' ORDER BY id ASC LIMIT 1;
        IF v_v_kas_acc IS NOT NULL AND v_v_piutang_acc IS NOT NULL THEN
          INSERT INTO public.journal_entries (
            vendor_id, entry_number, entry_date, description, source_type, order_reference_number, status, created_by
          )
          VALUES (
            v_wd.vendor_id,
            'JRN-WD-' || v_wd.id::text,
            CURRENT_DATE,
            'Pencairan Dana Escrow (Withdraw #' || v_wd.id::text || ')',
            'manual',
            NULL,
            'posted',
            v_uid
          )
          RETURNING id INTO v_v_jrn_id;

          INSERT INTO public.journal_lines (journal_entry_id, account_id, debit, credit)
          VALUES (v_v_jrn_id, v_v_kas_acc, v_wd.amount, 0), (v_v_jrn_id, v_v_piutang_acc, 0, v_wd.amount);
        END IF;
      END IF;

      RETURN jsonb_build_object('success', true, 'message', 'Withdraw ditandai sudah ditransfer dan dicatat otomatis di Mini ERP Admin & Vendor.');
    ELSIF (p_payload->>'decision') = 'reject' THEN
      UPDATE public.vendor_withdrawals
      SET status = 'rejected', admin_note = btrim(COALESCE(p_payload->>'admin_note', 'Ditolak Admin')),
          processed_at = now(), processed_by = v_uid
      WHERE id = v_wd.id;

      UPDATE public.vendors SET wallet_balance = wallet_balance + v_wd.amount, updated_at = now() WHERE id = v_wd.vendor_id;
      RETURN jsonb_build_object('success', true, 'message', 'Withdraw ditolak dan saldo dikembalikan ke dompet vendor.');
    END IF;
    RETURN jsonb_build_object('success', false, 'message', 'Keputusan tidak valid.');
  END IF;

  IF p_action = 'admin_get_erp' THEN
    v_start_date := CASE COALESCE(p_payload->>'period', 'all')
      WHEN 'month' THEN date_trunc('month', CURRENT_DATE)::date
      WHEN 'quarter' THEN date_trunc('quarter', CURRENT_DATE)::date
      WHEN 'year' THEN date_trunc('year', CURRENT_DATE)::date
      ELSE DATE '2000-01-01'
    END;

    RETURN jsonb_build_object(
      'success', true,
      'period', COALESCE(p_payload->>'period', 'all'),
      'kpi', jsonb_build_object(
        'kas_escrow', COALESCE((SELECT SUM(l.debit - l.credit) FROM public.platform_journal_lines l JOIN public.platform_journal_entries e ON e.id = l.journal_entry_id JOIN public.platform_accounts a ON a.id = l.account_id WHERE a.code = '1101'), 0)::float8,
        'utang_titipan_vendor', COALESCE((SELECT SUM(l.credit - l.debit) FROM public.platform_journal_lines l JOIN public.platform_journal_entries e ON e.id = l.journal_entry_id JOIN public.platform_accounts a ON a.id = l.account_id WHERE a.code = '2103'), 0)::float8,
        'pendapatan_komisi', COALESCE((SELECT SUM(l.credit - l.debit) FROM public.platform_journal_lines l JOIN public.platform_journal_entries e ON e.id = l.journal_entry_id JOIN public.platform_accounts a ON a.id = l.account_id WHERE a.code = '4102' AND e.entry_date >= v_start_date), 0)::float8,
        'total_withdraw_paid', COALESCE((SELECT SUM(amount) FROM public.vendor_withdrawals WHERE status = 'paid' AND processed_at::date >= v_start_date), 0)::float8,
        'pending_withdraw_total', COALESCE((SELECT SUM(amount) FROM public.vendor_withdrawals WHERE status = 'pending'), 0)::float8,
        'total_debit', COALESCE((SELECT SUM(l.debit) FROM public.platform_journal_lines l JOIN public.platform_journal_entries e ON e.id = l.journal_entry_id WHERE e.entry_date >= v_start_date), 0)::float8,
        'total_credit', COALESCE((SELECT SUM(l.credit) FROM public.platform_journal_lines l JOIN public.platform_journal_entries e ON e.id = l.journal_entry_id WHERE e.entry_date >= v_start_date), 0)::float8
      ),
      'trial_balance', COALESCE((
        SELECT jsonb_agg(jsonb_build_object('code', a.code, 'name', a.name, 'account_type', a.account_type, 'debit', COALESCE(SUM(l.debit) FILTER (WHERE e.id IS NOT NULL), 0)::float8, 'credit', COALESCE(SUM(l.credit) FILTER (WHERE e.id IS NOT NULL), 0)::float8) ORDER BY a.code)
        FROM public.platform_accounts a
        LEFT JOIN public.platform_journal_lines l ON l.account_id = a.id
        LEFT JOIN public.platform_journal_entries e ON e.id = l.journal_entry_id
        GROUP BY a.id, a.code, a.name, a.account_type
      ), '[]'::jsonb),
      'journals', COALESCE((
        SELECT jsonb_agg(jsonb_build_object(
          'id', e.id, 'entry_number', e.entry_number, 'entry_date', e.entry_date, 'description', e.description, 'source_type', e.source_type,
          'lines', (SELECT jsonb_agg(jsonb_build_object('account_code', a.code, 'account_name', a.name, 'debit', l.debit::float8, 'credit', l.credit::float8) ORDER BY l.debit DESC, a.code) FROM public.platform_journal_lines l JOIN public.platform_accounts a ON a.id = l.account_id WHERE l.journal_entry_id = e.id)
        ) ORDER BY e.entry_date DESC, e.id DESC)
        FROM public.platform_journal_entries e WHERE e.entry_date >= v_start_date
      ), '[]'::jsonb)
    );
  END IF;

  RETURN jsonb_build_object('success', false, 'message', 'Aksi escrow/admin tidak dikenal.');
END;
$function$
;

GRANT EXECUTE ON FUNCTION public.rpc_escrow_action(text, text, jsonb) TO anon, authenticated, service_role;

CREATE OR REPLACE FUNCTION public.rpc_profile_security_action(p_action text, p_token text DEFAULT NULL::text, p_payload jsonb DEFAULT '{}'::jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public', 'extensions'
AS $function$
DECLARE
  v_user JSONB;
  v_uid BIGINT;
  v_vid BIGINT;
  v_user_rec RECORD;
  v_name TEXT;
  v_email TEXT;
  v_new_pwd TEXT;
  v_cur_pwd TEXT;
  v_otp_code TEXT;
  v_otp_purpose TEXT;
  v_otp_target_email TEXT;
  v_phone TEXT;
  v_norm_phone TEXT;
  v_province TEXT;
  v_city TEXT;
  v_address TEXT;
  v_webhook_url TEXT;
  v_webhook_secret TEXT;
  v_otp_res JSONB;
  v_html_body TEXT;
  v_store_name TEXT;
  v_specialty TEXT;
  v_desc TEXT;
  v_pay_type TEXT;
  v_pay_provider TEXT;
  v_pay_number TEXT;
  v_pay_holder TEXT;
  v_new_vid BIGINT;
BEGIN
  v_user := public.get_session_user(p_token);
  IF v_user IS NULL THEN
    RAISE EXCEPTION 'Harap login terlebih dahulu.';
  END IF;

  v_uid := (v_user->>'id')::bigint;
  v_vid := NULLIF(v_user->>'vendor_id', '')::bigint;

  SELECT * INTO v_user_rec FROM public.users WHERE id = v_uid FOR UPDATE;
  IF NOT FOUND OR v_user_rec.deleted_at IS NOT NULL THEN
    RAISE EXCEPTION 'Akun tidak ditemukan.';
  END IF;

  IF p_action = 'upgrade_to_vendor' THEN
    IF v_user_rec.role <> 'buyer' THEN
      RAISE EXCEPTION 'Akun Anda sudah memiliki peran %.', v_user_rec.role;
    END IF;
    IF EXISTS (SELECT 1 FROM public.vendors WHERE owner_user_id = v_uid) THEN
      RAISE EXCEPTION 'Akun Anda sudah terdaftar memiliki toko.';
    END IF;

    v_store_name := btrim(COALESCE(p_payload->>'store_name', ''));
    IF length(v_store_name) < 3 THEN
      RAISE EXCEPTION 'Nama toko minimal 3 karakter.';
    END IF;
    IF EXISTS (SELECT 1 FROM public.vendors WHERE lower(store_name) = lower(v_store_name)) THEN
      RAISE EXCEPTION 'Nama toko "%" sudah digunakan. Pilih nama toko lain.', v_store_name;
    END IF;

    v_phone := btrim(COALESCE(NULLIF(p_payload->>'whatsapp_number', ''), NULLIF(p_payload->>'phone', ''), v_user_rec.phone, ''));
    v_norm_phone := public.normalize_phone_id(v_phone);
    IF length(v_norm_phone) < 9 OR length(v_norm_phone) > 15 THEN
      RAISE EXCEPTION 'Nomor WhatsApp toko wajib diisi (9 sampai 15 digit yang valid).';
    END IF;
    IF EXISTS (
      SELECT 1 FROM public.users
      WHERE deleted_at IS NULL AND id <> v_uid AND public.normalize_phone_id(phone) = v_norm_phone
    ) OR EXISTS (
      SELECT 1 FROM public.vendors
      WHERE owner_user_id <> v_uid AND public.normalize_phone_id(whatsapp_number) = v_norm_phone
    ) THEN
      RAISE EXCEPTION 'Nomor WhatsApp sudah digunakan oleh akun atau toko lain.';
    END IF;

    v_province := btrim(COALESCE(NULLIF(p_payload->>'province', ''), v_user_rec.province, ''));
    v_city := btrim(COALESCE(NULLIF(p_payload->>'city', ''), v_user_rec.city, ''));
    IF v_province = '' OR v_city = '' THEN
      RAISE EXCEPTION 'Provinsi dan Kota/Kabupaten lokasi toko wajib diisi.';
    END IF;

    v_specialty := COALESCE(NULLIF(btrim(p_payload->>'specialty'), ''), 'Kurasi Preloved');
    v_desc := COALESCE(NULLIF(btrim(p_payload->>'description'), ''), 'Toko preloved terpercaya di Prelovedia.');
    v_pay_type := CASE lower(btrim(COALESCE(p_payload->>'payment_type', '')))
      WHEN 'ewallet' THEN 'ewallet'
      WHEN 'qris' THEN 'qris'
      ELSE 'bank_transfer'
    END;
    v_pay_provider := COALESCE(NULLIF(btrim(p_payload->>'payout_bank_name'), ''), 'BCA');
    v_pay_number := btrim(COALESCE(p_payload->>'payout_account_number', ''));
    v_pay_holder := COALESCE(NULLIF(btrim(p_payload->>'payout_account_holder'), ''), v_user_rec.name);

    UPDATE public.users
    SET
      role = 'vendor'::public.user_role,
      province = v_province,
      city = v_city,
      phone = CASE WHEN COALESCE(btrim(phone), '') = '' THEN v_phone ELSE phone END,
      updated_at = now()
    WHERE id = v_uid;

    INSERT INTO public.vendors (
      owner_user_id, store_name, specialty, province, city, description, whatsapp_number, status,
      payout_bank_name, payout_account_number, payout_account_holder
    )
    VALUES (
      v_uid, v_store_name, v_specialty, v_province, v_city, v_desc, v_phone, 'aktif',
      v_pay_provider, COALESCE(v_pay_number, ''), v_pay_holder
    )
    RETURNING id INTO v_new_vid;

    PERFORM public.seed_vendor_standard_accounts(v_new_vid);

    IF v_pay_number <> '' THEN
      INSERT INTO public.vendor_payment_methods (vendor_id, type, display_name, account_name, account_number, instructions, is_active)
      VALUES (
        v_new_vid,
        v_pay_type::public.payment_method_type,
        v_pay_provider,
        v_pay_holder,
        v_pay_number,
        format('Transfer ke %s (%s) a.n. %s, lalu unggah bukti pembayaran.', v_pay_provider, v_pay_number, v_pay_holder),
        true
      );
    END IF;

    RETURN jsonb_build_object(
      'success', true,
      'message', format('Toko "%s" berhasil dibuka! Anda sekarang dapat berjualan sekaligus tetap berbelanja di toko lain.', v_store_name),
      'user', public.get_session_user(p_token)
    );
  END IF;

  IF p_action = 'request_profile_otp' THEN
    v_email := lower(btrim(COALESCE(NULLIF(p_payload->>'email', ''), v_user_rec.email)));

    IF v_email <> lower(v_user_rec.email) THEN
      v_otp_purpose := 'change_email';
      v_otp_target_email := v_email;
    ELSE
      v_otp_purpose := 'change_password';
      v_otp_target_email := lower(v_user_rec.email);
    END IF;

    IF v_otp_target_email !~ '^[a-z0-9][a-z0-9._%+-]*@gmail\.com$' THEN
      RETURN jsonb_build_object(
        'success', false,
        'message', 'Pengiriman kode OTP hanya mendukung alamat @gmail.com yang valid.'
      );
    END IF;

    IF v_otp_purpose = 'change_email' AND EXISTS (
      SELECT 1 FROM public.users WHERE lower(email) = v_otp_target_email AND id <> v_uid AND deleted_at IS NULL
    ) THEN
      RETURN jsonb_build_object(
        'success', false,
        'message', 'Alamat email baru sudah digunakan oleh akun lain.'
      );
    END IF;

    SELECT btrim(COALESCE(value, '')) INTO v_webhook_url FROM public.private_system_secrets WHERE key = 'gas_otp_webhook_url';
    SELECT btrim(COALESCE(value, '')) INTO v_webhook_secret FROM public.private_system_secrets WHERE key = 'gas_otp_webhook_secret';

    IF COALESCE(v_webhook_url, '') = '' THEN
      RETURN jsonb_build_object(
        'success', false,
        'delivery', 'unconfigured',
        'message', 'Pengiriman email OTP belum diaktifkan pengelola. Hubungi Admin untuk mengaktifkan webhook OTP.'
      );
    END IF;

    v_otp_res := public.internal_issue_email_otp(v_otp_target_email, v_otp_purpose);
    IF COALESCE((v_otp_res->>'success')::boolean, false) = false THEN
      RETURN v_otp_res;
    END IF;

    v_html_body :=
      '<div style="font-family:Arial,Helvetica,sans-serif;max-width:520px;margin:0 auto;padding:24px;background:#F9FAFB;color:#1F2937;">'
      || '<div style="background:#FFFFFF;border:1px solid #E5E7EB;border-radius:14px;padding:24px;">'
      || '<div style="font-size:18px;font-weight:700;color:#1E3A8A;margin-bottom:8px;">'
      || CASE WHEN v_otp_purpose = 'change_email' THEN 'Verifikasi Perubahan Email Prelovedia' ELSE 'Verifikasi Perubahan Kata Sandi Prelovedia' END
      || '</div>'
      || '<p style="font-size:14px;line-height:1.5;color:#4B5563;margin:0 0 16px;">Gunakan kode OTP berikut untuk mengonfirmasi perubahan keamanan pada profil akun Anda:</p>'
      || '<div style="background:#EFF6FF;border:1px solid #BFDBFE;border-radius:10px;padding:16px;text-align:center;margin-bottom:16px;">'
      || '<span style="font-size:28px;font-weight:800;letter-spacing:6px;color:#1E3A8A;">' || (v_otp_res->>'otp_code') || '</span>'
      || '</div>'
      || '<p style="font-size:13px;line-height:1.5;color:#4B5563;margin:0;">Kode ini berlaku selama <strong>' || COALESCE(v_otp_res->>'expires_minutes', '10') || ' menit</strong> dan bersifat rahasia.</p>'
      || '</div></div>';

    PERFORM net.http_post(
      url := v_webhook_url,
      body := jsonb_build_object(
        'secret', COALESCE(v_webhook_secret, ''),
        'to', v_otp_res->>'email',
        'subject', 'Kode Verifikasi Prelovedia: ' || (v_otp_res->>'otp_code'),
        'html', v_html_body
      ),
      headers := '{"Content-Type": "application/json"}'::jsonb
    );

    RETURN jsonb_build_object(
      'success', true,
      'delivery', 'email',
      'purpose', v_otp_purpose,
      'target_email', v_otp_res->>'email',
      'message', format('Kode OTP 6 digit telah dikirim ke %s. Berlaku selama 10 menit.', v_otp_res->>'email')
    );
  END IF;

  IF p_action = 'update_profile' THEN
    v_name := btrim(COALESCE(NULLIF(p_payload->>'name', ''), v_user_rec.name));
    IF length(v_name) < 2 THEN
      RAISE EXCEPTION 'Nama lengkap minimal 2 karakter.';
    END IF;

    v_email := lower(btrim(COALESCE(NULLIF(p_payload->>'email', ''), v_user_rec.email)));
    v_new_pwd := btrim(COALESCE(p_payload->>'password', ''));
    v_cur_pwd := COALESCE(p_payload->>'current_password', '');
    v_otp_code := btrim(COALESCE(p_payload->>'otp_code', ''));

    IF v_email <> lower(v_user_rec.email) THEN
      IF v_email !~ '^[a-z0-9][a-z0-9._%+-]*@gmail\.com$' THEN
        RAISE EXCEPTION 'Alamat email baru harus menggunakan format @gmail.com yang valid.';
      END IF;
      IF EXISTS (SELECT 1 FROM public.users WHERE lower(email) = v_email AND id <> v_uid AND deleted_at IS NULL) THEN
        RAISE EXCEPTION 'Alamat email tersebut sudah digunakan oleh akun lain.';
      END IF;
    END IF;

    IF v_new_pwd <> '' AND length(v_new_pwd) < 6 THEN
      RAISE EXCEPTION 'Kata sandi baru minimal 6 karakter.';
    END IF;

    IF v_email <> lower(v_user_rec.email) OR v_new_pwd <> '' THEN
      IF v_cur_pwd = '' OR v_user_rec.password_hash IS NULL OR extensions.crypt(v_cur_pwd, v_user_rec.password_hash) <> v_user_rec.password_hash THEN
        RAISE EXCEPTION 'Masukkan kata sandi saat ini yang benar untuk mengubah email atau kata sandi.';
      END IF;
      IF v_email <> lower(v_user_rec.email) THEN
        v_otp_purpose := 'change_email';
        v_otp_target_email := v_email;
      ELSE
        v_otp_purpose := 'change_password';
        v_otp_target_email := lower(v_user_rec.email);
      END IF;
      v_otp_res := public.internal_consume_email_otp(v_otp_target_email, v_otp_purpose, v_otp_code);
      IF NOT COALESCE((v_otp_res->>'success')::boolean, false) THEN
        RETURN v_otp_res;
      END IF;
    END IF;

    IF p_payload ? 'phone' OR p_payload ? 'whatsapp_number' THEN
      v_phone := btrim(COALESCE(NULLIF(p_payload->>'phone', ''), p_payload->>'whatsapp_number', ''));
    ELSE
      v_phone := COALESCE(v_user_rec.phone, '');
    END IF;

    IF v_phone <> '' THEN
      v_norm_phone := public.normalize_phone_id(v_phone);
      IF length(v_norm_phone) < 9 OR length(v_norm_phone) > 15 THEN
        RAISE EXCEPTION 'Nomor HP / WhatsApp harus terdiri dari 9 sampai 15 digit yang valid.';
      END IF;
      IF EXISTS (
        SELECT 1 FROM public.users
        WHERE deleted_at IS NULL AND id <> v_uid AND public.normalize_phone_id(phone) = v_norm_phone
      ) THEN
        RAISE EXCEPTION 'Nomor HP / WhatsApp sudah digunakan oleh akun lain.';
      END IF;
    END IF;

    v_province := CASE
      WHEN p_payload ? 'province' THEN btrim(COALESCE(p_payload->>'province', ''))
      ELSE COALESCE(v_user_rec.province, '')
    END;
    v_city := CASE
      WHEN p_payload ? 'city' THEN btrim(COALESCE(p_payload->>'city', ''))
      ELSE COALESCE(v_user_rec.city, '')
    END;
    v_address := CASE
      WHEN p_payload ? 'shipping_address' THEN btrim(COALESCE(p_payload->>'shipping_address', ''))
      ELSE COALESCE(v_user_rec.shipping_address, '')
    END;

    IF v_user_rec.role = 'vendor' THEN
      IF v_province = '' OR v_city = '' THEN
        RAISE EXCEPTION 'Penjual wajib melengkapi Provinsi dan Kota/Kabupaten lokasi toko.';
      END IF;
    END IF;

    UPDATE public.users
    SET
      name = v_name,
      email = v_email,
      phone = v_phone,
      province = v_province,
      city = v_city,
      shipping_address = v_address,
      password_hash = CASE
        WHEN v_new_pwd <> '' THEN extensions.crypt(v_new_pwd, extensions.gen_salt('bf'))
        ELSE password_hash
      END,
      updated_at = now()
    WHERE id = v_uid;

    IF v_new_pwd <> '' THEN
      UPDATE public.user_sessions
      SET expires_at = now() - interval '1 second'
      WHERE user_id = v_uid AND token <> p_token AND expires_at > now();
    END IF;

    IF v_user_rec.role = 'vendor' THEN
      UPDATE public.vendors
      SET
        store_name = COALESCE(NULLIF(btrim(p_payload->>'store_name'), ''), store_name),
        whatsapp_number = CASE WHEN p_payload ? 'whatsapp_number' THEN COALESCE(NULLIF(btrim(p_payload->>'whatsapp_number'), ''), whatsapp_number) ELSE whatsapp_number END,
        city = v_city,
        specialty = CASE WHEN p_payload ? 'specialty' THEN COALESCE(btrim(p_payload->>'specialty'), specialty) ELSE specialty END,
        description = CASE WHEN p_payload ? 'description' THEN COALESCE(p_payload->>'description', '') ELSE description END,
        updated_at = now()
      WHERE owner_user_id = v_uid;
    END IF;

    RETURN jsonb_build_object(
      'success', true,
      'message', 'Profil akun berhasil diperbarui.',
      'user', public.get_session_user(p_token)
    );
  END IF;

  RAISE EXCEPTION 'Aksi keamanan profil (%) tidak dikenal.', p_action;
END;
$function$
;

GRANT EXECUTE ON FUNCTION public.rpc_profile_security_action(text, text, jsonb) TO anon, authenticated, service_role;

CREATE OR REPLACE FUNCTION public.rpc_orders_action(p_action text, p_token text DEFAULT NULL::text, p_params jsonb DEFAULT '{}'::jsonb, p_payload jsonb DEFAULT '{}'::jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public', 'extensions'
AS $function$
DECLARE
  v_session JSONB;
  v_uid BIGINT;
  v_role TEXT;
  v_vid BIGINT;
  v_auto_days INT;
  v_ret_days INT;
  v_comm_rate NUMERIC(6,2);
  v_oid BIGINT;
  v_order RECORD;
  v_prod RECORD;
  v_vendor_id BIGINT;
  v_subtotal NUMERIC(14,2) := 0;
  v_comm_amount NUMERIC(14,2);
  v_order_num TEXT;
  v_item RECORD;
  v_unit_price NUMERIC(14,2);
  v_unit_cost NUMERIC(14,2);
  v_line_total NUMERIC(14,2);
  v_var_elem JSONB;
  v_var_stock INT;
  v_var_found BOOLEAN;
  v_new_variants JSONB;
  v_item_list JSONB := '[]'::jsonb;
  v_vi JSONB;
  v_orders_json JSONB;
  v_detail_json JSONB;
  v_owner_uid BIGINT;
  v_new_status TEXT;
  v_decision TEXT;
  v_ret_req JSONB;
  v_sub RECORD;
  v_oi RECORD;
  v_pid BIGINT;
  v_rating INT;
  v_exists BOOLEAN;
  v_note_text TEXT;
  v_proof_val TEXT;
  v_vendor_status TEXT;
BEGIN
  v_session := public.get_session_user(p_token);
  v_uid := NULLIF(v_session->>'id', '')::bigint;
  v_role := v_session->>'role';
  v_vid := NULLIF(v_session->>'vendor_id', '')::bigint;

  SELECT
    COALESCE(auto_complete_days, 2),
    COALESCE(return_window_days, 2),
    COALESCE(commission_value, 5.0)
  INTO v_auto_days, v_ret_days, v_comm_rate
  FROM public.marketplace_config WHERE id = 1;

  v_auto_days := COALESCE(v_auto_days, 2);
  v_ret_days := COALESCE(v_ret_days, 2);
  v_comm_rate := COALESCE(v_comm_rate, 5.0);

  IF v_uid IS NULL THEN
    RAISE EXCEPTION 'Silakan masuk terlebih dahulu.';
  END IF;

  IF p_action = 'orders:create' THEN
    PERFORM public.expire_unpaid_orders();
    IF v_uid IS NULL THEN
      RAISE EXCEPTION 'Harap login terlebih dahulu untuk membuat pesanan.';
    END IF;
    IF v_role = 'admin' THEN
      RAISE EXCEPTION 'Akun Administrator tidak dapat melakukan pemesanan.';
    END IF;
    IF jsonb_typeof(COALESCE(p_payload->'items', '[]'::jsonb)) <> 'array'
       OR jsonb_array_length(COALESCE(p_payload->'items', '[]'::jsonb)) = 0 THEN
      RAISE EXCEPTION 'Keranjang belanja kosong.';
    END IF;

    v_vendor_id := NULL;
    v_subtotal := 0;
    v_item_list := '[]'::jsonb;

    FOR v_item IN
      SELECT
        (elem->>'product_id')::bigint AS product_id,
        COALESCE(elem->>'selected_variant', '') AS selected_variant,
        MAX(NULLIF(elem->>'selected_variant_id', '')) AS selected_variant_id,
        SUM(GREATEST(1, COALESCE(NULLIF(elem->>'quantity', '')::int, 1)))::int AS quantity
      FROM jsonb_array_elements(COALESCE(p_payload->'items', '[]'::jsonb)) AS elem
      GROUP BY 1, 2
      ORDER BY 1, 2
    LOOP
      SELECT * INTO v_prod
      FROM public.products
      WHERE id = v_item.product_id AND is_active = true
      FOR UPDATE;

      IF NOT FOUND OR v_prod.status <> 'aktif' THEN
        RAISE EXCEPTION 'Produk tidak tersedia.';
      END IF;

      IF v_vid IS NOT NULL AND v_prod.vendor_id = v_vid THEN
        RAISE EXCEPTION 'Anda tidak dapat membeli produk dari toko Anda sendiri.';
      END IF;
      IF v_vendor_id IS NULL THEN
        v_vendor_id := v_prod.vendor_id;
      ELSIF v_vendor_id <> v_prod.vendor_id THEN
        RAISE EXCEPTION 'Pesanan hanya boleh dari satu toko yang sama.';
      END IF;

      v_unit_price := v_prod.price;
      v_unit_cost := COALESCE(v_prod.cost_price, 0);
      v_var_found := false;

      IF v_prod.has_variants = true AND jsonb_typeof(v_prod.variants) = 'array' AND jsonb_array_length(v_prod.variants) > 0 THEN
        IF v_item.selected_variant = '' THEN
          RAISE EXCEPTION 'Silakan pilih varian produk "%" terlebih dahulu.', v_prod.name;
        END IF;

        SELECT elem INTO v_var_elem
        FROM jsonb_array_elements(v_prod.variants) AS elem
        WHERE (elem->>'name') = v_item.selected_variant
           OR (v_item.selected_variant_id IS NOT NULL AND (elem->>'id') = v_item.selected_variant_id)
        LIMIT 1;

        IF NOT FOUND OR v_var_elem IS NULL THEN
          RAISE EXCEPTION 'Varian "%" tidak valid untuk produk "%".', v_item.selected_variant, v_prod.name;
        END IF;

        v_var_found := true;
        IF v_var_elem ? 'price' AND NULLIF(v_var_elem->>'price', '') IS NOT NULL THEN
          v_unit_price := (v_var_elem->>'price')::numeric;
        ELSE
          v_unit_price := v_prod.price + COALESCE(NULLIF(v_var_elem->>'price_diff', '')::numeric, 0);
        END IF;
        IF COALESCE(NULLIF(v_var_elem->>'cost_price', '')::numeric, 0) > 0 THEN
          v_unit_cost := (v_var_elem->>'cost_price')::numeric;
        END IF;
        v_var_stock := COALESCE(NULLIF(v_var_elem->>'stock', '')::int, v_prod.stock_quantity);
        IF v_var_stock < v_item.quantity THEN
          RAISE EXCEPTION 'Stok varian "%" tersisa %.', v_item.selected_variant, v_var_stock;
        END IF;
      END IF;

      IF v_prod.stock_quantity < v_item.quantity THEN
        RAISE EXCEPTION 'Stok "%" tersisa %.', v_prod.name, v_prod.stock_quantity;
      END IF;

      v_line_total := v_unit_price * v_item.quantity;
      v_subtotal := v_subtotal + v_line_total;

      v_item_list := v_item_list || jsonb_build_object(
        'product_id', v_prod.id,
        'product_name', v_prod.name,
        'unit_price', v_unit_price,
        'unit_cost', v_unit_cost,
        'selected_variant', v_item.selected_variant,
        'selected_variant_id', v_item.selected_variant_id,
        'quantity', v_item.quantity,
        'line_total', v_line_total
      );
    END LOOP;

    SELECT status::text INTO v_vendor_status FROM public.vendors WHERE id = v_vendor_id;
    IF NOT FOUND OR v_vendor_status <> 'aktif' THEN
      RAISE EXCEPTION 'Toko sedang tidak aktif atau ditangguhkan sehingga tidak dapat menerima pesanan.';
    END IF;

    v_comm_amount := ROUND(v_subtotal * (v_comm_rate / 100.0));
    v_oid := nextval(pg_get_serial_sequence('public.orders', 'id'));
    v_order_num := 'ORD-' || to_char(CURRENT_DATE, 'YYYYMMDD') || '-' || lpad(v_oid::text, 3, '0');

    INSERT INTO public.orders (
      id, order_number, buyer_user_id, vendor_id, recipient_name, recipient_phone,
      shipping_address, shipping_notes, subtotal, commission_rate_snapshot,
      commission_amount, total, order_status, payment_status
    )
    VALUES (
      v_oid,
      v_order_num,
      v_uid,
      v_vendor_id,
      COALESCE(NULLIF(btrim(p_payload->>'recipient_name'), ''), v_session->>'name'),
      COALESCE(NULLIF(btrim(p_payload->>'recipient_phone'), ''), v_session->>'phone'),
      COALESCE(NULLIF(btrim(p_payload->>'shipping_address'), ''), v_session->>'shipping_address', '-'),
      COALESCE(p_payload->>'shipping_notes', ''),
      v_subtotal,
      v_comm_rate,
      v_comm_amount,
      v_subtotal,
      'menunggu_pembayaran',
      'belum_dibayar'
    );

    FOR v_vi IN SELECT * FROM jsonb_array_elements(v_item_list)
    LOOP
      INSERT INTO public.order_items (
        order_id, product_id, product_name_snapshot, unit_price_snapshot,
        unit_cost_snapshot, variant_name_snapshot, quantity, line_total
      )
      VALUES (
        v_oid,
        (v_vi->>'product_id')::bigint,
        v_vi->>'product_name',
        (v_vi->>'unit_price')::numeric,
        COALESCE(NULLIF(v_vi->>'unit_cost', '')::numeric, 0),
        NULLIF(v_vi->>'selected_variant', ''),
        (v_vi->>'quantity')::int,
        (v_vi->>'line_total')::numeric
      );

      SELECT * INTO v_prod FROM public.products WHERE id = (v_vi->>'product_id')::bigint;
      v_new_variants := v_prod.variants;

      IF COALESCE(v_vi->>'selected_variant', '') <> '' AND v_prod.has_variants = true AND jsonb_typeof(v_prod.variants) = 'array' THEN
        SELECT COALESCE(jsonb_agg(
          CASE
            WHEN (elem->>'name') = (v_vi->>'selected_variant')
              OR (NULLIF(v_vi->>'selected_variant_id', '') IS NOT NULL AND (elem->>'id') = (v_vi->>'selected_variant_id'))
            THEN jsonb_set(
              elem,
              '{stock}',
              to_jsonb(GREATEST(0, COALESCE((elem->>'stock')::int, 0) - (v_vi->>'quantity')::int))
            )
            ELSE elem
          END
        ), '[]'::jsonb)
        INTO v_new_variants
        FROM jsonb_array_elements(v_prod.variants) AS elem;
      END IF;

      UPDATE public.products
      SET
        stock_quantity = stock_quantity - (v_vi->>'quantity')::int,
        variants = v_new_variants,
        updated_at = now()
      WHERE id = v_prod.id;

      INSERT INTO public.stock_movements (
        vendor_id, product_id, movement_type, quantity,
        reference_type, reference_id, reason, created_by
      )
      VALUES (
        v_vendor_id,
        v_prod.id,
        'penjualan',
        -((v_vi->>'quantity')::int),
        'order',
        v_oid,
        'Penjualan pesanan #' || v_order_num || CASE WHEN COALESCE(v_vi->>'selected_variant', '') <> '' THEN ' (' || (v_vi->>'selected_variant') || ')' ELSE '' END,
        v_uid
      );
    END LOOP;

    SELECT owner_user_id INTO v_owner_uid FROM public.vendors WHERE id = v_vendor_id;
    IF v_owner_uid IS NOT NULL THEN
      INSERT INTO public.notifications (user_id, type, title, body, target_type, target_id)
      VALUES (
        v_owner_uid,
        'order_new',
        'Pesanan Baru Dibuat',
        'Pesanan #' || v_order_num || ' dibuat oleh ' || COALESCE(NULLIF(p_payload->>'recipient_name', ''), v_session->>'name') || '.',
        'order',
        v_oid
      );
    END IF;

    RETURN jsonb_build_object(
      'success', true,
      'message', 'Pesanan berhasil dibuat. Silakan transfer sesuai instruksi.',
      'order_id', v_oid,
      'order_number', v_order_num
    );
  END IF;

  IF p_action = 'orders:list' THEN
    PERFORM public.expire_unpaid_orders();
    SELECT COALESCE(jsonb_agg(
      jsonb_build_object(
        'id', o.id,
        'order_number', o.order_number,
        'buyer_user_id', o.buyer_user_id,
        'vendor_id', o.vendor_id,
        'recipient_name', o.recipient_name,
        'recipient_phone', o.recipient_phone,
        'shipping_address', o.shipping_address,
        'shipping_notes', COALESCE(o.shipping_notes, ''),
        'subtotal', o.subtotal::float8,
        'commission_rate_snapshot', o.commission_rate_snapshot::float8,
        'commission_amount', o.commission_amount::float8,
        'total', o.total::float8,
        'order_status', o.order_status::text,
        'payment_status', o.payment_status::text,
        'escrow_status', COALESCE(o.escrow_status, 'unpaid'),
        'payment_reject_reason', COALESCE(o.payment_reject_reason, ''),
        'previous_status', o.previous_status::text,
        'courier_name', o.courier_name,
        'tracking_number', o.tracking_number,
        'cancellation_reason', o.cancellation_reason,
        'rejection_reason', o.rejection_reason,
        'return_request', o.return_request,
        'auto_completed', o.auto_completed,
        'return_window_days', v_ret_days,
        'paid_at', o.paid_at,
        'shipped_at', o.shipped_at,
        'completed_at', o.completed_at,
        'created_at', o.created_at,
        'store_name', COALESCE(v.store_name, 'Toko'),
        'buyer_name', COALESCE(u.name, 'Pembeli'),
        'has_sale_journal', EXISTS (
          SELECT 1 FROM public.journal_entries j
          WHERE j.vendor_id = o.vendor_id
            AND upper(btrim(j.order_reference_number)) = upper(btrim(o.order_number))
            AND j.status = 'posted'
            AND COALESCE(j.description, '') NOT ILIKE 'Pembalikan%'
            AND COALESCE(j.description, '') NOT ILIKE 'Pengakuan HPP%'
        ),
        'linked_journals', COALESCE((
          SELECT jsonb_agg(jsonb_build_object(
            'id', j.id,
            'entry_number', j.entry_number,
            'entry_date', to_char(j.entry_date, 'YYYY-MM-DD'),
            'description', j.description,
            'source_type', j.source_type::text
          ) ORDER BY j.id DESC)
          FROM public.journal_entries j
          WHERE j.vendor_id = o.vendor_id
            AND upper(btrim(j.order_reference_number)) = upper(btrim(o.order_number))
            AND j.status = 'posted'
        ), '[]'::jsonb),
        'item_count', COALESCE((SELECT SUM(oi.quantity)::int FROM public.order_items oi WHERE oi.order_id = o.id), 0),
        'total_quantity', COALESCE((SELECT SUM(oi.quantity)::int FROM public.order_items oi WHERE oi.order_id = o.id), 0),
        'distinct_item_count', COALESCE((SELECT COUNT(*)::int FROM public.order_items oi WHERE oi.order_id = o.id), 0),
        'first_item_name', COALESCE((SELECT oi.product_name_snapshot FROM public.order_items oi WHERE oi.order_id = o.id ORDER BY oi.id ASC LIMIT 1), 'Barang'),
        'items', COALESCE((
          SELECT jsonb_agg(jsonb_build_object(
            'product_id', oi.product_id,
            'product_name', oi.product_name_snapshot,
            'variant_name_snapshot', oi.variant_name_snapshot,
            'quantity', oi.quantity,
            'unit_price', oi.unit_price_snapshot::float8,
            'line_total', oi.line_total::float8
          ) ORDER BY oi.id ASC)
          FROM public.order_items oi WHERE oi.order_id = o.id
        ), '[]'::jsonb)
      ) ORDER BY o.id DESC
    ), '[]'::jsonb)
    INTO v_orders_json
    FROM public.orders o
    LEFT JOIN public.vendors v ON v.id = o.vendor_id
    LEFT JOIN public.users u ON u.id = o.buyer_user_id
    WHERE (
         COALESCE(p_params->>'scope', '') = 'buyer'
         AND o.buyer_user_id = v_uid
       ) OR (
         COALESCE(p_params->>'scope', '') <> 'buyer'
         AND (
           (v_role = 'admin')
           OR (v_role = 'buyer' AND o.buyer_user_id = v_uid)
           OR (v_role = 'vendor' AND o.vendor_id = v_vid)
         )
       );

    RETURN jsonb_build_object('success', true, 'orders', v_orders_json);
  END IF;

  IF p_action = 'orders:detail' THEN
    v_oid := COALESCE(NULLIF(p_params->>'id', '')::bigint, NULLIF(p_payload->>'id', '')::bigint, 0);
    SELECT * INTO v_order FROM public.orders WHERE id = v_oid;
    IF NOT FOUND THEN
      RAISE EXCEPTION 'Pesanan tidak ditemukan.';
    END IF;

    IF v_role = 'buyer' AND v_order.buyer_user_id <> v_uid THEN
      RAISE EXCEPTION 'Anda tidak memiliki akses ke pesanan ini.';
    ELSIF v_role = 'vendor' AND v_order.vendor_id <> v_vid AND v_order.buyer_user_id <> v_uid THEN
      RAISE EXCEPTION 'Pesanan ini bukan milik toko Anda.';
    END IF;

    SELECT jsonb_build_object(
      'id', o.id,
      'order_number', o.order_number,
      'buyer_user_id', o.buyer_user_id,
      'vendor_id', o.vendor_id,
      'recipient_name', o.recipient_name,
      'recipient_phone', o.recipient_phone,
      'shipping_address', o.shipping_address,
      'shipping_notes', COALESCE(o.shipping_notes, ''),
      'subtotal', o.subtotal::float8,
      'commission_rate_snapshot', o.commission_rate_snapshot::float8,
      'commission_amount', o.commission_amount::float8,
      'total', o.total::float8,
      'order_status', o.order_status::text,
      'payment_status', o.payment_status::text,
      'escrow_status', COALESCE(o.escrow_status, 'unpaid'),
      'payment_reject_reason', COALESCE(o.payment_reject_reason, ''),
      'previous_status', o.previous_status::text,
      'courier_name', o.courier_name,
      'tracking_number', o.tracking_number,
      'cancellation_reason', o.cancellation_reason,
      'rejection_reason', o.rejection_reason,
      'return_request', o.return_request,
      'auto_completed', o.auto_completed,
      'return_window_days', v_ret_days,
      'paid_at', o.paid_at,
      'shipped_at', o.shipped_at,
      'completed_at', o.completed_at,
      'created_at', o.created_at,
      'store_name', COALESCE(v.store_name, 'Toko'),
      'whatsapp_number', COALESCE(v.whatsapp_number, ''),
      'buyer_name', COALESCE(u.name, 'Pembeli'),
      'buyer_email', COALESCE(u.email, ''),
      'net_vendor_amount', (o.subtotal - o.commission_amount)::float8,
      'has_sale_journal', EXISTS (
        SELECT 1 FROM public.journal_entries j
        WHERE j.vendor_id = o.vendor_id
          AND upper(btrim(j.order_reference_number)) = upper(btrim(o.order_number))
          AND j.status = 'posted'
          AND COALESCE(j.description, '') NOT ILIKE 'Pembalikan%'
          AND COALESCE(j.description, '') NOT ILIKE 'Pengakuan HPP%'
      ),
      'linked_journals', COALESCE((
        SELECT jsonb_agg(jsonb_build_object(
          'id', j.id,
          'entry_number', j.entry_number,
          'entry_date', to_char(j.entry_date, 'YYYY-MM-DD'),
          'description', j.description,
          'source_type', j.source_type::text
        ) ORDER BY j.id DESC)
        FROM public.journal_entries j
        WHERE j.vendor_id = o.vendor_id
          AND upper(btrim(j.order_reference_number)) = upper(btrim(o.order_number))
          AND j.status = 'posted'
      ), '[]'::jsonb),
      'reviewed_product_ids', COALESCE((
        SELECT jsonb_agg(r.product_id)
        FROM public.reviews r
        WHERE r.order_id = o.id AND r.buyer_user_id = o.buyer_user_id
      ), '[]'::jsonb),
      'items', COALESCE((
        SELECT jsonb_agg(jsonb_build_object(
          'id', oi.id,
          'order_id', oi.order_id,
          'product_id', oi.product_id,
          'product_name_snapshot', oi.product_name_snapshot,
          'unit_price_snapshot', oi.unit_price_snapshot::float8,
          'variant_name_snapshot', oi.variant_name_snapshot,
          'quantity', oi.quantity,
          'line_total', oi.line_total::float8,
          'image_path', COALESCE((
            SELECT pi.image_path FROM public.product_images pi
            WHERE pi.product_id = oi.product_id AND pi.is_active = true
            ORDER BY pi.is_primary DESC, pi.sort_order ASC LIMIT 1
          ), 'assets/images/denim-jacket.svg')
        ) ORDER BY oi.id ASC)
        FROM public.order_items oi WHERE oi.order_id = o.id
      ), '[]'::jsonb),
      'payment_submissions', COALESCE((
        SELECT jsonb_agg(jsonb_build_object(
          'id', ps.id,
          'order_id', ps.order_id,
          'method_snapshot', ps.method_snapshot,
          'proof_path', ps.proof_path,
          'notes', ps.notes,
          'status', ps.status::text,
          'reviewed_by', ps.reviewed_by,
          'reviewed_at', ps.reviewed_at,
          'review_note', ps.review_note,
          'created_at', ps.created_at
        ) ORDER BY ps.id DESC)
        FROM public.payment_submissions ps WHERE ps.order_id = o.id
      ), '[]'::jsonb),
      'vendor_payment_methods', COALESCE((
        SELECT jsonb_agg(jsonb_build_object(
          'id', pm.id,
          'vendor_id', pm.vendor_id,
          'type', pm.type::text,
          'display_name', pm.display_name,
          'account_name', pm.account_name,
          'account_number', pm.account_number,
          'instructions', pm.instructions,
          'qr_image_path', pm.qr_image_path,
          'is_active', CASE WHEN pm.is_active THEN 1 ELSE 0 END
        ) ORDER BY pm.id ASC)
        FROM public.vendor_payment_methods pm WHERE pm.vendor_id = o.vendor_id AND pm.is_active = true
      ), '[]'::jsonb)
    )
    INTO v_detail_json
    FROM public.orders o
    LEFT JOIN public.vendors v ON v.id = o.vendor_id
    LEFT JOIN public.users u ON u.id = o.buyer_user_id
    WHERE o.id = v_oid;

    RETURN jsonb_build_object('success', true, 'order', v_detail_json);
  END IF;

  IF p_action = 'orders:mark_paid' THEN
    v_oid := COALESCE(NULLIF(p_payload->>'id', '')::bigint, 0);
    IF v_role <> 'admin' THEN
      RAISE EXCEPTION 'Hanya Admin Escrow yang dapat memverifikasi pembayaran pesanan.';
    END IF;
    RETURN public.rpc_escrow_action(
      'admin_approve_payment',
      p_token,
      jsonb_build_object(
        'order_id', v_oid,
        'decision', 'approve',
        'note', COALESCE(NULLIF(btrim(p_payload->>'note'), ''), 'Disetujui Admin Escrow')
      )
    );
  END IF;

  IF p_action = 'orders:request_return' THEN
    IF v_role NOT IN ('buyer', 'vendor') THEN
      RAISE EXCEPTION 'Hanya pembeli yang dapat mengajukan retur.';
    END IF;
    v_oid := COALESCE(NULLIF(p_payload->>'id', '')::bigint, NULLIF(p_payload->>'order_id', '')::bigint, 0);
    SELECT * INTO v_order FROM public.orders WHERE id = v_oid FOR UPDATE;
    IF NOT FOUND THEN RAISE EXCEPTION 'Pesanan tidak ditemukan.'; END IF;
    IF v_order.buyer_user_id <> v_uid THEN
      RAISE EXCEPTION 'Anda tidak memiliki akses ke pesanan ini.';
    END IF;

    IF v_order.order_status <> 'dikirim' THEN
      RAISE EXCEPTION 'Pengajuan retur hanya dapat dilakukan saat barang berstatus dikirim (sebelum pesanan dikonfirmasi selesai dan dana Escrow dilepas).';
    END IF;

    v_ret_req := jsonb_build_object(
      'requested_at', now(),
      'reason', COALESCE(NULLIF(p_payload->>'reason', ''), 'Barang rusak / tidak sesuai'),
      'notes', COALESCE(p_payload->>'notes', ''),
      'status', 'menunggu_persetujuan',
      'reviewed_at', NULL,
      'review_notes', NULL
    );

    UPDATE public.orders
    SET
      previous_status = v_order.order_status,
      order_status = 'mengajukan_retur',
      return_request = v_ret_req,
      updated_at = now()
    WHERE id = v_oid;

    RETURN jsonb_build_object(
      'success', true,
      'message', 'Pengajuan retur berhasil dikirim. Menunggu persetujuan dari penjual toko.'
    );
  END IF;

  IF p_action = 'orders:review_return' THEN
    IF v_role NOT IN ('vendor', 'admin') THEN
      RAISE EXCEPTION 'Hanya penjual toko yang dapat menyetujui atau menolak retur.';
    END IF;
    v_oid := COALESCE(NULLIF(p_payload->>'id', '')::bigint, NULLIF(p_payload->>'order_id', '')::bigint, 0);
    SELECT * INTO v_order FROM public.orders WHERE id = v_oid FOR UPDATE;
    IF NOT FOUND THEN RAISE EXCEPTION 'Pesanan tidak ditemukan.'; END IF;
    IF v_role = 'vendor' AND v_order.vendor_id <> v_vid THEN
      RAISE EXCEPTION 'Pesanan ini bukan milik toko Anda.';
    END IF;
    IF v_order.order_status <> 'mengajukan_retur' THEN
      RAISE EXCEPTION 'Pesanan ini tidak sedang dalam status pengajuan retur.';
    END IF;

    v_decision := lower(btrim(COALESCE(p_payload->>'decision', '')));
    v_ret_req := COALESCE(v_order.return_request, '{}'::jsonb) || jsonb_build_object(
      'reviewed_at', now(),
      'review_notes', COALESCE(NULLIF(p_payload->>'notes', ''), NULLIF(p_payload->>'note', ''), '')
    );

    IF v_decision IN ('disetujui', 'setuju', 'approve') THEN
      v_ret_req := v_ret_req || jsonb_build_object('status', 'disetujui');
      UPDATE public.orders
      SET order_status = 'retur', return_request = v_ret_req, updated_at = now()
      WHERE id = v_oid;

      FOR v_oi IN SELECT * FROM public.order_items WHERE order_id = v_oid
      LOOP
        SELECT * INTO v_prod FROM public.products WHERE id = v_oi.product_id FOR UPDATE;
        IF FOUND THEN
          v_new_variants := v_prod.variants;
          IF COALESCE(v_oi.variant_name_snapshot, '') <> '' AND v_prod.has_variants = true AND jsonb_typeof(v_prod.variants) = 'array' THEN
            SELECT COALESCE(jsonb_agg(
              CASE
                WHEN (elem->>'name') = v_oi.variant_name_snapshot
                THEN jsonb_set(elem, '{stock}', to_jsonb(COALESCE((elem->>'stock')::int, 0) + v_oi.quantity))
                ELSE elem
              END
            ), '[]'::jsonb)
            INTO v_new_variants
            FROM jsonb_array_elements(v_prod.variants) AS elem;
          END IF;

          UPDATE public.products
          SET
            stock_quantity = stock_quantity + v_oi.quantity,
            variants = v_new_variants,
            updated_at = now()
          WHERE id = v_oi.product_id;
        END IF;

        INSERT INTO public.stock_movements (
          vendor_id, product_id, movement_type, quantity,
          reference_type, reference_id, reason, created_by
        )
        VALUES (
          v_order.vendor_id,
          v_oi.product_id,
          'retur',
          v_oi.quantity,
          'order',
          v_oid,
          'Pengembalian stok pesanan #' || v_order.order_number || ' (Retur disetujui)',
          v_uid
        );
      END LOOP;

      PERFORM public.auto_post_order_return_journal(v_oid, v_uid);

      RETURN jsonb_build_object(
        'success', true,
        'message', 'Retur pesanan #' || v_order.order_number || ' disetujui. Stok dan jurnal akuntansi otomatis dipulihkan.'
      );
    ELSE
      v_new_status := COALESCE(v_order.previous_status::text, 'selesai');
      v_ret_req := v_ret_req || jsonb_build_object('status', 'ditolak');
      UPDATE public.orders
      SET order_status = v_new_status::public.order_status_type, return_request = v_ret_req, updated_at = now()
      WHERE id = v_oid;

      RETURN jsonb_build_object(
        'success', true,
        'message', 'Pengajuan retur ditolak. Status pesanan dikembalikan ke ' || v_new_status || '.'
      );
    END IF;
  END IF;

  IF p_action = 'orders:update_status' THEN
    v_oid := COALESCE(NULLIF(p_payload->>'id', '')::bigint, NULLIF(p_payload->>'order_id', '')::bigint, 0);
    SELECT * INTO v_order FROM public.orders WHERE id = v_oid FOR UPDATE;
    IF NOT FOUND THEN RAISE EXCEPTION 'Pesanan tidak ditemukan.'; END IF;
    v_new_status := COALESCE(NULLIF(p_payload->>'order_status', ''), NULLIF(p_payload->>'status', ''), '');

    IF v_role = 'buyer' OR (v_role = 'vendor' AND v_order.buyer_user_id = v_uid AND v_order.vendor_id <> v_vid) THEN
      IF v_order.buyer_user_id <> v_uid THEN RAISE EXCEPTION 'Anda tidak memiliki akses ke pesanan ini.'; END IF;
      IF v_new_status = 'selesai' THEN
        IF v_order.order_status <> 'dikirim' THEN
          RAISE EXCEPTION 'Pesanan hanya bisa dikonfirmasi selesai setelah berstatus dikirim.';
        END IF;
      ELSIF v_new_status = 'dibatalkan' THEN
        IF v_order.order_status NOT IN ('menunggu_pembayaran', 'menunggu_konfirmasi') THEN
          RAISE EXCEPTION 'Pesanan yang sudah diproses atau dikirim tidak dapat dibatalkan.';
        END IF;
      ELSE
        RAISE EXCEPTION 'Aksi status ini tidak diizinkan untuk pembeli.';
      END IF;
    ELSIF v_role = 'vendor' THEN
      IF v_order.vendor_id <> v_vid THEN RAISE EXCEPTION 'Pesanan ini bukan milik toko Anda.'; END IF;
      IF v_new_status NOT IN ('dikirim', 'dibatalkan') THEN
        RAISE EXCEPTION 'Status tidak diizinkan untuk penjual secara langsung.';
      END IF;
      IF v_new_status = 'dikirim' THEN
        IF v_order.order_status <> 'diproses' THEN
          RAISE EXCEPTION 'Pesanan hanya dapat dikirim setelah pembayaran lunas (status diproses).';
        END IF;
        IF COALESCE(btrim(p_payload->>'courier_name'), '') = '' OR COALESCE(btrim(p_payload->>'tracking_number'), '') = '' THEN
          RAISE EXCEPTION 'Nama ekspedisi dan nomor resi wajib diisi saat mengirim barang.';
        END IF;
      ELSIF v_new_status = 'dibatalkan' AND v_order.order_status IN ('dikirim', 'selesai', 'retur', 'dibatalkan', 'mengajukan_retur') THEN
        RAISE EXCEPTION 'Pesanan yang sudah dikirim atau selesai tidak dapat dibatalkan.';
      END IF;
    ELSIF v_role = 'admin' THEN
      IF v_new_status = 'selesai' AND v_order.order_status <> 'dikirim' THEN
        RAISE EXCEPTION 'Admin hanya dapat menyelesaikan pesanan yang sedang berstatus dikirim.';
      END IF;
      IF v_new_status = 'dibatalkan' AND v_order.order_status IN ('dibatalkan', 'retur', 'selesai') THEN
        RAISE EXCEPTION 'Pesanan dengan status saat ini tidak dapat dibatalkan ulang.';
      END IF;
    ELSE
      RAISE EXCEPTION 'Akses ditolak.';
    END IF;

    UPDATE public.orders
    SET
      order_status = v_new_status::public.order_status_type,
      courier_name = COALESCE(NULLIF(p_payload->>'courier_name', ''), courier_name),
      tracking_number = COALESCE(NULLIF(p_payload->>'tracking_number', ''), tracking_number),
      shipped_at = CASE WHEN v_new_status = 'dikirim' THEN COALESCE(shipped_at, now()) ELSE shipped_at END,
      completed_at = CASE WHEN v_new_status = 'selesai' THEN COALESCE(completed_at, now()) ELSE completed_at END,
      auto_completed = CASE WHEN v_new_status = 'selesai' THEN false ELSE auto_completed END,
      payment_status = CASE WHEN v_new_status = 'dibatalkan' THEN 'dibatalkan'::public.payment_status_type ELSE payment_status END,
      cancellation_reason = CASE
        WHEN v_new_status = 'dibatalkan'
        THEN COALESCE(NULLIF(p_payload->>'reason', ''), 'Dibatalkan oleh ' || CASE WHEN v_role = 'buyer' THEN 'Pembeli' ELSE 'Penjual' END)
        ELSE cancellation_reason
      END,
      updated_at = now()
    WHERE id = v_oid;

    IF v_role = 'admin' AND v_new_status = 'selesai' THEN
      INSERT INTO public.notifications (user_id, type, title, body, target_type, target_id)
      VALUES (
        v_order.buyer_user_id,
        'order_completed',
        'Pesanan Diselesaikan Admin',
        'Pesanan #' || v_order.order_number || ' telah ditandai Selesai oleh Admin setelah verifikasi pengiriman.',
        'order',
        v_oid
      );
    END IF;

    IF v_new_status = 'dibatalkan' AND v_order.order_status <> 'dibatalkan' THEN
      FOR v_oi IN SELECT * FROM public.order_items WHERE order_id = v_oid
      LOOP
        SELECT * INTO v_prod FROM public.products WHERE id = v_oi.product_id FOR UPDATE;
        IF FOUND THEN
          v_new_variants := v_prod.variants;
          IF COALESCE(v_oi.variant_name_snapshot, '') <> '' AND v_prod.has_variants = true AND jsonb_typeof(v_prod.variants) = 'array' THEN
            SELECT COALESCE(jsonb_agg(
              CASE
                WHEN (elem->>'name') = v_oi.variant_name_snapshot
                THEN jsonb_set(elem, '{stock}', to_jsonb(COALESCE((elem->>'stock')::int, 0) + v_oi.quantity))
                ELSE elem
              END
            ), '[]'::jsonb)
            INTO v_new_variants
            FROM jsonb_array_elements(v_prod.variants) AS elem;
          END IF;

          UPDATE public.products
          SET
            stock_quantity = stock_quantity + v_oi.quantity,
            variants = v_new_variants,
            updated_at = now()
          WHERE id = v_oi.product_id;
        END IF;

        INSERT INTO public.stock_movements (
          vendor_id, product_id, movement_type, quantity,
          reference_type, reference_id, reason, created_by
        )
        VALUES (
          v_order.vendor_id,
          v_oi.product_id,
          'pembatalan',
          v_oi.quantity,
          'order',
          v_oid,
          'Pemulihan stok pesanan #' || v_order.order_number || ' dibatalkan',
          v_uid
        );
      END LOOP;

      PERFORM public.auto_post_order_return_journal(v_oid, v_uid);
    END IF;

    RETURN jsonb_build_object(
      'success', true,
      'message', CASE
        WHEN v_role = 'admin' AND v_new_status = 'selesai' THEN 'Pesanan #' || v_order.order_number || ' berhasil diselesaikan oleh Admin.'
        ELSE 'Status pesanan berhasil diubah menjadi ' || v_new_status || '.'
      END
    );
  END IF;

  IF p_action = 'payments:submit_proof' THEN
    v_oid := COALESCE(NULLIF(p_payload->>'order_id', '')::bigint, 0);
    SELECT * INTO v_order FROM public.orders WHERE id = v_oid FOR UPDATE;
    IF NOT FOUND THEN RAISE EXCEPTION 'Pesanan tidak ditemukan.'; END IF;
    IF v_order.buyer_user_id <> v_uid THEN
      RAISE EXCEPTION 'Anda tidak memiliki akses untuk mengunggah bukti bayar pesanan ini.';
    END IF;
    IF v_order.order_status <> 'menunggu_pembayaran' OR v_order.payment_status NOT IN ('belum_dibayar', 'ditolak') THEN
      RAISE EXCEPTION 'Bukti pembayaran tidak dapat diunggah pada status pesanan saat ini.';
    END IF;

    v_proof_val := NULLIF(btrim(COALESCE(p_payload->>'proof_path', '')), '');
    IF v_proof_val IS NOT NULL AND v_proof_val !~* '^(https?://[^\s"''<>]+|assets/[A-Za-z0-9._/\-]+|data:image/(png|jpeg|jpg|webp|gif);base64,[A-Za-z0-9+/=\s]+)$' THEN
      RAISE EXCEPTION 'URL atau format bukti pembayaran tidak valid.';
    END IF;

    INSERT INTO public.payment_submissions (
      order_id, method_snapshot, proof_path, notes, status
    )
    VALUES (
      v_oid,
      COALESCE(NULLIF(p_payload->>'method_snapshot', ''), 'Transfer Bank / QRIS'),
      v_proof_val,
      COALESCE(p_payload->>'notes', ''),
      'menunggu_verifikasi'
    );

    UPDATE public.orders
    SET order_status = 'menunggu_konfirmasi', payment_status = 'menunggu_verifikasi', escrow_status = 'waiting_approval', updated_at = now()
    WHERE id = v_oid;

    SELECT owner_user_id INTO v_owner_uid FROM public.vendors WHERE id = v_order.vendor_id;
    IF v_owner_uid IS NOT NULL THEN
      INSERT INTO public.notifications (user_id, type, title, body, target_type, target_id)
      VALUES (
        v_owner_uid,
        'payment_proof',
        'Bukti Pembayaran Diunggah Pembeli',
        'Pembeli mengunggah bukti transfer untuk pesanan #' || v_order.order_number || '. Menunggu verifikasi Admin Escrow Prelovedia.',
        'order',
        v_oid
      );
    END IF;

    RETURN jsonb_build_object('success', true, 'message', 'Bukti pembayaran berhasil diunggah. Menunggu verifikasi Admin Escrow Prelovedia.');
  END IF;

  IF p_action = 'payments:review_payment' THEN
    RAISE EXCEPTION 'Verifikasi pembayaran kini dikelola terpusat oleh Admin Escrow Prelovedia.';
  END IF;

  IF p_action = 'reviews:create' THEN
    v_oid := COALESCE(NULLIF(p_payload->>'order_id', '')::bigint, 0);
    v_pid := COALESCE(NULLIF(p_payload->>'product_id', '')::bigint, 0);
    v_rating := LEAST(5, GREATEST(1, COALESCE(NULLIF(p_payload->>'rating', '')::int, 5)));

    SELECT * INTO v_order FROM public.orders WHERE id = v_oid;
    IF NOT FOUND THEN RAISE EXCEPTION 'Pesanan tidak ditemukan.'; END IF;
    IF v_order.buyer_user_id <> v_uid THEN RAISE EXCEPTION 'Anda tidak dapat mengulas pesanan ini.'; END IF;
    IF v_order.order_status <> 'selesai' THEN RAISE EXCEPTION 'Ulasan hanya dapat diberikan setelah pesanan selesai.'; END IF;

    IF NOT EXISTS (SELECT 1 FROM public.order_items WHERE order_id = v_oid AND product_id = v_pid) THEN
      RAISE EXCEPTION 'Produk ini tidak terdapat dalam pesanan tersebut.';
    END IF;

    SELECT EXISTS (
      SELECT 1 FROM public.reviews
      WHERE buyer_user_id = v_uid AND order_id = v_oid AND product_id = v_pid
    ) INTO v_exists;
    IF v_exists THEN
      RAISE EXCEPTION 'Anda sudah memberikan ulasan untuk barang ini pada pesanan ini.';
    END IF;

    INSERT INTO public.reviews (
      buyer_user_id, product_id, order_id, rating, comment, moderation_status
    )
    VALUES (
      v_uid, v_pid, v_oid, v_rating, COALESCE(p_payload->>'comment', ''), 'disetujui'
    );

    RETURN jsonb_build_object('success', true, 'message', 'Ulasan Anda berhasil disimpan.');
  END IF;

  RAISE EXCEPTION 'Aksi order tidak dikenal: %', p_action;
END;
$function$
;

GRANT EXECUTE ON FUNCTION public.rpc_orders_action(text, text, jsonb, jsonb) TO anon, authenticated, service_role;

CREATE OR REPLACE FUNCTION public.rpc_auth_action(p_action text, p_token text DEFAULT NULL::text, p_payload jsonb DEFAULT '{}'::jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public', 'extensions', 'net'
AS $function$
DECLARE
  v_user JSONB;
  v_user_rec RECORD;
  v_raw_id TEXT;
  v_id_lower TEXT;
  v_rl_key TEXT;
  v_rl RECORD;
  v_digits TEXT;
  v_norm_phone TEXT;
  v_pwd TEXT;
  v_cur_pwd TEXT;
  v_new_pwd TEXT;
  v_expected_role TEXT;
  v_token TEXT;
  v_role TEXT;
  v_name TEXT;
  v_email TEXT;
  v_phone TEXT;
  v_store_name TEXT;
  v_specialty TEXT;
  v_province TEXT;
  v_city TEXT;
  v_address TEXT;
  v_desc TEXT;
  v_pay_type public.payment_method_type;
  v_pay_provider TEXT;
  v_pay_number TEXT;
  v_pay_holder TEXT;
  v_init_cap NUMERIC(14,2);
  v_new_uid BIGINT;
  v_new_vid BIGINT;
  v_cash_acc_id BIGINT;
  v_cap_acc_id BIGINT;
  v_new_jrn_id BIGINT;
  v_entry_num TEXT;
  v_showcase TEXT;
  v_uid BIGINT;
  v_vid BIGINT;
  v_has_open_orders BOOLEAN;
  v_rec_code TEXT;
  v_norm_rec TEXT;
  v_otp_input TEXT;
  v_otp_rec RECORD;
  v_purpose TEXT;
  v_webhook_url TEXT;
  v_webhook_secret TEXT;
  v_otp_res JSONB;
  v_html_body TEXT;
BEGIN
  IF p_action = 'login_config' THEN
    SELECT COALESCE(login_showcase_image, 'mascot:rotate') INTO v_showcase
    FROM public.marketplace_config WHERE id = 1;
    RETURN jsonb_build_object('success', true, 'login_showcase_image', COALESCE(v_showcase, 'mascot:rotate'));
  END IF;

  IF p_action = 'me' THEN
    v_user := public.get_session_user(p_token);
    RETURN jsonb_build_object('success', true, 'user', v_user);
  END IF;

  IF p_action = 'logout' THEN
    v_token := COALESCE(NULLIF(btrim(p_token), ''), NULLIF(btrim(p_payload->>'token'), ''));
    IF v_token IS NOT NULL THEN
      UPDATE public.user_sessions SET expires_at = now() - interval '1 second' WHERE token = v_token;
    END IF;
    RETURN jsonb_build_object('success', true, 'message', 'Berhasil keluar.');
  END IF;

  IF p_action = 'request_email_otp' THEN
    v_email := lower(btrim(COALESCE(p_payload->>'email', '')));
    v_purpose := lower(btrim(COALESCE(p_payload->>'purpose', 'reset_password')));

    IF v_purpose NOT IN ('register', 'reset_password') THEN
      RETURN jsonb_build_object('success', false, 'message', 'Tujuan OTP tidak valid.');
    END IF;

    IF v_email !~ '^[a-z0-9][a-z0-9._%+-]*@gmail\.com$' THEN
      RETURN jsonb_build_object('success', false, 'message', 'Masukkan alamat email @gmail.com yang valid.');
    END IF;

    IF v_purpose = 'register' AND EXISTS (SELECT 1 FROM public.users WHERE lower(email) = v_email AND deleted_at IS NULL) THEN
      RETURN jsonb_build_object('success', false, 'message', 'Email sudah terdaftar. Silakan masuk ke akun Anda.');
    END IF;

    SELECT btrim(COALESCE(value, '')) INTO v_webhook_url FROM public.private_system_secrets WHERE key = 'gas_otp_webhook_url';
    SELECT btrim(COALESCE(value, '')) INTO v_webhook_secret FROM public.private_system_secrets WHERE key = 'gas_otp_webhook_secret';

    IF COALESCE(v_webhook_url, '') = '' THEN
      RETURN jsonb_build_object(
        'success', false,
        'delivery', 'unconfigured',
        'fallback_available', true,
        'message', 'Pengiriman email OTP belum diaktifkan pengelola. Gunakan Kode Pemulihan 8 karakter atau hubungi Admin.'
      );
    END IF;

    v_otp_res := public.internal_issue_email_otp(v_email, v_purpose);
    IF COALESCE((v_otp_res->>'success')::boolean, false) = false THEN
      RETURN v_otp_res;
    END IF;

    v_html_body :=
      '<div style="font-family:Arial,Helvetica,sans-serif;max-width:520px;margin:0 auto;padding:24px;background:#F9FAFB;color:#1F2937;">'
      || '<div style="background:#FFFFFF;border:1px solid #E5E7EB;border-radius:14px;padding:24px;">'
      || '<div style="font-size:18px;font-weight:700;color:#1E3A8A;margin-bottom:8px;">'
      || CASE WHEN v_purpose = 'register' THEN 'Verifikasi Alamat Email Prelovedia' ELSE 'Atur Ulang Kata Sandi Prelovedia' END
      || '</div>'
      || '<p style="font-size:14px;line-height:1.5;color:#4B5563;margin:0 0 16px;">Gunakan kode OTP berikut untuk melanjutkan proses keamanan akun Anda di Prelovedia:</p>'
      || '<div style="background:#EFF6FF;border:1px solid #BFDBFE;border-radius:10px;padding:16px;text-align:center;margin-bottom:16px;">'
      || '<span style="font-size:28px;font-weight:800;letter-spacing:6px;color:#1E3A8A;">' || (v_otp_res->>'otp_code') || '</span>'
      || '</div>'
      || '<p style="font-size:13px;line-height:1.5;color:#4B5563;margin:0;">Kode ini berlaku selama <strong>' || COALESCE(v_otp_res->>'expires_minutes', '10') || ' menit</strong> dan bersifat rahasia.</p>'
      || '</div></div>';

    PERFORM net.http_post(
      url := v_webhook_url,
      body := jsonb_build_object(
        'secret', COALESCE(v_webhook_secret, ''),
        'to', v_otp_res->>'email',
        'subject', 'Kode Verifikasi Prelovedia: ' || (v_otp_res->>'otp_code'),
        'html', v_html_body
      ),
      headers := '{"Content-Type": "application/json"}'::jsonb
    );

    RETURN jsonb_build_object(
      'success', true,
      'delivery', 'email',
      'message', format('Kode OTP 6 digit telah dikirim ke %s. Berlaku selama 10 menit.', v_otp_res->>'email')
    );
  END IF;

  IF p_action = 'login' THEN
    v_raw_id := btrim(COALESCE(p_payload->>'identifier', p_payload->>'email', ''));
    v_id_lower := lower(v_raw_id);
    v_digits := regexp_replace(v_raw_id, '[^0-9]', '', 'g');
    v_norm_phone := CASE WHEN length(v_digits) >= 8 AND position('@' in v_raw_id) = 0 THEN public.normalize_phone_id(v_raw_id) ELSE '' END;
    v_rl_key := CASE WHEN v_norm_phone <> '' THEN v_norm_phone ELSE COALESCE(NULLIF(v_id_lower, ''), 'empty') END;
    v_pwd := COALESCE(p_payload->>'password', '');
    v_expected_role := btrim(COALESCE(p_payload->>'expected_role', ''));

    SELECT * INTO v_rl FROM public.auth_rate_limits
    WHERE identifier = v_rl_key AND action_type = 'login';

    IF FOUND AND v_rl.locked_until IS NOT NULL AND v_rl.locked_until > now() THEN
      RETURN jsonb_build_object(
        'success', false,
        'message', format(
          'Terlalu banyak percobaan masuk gagal. Silakan tunggu %s menit lagi atau gunakan menu Lupa kata sandi.',
          GREATEST(1, CEIL(EXTRACT(EPOCH FROM (v_rl.locked_until - now())) / 60.0)::int)
        )
      );
    END IF;

    SELECT * INTO v_user_rec FROM public.users WHERE lower(email) = v_id_lower AND deleted_at IS NULL LIMIT 1;

    IF NOT FOUND AND v_norm_phone <> '' THEN
      SELECT u.* INTO v_user_rec
      FROM public.users u
      LEFT JOIN public.vendors v ON v.owner_user_id = u.id
      WHERE u.deleted_at IS NULL
        AND (public.normalize_phone_id(u.phone) = v_norm_phone
         OR public.normalize_phone_id(v.whatsapp_number) = v_norm_phone)
      LIMIT 1;
    END IF;

    IF NOT FOUND AND v_raw_id <> '' THEN
      SELECT u.* INTO v_user_rec
      FROM public.vendors v
      JOIN public.users u ON u.id = v.owner_user_id
      WHERE u.deleted_at IS NULL AND lower(v.store_name) = v_id_lower
      LIMIT 1;
    END IF;

    IF NOT FOUND OR v_user_rec.deleted_at IS NOT NULL
       OR v_user_rec.password_hash IS NULL
       OR extensions.crypt(v_pwd, v_user_rec.password_hash) <> v_user_rec.password_hash THEN
      INSERT INTO public.auth_rate_limits (identifier, action_type, attempt_count, window_started_at, locked_until, updated_at)
      VALUES (v_rl_key, 'login', 1, now(), NULL, now())
      ON CONFLICT (identifier, action_type) DO UPDATE
      SET
        attempt_count = CASE
          WHEN public.auth_rate_limits.window_started_at < now() - interval '10 minutes' THEN 1
          ELSE public.auth_rate_limits.attempt_count + 1
        END,
        window_started_at = CASE
          WHEN public.auth_rate_limits.window_started_at < now() - interval '10 minutes' THEN now()
          ELSE public.auth_rate_limits.window_started_at
        END,
        locked_until = CASE
          WHEN public.auth_rate_limits.window_started_at >= now() - interval '10 minutes'
            AND (public.auth_rate_limits.attempt_count + 1) >= 5
          THEN now() + interval '10 minutes'
          ELSE NULL
        END,
        updated_at = now();

      RETURN jsonb_build_object('success', false, 'message', 'Akun atau kata sandi tidak sesuai.');
    END IF;

    IF v_user_rec.status = 'suspended' THEN
      IF NULLIF(btrim(COALESCE(v_user_rec.ban_reason, '')), '') IS NOT NULL THEN
        RAISE EXCEPTION 'Akun Anda sedang ditangguhkan: %', v_user_rec.ban_reason;
      ELSE
        RAISE EXCEPTION 'Akun Anda sedang ditangguhkan oleh administrator.';
      END IF;
    END IF;

    IF v_expected_role = 'vendor' AND v_user_rec.role = 'buyer' THEN
      RAISE EXCEPTION 'Akun ini terdaftar sebagai Pembeli. Silakan masuk melalui tab Pembeli atau daftar akun Penjual baru.';
    END IF;
    IF v_expected_role = 'buyer' AND v_user_rec.role = 'vendor' THEN
      RAISE EXCEPTION 'Akun ini terdaftar sebagai Penjual Toko. Silakan masuk melalui tab Penjual / Toko.';
    END IF;

    UPDATE public.auth_rate_limits
    SET attempt_count = 0, locked_until = NULL, updated_at = now()
    WHERE identifier = v_rl_key AND action_type = 'login';

    v_token := encode(extensions.gen_random_bytes(32), 'hex');
    INSERT INTO public.user_sessions (token, user_id) VALUES (v_token, v_user_rec.id);

    RETURN jsonb_build_object(
      'success', true,
      'message', 'Berhasil masuk.',
      'token', v_token,
      'user', public.get_session_user(v_token)
    );
  END IF;

  IF p_action = 'register' THEN
    v_role := CASE WHEN p_payload->>'role' = 'vendor' THEN 'vendor' ELSE 'buyer' END;
    v_name := btrim(COALESCE(p_payload->>'name', ''));
    v_email := lower(btrim(COALESCE(p_payload->>'email', '')));
    v_pwd := COALESCE(p_payload->>'password', '');

    IF length(v_name) < 2 THEN
      RAISE EXCEPTION 'Nama lengkap minimal 2 karakter.';
    END IF;
    IF v_email !~ '^[a-z0-9][a-z0-9._%+-]*@gmail\.com$' THEN
      RAISE EXCEPTION 'Pendaftaran wajib menggunakan alamat email @gmail.com yang valid.';
    END IF;
    IF EXISTS (SELECT 1 FROM public.users WHERE lower(email) = v_email) THEN
      RAISE EXCEPTION 'Email sudah terdaftar. Silakan masuk atau gunakan email lain.';
    END IF;
    IF length(v_pwd) < 6 THEN
      RAISE EXCEPTION 'Kata sandi minimal 6 karakter.';
    END IF;

    v_rec_code := public.internal_generate_recovery_code();

    IF v_role = 'buyer' THEN
      v_phone := btrim(COALESCE(p_payload->>'phone', ''));
      v_norm_phone := public.normalize_phone_id(v_phone);
      IF length(v_norm_phone) < 9 OR length(v_norm_phone) > 15 THEN
        RAISE EXCEPTION 'Nomor HP / WhatsApp pembeli wajib valid (9 sampai 15 digit).';
      END IF;
      IF EXISTS (SELECT 1 FROM public.users WHERE deleted_at IS NULL AND public.normalize_phone_id(phone) = v_norm_phone) THEN
        RAISE EXCEPTION 'Nomor HP / WhatsApp sudah terdaftar. Silakan masuk ke akun Anda.';
      END IF;

      INSERT INTO public.users (name, email, phone, password_hash, recovery_code_hash, role, status, province, city, shipping_address)
      VALUES (
        v_name,
        v_email,
        v_phone,
        extensions.crypt(v_pwd, extensions.gen_salt('bf')),
        extensions.crypt(replace(v_rec_code, '-', ''), extensions.gen_salt('bf')),
        'buyer',
        'active',
        btrim(COALESCE(p_payload->>'province', '')),
        btrim(COALESCE(p_payload->>'city', '')),
        btrim(COALESCE(p_payload->>'shipping_address', ''))
      )
      RETURNING id INTO v_new_uid;

      INSERT INTO public.notifications (user_id, type, title, body, target_type, target_id)
      VALUES (
        v_new_uid,
        'welcome_buyer',
        'Selamat Datang di Prelovedia',
        format('Halo %s, akun pembeli Anda aktif dan siap digunakan untuk berbelanja.', v_name),
        'catalog',
        0
      );

      v_token := encode(extensions.gen_random_bytes(32), 'hex');
      INSERT INTO public.user_sessions (token, user_id) VALUES (v_token, v_new_uid);

      RETURN jsonb_build_object(
        'success', true,
        'message', 'Akun pembeli berhasil dibuat dan langsung aktif.',
        'recovery_code', v_rec_code,
        'token', v_token,
        'user', public.get_session_user(v_token)
      );
    END IF;

    v_phone := btrim(COALESCE(p_payload->>'whatsapp_number', p_payload->>'phone', ''));
    v_norm_phone := public.normalize_phone_id(v_phone);
    v_store_name := btrim(COALESCE(p_payload->>'store_name', ''));
    v_specialty := btrim(COALESCE(p_payload->>'specialty', 'Fashion Kurasi'));
    v_province := btrim(COALESCE(p_payload->>'province', ''));
    v_city := btrim(COALESCE(p_payload->>'city', ''));
    v_desc := btrim(COALESCE(p_payload->>'description', ''));
    v_pay_type := CASE WHEN p_payload->>'payment_type' = 'ewallet' THEN 'ewallet'::public.payment_method_type ELSE 'bank_transfer'::public.payment_method_type END;
    v_pay_provider := btrim(COALESCE(p_payload->>'payment_provider', ''));
    v_pay_number := btrim(COALESCE(p_payload->>'payment_account_number', ''));
    v_pay_holder := btrim(COALESCE(NULLIF(p_payload->>'payment_account_name', ''), v_name));
    v_init_cap := COALESCE(NULLIF(btrim(p_payload->>'initial_capital'), '')::numeric, 0);

    IF length(v_norm_phone) < 9 OR length(v_norm_phone) > 15 THEN
      RAISE EXCEPTION 'Nomor WhatsApp toko wajib valid (9 sampai 15 digit).';
    END IF;
    IF EXISTS (SELECT 1 FROM public.users WHERE deleted_at IS NULL AND public.normalize_phone_id(phone) = v_norm_phone)
       OR EXISTS (SELECT 1 FROM public.vendors v JOIN public.users u ON u.id = v.owner_user_id WHERE u.deleted_at IS NULL AND public.normalize_phone_id(v.whatsapp_number) = v_norm_phone) THEN
      RAISE EXCEPTION 'Nomor WhatsApp ini sudah digunakan akun lain.';
    END IF;
    IF length(v_store_name) < 3 THEN
      RAISE EXCEPTION 'Nama toko preloved minimal 3 karakter.';
    END IF;
    IF EXISTS (SELECT 1 FROM public.vendors WHERE lower(store_name) = lower(v_store_name)) THEN
      RAISE EXCEPTION 'Nama toko sudah digunakan. Silakan pilih nama toko lain.';
    END IF;
    IF v_city = '' THEN
      RAISE EXCEPTION 'Kota asal pengiriman toko wajib diisi.';
    END IF;
    IF length(v_desc) < 10 THEN
      RAISE EXCEPTION 'Deskripsi kurasi toko minimal 10 karakter.';
    END IF;
    IF v_pay_provider = '' OR v_pay_number = '' OR v_pay_holder = '' THEN
      RAISE EXCEPTION 'Lengkapi nama bank/e-wallet, nomor rekening, dan nama pemilik rekening.';
    END IF;

    INSERT INTO public.users (name, email, phone, password_hash, recovery_code_hash, role, status, province, city)
    VALUES (
      v_name,
      v_email,
      v_phone,
      extensions.crypt(v_pwd, extensions.gen_salt('bf')),
      extensions.crypt(replace(v_rec_code, '-', ''), extensions.gen_salt('bf')),
      'vendor',
      'active',
      v_province,
      v_city
    )
    RETURNING id INTO v_new_uid;

    INSERT INTO public.vendors (
      owner_user_id, store_name, specialty, province, city, description, whatsapp_number, status,
      payout_bank_name, payout_account_number, payout_account_holder
    )
    VALUES (
      v_new_uid, v_store_name, v_specialty, v_province, v_city, v_desc, v_phone, 'aktif',
      v_pay_provider, v_pay_number, v_pay_holder
    )
    RETURNING id INTO v_new_vid;

    PERFORM public.seed_vendor_standard_accounts(v_new_vid);

    INSERT INTO public.vendor_payment_methods (vendor_id, type, display_name, account_name, account_number, instructions, is_active)
    VALUES (
      v_new_vid,
      v_pay_type,
      v_pay_provider,
      v_pay_holder,
      v_pay_number,
      COALESCE(NULLIF(btrim(p_payload->>'payment_instructions'), ''), format('Transfer ke %s (%s) a.n. %s, lalu unggah bukti pembayaran.', v_pay_provider, v_pay_number, v_pay_holder)),
      true
    );

    IF v_init_cap > 0 THEN
      SELECT id INTO v_cash_acc_id FROM public.accounts WHERE vendor_id = v_new_vid AND code = '1101' LIMIT 1;
      SELECT id INTO v_cap_acc_id FROM public.accounts WHERE vendor_id = v_new_vid AND code = '3101' LIMIT 1;
      IF v_cash_acc_id IS NOT NULL AND v_cap_acc_id IS NOT NULL THEN
        v_entry_num := 'JRN-' || to_char(CURRENT_DATE, 'YYYYMMDD') || '-001';
        INSERT INTO public.journal_entries (vendor_id, entry_number, entry_date, description, source_type, status, created_by)
        VALUES (
          v_new_vid,
          v_entry_num,
          CURRENT_DATE,
          format('Setoran modal kerja awal pembukaan toko %s', v_store_name),
          'manual',
          'posted',
          v_new_uid
        )
        RETURNING id INTO v_new_jrn_id;

        INSERT INTO public.journal_lines (journal_entry_id, account_id, debit, credit)
        VALUES
          (v_new_jrn_id, v_cash_acc_id, v_init_cap, 0),
          (v_new_jrn_id, v_cap_acc_id, 0, v_init_cap);
      END IF;
    END IF;

    INSERT INTO public.notifications (user_id, type, title, body, target_type, target_id)
    VALUES (
      v_new_uid,
      'welcome_vendor',
      'Toko Berhasil Dibuka',
      format('Toko "%s" beserta rekening pembayaran dan 12 akun pembukuan SAK EMKM siap digunakan.', v_store_name),
      'vendor',
      v_new_vid
    );

    v_token := encode(extensions.gen_random_bytes(32), 'hex');
    INSERT INTO public.user_sessions (token, user_id) VALUES (v_token, v_new_uid);

    RETURN jsonb_build_object(
      'success', true,
      'message', format('Toko "%s" berhasil dibuka dan siap menerima pesanan.', v_store_name),
      'recovery_code', v_rec_code,
      'token', v_token,
      'user', public.get_session_user(v_token)
    );
  END IF;

  IF p_action = 'verify_email_otp' THEN
    v_email := lower(btrim(COALESCE(p_payload->>'email', '')));
    v_otp_input := btrim(COALESCE(p_payload->>'otp_code', ''));
    v_rl_key := COALESCE(NULLIF(v_email, ''), 'empty');

    SELECT * INTO v_rl FROM public.auth_rate_limits WHERE identifier = v_rl_key AND action_type = 'verify_otp';
    IF FOUND AND v_rl.locked_until IS NOT NULL AND v_rl.locked_until > now() THEN
      RETURN jsonb_build_object(
        'success', false,
        'message', format(
          'Terlalu banyak percobaan OTP salah. Tunggu %s menit lagi.',
          GREATEST(1, CEIL(EXTRACT(EPOCH FROM (v_rl.locked_until - now())) / 60.0)::int)
        )
      );
    END IF;

    SELECT * INTO v_otp_rec
    FROM public.email_otps
    WHERE lower(email) = v_email
      AND purpose = 'register'
      AND consumed_at IS NULL
      AND expires_at > now()
      AND attempt_count < 5
    ORDER BY id DESC
    LIMIT 1;

    IF NOT FOUND OR extensions.crypt(v_otp_input, v_otp_rec.otp_hash) <> v_otp_rec.otp_hash THEN
      IF FOUND THEN
        UPDATE public.email_otps SET attempt_count = attempt_count + 1 WHERE id = v_otp_rec.id;
      END IF;
      INSERT INTO public.auth_rate_limits (identifier, action_type, attempt_count, window_started_at, locked_until, updated_at)
      VALUES (v_rl_key, 'verify_otp', 1, now(), NULL, now())
      ON CONFLICT (identifier, action_type) DO UPDATE
      SET
        attempt_count = CASE
          WHEN public.auth_rate_limits.window_started_at < now() - interval '10 minutes' THEN 1
          ELSE public.auth_rate_limits.attempt_count + 1
        END,
        window_started_at = CASE
          WHEN public.auth_rate_limits.window_started_at < now() - interval '10 minutes' THEN now()
          ELSE public.auth_rate_limits.window_started_at
        END,
        locked_until = CASE
          WHEN public.auth_rate_limits.window_started_at >= now() - interval '10 minutes'
            AND (public.auth_rate_limits.attempt_count + 1) >= 5
          THEN now() + interval '10 minutes'
          ELSE NULL
        END,
        updated_at = now();
      RETURN jsonb_build_object('success', false, 'message', 'Kode OTP salah atau sudah kedaluwarsa.');
    END IF;

    UPDATE public.email_otps SET consumed_at = now() WHERE id = v_otp_rec.id;
    UPDATE public.users SET email_verified_at = now(), updated_at = now()
    WHERE lower(email) = v_email AND deleted_at IS NULL;
    UPDATE public.auth_rate_limits
    SET attempt_count = 0, locked_until = NULL, updated_at = now()
    WHERE identifier = v_rl_key AND action_type = 'verify_otp';

    RETURN jsonb_build_object(
      'success', true,
      'message', 'Alamat email @gmail.com berhasil diverifikasi.',
      'user', CASE WHEN p_token IS NOT NULL THEN public.get_session_user(p_token) ELSE NULL END
    );
  END IF;

  IF p_action = 'reset_password_recovery' THEN
    v_email := lower(btrim(COALESCE(p_payload->>'email', '')));
    v_norm_rec := upper(regexp_replace(COALESCE(p_payload->>'recovery_code', ''), '[^A-Za-z0-9]', '', 'g'));
    v_new_pwd := COALESCE(p_payload->>'new_password', '');
    v_rl_key := COALESCE(NULLIF(v_email, ''), 'empty');

    SELECT * INTO v_rl FROM public.auth_rate_limits WHERE identifier = v_rl_key AND action_type = 'reset_password';
    IF FOUND AND v_rl.locked_until IS NOT NULL AND v_rl.locked_until > now() THEN
      RETURN jsonb_build_object(
        'success', false,
        'message', format(
          'Terlalu banyak percobaan pemulihan gagal. Silakan tunggu %s menit lagi.',
          GREATEST(1, CEIL(EXTRACT(EPOCH FROM (v_rl.locked_until - now())) / 60.0)::int)
        )
      );
    END IF;

    IF length(btrim(v_new_pwd)) < 6 THEN
      RAISE EXCEPTION 'Kata sandi baru minimal 6 karakter.';
    END IF;

    SELECT * INTO v_user_rec FROM public.users
    WHERE lower(email) = v_email AND deleted_at IS NULL AND role <> 'admin'
    LIMIT 1;

    IF NOT FOUND OR v_user_rec.recovery_code_hash IS NULL OR v_norm_rec = ''
       OR extensions.crypt(v_norm_rec, v_user_rec.recovery_code_hash) <> v_user_rec.recovery_code_hash THEN
      INSERT INTO public.auth_rate_limits (identifier, action_type, attempt_count, window_started_at, locked_until, updated_at)
      VALUES (v_rl_key, 'reset_password', 1, now(), NULL, now())
      ON CONFLICT (identifier, action_type) DO UPDATE
      SET
        attempt_count = CASE
          WHEN public.auth_rate_limits.window_started_at < now() - interval '10 minutes' THEN 1
          ELSE public.auth_rate_limits.attempt_count + 1
        END,
        window_started_at = CASE
          WHEN public.auth_rate_limits.window_started_at < now() - interval '10 minutes' THEN now()
          ELSE public.auth_rate_limits.window_started_at
        END,
        locked_until = CASE
          WHEN public.auth_rate_limits.window_started_at >= now() - interval '10 minutes'
            AND (public.auth_rate_limits.attempt_count + 1) >= 5
          THEN now() + interval '10 minutes'
          ELSE NULL
        END,
        updated_at = now();
      RETURN jsonb_build_object('success', false, 'message', 'Email atau Kode Pemulihan tidak sesuai.');
    END IF;

    v_rec_code := public.internal_generate_recovery_code();
    UPDATE public.users
    SET
      password_hash = extensions.crypt(btrim(v_new_pwd), extensions.gen_salt('bf')),
      recovery_code_hash = extensions.crypt(replace(v_rec_code, '-', ''), extensions.gen_salt('bf')),
      updated_at = now()
    WHERE id = v_user_rec.id;

    UPDATE public.user_sessions SET expires_at = now() - interval '1 second' WHERE user_id = v_user_rec.id;
    UPDATE public.auth_rate_limits
    SET attempt_count = 0, locked_until = NULL, updated_at = now()
    WHERE identifier = v_rl_key AND action_type IN ('login', 'reset_password');

    RETURN jsonb_build_object(
      'success', true,
      'new_recovery_code', v_rec_code,
      'message', 'Kata sandi berhasil diatur ulang. Simpan Kode Pemulihan baru Anda untuk pemakaian berikutnya.'
    );
  END IF;

  IF p_action = 'reset_password_otp' THEN
    v_email := lower(btrim(COALESCE(p_payload->>'email', '')));
    v_otp_input := btrim(COALESCE(p_payload->>'otp_code', ''));
    v_new_pwd := COALESCE(p_payload->>'new_password', '');
    v_rl_key := COALESCE(NULLIF(v_email, ''), 'empty');

    SELECT * INTO v_rl FROM public.auth_rate_limits WHERE identifier = v_rl_key AND action_type = 'verify_otp';
    IF FOUND AND v_rl.locked_until IS NOT NULL AND v_rl.locked_until > now() THEN
      RETURN jsonb_build_object(
        'success', false,
        'message', format(
          'Terlalu banyak percobaan OTP salah. Tunggu %s menit lagi.',
          GREATEST(1, CEIL(EXTRACT(EPOCH FROM (v_rl.locked_until - now())) / 60.0)::int)
        )
      );
    END IF;

    IF length(btrim(v_new_pwd)) < 6 THEN
      RAISE EXCEPTION 'Kata sandi baru minimal 6 karakter.';
    END IF;

    SELECT * INTO v_user_rec FROM public.users
    WHERE lower(email) = v_email AND deleted_at IS NULL AND role <> 'admin'
    LIMIT 1;
    IF NOT FOUND THEN
      RETURN jsonb_build_object('success', false, 'message', 'Akun aktif dengan email tersebut tidak ditemukan.');
    END IF;

    SELECT * INTO v_otp_rec
    FROM public.email_otps
    WHERE lower(email) = v_email
      AND purpose = 'reset_password'
      AND consumed_at IS NULL
      AND expires_at > now()
      AND attempt_count < 5
    ORDER BY id DESC
    LIMIT 1;

    IF NOT FOUND OR extensions.crypt(v_otp_input, v_otp_rec.otp_hash) <> v_otp_rec.otp_hash THEN
      IF FOUND THEN
        UPDATE public.email_otps SET attempt_count = attempt_count + 1 WHERE id = v_otp_rec.id;
      END IF;
      INSERT INTO public.auth_rate_limits (identifier, action_type, attempt_count, window_started_at, locked_until, updated_at)
      VALUES (v_rl_key, 'verify_otp', 1, now(), NULL, now())
      ON CONFLICT (identifier, action_type) DO UPDATE
      SET
        attempt_count = CASE
          WHEN public.auth_rate_limits.window_started_at < now() - interval '10 minutes' THEN 1
          ELSE public.auth_rate_limits.attempt_count + 1
        END,
        window_started_at = CASE
          WHEN public.auth_rate_limits.window_started_at < now() - interval '10 minutes' THEN now()
          ELSE public.auth_rate_limits.window_started_at
        END,
        locked_until = CASE
          WHEN public.auth_rate_limits.window_started_at >= now() - interval '10 minutes'
            AND (public.auth_rate_limits.attempt_count + 1) >= 5
          THEN now() + interval '10 minutes'
          ELSE NULL
        END,
        updated_at = now();
      RETURN jsonb_build_object('success', false, 'message', 'Kode OTP salah atau sudah kedaluwarsa.');
    END IF;

    UPDATE public.email_otps SET consumed_at = now() WHERE id = v_otp_rec.id;
    UPDATE public.users
    SET
      password_hash = extensions.crypt(btrim(v_new_pwd), extensions.gen_salt('bf')),
      email_verified_at = COALESCE(email_verified_at, now()),
      updated_at = now()
    WHERE id = v_user_rec.id;

    UPDATE public.user_sessions SET expires_at = now() - interval '1 second' WHERE user_id = v_user_rec.id;
    UPDATE public.auth_rate_limits
    SET attempt_count = 0, locked_until = NULL, updated_at = now()
    WHERE identifier = v_rl_key AND action_type IN ('login', 'verify_otp');

    RETURN jsonb_build_object(
      'success', true,
      'message', 'Kata sandi berhasil diatur ulang via OTP Gmail. Silakan masuk dengan kata sandi baru Anda.'
    );
  END IF;

  IF p_action = 'regenerate_recovery_code' THEN
    v_user := public.get_session_user(p_token);
    IF v_user IS NULL THEN
      RAISE EXCEPTION 'Silakan masuk terlebih dahulu.';
    END IF;
    v_uid := (v_user->>'id')::bigint;
    IF v_user->>'role' = 'admin' THEN
      RAISE EXCEPTION 'Pengaturan ini tidak berlaku untuk akun administrator.';
    END IF;

    SELECT * INTO v_user_rec FROM public.users WHERE id = v_uid FOR UPDATE;
    v_pwd := COALESCE(p_payload->>'password', '');
    IF v_pwd = '' OR v_user_rec.password_hash IS NULL OR extensions.crypt(v_pwd, v_user_rec.password_hash) <> v_user_rec.password_hash THEN
      RAISE EXCEPTION 'Kata sandi konfirmasi tidak sesuai.';
    END IF;

    v_rec_code := public.internal_generate_recovery_code();
    UPDATE public.users
    SET
      recovery_code_hash = extensions.crypt(replace(v_rec_code, '-', ''), extensions.gen_salt('bf')),
      updated_at = now()
    WHERE id = v_uid;

    RETURN jsonb_build_object(
      'success', true,
      'recovery_code', v_rec_code,
      'user', public.get_session_user(p_token),
      'message', 'Kode Pemulihan baru berhasil dibuat. Simpan di tempat yang aman.'
    );
  END IF;

  IF p_action = 'update_profile' THEN
    RETURN jsonb_build_object('success', false, 'message', 'Pembaruan profil wajib melalui jalur keamanan OTP terbaru.');
  END IF;

  IF p_action = 'delete_account' THEN
    v_user := public.get_session_user(p_token);
    IF v_user IS NULL THEN
      RAISE EXCEPTION 'Silakan masuk terlebih dahulu.';
    END IF;

    v_uid := (v_user->>'id')::bigint;
    v_vid := NULLIF(v_user->>'vendor_id', '')::bigint;

    IF v_user->>'role' = 'admin' THEN
      RAISE EXCEPTION 'Akun administrator tidak dapat dihapus sendiri.';
    END IF;

    SELECT * INTO v_user_rec FROM public.users WHERE id = v_uid FOR UPDATE;
    v_pwd := COALESCE(p_payload->>'password', '');
    IF v_pwd = '' OR v_user_rec.password_hash IS NULL OR extensions.crypt(v_pwd, v_user_rec.password_hash) <> v_user_rec.password_hash THEN
      RAISE EXCEPTION 'Kata sandi konfirmasi tidak sesuai.';
    END IF;

    SELECT EXISTS (
      SELECT 1 FROM public.orders o
      WHERE (o.buyer_user_id = v_uid OR (v_vid IS NOT NULL AND o.vendor_id = v_vid))
        AND o.order_status IN ('menunggu_pembayaran', 'menunggu_konfirmasi', 'diproses', 'dikirim', 'mengajukan_retur')
    ) INTO v_has_open_orders;

    IF v_has_open_orders THEN
      RAISE EXCEPTION 'Akun tidak dapat dihapus karena masih memiliki pesanan aktif yang belum selesai.';
    END IF;

    UPDATE public.users
    SET
      status = 'suspended',
      deleted_at = now(),
      ban_reason = 'Dihapus oleh pengguna',
      email = 'deleted_' || v_uid || '_' || floor(extract(epoch from now()))::bigint || '@deleted.prelovedia',
      phone = '',
      updated_at = now()
    WHERE id = v_uid;

    IF v_vid IS NOT NULL THEN
      UPDATE public.vendors
      SET
        status = 'tutup',
        store_name = store_name || ' (Nonaktif #' || v_vid || ')',
        updated_at = now()
      WHERE id = v_vid;

      UPDATE public.products
      SET status = 'diarsipkan', is_active = false, updated_at = now()
      WHERE vendor_id = v_vid;
    END IF;

    UPDATE public.user_sessions
    SET expires_at = now() - interval '1 second'
    WHERE user_id = v_uid;

    RETURN jsonb_build_object(
      'success', true,
      'message', 'Akun Anda berhasil dinonaktifkan dan dihapus dari layanan aktif.'
    );
  END IF;

  RAISE EXCEPTION 'Aksi auth tidak dikenal: %', p_action;
END;
$function$
;

GRANT EXECUTE ON FUNCTION public.rpc_auth_action(text, text, jsonb) TO anon, authenticated, service_role;

CREATE OR REPLACE FUNCTION public.rpc_catalog_action(p_action text, p_token text DEFAULT NULL::text, p_params jsonb DEFAULT '{}'::jsonb, p_payload jsonb DEFAULT '{}'::jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public', 'extensions'
AS $function$
DECLARE
  v_user JSONB;
  v_uid BIGINT;
  v_vid BIGINT;
  v_role TEXT;
  v_search TEXT;
  v_category TEXT;
  v_sort TEXT;
  v_pid BIGINT;
  v_old_stock INT;
  v_new_stock INT;
  v_cost_price NUMERIC(14, 2);
  v_funding TEXT;
  v_auto_jrn BOOLEAN;
  v_bid BIGINT;
  v_is_fav BOOLEAN;
  v_products JSONB;
  v_vendors JSONB;
  v_categories JSONB;
  v_product JSONB;
  v_banners JSONB;
  v_favs JSONB;
  v_notifs JSONB;
  v_unread INT;
  v_img JSONB;
  v_img_path TEXT;
  v_idx INT;
  v_trending_mode TEXT;
  v_trending_limit INT;
BEGIN
  v_user := public.get_session_user(p_token);
  v_uid := CASE WHEN v_user IS NOT NULL THEN (v_user->>'id')::bigint ELSE NULL END;
  v_vid := CASE WHEN v_user IS NOT NULL AND v_user->>'vendor_id' IS NOT NULL THEN (v_user->>'vendor_id')::bigint ELSE NULL END;
  v_role := COALESCE(v_user->>'role', 'guest');

  IF p_action = 'products:list' THEN
    v_search := lower(btrim(COALESCE(p_params->>'search', '')));
    v_category := COALESCE(p_params->>'category', '');
    v_sort := COALESCE(p_params->>'sort', 'newest');

    SELECT
      COALESCE(NULLIF(trending_stores_mode, ''), 'random'),
      COALESCE(trending_stores_limit, 4)
    INTO v_trending_mode, v_trending_limit
    FROM public.marketplace_config WHERE id = 1;

    WITH prod_base AS (
      SELECT
        p.*,
        v.store_name,
        v.city AS vendor_city,
        v.whatsapp_number,
        COALESCE(
          (SELECT pi.image_path FROM public.product_images pi WHERE pi.product_id = p.id AND pi.is_active = true ORDER BY pi.is_primary DESC, pi.sort_order ASC, pi.id ASC LIMIT 1),
          'assets/images/denim-jacket.svg'
        ) AS primary_image,
        (SELECT COUNT(*)::int FROM public.reviews r WHERE r.product_id = p.id AND r.moderation_status = 'disetujui') AS rev_count,
        (SELECT AVG(r.rating)::numeric FROM public.reviews r WHERE r.product_id = p.id AND r.moderation_status = 'disetujui') AS rev_avg,
        (
          SELECT COALESCE(SUM(oi.quantity), 0)::int
          FROM public.order_items oi
          JOIN public.orders o ON o.id = oi.order_id
          WHERE oi.product_id = p.id AND o.order_status = 'selesai'
        ) AS sold_qty,
        CASE p.id
          WHEN 1 THEN 0.25 WHEN 4 THEN 0.20 WHEN 6 THEN 0.25 WHEN 8 THEN 0.18 WHEN 11 THEN 0.22 WHEN 14 THEN 0.20 ELSE 0
        END AS promo_rate
      FROM public.products p
      JOIN public.vendors v ON v.id = p.vendor_id
      WHERE p.status = 'aktif'
        AND p.is_active = true
        AND v.status = 'aktif'
        AND (v_category = '' OR v_category = 'Semua' OR p.category = v_category)
        AND (
          v_search = '' OR
          lower(p.name || ' ' || p.description || ' ' || p.condition_desc || ' ' || p.category || ' ' || v.store_name) LIKE '%' || v_search || '%'
        )
    ),
    prod_calc AS (
      SELECT
        pb.*,
        COALESCE(pb.original_price, CASE WHEN pb.promo_rate > 0 THEN ROUND((pb.price / (1 - pb.promo_rate)) / 5000.0) * 5000 ELSE NULL END) AS calc_orig_price,
        COALESCE(pb.rev_avg, 0) AS calc_rating,
        pb.sold_qty AS calc_sold
      FROM prod_base pb
    )
    SELECT COALESCE(jsonb_agg(
      jsonb_build_object(
        'id', pc.id,
        'vendor_id', pc.vendor_id,
        'name', pc.name,
        'category', pc.category,
        'description', pc.description,
        'condition_desc', pc.condition_desc,
        'price', pc.price::float8,
        'stock_quantity', pc.stock_quantity,
        'status', pc.status::text,
        'is_active', pc.is_active,
        'has_variants', pc.has_variants,
        'variant_name', pc.variant_name,
        'variants', CASE
          WHEN v_role = 'admin' OR (v_role = 'vendor' AND v_vid = pc.vendor_id) THEN pc.variants
          WHEN jsonb_typeof(pc.variants) = 'array' THEN COALESCE((SELECT jsonb_agg(ve - 'cost_price') FROM jsonb_array_elements(pc.variants) AS ve), '[]'::jsonb)
          ELSE pc.variants
        END,
        'store_name', pc.store_name,
        'store_city', COALESCE(NULLIF(pc.vendor_city, ''), 'Indonesia'),
        'whatsapp_number', pc.whatsapp_number,
        'primary_image', pc.primary_image,
        'avg_rating', ROUND(pc.calc_rating, 2)::float8,
        'review_count', pc.rev_count,
        'original_price', CASE WHEN pc.calc_orig_price IS NOT NULL THEN pc.calc_orig_price::float8 ELSE NULL END,
        'discount_percent', CASE WHEN pc.calc_orig_price IS NOT NULL AND pc.calc_orig_price > pc.price THEN ROUND(((pc.calc_orig_price - pc.price) / pc.calc_orig_price) * 100)::int ELSE 0 END,
        'sold_count', pc.calc_sold,
        'created_at', pc.created_at
      )
      ORDER BY
        CASE WHEN v_sort = 'price_asc' THEN pc.price END ASC NULLS LAST,
        CASE WHEN v_sort = 'price_desc' THEN pc.price END DESC NULLS LAST,
        CASE WHEN v_sort = 'name_asc' THEN pc.name END ASC NULLS LAST,
        CASE WHEN v_sort = 'sold_desc' THEN pc.calc_sold END DESC NULLS LAST,
        CASE WHEN v_sort = 'rating_desc' THEN pc.calc_rating END DESC NULLS LAST,
        pc.id DESC
    ), '[]'::jsonb) INTO v_products
    FROM prod_calc pc;

    SELECT COALESCE(jsonb_agg(DISTINCT p.category), '[]'::jsonb) INTO v_categories FROM public.products p WHERE p.status = 'aktif';

    SELECT COALESCE(jsonb_agg(
      jsonb_build_object(
        'id', v.id,
        'store_name', v.store_name,
        'specialty', COALESCE(v.specialty, 'Toko Kurasi'),
        'city', v.city,
        'cover_image_url', COALESCE(v.cover_image_url, ''),
        'is_featured', COALESCE(v.is_featured, false),
        'featured_order', COALESCE(v.featured_order, 0),
        'product_count', (SELECT COUNT(*)::int FROM public.products pr WHERE pr.vendor_id = v.id AND pr.is_active = true AND pr.status = 'aktif'),
        'avg_rating', COALESCE((
          SELECT ROUND(AVG(r.rating), 2)::float8
          FROM public.reviews r
          JOIN public.products pr ON pr.id = r.product_id
          WHERE pr.vendor_id = v.id AND r.moderation_status = 'disetujui'
        ), 0),
        'review_count', COALESCE((
          SELECT COUNT(*)::int
          FROM public.reviews r
          JOIN public.products pr ON pr.id = r.product_id
          WHERE pr.vendor_id = v.id AND r.moderation_status = 'disetujui'
        ), 0),
        'preview_products', COALESCE((
          SELECT jsonb_agg(jsonb_build_object(
            'id', tp.id,
            'name', tp.name,
            'price', tp.price::float8,
            'primary_image', COALESCE((SELECT pi.image_path FROM public.product_images pi WHERE pi.product_id = tp.id AND pi.is_active = true ORDER BY pi.is_primary DESC, pi.sort_order ASC LIMIT 1), 'assets/images/denim-jacket.svg')
          ))
          FROM (SELECT id, name, price FROM public.products WHERE vendor_id = v.id AND is_active = true AND status = 'aktif' ORDER BY id ASC LIMIT 2) tp
        ), '[]'::jsonb)
      )
      ORDER BY v.featured_order ASC, v.id ASC
    ), '[]'::jsonb) INTO v_vendors
    FROM public.vendors v WHERE v.status = 'aktif';

    RETURN jsonb_build_object(
      'success', true,
      'products', v_products,
      'categories', v_categories,
      'vendors', v_vendors,
      'trending_stores_mode', COALESCE(v_trending_mode, 'random'),
      'trending_stores_limit', COALESCE(v_trending_limit, 4)
    );
  END IF;

  IF p_action = 'products:vendor_list' THEN
    IF v_role <> 'vendor' OR v_vid IS NULL THEN
      RAISE EXCEPTION 'Akses ditolak.';
    END IF;
    SELECT COALESCE(jsonb_agg(
      jsonb_build_object(
        'id', p.id,
        'vendor_id', p.vendor_id,
        'name', p.name,
        'category', p.category,
        'description', p.description,
        'condition_desc', p.condition_desc,
        'price', p.price::float8,
        'cost_price', COALESCE(p.cost_price, 0)::float8,
        'stock_quantity', p.stock_quantity,
        'status', p.status::text,
        'has_variants', p.has_variants,
        'low_stock_alert', COALESCE(p.low_stock_alert, false),
        'variant_name', p.variant_name,
        'variants', p.variants,
        'primary_image', COALESCE((SELECT pi.image_path FROM public.product_images pi WHERE pi.product_id = p.id AND pi.is_active = true ORDER BY pi.is_primary DESC, pi.sort_order ASC LIMIT 1), 'assets/images/denim-jacket.svg'),
        'created_at', p.created_at
      )
      ORDER BY p.id DESC
    ), '[]'::jsonb) INTO v_products
    FROM public.products p WHERE p.vendor_id = v_vid;

    RETURN jsonb_build_object('success', true, 'products', v_products);
  END IF;

  IF p_action = 'products:detail' THEN
    v_pid := COALESCE(NULLIF(p_params->>'id', '')::bigint, 0);
    SELECT
      jsonb_build_object(
        'id', p.id,
        'vendor_id', p.vendor_id,
        'name', p.name,
        'category', p.category,
        'description', p.description,
        'condition_desc', p.condition_desc,
        'price', p.price::float8,
        'cost_price', CASE WHEN v_role = 'admin' OR (v_role = 'vendor' AND v_vid = p.vendor_id) THEN COALESCE(p.cost_price, 0)::float8 ELSE NULL END,
        'stock_quantity', p.stock_quantity,
        'status', p.status::text,
        'has_variants', p.has_variants,
        'low_stock_alert', COALESCE(p.low_stock_alert, false),
        'variant_name', p.variant_name,
        'variants', CASE
          WHEN v_role = 'admin' OR (v_role = 'vendor' AND v_vid = p.vendor_id) THEN p.variants
          WHEN jsonb_typeof(p.variants) = 'array' THEN COALESCE((SELECT jsonb_agg(ve - 'cost_price') FROM jsonb_array_elements(p.variants) AS ve), '[]'::jsonb)
          ELSE p.variants
        END,
        'store_name', v.store_name,
        'store_city', COALESCE(NULLIF(v.city, ''), 'Indonesia'),
        'store_description', v.description,
        'whatsapp_number', v.whatsapp_number,
        'images', COALESCE((
          SELECT jsonb_agg(jsonb_build_object('id', pi.id, 'image_path', pi.image_path, 'sort_order', pi.sort_order, 'is_primary', pi.is_primary) ORDER BY pi.is_primary DESC, pi.sort_order ASC, pi.id ASC)
          FROM public.product_images pi WHERE pi.product_id = p.id AND pi.is_active = true
        ), jsonb_build_array(jsonb_build_object('id', 0, 'image_path', 'assets/images/denim-jacket.svg', 'is_primary', true))),
        'reviews', COALESCE((
          SELECT jsonb_agg(jsonb_build_object('id', r.id, 'rating', r.rating, 'comment', r.comment, 'buyer_name', COALESCE(u.name, 'Pembeli'), 'created_at', r.created_at) ORDER BY r.id DESC)
          FROM public.reviews r LEFT JOIN public.users u ON u.id = r.buyer_user_id WHERE r.product_id = p.id AND r.moderation_status = 'disetujui'
        ), '[]'::jsonb),
        'is_favorite', CASE WHEN v_uid IS NOT NULL THEN EXISTS(SELECT 1 FROM public.favorites f WHERE f.buyer_user_id = v_uid AND f.product_id = p.id AND f.is_active = true) ELSE false END,
        'review_count', (SELECT COUNT(*)::int FROM public.reviews r WHERE r.product_id = p.id AND r.moderation_status = 'disetujui'),
        'avg_rating', COALESCE((SELECT ROUND(AVG(r.rating), 2)::float8 FROM public.reviews r WHERE r.product_id = p.id AND r.moderation_status = 'disetujui'), 0),
        'sold_count', (
          SELECT COALESCE(SUM(oi.quantity), 0)::int
          FROM public.order_items oi
          JOIN public.orders o ON o.id = oi.order_id
          WHERE oi.product_id = p.id AND o.order_status = 'selesai'
        ),
        'original_price', CASE WHEN p.original_price IS NOT NULL THEN p.original_price::float8
          WHEN p.id IN (1, 4, 6, 8, 11, 14) THEN ROUND((p.price / (1 - (CASE p.id WHEN 1 THEN 0.25 WHEN 4 THEN 0.20 WHEN 6 THEN 0.25 WHEN 8 THEN 0.18 WHEN 11 THEN 0.22 WHEN 14 THEN 0.20 ELSE 0 END))) / 5000.0) * 5000
          ELSE NULL END,
        'discount_percent', CASE WHEN p.id IN (1, 6) THEN 25 WHEN p.id = 11 THEN 22 WHEN p.id IN (4, 14) THEN 20 WHEN p.id = 8 THEN 18 ELSE 0 END
      ) INTO v_product
    FROM public.products p
    JOIN public.vendors v ON v.id = p.vendor_id
    WHERE p.id = v_pid;

    IF v_product IS NULL THEN
      RAISE EXCEPTION 'Produk tidak ditemukan.';
    END IF;
    RETURN jsonb_build_object('success', true, 'product', v_product);
  END IF;

  IF p_action = 'products:save' THEN
    IF v_role <> 'vendor' OR v_vid IS NULL THEN
      RAISE EXCEPTION 'Hanya penjual yang dapat menyimpan produk.';
    END IF;
    v_pid := COALESCE(NULLIF(p_payload->>'id', '')::bigint, 0);
    v_new_stock := COALESCE((p_payload->>'stock_quantity')::int, 1);
    v_cost_price := GREATEST(0, COALESCE(NULLIF(p_payload->>'cost_price', '')::numeric, 0));
    v_funding := COALESCE(NULLIF(lower(btrim(p_payload->>'funding_source')), ''), 'kas');
    v_auto_jrn := COALESCE((p_payload->>'auto_journal')::boolean, true);

    IF v_pid > 0 THEN
      SELECT stock_quantity INTO v_old_stock FROM public.products WHERE id = v_pid AND vendor_id = v_vid;
      IF NOT FOUND THEN
        RAISE EXCEPTION 'Produk tidak ditemukan.';
      END IF;
      UPDATE public.products
      SET
        name = btrim(p_payload->>'name'),
        category = COALESCE(NULLIF(btrim(p_payload->>'category'), ''), category),
        condition_desc = COALESCE(btrim(p_payload->>'condition_desc'), condition_desc),
        price = (p_payload->>'price')::numeric,
        cost_price = v_cost_price,
        stock_quantity = v_new_stock,
        status = COALESCE((p_payload->>'status')::public.product_status, status),
        description = COALESCE(p_payload->>'description', description),
        has_variants = COALESCE((p_payload->>'has_variants')::boolean, false),
        low_stock_alert = CASE WHEN p_payload ? 'low_stock_alert' THEN COALESCE((p_payload->>'low_stock_alert')::boolean, false) ELSE low_stock_alert END,
        variant_name = COALESCE(p_payload->>'variant_name', ''),
        variants = COALESCE(p_payload->'variants', '[]'::jsonb),
        updated_at = now()
      WHERE id = v_pid AND vendor_id = v_vid;

      IF v_new_stock <> v_old_stock THEN
        INSERT INTO public.stock_movements (vendor_id, product_id, movement_type, quantity, reference_type, reason, created_by)
        VALUES (v_vid, v_pid, 'penyesuaian', v_new_stock - v_old_stock, 'product_form', 'Penyesuaian stok form produk', v_uid);

        IF v_auto_jrn AND v_cost_price > 0 THEN
          PERFORM public.auto_post_inventory_journal(
            v_vid, v_uid, btrim(p_payload->>'name'), v_new_stock - v_old_stock, v_cost_price, 'Penyesuaian stok form produk', v_funding
          );
        END IF;
      END IF;
    ELSE
      INSERT INTO public.products (vendor_id, name, category, condition_desc, price, cost_price, stock_quantity, status, description, has_variants, variant_name, variants, low_stock_alert)
      VALUES (
        v_vid,
        btrim(p_payload->>'name'),
        COALESCE(NULLIF(btrim(p_payload->>'category'), ''), 'Pakaian'),
        COALESCE(btrim(p_payload->>'condition_desc'), 'Baik'),
        (p_payload->>'price')::numeric,
        v_cost_price,
        v_new_stock,
        COALESCE((p_payload->>'status')::public.product_status, 'aktif'),
        COALESCE(p_payload->>'description', ''),
        COALESCE((p_payload->>'has_variants')::boolean, false),
        COALESCE(p_payload->>'variant_name', ''),
        COALESCE(p_payload->'variants', '[]'::jsonb),
        COALESCE((p_payload->>'low_stock_alert')::boolean, false)
      )
      RETURNING id INTO v_pid;

      IF v_new_stock > 0 THEN
        INSERT INTO public.stock_movements (vendor_id, product_id, movement_type, quantity, reference_type, reason, created_by)
        VALUES (v_vid, v_pid, 'stok_awal', v_new_stock, 'initial_stock', 'Pemasukan stok awal produk baru', v_uid);

        IF v_auto_jrn AND v_cost_price > 0 THEN
          PERFORM public.auto_post_inventory_journal(
            v_vid, v_uid, btrim(p_payload->>'name'), v_new_stock, v_cost_price, 'Stok awal produk baru', v_funding
          );
        END IF;
      END IF;
    END IF;

    IF p_payload ? 'images' AND jsonb_typeof(p_payload->'images') = 'array' THEN
      UPDATE public.product_images SET is_active = false WHERE product_id = v_pid;
      v_idx := 0;
      FOR v_img IN SELECT * FROM jsonb_array_elements(p_payload->'images') LOOP
        v_idx := v_idx + 1;
        v_img_path := CASE
          WHEN jsonb_typeof(v_img) = 'string' THEN btrim(trim(both '"' from v_img::text))
          ELSE btrim(COALESCE(v_img->>'path', ''))
        END;
        IF v_img_path <> '' THEN
          IF v_img_path ~ '[''"<>]' OR v_img_path !~* '^(https?://[^\s"''<>]+|assets/images/[A-Za-z0-9._/\-]+|data:image/(png|jpeg|jpg|webp|gif);base64,[A-Za-z0-9+/=\s]+)$' THEN
            RAISE EXCEPTION 'Format URL gambar produk tidak valid atau mengandung karakter terlarang.';
          END IF;
          INSERT INTO public.product_images (product_id, image_path, sort_order, is_primary, is_active)
          VALUES (
            v_pid,
            v_img_path,
            v_idx,
            CASE WHEN jsonb_typeof(v_img) = 'string' THEN v_idx = 1 ELSE COALESCE((v_img->>'is_primary')::int, CASE WHEN v_idx = 1 THEN 1 ELSE 0 END) = 1 END,
            true
          );
        END IF;
      END LOOP;
    END IF;

    RETURN jsonb_build_object('success', true, 'message', 'Produk berhasil disimpan.', 'product_id', v_pid);
  END IF;

  IF p_action = 'products:archive' THEN
    IF v_role <> 'vendor' OR v_vid IS NULL THEN
      RAISE EXCEPTION 'Hanya penjual yang dapat mengarsipkan produk.';
    END IF;
    v_pid := (p_payload->>'id')::bigint;
    UPDATE public.products SET status = 'diarsipkan', updated_at = now() WHERE id = v_pid AND vendor_id = v_vid;
    IF NOT FOUND THEN
      RAISE EXCEPTION 'Produk tidak ditemukan atau bukan milik toko Anda.';
    END IF;
    RETURN jsonb_build_object('success', true, 'message', 'Produk berhasil diarsipkan.');
  END IF;

  IF p_action = 'products:upload_cropped_image' THEN
    RETURN jsonb_build_object('success', true, 'image_path', COALESCE(p_payload->>'image_data', ''));
  END IF;

  IF p_action = 'banners:list' THEN
    SELECT COALESCE(jsonb_agg(
      jsonb_build_object(
        'id', b.id, 'title', b.title, 'subtitle', b.subtitle, 'image_url', b.image_url,
        'cta_text', b.cta_text, 'target_action', b.target_action, 'placement', b.placement,
        'is_active', CASE WHEN b.is_active THEN 1 ELSE 0 END
      ) ORDER BY b.id ASC
    ), '[]'::jsonb) INTO v_banners
    FROM public.banners b
    WHERE b.is_deleted = false
      AND (v_role = 'admin' OR b.is_active = true)
      AND (v_role = 'admin' OR COALESCE(p_params->>'placement', '') = '' OR b.placement = p_params->>'placement');
    RETURN jsonb_build_object('success', true, 'banners', v_banners);
  END IF;

  IF p_action = 'banners:save' THEN
    IF v_role <> 'admin' THEN RAISE EXCEPTION 'Akses ditolak.'; END IF;
    v_bid := NULLIF(p_payload->>'id', '')::bigint;
    IF v_bid IS NOT NULL THEN
      UPDATE public.banners
      SET
        title = COALESCE(NULLIF(p_payload->>'title', ''), title),
        subtitle = COALESCE(p_payload->>'subtitle', subtitle),
        image_url = COALESCE(NULLIF(p_payload->>'image_url', ''), image_url),
        cta_text = COALESCE(NULLIF(p_payload->>'cta_text', ''), cta_text),
        target_action = COALESCE(NULLIF(p_payload->>'target_action', ''), target_action),
        placement = COALESCE(NULLIF(p_payload->>'placement', ''), placement),
        is_active = CASE WHEN p_payload ? 'is_active' THEN COALESCE((p_payload->>'is_active')::boolean, is_active) ELSE is_active END
      WHERE id = v_bid;
    ELSE
      INSERT INTO public.banners (title, subtitle, image_url, cta_text, target_action, placement, is_active)
      VALUES (
        COALESCE(NULLIF(p_payload->>'title', ''), 'Kurasi Preloved Unggulan'),
        COALESCE(p_payload->>'subtitle', ''),
        COALESCE(NULLIF(p_payload->>'image_url', ''), 'https://images.unsplash.com/photo-1526170375885-4d8ecf77b99f?auto=format&fit=crop&w=1200&h=600&q=80'),
        COALESCE(NULLIF(p_payload->>'cta_text', ''), 'Jelajahi Sekarang'),
        COALESCE(NULLIF(p_payload->>'target_action', ''), 'category:Pakaian'),
        COALESCE(NULLIF(p_payload->>'placement', ''), 'home'),
        true
      ) RETURNING id INTO v_bid;
    END IF;
    RETURN jsonb_build_object('success', true, 'message', 'Banner berhasil disimpan.');
  END IF;

  IF p_action = 'banners:toggle' THEN
    IF v_role <> 'admin' THEN RAISE EXCEPTION 'Akses ditolak.'; END IF;
    UPDATE public.banners SET is_active = NOT is_active WHERE id = (p_payload->>'id')::bigint;
    RETURN jsonb_build_object('success', true, 'message', 'Status banner berhasil diubah.');
  END IF;

  IF p_action = 'banners:delete' THEN
    IF v_role <> 'admin' THEN RAISE EXCEPTION 'Akses ditolak.'; END IF;
    UPDATE public.banners SET is_deleted = true, is_active = false WHERE id = (p_payload->>'id')::bigint;
    RETURN jsonb_build_object('success', true, 'message', 'Banner berhasil dihapus.');
  END IF;

  IF p_action = 'favorites:list' THEN
    IF v_uid IS NULL OR v_role = 'admin' THEN
      RETURN jsonb_build_object('success', true, 'favorites', '[]'::jsonb);
    END IF;
    SELECT COALESCE(jsonb_agg(
      jsonb_build_object(
        'id', p.id, 'vendor_id', p.vendor_id, 'name', p.name, 'category', p.category,
        'condition_desc', p.condition_desc, 'price', p.price::float8, 'stock_quantity', p.stock_quantity,
        'status', p.status::text, 'store_name', v.store_name,
        'primary_image', COALESCE((SELECT pi.image_path FROM public.product_images pi WHERE pi.product_id = p.id AND pi.is_active = true ORDER BY pi.is_primary DESC, pi.sort_order ASC LIMIT 1), 'assets/images/denim-jacket.svg')
      ) ORDER BY f.id DESC
    ), '[]'::jsonb) INTO v_favs
    FROM public.favorites f
    JOIN public.products p ON p.id = f.product_id
    JOIN public.vendors v ON v.id = p.vendor_id
    WHERE f.buyer_user_id = v_uid AND f.is_active = true;
    RETURN jsonb_build_object('success', true, 'favorites', v_favs);
  END IF;

  IF p_action = 'favorites:toggle' THEN
    IF v_uid IS NULL THEN RAISE EXCEPTION 'Silakan masuk terlebih dahulu.'; END IF;
    IF v_role = 'admin' THEN RAISE EXCEPTION 'Akun Admin tidak diizinkan menyimpan barang favorit.'; END IF;
    v_pid := (p_payload->>'product_id')::bigint;
    INSERT INTO public.favorites (buyer_user_id, product_id, is_active)
    VALUES (v_uid, v_pid, true)
    ON CONFLICT (buyer_user_id, product_id)
    DO UPDATE SET is_active = NOT public.favorites.is_active
    RETURNING is_active INTO v_is_fav;
    RETURN jsonb_build_object('success', true, 'is_favorite', v_is_fav, 'message', CASE WHEN v_is_fav THEN 'Disimpan ke favorit.' ELSE 'Dihapus dari favorit.' END);
  END IF;

  IF p_action = 'notifications:list' THEN
    IF v_uid IS NULL THEN
      RETURN jsonb_build_object('success', true, 'notifications', '[]'::jsonb, 'unread_count', 0);
    END IF;
    SELECT
      COALESCE(jsonb_agg(jsonb_build_object(
        'id', n.id, 'type', n.type, 'title', n.title, 'body', n.body,
        'target_type', n.target_type, 'target_id', n.target_id,
        'is_read', CASE WHEN n.is_read THEN 1 ELSE 0 END, 'created_at', n.created_at
      ) ORDER BY n.id DESC), '[]'::jsonb),
      COALESCE(COUNT(*) FILTER (WHERE NOT n.is_read), 0)::int
    INTO v_notifs, v_unread
    FROM public.notifications n WHERE n.user_id = v_uid;
    RETURN jsonb_build_object('success', true, 'notifications', v_notifs, 'unread_count', v_unread);
  END IF;

  RAISE EXCEPTION 'Aksi catalog tidak dikenal: %', p_action;
END;
$function$
;

GRANT EXECUTE ON FUNCTION public.rpc_catalog_action(text, text, jsonb, jsonb) TO anon, authenticated, service_role;

CREATE OR REPLACE FUNCTION public.rpc_admin_action(p_action text, p_token text DEFAULT NULL::text, p_payload jsonb DEFAULT '{}'::jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public', 'extensions'
AS $function$
DECLARE
  v_session JSONB;
  v_role TEXT;
  v_buyers INT;
  v_vendors INT;
  v_prods INT;
  v_orders INT;
  v_gmv NUMERIC(14,2);
  v_comm NUMERIC(14,2);
  v_cfg RECORD;
  v_vendors_json JSONB;
  v_users_json JSONB;
  v_vid BIGINT;
  v_target_uid BIGINT;
  v_target_user RECORD;
  v_status TEXT;
  v_reason TEXT;
  v_new_pwd TEXT;
  v_auto_days INT;
  v_ret_days INT;
  v_img_url TEXT;
  v_wurl TEXT;
  v_wsec TEXT;
  v_tmode TEXT;
  v_tlimit INT;
BEGIN
  v_session := public.get_session_user(p_token);
  v_role := v_session->>'role';

  IF v_session IS NULL OR v_role <> 'admin' THEN
    RAISE EXCEPTION 'Akses ditolak.';
  END IF;

  IF p_action = 'overview' THEN
    SELECT COUNT(*)::int INTO v_buyers FROM public.users WHERE role = 'buyer' AND deleted_at IS NULL;
    SELECT COUNT(*)::int INTO v_vendors FROM public.vendors v JOIN public.users u ON u.id = v.owner_user_id WHERE u.deleted_at IS NULL;
    SELECT COUNT(*)::int INTO v_prods FROM public.products WHERE status = 'aktif' AND is_active = true;
    SELECT COUNT(*)::int INTO v_orders FROM public.orders;
    SELECT COALESCE(SUM(subtotal), 0), COALESCE(SUM(commission_amount), 0)
    INTO v_gmv, v_comm
    FROM public.orders WHERE payment_status = 'diterima' AND order_status <> 'dibatalkan';
    SELECT * INTO v_cfg FROM public.marketplace_config WHERE id = 1;

    RETURN jsonb_build_object(
      'success', true,
      'kpi', jsonb_build_object(
        'total_buyers', v_buyers,
        'total_vendors', v_vendors,
        'active_products', v_prods,
        'total_orders', v_orders,
        'total_gmv', v_gmv::float8,
        'total_commission', v_comm::float8,
        'commission_rate', COALESCE(v_cfg.commission_value, 5.0)::float8,
        'auto_complete_days', COALESCE(v_cfg.auto_complete_days, 2),
        'return_window_days', COALESCE(v_cfg.return_window_days, 2),
        'login_showcase_image', COALESCE(v_cfg.login_showcase_image, 'mascot:rotate'),
        'trending_stores_mode', COALESCE(NULLIF(v_cfg.trending_stores_mode, ''), 'random'),
        'trending_stores_limit', COALESCE(v_cfg.trending_stores_limit, 4),
        'otp_webhook_configured', EXISTS(SELECT 1 FROM public.private_system_secrets WHERE key = 'gas_otp_webhook_url' AND btrim(value) <> ''),
        'otp_webhook_url', COALESCE((SELECT value FROM public.private_system_secrets WHERE key = 'gas_otp_webhook_url'), '')
      )
    );
  END IF;

  IF p_action = 'update_trending_stores_config' THEN
    v_tmode := lower(btrim(COALESCE(p_payload->>'trending_stores_mode', 'random')));
    IF v_tmode NOT IN ('manual', 'random') THEN
      v_tmode := 'random';
    END IF;
    v_tlimit := LEAST(12, GREATEST(1, COALESCE(NULLIF(p_payload->>'trending_stores_limit', '')::int, 4)));

    UPDATE public.marketplace_config
    SET
      trending_stores_mode = v_tmode,
      trending_stores_limit = v_tlimit,
      updated_at = now()
    WHERE id = 1;

    RETURN jsonb_build_object(
      'success', true,
      'trending_stores_mode', v_tmode,
      'trending_stores_limit', v_tlimit,
      'message', CASE
        WHEN v_tmode = 'manual' THEN 'Mode Toko Populer diatur ke Pilihan Manual Admin.'
        ELSE 'Mode Toko Populer diatur ke Acak Otomatis (Random) hingga ' || v_tlimit || ' toko.'
      END
    );
  END IF;

  IF p_action = 'update_vendor_trending' THEN
    v_vid := COALESCE(NULLIF(p_payload->>'vendor_id', '')::bigint, 0);
    IF v_vid <= 0 THEN
      RAISE EXCEPTION 'Toko tidak ditemukan.';
    END IF;

    UPDATE public.vendors
    SET
      is_featured = CASE WHEN p_payload ? 'is_featured' THEN COALESCE((p_payload->>'is_featured')::boolean, is_featured) ELSE is_featured END,
      featured_order = CASE WHEN p_payload ? 'featured_order' THEN GREATEST(0, COALESCE(NULLIF(p_payload->>'featured_order', '')::int, featured_order)) ELSE featured_order END,
      cover_image_url = CASE WHEN p_payload ? 'cover_image_url' THEN COALESCE(btrim(p_payload->>'cover_image_url'), '') ELSE cover_image_url END,
      updated_at = now()
    WHERE id = v_vid;

    IF NOT FOUND THEN
      RAISE EXCEPTION 'Toko tidak ditemukan.';
    END IF;

    RETURN jsonb_build_object(
      'success', true,
      'message', 'Pengaturan banner & kurasi Toko Populer berhasil disimpan.'
    );
  END IF;

  IF p_action = 'update_otp_webhook' THEN
    v_wurl := btrim(COALESCE(p_payload->>'webhook_url', ''));
    v_wsec := btrim(COALESCE(p_payload->>'webhook_secret', ''));

    IF v_wurl <> '' AND v_wurl !~ '^https://script\.google\.com/macros/s/' THEN
      RAISE EXCEPTION 'URL Webhook harus berupa Web App Google Apps Script (https://script.google.com/macros/s/...).';
    END IF;

    INSERT INTO public.private_system_secrets (key, value, updated_at)
    VALUES ('gas_otp_webhook_url', v_wurl, now())
    ON CONFLICT (key) DO UPDATE SET value = EXCLUDED.value, updated_at = now();

    IF v_wsec <> '' THEN
      INSERT INTO public.private_system_secrets (key, value, updated_at)
      VALUES ('gas_otp_webhook_secret', v_wsec, now())
      ON CONFLICT (key) DO UPDATE SET value = EXCLUDED.value, updated_at = now();
    END IF;

    RETURN jsonb_build_object(
      'success', true,
      'otp_webhook_configured', (v_wurl <> ''),
      'message', CASE
        WHEN v_wurl = '' THEN 'Pengiriman OTP Gmail dinonaktifkan. Mode Kode Pemulihan tetap aktif.'
        ELSE 'Webhook OTP Gmail (Google Apps Script) berhasil disimpan dan aktif.'
      END
    );
  END IF;

  IF p_action = 'vendors' THEN
    SELECT COALESCE(jsonb_agg(jsonb_build_object(
      'id', v.id,
      'owner_user_id', v.owner_user_id,
      'store_name', v.store_name,
      'specialty', COALESCE(v.specialty, ''),
      'city', COALESCE(v.city, ''),
      'description', COALESCE(v.description, ''),
      'whatsapp_number', COALESCE(v.whatsapp_number, ''),
      'cover_image_url', COALESCE(v.cover_image_url, ''),
      'is_featured', COALESCE(v.is_featured, false),
      'featured_order', COALESCE(v.featured_order, 0),
      'status', v.status::text,
      'created_at', v.created_at,
      'owner_name', COALESCE(u.name, ''),
      'owner_email', COALESCE(u.email, ''),
      'total_products', COALESCE((SELECT COUNT(*)::int FROM public.products p WHERE p.vendor_id = v.id AND p.is_active = true), 0),
      'total_orders', COALESCE((SELECT COUNT(*)::int FROM public.orders o WHERE o.vendor_id = v.id), 0)
    ) ORDER BY v.featured_order ASC, v.id ASC), '[]'::jsonb)
    INTO v_vendors_json
    FROM public.vendors v
    JOIN public.users u ON u.id = v.owner_user_id
    WHERE u.deleted_at IS NULL;

    RETURN jsonb_build_object('success', true, 'vendors', v_vendors_json);
  END IF;

  IF p_action = 'users' THEN
    SELECT COALESCE(jsonb_agg(jsonb_build_object(
      'id', u.id,
      'name', u.name,
      'email', u.email,
      'phone', COALESCE(u.phone, ''),
      'role', u.role::text,
      'status', u.status::text,
      'city', COALESCE(u.city, ''),
      'ban_reason', COALESCE(u.ban_reason, ''),
      'vendor_id', v.id,
      'store_name', COALESCE(v.store_name, ''),
      'vendor_status', CASE WHEN v.id IS NOT NULL THEN v.status::text ELSE NULL END,
      'total_orders', CASE
        WHEN u.role = 'vendor' AND v.id IS NOT NULL THEN (SELECT COUNT(*)::int FROM public.orders o WHERE o.vendor_id = v.id)
        ELSE (SELECT COUNT(*)::int FROM public.orders o WHERE o.buyer_user_id = u.id)
      END,
      'created_at', u.created_at
    ) ORDER BY u.id ASC), '[]'::jsonb)
    INTO v_users_json
    FROM public.users u
    LEFT JOIN public.vendors v ON v.owner_user_id = u.id
    WHERE u.role <> 'admin' AND u.deleted_at IS NULL;

    RETURN jsonb_build_object('success', true, 'users', v_users_json);
  END IF;

  IF p_action = 'update_user_status' THEN
    v_target_uid := COALESCE(NULLIF(p_payload->>'user_id', '')::bigint, 0);
    v_status := lower(btrim(COALESCE(p_payload->>'status', '')));
    v_reason := NULLIF(btrim(COALESCE(p_payload->>'reason', '')), '');

    IF v_status NOT IN ('active', 'suspended') THEN
      RAISE EXCEPTION 'Status pengguna tidak valid.';
    END IF;

    SELECT * INTO v_target_user FROM public.users WHERE id = v_target_uid FOR UPDATE;
    IF NOT FOUND OR v_target_user.deleted_at IS NOT NULL THEN
      RAISE EXCEPTION 'Akun pengguna tidak ditemukan.';
    END IF;
    IF v_target_user.role = 'admin' THEN
      RAISE EXCEPTION 'Akun administrator tidak dapat ditangguhkan.';
    END IF;

    UPDATE public.users
    SET
      status = v_status::public.user_status,
      ban_reason = CASE WHEN v_status = 'suspended' THEN COALESCE(v_reason, 'Ditangguhkan oleh administrator.') ELSE NULL END,
      updated_at = now()
    WHERE id = v_target_uid;

    IF v_status = 'suspended' THEN
      UPDATE public.user_sessions
      SET expires_at = now() - interval '1 second'
      WHERE user_id = v_target_uid;

      IF v_target_user.role = 'vendor' THEN
        UPDATE public.vendors
        SET status = 'ditangguhkan', updated_at = now()
        WHERE owner_user_id = v_target_uid;
      END IF;
    ELSE
      IF v_target_user.role = 'vendor' THEN
        UPDATE public.vendors
        SET status = 'aktif', updated_at = now()
        WHERE owner_user_id = v_target_uid AND status = 'ditangguhkan';
      END IF;
    END IF;

    RETURN jsonb_build_object(
      'success', true,
      'message', CASE
        WHEN v_status = 'suspended' THEN 'Akun "' || v_target_user.name || '" berhasil ditangguhkan (ban) dan seluruh sesinya diputus.'
        ELSE 'Akun "' || v_target_user.name || '" berhasil diaktifkan kembali.'
      END
    );
  END IF;

  IF p_action = 'reset_user_password' THEN
    v_target_uid := COALESCE(NULLIF(p_payload->>'user_id', '')::bigint, 0);
    v_new_pwd := btrim(COALESCE(p_payload->>'new_password', ''));

    SELECT * INTO v_target_user FROM public.users WHERE id = v_target_uid FOR UPDATE;
    IF NOT FOUND OR v_target_user.deleted_at IS NOT NULL THEN
      RAISE EXCEPTION 'Akun pengguna tidak ditemukan.';
    END IF;
    IF v_target_user.role = 'admin' THEN
      RAISE EXCEPTION 'Kata sandi akun administrator tidak dapat direset lewat menu ini.';
    END IF;
    IF length(v_new_pwd) < 6 THEN
      RAISE EXCEPTION 'Kata sandi baru minimal 6 karakter.';
    END IF;

    UPDATE public.users
    SET
      password_hash = extensions.crypt(v_new_pwd, extensions.gen_salt('bf')),
      updated_at = now()
    WHERE id = v_target_uid;

    UPDATE public.user_sessions
    SET expires_at = now() - interval '1 second'
    WHERE user_id = v_target_uid;

    UPDATE public.auth_rate_limits
    SET attempt_count = 0, locked_until = NULL, updated_at = now()
    WHERE identifier = lower(v_target_user.email);

    RETURN jsonb_build_object(
      'success', true,
      'message', format('Kata sandi akun "%s" berhasil diatur ulang dan seluruh sesi lama telah diputus.', v_target_user.name)
    );
  END IF;

  IF p_action = 'update_vendor_status' THEN
    v_vid := COALESCE(NULLIF(p_payload->>'vendor_id', '')::bigint, 0);
    v_status := lower(btrim(COALESCE(p_payload->>'status', 'aktif')));
    UPDATE public.vendors
    SET status = v_status::public.vendor_status, updated_at = now()
    WHERE id = v_vid;
    RETURN jsonb_build_object('success', true, 'message', 'Status toko diubah menjadi ' || v_status || '.');
  END IF;

  IF p_action = 'update_commission' THEN
    UPDATE public.marketplace_config
    SET commission_value = COALESCE(NULLIF(p_payload->>'commission_value', '')::numeric, 5.0), updated_at = now()
    WHERE id = 1;
    RETURN jsonb_build_object('success', true, 'message', 'Tarif komisi diubah menjadi ' || (p_payload->>'commission_value') || '%.');
  END IF;

  IF p_action = 'update_order_rules' THEN
    v_auto_days := GREATEST(1, COALESCE(NULLIF(p_payload->>'auto_complete_days', '')::int, 2));
    v_ret_days := GREATEST(1, COALESCE(NULLIF(p_payload->>'return_window_days', '')::int, 2));
    UPDATE public.marketplace_config
    SET auto_complete_days = v_auto_days, return_window_days = v_ret_days, updated_at = now()
    WHERE id = 1;

    RETURN jsonb_build_object(
      'success', true,
      'message', 'Kebijakan pesanan berhasil disimpan: Otomatis selesai dalam ' || v_auto_days || ' hari, masa garansi retur ' || v_ret_days || ' hari.',
      'order_rules', jsonb_build_object(
        'auto_complete_days', v_auto_days,
        'return_window_days', v_ret_days
      )
    );
  END IF;

  IF p_action = 'update_login_image' THEN
    v_img_url := btrim(COALESCE(p_payload->>'login_showcase_image', ''));
    IF v_img_url = '' THEN
      RAISE EXCEPTION 'URL foto showcase tidak boleh kosong.';
    END IF;
    UPDATE public.marketplace_config
    SET login_showcase_image = v_img_url, updated_at = now()
    WHERE id = 1;
    RETURN jsonb_build_object(
      'success', true,
      'message', 'Foto showcase halaman login berhasil diperbarui.',
      'login_showcase_image', v_img_url
    );
  END IF;

  IF p_action = 'backup_export' THEN
    RETURN jsonb_build_object(
      'success', true,
      'exported_at', now(),
      'app', 'Prelovedia',
      'tables', jsonb_build_object(
        'marketplace_config', COALESCE((SELECT jsonb_agg(to_jsonb(t) ORDER BY t.id) FROM public.marketplace_config t), '[]'::jsonb),
        'users', COALESCE((SELECT jsonb_agg(to_jsonb(t) - 'password_hash' - 'recovery_code_hash' ORDER BY t.id) FROM public.users t), '[]'::jsonb),
        'vendors', COALESCE((SELECT jsonb_agg(to_jsonb(t) ORDER BY t.id) FROM public.vendors t), '[]'::jsonb),
        'vendor_payment_methods', COALESCE((SELECT jsonb_agg(to_jsonb(t) ORDER BY t.id) FROM public.vendor_payment_methods t), '[]'::jsonb),
        'products', COALESCE((SELECT jsonb_agg(to_jsonb(t) ORDER BY t.id) FROM public.products t), '[]'::jsonb),
        'product_images', COALESCE((SELECT jsonb_agg(to_jsonb(t) ORDER BY t.id) FROM public.product_images t), '[]'::jsonb),
        'orders', COALESCE((SELECT jsonb_agg(to_jsonb(t) ORDER BY t.id) FROM public.orders t), '[]'::jsonb),
        'order_items', COALESCE((SELECT jsonb_agg(to_jsonb(t) ORDER BY t.id) FROM public.order_items t), '[]'::jsonb),
        'payment_submissions', COALESCE((SELECT jsonb_agg(to_jsonb(t) ORDER BY t.id) FROM public.payment_submissions t), '[]'::jsonb),
        'stock_movements', COALESCE((SELECT jsonb_agg(to_jsonb(t) ORDER BY t.id) FROM public.stock_movements t), '[]'::jsonb),
        -- Tabel akuntansi privat vendor (accounts, journal_entries, journal_lines) dikecualikan demi Privacy Gate UMKM.
        'reviews', COALESCE((SELECT jsonb_agg(to_jsonb(t) ORDER BY t.id) FROM public.reviews t), '[]'::jsonb),
        'banners', COALESCE((SELECT jsonb_agg(to_jsonb(t) ORDER BY t.id) FROM public.banners t), '[]'::jsonb),
        'vendor_withdrawals', COALESCE((SELECT jsonb_agg(to_jsonb(t) ORDER BY t.id) FROM public.vendor_withdrawals t), '[]'::jsonb),
        'platform_accounts', COALESCE((SELECT jsonb_agg(to_jsonb(t) ORDER BY t.id) FROM public.platform_accounts t), '[]'::jsonb),
        'platform_journal_entries', COALESCE((SELECT jsonb_agg(to_jsonb(t) ORDER BY t.id) FROM public.platform_journal_entries t), '[]'::jsonb),
        'platform_journal_lines', COALESCE((SELECT jsonb_agg(to_jsonb(t) ORDER BY t.id) FROM public.platform_journal_lines t), '[]'::jsonb),
        'favorites', COALESCE((SELECT jsonb_agg(to_jsonb(t) ORDER BY t.id) FROM public.favorites t), '[]'::jsonb),
        'notifications', COALESCE((SELECT jsonb_agg(to_jsonb(t) ORDER BY t.id) FROM public.notifications t), '[]'::jsonb),
        'email_outbox', COALESCE((SELECT jsonb_agg(to_jsonb(t) ORDER BY t.id DESC) FROM (SELECT * FROM public.email_outbox ORDER BY id DESC LIMIT 500) t), '[]'::jsonb)
      ),
      'dr_note', 'Snapshot operasional & audit (tanpa pembukuan privat UMKM dan kredensial). Untuk DR penuh gunakan backup terenkripsi pg_dump.'
    );
  END IF;

  RAISE EXCEPTION 'Aksi admin tidak dikenal: %', p_action;
END;
$function$
;

GRANT EXECUTE ON FUNCTION public.rpc_admin_action(text, text, jsonb) TO anon, authenticated, service_role;

