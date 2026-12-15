-- Live audit fixes (2026-12-15):
-- 1. Exclude dibatalkan/retur orders from vendor escrow_held_total wallet counter
-- 2. Sync email_outbox queued rows with net._http_response inside get_email_settings
-- 3. Sort stock_movements by created_at DESC, id DESC
-- 4. Preserve payment_status when cancelling an escrow-held order awaiting refund
-- 5. Support optional verified return proof image path in rpc_orders_action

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
  v_qris_url TEXT;
  v_proof_url TEXT;
  v_v_kas_acc BIGINT;
  v_v_piutang_acc BIGINT;
  v_v_jrn_id BIGINT;
  v_pending_wd_cnt INT;
  v_limit INT;
  v_offset INT;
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
        'escrow_held_total', COALESCE((SELECT SUM(vendor_net_amount) FROM public.orders WHERE vendor_id = v_vendor_id AND escrow_status = 'held' AND order_status::text NOT IN ('dibatalkan', 'retur')), 0)::float8,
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
    SELECT * INTO v_vendor FROM public.vendors WHERE id = v_vendor_id FOR UPDATE;
    IF v_vendor.status = 'ditangguhkan' THEN
      RETURN jsonb_build_object('success', false, 'message', 'Toko Anda sedang ditangguhkan sehingga tidak dapat mengubah rekening pencairan.');
    END IF;
    v_qris_url := btrim(COALESCE(p_payload->>'qris_image_url', ''));
    IF v_qris_url <> ''
       AND v_qris_url !~ '^assets/[A-Za-z0-9._/\-]+$'
       AND v_qris_url !~* ('^https://[a-z0-9-]+\.supabase\.co/storage/v1/object/authenticated/vendor-qris/v_' || v_vendor_id::text || '/[a-z0-9_-]+/[0-9]+_[a-f0-9]+\.(jpg|jpeg|png|webp|gif)$') THEN
      RETURN jsonb_build_object('success', false, 'message', 'Gambar QRIS wajib diunggah melalui layanan resmi Prelovedia milik toko Anda.');
    END IF;
    UPDATE public.vendors
    SET payout_method_type = COALESCE(NULLIF(lower(btrim(p_payload->>'payout_method_type')), ''), 'bank'),
        payout_bank_name = btrim(COALESCE(p_payload->>'bank_name', '')),
        payout_account_number = btrim(COALESCE(p_payload->>'account_number', '')),
        payout_account_holder = btrim(COALESCE(p_payload->>'account_holder', '')),
        payout_qris_url = CASE
          WHEN p_payload ? 'qris_image_url' THEN NULLIF(v_qris_url, '')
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
    IF v_vendor.status = 'ditangguhkan' THEN
      RETURN jsonb_build_object('success', false, 'message', 'Toko Anda sedang ditangguhkan oleh administrator. Hubungi Admin terkait saldo dompet.');
    END IF;

    SELECT COUNT(*)::int INTO v_pending_wd_cnt
    FROM public.vendor_withdrawals
    WHERE vendor_id = v_vendor_id AND status = 'pending';

    IF v_pending_wd_cnt >= 2 THEN
      RETURN jsonb_build_object('success', false, 'message', 'Anda sudah memiliki 2 pengajuan withdraw yang sedang menunggu proses transfer Admin.');
    END IF;

    v_amt := trunc(COALESCE(NULLIF(p_payload->>'amount', '')::numeric, 0));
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
    IF COALESCE(NULLIF(p_payload->>'commission_threshold', '')::numeric, 0) < 0
       OR COALESCE(NULLIF(p_payload->>'commission_flat_fee', '')::numeric, 0) < 0
       OR COALESCE(NULLIF(p_payload->>'min_withdraw_amount', '')::numeric, 0) < 0 THEN
      RETURN jsonb_build_object('success', false, 'message', 'Nominal komisi dan batas withdraw tidak boleh negatif.');
    END IF;
    IF NULLIF(p_payload->>'commission_rate', '') IS NOT NULL
       AND ((p_payload->>'commission_rate')::numeric < 0 OR (p_payload->>'commission_rate')::numeric > 50) THEN
      RETURN jsonb_build_object('success', false, 'message', 'Persentase komisi harus antara 0% sampai 50%.');
    END IF;
    IF NULLIF(p_payload->>'commission_cap', '') IS NOT NULL
       AND ((p_payload->>'commission_cap')::numeric < 0 OR ((p_payload->>'commission_cap')::numeric > 0 AND (p_payload->>'commission_cap')::numeric < 1000)) THEN
      RETURN jsonb_build_object('success', false, 'message', 'Batas maksimal komisi (cap) harus 0 (tanpa batas) atau minimal Rp 1.000.');
    END IF;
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

    PERFORM public.internal_log_admin_action(v_uid, 'update_platform_settings', 'marketplace_config', '1', p_payload);
    RETURN jsonb_build_object('success', true, 'message', 'Pengaturan komisi & rekening Escrow berhasil diperbarui.');
  END IF;

  IF p_action = 'admin_list_orders' THEN
    PERFORM public.expire_unpaid_orders();
    v_limit := LEAST(500, GREATEST(1, COALESCE(NULLIF(p_payload->>'limit', '')::int, 300)));
    v_offset := GREATEST(0, COALESCE(NULLIF(p_payload->>'offset', '')::int, 0));

    RETURN jsonb_build_object(
      'success', true,
      'counts', jsonb_build_object(
        'all', (SELECT COUNT(*) FROM public.orders),
        'waiting_approval', (SELECT COUNT(*) FROM public.orders WHERE payment_status::text = 'menunggu_verifikasi'),
        'return_pending', (SELECT COUNT(*) FROM public.orders WHERE order_status::text = 'mengajukan_retur'),
        'ongoing', (SELECT COUNT(*) FROM public.orders WHERE order_status::text IN ('diproses', 'dikirim', 'menunggu_pembayaran', 'menunggu_konfirmasi', 'mengajukan_retur')),
        'completed', (SELECT COUNT(*) FROM public.orders WHERE order_status::text = 'selesai'),
        'cancelled', (SELECT COUNT(*) FROM public.orders WHERE order_status::text IN ('dibatalkan', 'retur'))
      ),
      'orders', COALESCE((
        WITH paged AS (
          SELECT o.*, u.name AS buyer_name, u.email AS buyer_email, v.store_name
          FROM public.orders o
          JOIN public.users u ON u.id = o.buyer_user_id
          JOIN public.vendors v ON v.id = o.vendor_id
          ORDER BY o.id DESC
          LIMIT v_limit OFFSET v_offset
        )
        SELECT jsonb_agg(jsonb_build_object(
          'id', o.id, 'order_number', o.order_number,
          'buyer_name', o.buyer_name, 'buyer_email', o.buyer_email,
          'recipient_name', o.recipient_name, 'recipient_phone', o.recipient_phone,
          'shipping_address', o.shipping_address, 'store_name', o.store_name, 'vendor_id', o.vendor_id,
          'subtotal', o.subtotal::float8, 'total', o.total::float8,
          'commission_type', COALESCE(o.commission_type, 'percent'),
          'commission_rate', o.commission_rate_snapshot::float8,
          'commission_amount', o.commission_amount::float8,
          'vendor_net_amount', COALESCE(o.vendor_net_amount, GREATEST(0, o.total - o.commission_amount))::float8,
          'order_status', o.order_status::text, 'payment_status', o.payment_status::text,
          'escrow_status', o.escrow_status,
          'courier_name', COALESCE(o.courier_name, ''), 'tracking_number', COALESCE(o.tracking_number, ''),
          'payment_reject_reason', COALESCE(o.payment_reject_reason, ''),
          'cancellation_reason', COALESCE(o.cancellation_reason, ''),
          'rejection_reason', COALESCE(o.rejection_reason, ''),
          'return_request', o.return_request,
          'refunded_at', o.refunded_at,
          'refund_reference', COALESCE(o.refund_reference, ''),
          'refund_note', COALESCE(o.refund_note, ''),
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
        FROM paged o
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

      PERFORM public.internal_log_admin_action(v_uid, 'approve_payment', 'order', v_order.id::text, jsonb_build_object('order_number', v_order.order_number, 'amount', v_order.total));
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

      PERFORM public.internal_log_admin_action(v_uid, 'reject_payment', 'order', v_order.id::text, jsonb_build_object('order_number', v_order.order_number, 'reason', COALESCE(p_payload->>'reason', '')));
      RETURN jsonb_build_object('success', true, 'message', 'Pembayaran ditolak. Pembeli dapat mengunggah ulang bukti transfer.');
    END IF;
    RETURN jsonb_build_object('success', false, 'message', 'Keputusan tidak valid.');
  END IF;

  IF p_action = 'admin_confirm_refund' THEN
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
      format('Pengembalian dana untuk pesanan #%s sebesar Rp %s telah dikonfirmasi oleh Admin Prelovedia (Ref: %s).', v_order.order_number, to_char(v_order.total, 'FM999G999G999'), COALESCE(NULLIF(btrim(p_payload->>'refund_reference'), ''), '-')),
      'order',
      v_order.id
    );

    PERFORM public.internal_log_admin_action(v_uid, 'confirm_refund', 'order', v_order.id::text, jsonb_build_object('order_number', v_order.order_number, 'amount', v_order.total, 'refund_reference', COALESCE(p_payload->>'refund_reference', '')));
    RETURN jsonb_build_object('success', true, 'message', 'Refund pembeli berhasil dikonfirmasi dan dicatat di Mini ERP Admin.');
  END IF;

  IF p_action = 'admin_list_withdrawals' THEN
    v_limit := LEAST(500, GREATEST(1, COALESCE(NULLIF(p_payload->>'limit', '')::int, 300)));
    v_offset := GREATEST(0, COALESCE(NULLIF(p_payload->>'offset', '')::int, 0));

    RETURN jsonb_build_object(
      'success', true,
      'withdrawals', COALESCE((
        WITH paged_wd AS (
          SELECT w.*, v.store_name, v.whatsapp_number, u.name AS owner_name
          FROM public.vendor_withdrawals w
          JOIN public.vendors v ON v.id = w.vendor_id
          JOIN public.users u ON u.id = v.owner_user_id
          ORDER BY CASE WHEN w.status = 'pending' THEN 0 ELSE 1 END, w.id DESC
          LIMIT v_limit OFFSET v_offset
        )
        SELECT jsonb_agg(jsonb_build_object(
          'id', w.id, 'vendor_id', w.vendor_id, 'store_name', w.store_name, 'owner_name', w.owner_name, 'vendor_whatsapp', COALESCE(w.whatsapp_number, ''),
          'payout_method_type', COALESCE(w.payout_method_type, 'bank'),
          'qris_image_url', COALESCE(w.qris_image_url, ''),
          'transfer_proof_url', COALESCE(w.transfer_proof_url, ''),
          'amount', w.amount::float8, 'bank_name', w.bank_name, 'account_number', w.account_number,
          'account_holder', w.account_holder, 'status', w.status,
          'transfer_ref', COALESCE(w.transfer_ref, ''), 'admin_note', COALESCE(w.admin_note, ''),
          'requested_at', w.requested_at, 'processed_at', w.processed_at
        ) ORDER BY CASE WHEN w.status = 'pending' THEN 0 ELSE 1 END, w.id DESC)
        FROM paged_wd w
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
      IF v_proof_url <> ''
         AND v_proof_url !~ '^assets/[A-Za-z0-9._/\-]+$'
         AND v_proof_url !~* ('^https://[a-z0-9-]+\.supabase\.co/storage/v1/object/authenticated/payment-proofs/(?:admin|u_' || v_uid::text || ')/[a-z0-9_-]+/[0-9]+_[a-f0-9]+\.(jpg|jpeg|png|webp|gif)$') THEN
        RETURN jsonb_build_object('success', false, 'message', 'Bukti transfer wajib diunggah melalui layanan resmi Prelovedia.');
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

      PERFORM public.internal_log_admin_action(v_uid, 'process_withdraw_paid', 'withdrawal', v_wd.id::text, jsonb_build_object('vendor_id', v_wd.vendor_id, 'amount', v_wd.amount, 'transfer_ref', COALESCE(p_payload->>'transfer_ref', '')));
      RETURN jsonb_build_object('success', true, 'message', 'Withdraw ditandai sudah ditransfer dan dicatat otomatis di Mini ERP Admin & Vendor.');
    ELSIF (p_payload->>'decision') = 'reject' THEN
      UPDATE public.vendor_withdrawals
      SET status = 'rejected', admin_note = btrim(COALESCE(p_payload->>'admin_note', 'Ditolak Admin')),
          processed_at = now(), processed_by = v_uid
      WHERE id = v_wd.id;

      UPDATE public.vendors SET wallet_balance = wallet_balance + v_wd.amount, updated_at = now() WHERE id = v_wd.vendor_id;
      PERFORM public.internal_log_admin_action(v_uid, 'process_withdraw_reject', 'withdrawal', v_wd.id::text, jsonb_build_object('vendor_id', v_wd.vendor_id, 'amount', v_wd.amount, 'reason', COALESCE(p_payload->>'admin_note', '')));
      RETURN jsonb_build_object('success', true, 'message', 'Withdraw ditolak dan saldo dikembalikan ke dompet vendor.');
    END IF;
    RETURN jsonb_build_object('success', false, 'message', 'Keputusan tidak valid.');
  END IF;

  RETURN jsonb_build_object('success', false, 'message', 'Aksi escrow/admin tidak dikenal.');
END;
$function$
;

CREATE OR REPLACE FUNCTION public.rpc_email_invoice_action(p_action text, p_token text DEFAULT NULL::text, p_payload jsonb DEFAULT '{}'::jsonb)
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

    BEGIN
      UPDATE public.email_outbox eo
      SET
        status = CASE
          WHEN r.status_code BETWEEN 200 AND 299 AND COALESCE(r.error_msg, '') = '' THEN 'sent'
          ELSE 'failed'
        END,
        last_error = CASE
          WHEN r.status_code BETWEEN 200 AND 299 AND COALESCE(r.error_msg, '') = '' THEN NULL
          ELSE left(COALESCE(NULLIF(r.error_msg, ''), 'HTTP ' || COALESCE(r.status_code::text, '?') || ' ' || COALESCE(r.content, '')), 500)
        END,
        updated_at = now()
      FROM net._http_response r
      WHERE eo.status = 'queued'
        AND eo.pg_net_request_id = r.id;
    EXCEPTION WHEN OTHERS THEN
      NULL;
    END;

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
$function$
;

CREATE OR REPLACE FUNCTION public.rpc_vendor_inventory_action(p_action text, p_token text DEFAULT NULL::text, p_params jsonb DEFAULT '{}'::jsonb, p_payload jsonb DEFAULT '{}'::jsonb)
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
  v_vendor RECORD;
  v_auto_days INT;
  v_ret_days INT;
  v_pms JSONB;
  v_status TEXT;
  v_pmid BIGINT;
  v_stocks JSONB;
  v_moves JSONB;
  v_pid BIGINT;
  v_qty INT;
  v_prod RECORD;
  v_new_stock INT;
  v_new_variants JSONB;
  v_var_name TEXT;
  v_var_elem JSONB;
  v_var_cur INT;
  v_var_cost NUMERIC(14,2);
  v_funding TEXT;
  v_auto_jrn BOOLEAN;
  v_wa TEXT;
  v_wa_norm TEXT;
  v_qr_path TEXT;
  v_cover_url TEXT;
  v_limit INT;
BEGIN
  v_session := public.get_session_user(p_token);
  v_uid := NULLIF(v_session->>'id', '')::bigint;
  v_role := v_session->>'role';
  v_vid := NULLIF(v_session->>'vendor_id', '')::bigint;

  IF v_uid IS NULL OR v_role <> 'vendor' OR v_vid IS NULL THEN
    RAISE EXCEPTION 'Akses ditolak: Khusus penjual toko.';
  END IF;

  SELECT COALESCE(auto_complete_days, 2), COALESCE(return_window_days, 2)
  INTO v_auto_days, v_ret_days
  FROM public.marketplace_config WHERE id = 1;

  IF p_action = 'vendor:profile' THEN
    SELECT * INTO v_vendor FROM public.vendors WHERE id = v_vid;
    SELECT COALESCE(jsonb_agg(jsonb_build_object(
      'id', pm.id,
      'vendor_id', pm.vendor_id,
      'type', pm.type::text,
      'display_name', pm.display_name,
      'account_name', pm.account_name,
      'account_number', pm.account_number,
      'instructions', COALESCE(pm.instructions, ''),
      'qr_image_path', pm.qr_image_path,
      'is_active', CASE WHEN pm.is_active THEN 1 ELSE 0 END
    ) ORDER BY pm.id ASC), '[]'::jsonb)
    INTO v_pms
    FROM public.vendor_payment_methods pm
    WHERE pm.vendor_id = v_vid AND pm.is_active = true;

    RETURN jsonb_build_object(
      'success', true,
      'vendor', jsonb_build_object(
        'id', v_vendor.id,
        'owner_user_id', v_vendor.owner_user_id,
        'store_name', v_vendor.store_name,
        'specialty', COALESCE(v_vendor.specialty, ''),
        'city', COALESCE(v_vendor.city, ''),
        'description', COALESCE(v_vendor.description, ''),
        'whatsapp_number', COALESCE(v_vendor.whatsapp_number, ''),
        'cover_image_url', COALESCE(v_vendor.cover_image_url, ''),
        'is_featured', COALESCE(v_vendor.is_featured, false),
        'status', v_vendor.status::text,
        'created_at', v_vendor.created_at
      ),
      'payment_methods', v_pms,
      'order_rules', jsonb_build_object(
        'auto_complete_days', COALESCE(v_auto_days, 2),
        'return_window_days', COALESCE(v_ret_days, 2)
      )
    );
  END IF;

  IF p_action = 'vendor:update_profile' THEN
    SELECT * INTO v_vendor FROM public.vendors WHERE id = v_vid FOR UPDATE;
    IF v_vendor.status = 'ditangguhkan' THEN
      RAISE EXCEPTION 'Toko Anda sedang ditangguhkan oleh administrator. Hubungi admin untuk mengaktifkan kembali.';
    END IF;

    v_status := lower(btrim(COALESCE(p_payload->>'status', v_vendor.status::text)));
    IF v_status NOT IN ('aktif', 'cuti', 'tutup') THEN
      v_status := v_vendor.status::text;
    END IF;

    v_cover_url := btrim(COALESCE(p_payload->>'cover_image_url', ''));
    IF p_payload ? 'cover_image_url' AND v_cover_url <> '' AND (
      v_cover_url ~ '[''"<>]' OR (
        v_cover_url !~ '^assets/images/[A-Za-z0-9._/\-]+$'
        AND v_cover_url !~* '^https://[a-z0-9-]+\.supabase\.co/storage/v1/object/public/(?:cms-banners|product-images)/[^\s"''<>]+$'
        AND v_cover_url !~* '^https://images\.unsplash\.com/[^\s"''<>]+$'
      )
    ) THEN
      RAISE EXCEPTION 'URL foto sampul toko tidak valid.';
    END IF;

    v_wa := btrim(COALESCE(p_payload->>'whatsapp_number', ''));
    IF p_payload ? 'whatsapp_number' AND v_wa <> '' THEN
      v_wa_norm := public.normalize_phone_id(v_wa);
      IF length(v_wa_norm) < 9 OR length(v_wa_norm) > 15 THEN
        RAISE EXCEPTION 'Nomor WhatsApp toko harus terdiri dari 9 sampai 15 digit yang valid.';
      END IF;
      IF EXISTS (SELECT 1 FROM public.vendors v JOIN public.users u ON u.id = v.owner_user_id WHERE u.deleted_at IS NULL AND v.id <> v_vid AND public.normalize_phone_id(v.whatsapp_number) = v_wa_norm)
         OR EXISTS (SELECT 1 FROM public.users WHERE deleted_at IS NULL AND id <> v_uid AND public.normalize_phone_id(phone) = v_wa_norm) THEN
        RAISE EXCEPTION 'Nomor WhatsApp toko sudah digunakan oleh akun lain.';
      END IF;
    END IF;

    UPDATE public.vendors
    SET
      store_name = COALESCE(NULLIF(btrim(p_payload->>'store_name'), ''), store_name),
      description = COALESCE(p_payload->>'description', description),
      whatsapp_number = COALESCE(NULLIF(v_wa, ''), whatsapp_number),
      cover_image_url = CASE
        WHEN p_payload ? 'cover_image_url' THEN v_cover_url
        ELSE cover_image_url
      END,
      status = v_status::public.vendor_status,
      updated_at = now()
    WHERE id = v_vid;

    IF v_wa <> '' THEN
      UPDATE public.users
      SET phone = v_wa, updated_at = now()
      WHERE id = v_uid
        AND (COALESCE(btrim(phone), '') = '' OR public.normalize_phone_id(phone) = public.normalize_phone_id(COALESCE(v_vendor.whatsapp_number, '')));
    END IF;

    RETURN jsonb_build_object('success', true, 'message', 'Profil & banner toko berhasil diperbarui.');
  END IF;

  IF p_action = 'vendor:save_payment_method' THEN
    SELECT * INTO v_vendor FROM public.vendors WHERE id = v_vid FOR UPDATE;
    IF NOT FOUND OR v_vendor.status = 'ditangguhkan' THEN
      RAISE EXCEPTION 'Toko Anda sedang ditangguhkan sehingga tidak dapat mengubah metode pembayaran.';
    END IF;
    v_qr_path := NULLIF(btrim(COALESCE(p_payload->>'qr_image_path', '')), '');
    IF v_qr_path IS NOT NULL
       AND v_qr_path !~ '^assets/[A-Za-z0-9._/\-]+$'
       AND v_qr_path !~* ('^https://[a-z0-9-]+\.supabase\.co/storage/v1/object/authenticated/vendor-qris/v_' || v_vid::text || '/[a-z0-9_-]+/[0-9]+_[a-f0-9]+\.(jpg|jpeg|png|webp|gif)$') THEN
      RAISE EXCEPTION 'Gambar QRIS wajib diunggah melalui layanan resmi Prelovedia milik toko Anda.';
    END IF;
    INSERT INTO public.vendor_payment_methods (
      vendor_id, type, display_name, account_name, account_number, instructions, qr_image_path, is_active
    )
    VALUES (
      v_vid,
      COALESCE(NULLIF(p_payload->>'type', ''), 'bank_transfer')::public.payment_method_type,
      COALESCE(NULLIF(p_payload->>'display_name', ''), 'Rekening Toko'),
      COALESCE(NULLIF(p_payload->>'account_name', ''), 'Pemilik Toko'),
      COALESCE(NULLIF(p_payload->>'account_number', ''), '-'),
      COALESCE(p_payload->>'instructions', ''),
      v_qr_path,
      true
    );
    RETURN jsonb_build_object('success', true, 'message', 'Metode pembayaran berhasil ditambahkan.');
  END IF;

  IF p_action = 'vendor:delete_payment_method' THEN
    SELECT * INTO v_vendor FROM public.vendors WHERE id = v_vid FOR UPDATE;
    IF NOT FOUND OR v_vendor.status = 'ditangguhkan' THEN
      RAISE EXCEPTION 'Toko Anda sedang ditangguhkan.';
    END IF;
    v_pmid := COALESCE(NULLIF(p_payload->>'id', '')::bigint, 0);
    UPDATE public.vendor_payment_methods
    SET is_active = false
    WHERE id = v_pmid AND vendor_id = v_vid;
    RETURN jsonb_build_object('success', true, 'message', 'Metode pembayaran dihapus.');
  END IF;

  IF p_action = 'inventory:stocks' THEN
    SELECT COALESCE(jsonb_agg(jsonb_build_object(
      'id', p.id,
      'vendor_id', p.vendor_id,
      'name', p.name,
      'category', p.category,
      'condition_desc', p.condition_desc,
      'price', p.price::float8,
      'cost_price', COALESCE(p.cost_price, 0)::float8,
      'stock_quantity', p.stock_quantity,
      'has_variants', COALESCE(p.has_variants, false),
      'variant_name', COALESCE(p.variant_name, ''),
      'variants', COALESCE(p.variants, '[]'::jsonb),
      'low_stock_alert', COALESCE(p.low_stock_alert, false),
      'status', p.status::text,
      'image_path', COALESCE((
        SELECT pi.image_path FROM public.product_images pi
        WHERE pi.product_id = p.id AND pi.is_active = true
        ORDER BY pi.is_primary DESC, pi.sort_order ASC LIMIT 1
      ), 'assets/images/denim-jacket.svg'),
      'total_sold', COALESCE((
        SELECT SUM(oi.quantity)::int FROM public.order_items oi
        JOIN public.orders o ON o.id = oi.order_id
        WHERE oi.product_id = p.id AND o.order_status = 'selesai'
      ), 0)
    ) ORDER BY p.id ASC), '[]'::jsonb)
    INTO v_stocks
    FROM public.products p
    WHERE p.vendor_id = v_vid AND p.is_active = true AND p.status <> 'diarsipkan';

    RETURN jsonb_build_object('success', true, 'stocks', v_stocks);
  END IF;

  IF p_action = 'inventory:movements' THEN
    v_limit := LEAST(500, GREATEST(1, COALESCE(NULLIF(p_params->>'limit', '')::int, 200)));
    SELECT COALESCE(jsonb_agg(jsonb_build_object(
      'id', sub.id,
      'vendor_id', sub.vendor_id,
      'product_id', sub.product_id,
      'product_name', sub.product_name,
      'movement_type', sub.movement_type,
      'quantity', sub.quantity,
      'reference_type', sub.reference_type,
      'reference_id', sub.reference_id,
      'reason', sub.reason,
      'created_by', sub.created_by,
      'created_at', sub.created_at
    ) ORDER BY sub.created_at DESC, sub.id DESC), '[]'::jsonb)
    INTO v_moves
    FROM (
      SELECT sm.id, sm.vendor_id, sm.product_id, COALESCE(p.name, 'Produk') AS product_name,
             sm.movement_type::text AS movement_type, sm.quantity, sm.reference_type, sm.reference_id,
             sm.reason, sm.created_by, sm.created_at
      FROM public.stock_movements sm
      LEFT JOIN public.products p ON p.id = sm.product_id
      WHERE sm.vendor_id = v_vid
      ORDER BY sm.created_at DESC, sm.id DESC
      LIMIT v_limit
    ) sub;

    RETURN jsonb_build_object('success', true, 'movements', v_moves);
  END IF;

  IF p_action = 'inventory:adjust_stock' THEN
    SELECT * INTO v_vendor FROM public.vendors WHERE id = v_vid FOR UPDATE;
    IF NOT FOUND OR v_vendor.status = 'ditangguhkan' THEN
      RAISE EXCEPTION 'Toko Anda sedang ditangguhkan sehingga tidak dapat menyesuaikan stok.';
    END IF;

    v_pid := COALESCE(NULLIF(p_payload->>'product_id', '')::bigint, 0);
    v_qty := COALESCE(NULLIF(p_payload->>'quantity', '')::int, 0);
    v_var_name := btrim(COALESCE(p_payload->>'variant_name', ''));
    v_funding := COALESCE(NULLIF(lower(btrim(p_payload->>'funding_source')), ''), 'kas');
    v_auto_jrn := COALESCE((p_payload->>'auto_journal')::boolean, true);

    SELECT * INTO v_prod FROM public.products
    WHERE id = v_pid AND vendor_id = v_vid AND is_active = true
    FOR UPDATE;
    IF NOT FOUND THEN
      RAISE EXCEPTION 'Produk tidak ditemukan.';
    END IF;

    v_new_variants := COALESCE(v_prod.variants, '[]'::jsonb);
    v_var_cost := COALESCE(v_prod.cost_price, 0);

    IF v_prod.has_variants = true AND jsonb_typeof(v_prod.variants) = 'array' AND jsonb_array_length(v_prod.variants) > 0 THEN
      IF v_var_name = '' THEN
        RAISE EXCEPTION 'Produk ini memiliki varian. Pilih varian yang ingin disesuaikan stoknya.';
      END IF;

      SELECT elem INTO v_var_elem
      FROM jsonb_array_elements(v_prod.variants) AS elem
      WHERE btrim(COALESCE(elem->>'name', '')) = v_var_name
      LIMIT 1;
      IF NOT FOUND OR v_var_elem IS NULL THEN
        RAISE EXCEPTION 'Varian "%" tidak ditemukan pada produk "%".', v_var_name, v_prod.name;
      END IF;

      v_var_cur := COALESCE(NULLIF(v_var_elem->>'stock', '')::int, 0);
      IF (v_var_cur + v_qty) < 0 THEN
        RAISE EXCEPTION 'Penyesuaian ditolak: stok varian "%" saat ini % unit.', v_var_name, v_var_cur;
      END IF;
      IF COALESCE(NULLIF(v_var_elem->>'cost_price', '')::numeric, 0) > 0 THEN
        v_var_cost := (v_var_elem->>'cost_price')::numeric;
      END IF;

      SELECT COALESCE(jsonb_agg(
        CASE
          WHEN btrim(COALESCE(elem->>'name', '')) = v_var_name
          THEN jsonb_set(elem, '{stock}', to_jsonb(v_var_cur + v_qty))
          ELSE elem
        END
      ), '[]'::jsonb)
      INTO v_new_variants
      FROM jsonb_array_elements(v_prod.variants) AS elem;

      SELECT COALESCE(SUM(GREATEST(0, COALESCE((ve->>'stock')::int, 0))), 0)::int
      INTO v_new_stock
      FROM jsonb_array_elements(v_new_variants) AS ve;
    ELSE
      IF (v_prod.stock_quantity + v_qty) < 0 THEN
        RAISE EXCEPTION 'Penyesuaian ditolak: stok saat ini % unit, pengurangan % unit akan menghasilkan stok negatif.', v_prod.stock_quantity, ABS(v_qty);
      END IF;
      v_new_stock := v_prod.stock_quantity + v_qty;
    END IF;

    UPDATE public.products
    SET stock_quantity = v_new_stock, variants = v_new_variants, updated_at = now()
    WHERE id = v_pid;

    INSERT INTO public.stock_movements (
      vendor_id, product_id, movement_type, quantity,
      reference_type, reference_id, reason, created_by
    )
    VALUES (
      v_vid, v_pid, 'penyesuaian', v_qty,
      'manual_adjustment', NULL,
      COALESCE(NULLIF(p_payload->>'reason', ''), 'Penyesuaian stok manual') || CASE WHEN v_var_name <> '' THEN ' (' || v_var_name || ')' ELSE '' END,
      v_uid
    );

    IF v_auto_jrn AND COALESCE(v_var_cost, 0) > 0 AND v_qty <> 0 THEN
      PERFORM public.auto_post_inventory_journal(
        v_vid, v_uid, v_prod.name, v_qty, v_var_cost,
        COALESCE(NULLIF(p_payload->>'reason', ''), 'Penyesuaian stok manual'),
        v_funding
      );
    END IF;

    RETURN jsonb_build_object(
      'success', true,
      'message', 'Stok produk "' || v_prod.name || '" berhasil diubah menjadi ' || v_new_stock || '.',
      'new_stock', v_new_stock
    );
  END IF;

  RAISE EXCEPTION 'Aksi vendor/inventaris tidak dikenal: %', p_action;
END;
$function$
;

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
  v_new_variants JSONB;
  v_item_list JSONB := '[]'::jsonb;
  v_vi JSONB;
  v_orders_json JSONB;
  v_detail_json JSONB;
  v_owner_uid BIGINT;
  v_new_status TEXT;
  v_decision TEXT;
  v_ret_req JSONB;
  v_oi RECORD;
  v_pid BIGINT;
  v_rating INT;
  v_exists BOOLEAN;
  v_proof_val TEXT;
  v_vendor_status TEXT;
  v_matched_var_name TEXT;
  v_unpaid_count INT;
  v_rl_res JSONB;
  v_prod_qty_map JSONB := '{}'::jsonb;
  v_var_qty_map JSONB := '{}'::jsonb;
  v_acc_prod_qty INT;
  v_acc_var_qty INT;
  v_var_key TEXT;
  v_limit INT;
  v_offset INT;
  v_total_count INT;
  v_escalate BOOLEAN;
  v_prev_ret_status TEXT;
  v_ret_proof TEXT;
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
    IF v_role = 'admin' THEN
      RAISE EXCEPTION 'Akun Administrator tidak dapat melakukan pemesanan.';
    END IF;
    IF jsonb_typeof(COALESCE(p_payload->'items', '[]'::jsonb)) <> 'array'
       OR jsonb_array_length(COALESCE(p_payload->'items', '[]'::jsonb)) = 0 THEN
      RAISE EXCEPTION 'Keranjang belanja kosong.';
    END IF;

    v_rl_res := public.internal_check_rate_limit('uid:' || v_uid::text, 'order_create', 10, 10, 10);
    IF NOT COALESCE((v_rl_res->>'allowed')::boolean, false) THEN
      RAISE EXCEPTION 'Terlalu banyak pembuatan pesanan dalam waktu singkat. Coba lagi dalam % menit.', COALESCE(v_rl_res->>'retry_after_minutes', '5');
    END IF;

    SELECT COUNT(*)::int INTO v_unpaid_count
    FROM public.orders
    WHERE buyer_user_id = v_uid AND order_status = 'menunggu_pembayaran';

    IF v_unpaid_count >= 3 THEN
      RAISE EXCEPTION 'Anda masih memiliki % pesanan yang menunggu pembayaran. Selesaikan pembayaran atau batalkan pesanan sebelumnya terlebih dahulu.', v_unpaid_count;
    END IF;

    v_vendor_id := NULL;
    v_subtotal := 0;
    v_item_list := '[]'::jsonb;
    v_prod_qty_map := '{}'::jsonb;
    v_var_qty_map := '{}'::jsonb;

    FOR v_item IN
      SELECT
        (elem->>'product_id')::bigint AS product_id,
        btrim(COALESCE(elem->>'selected_variant', '')) AS selected_variant,
        NULLIF(btrim(COALESCE(elem->>'selected_variant_id', '')), '') AS selected_variant_id,
        GREATEST(1, COALESCE(NULLIF(elem->>'quantity', '')::int, 1)) AS quantity
      FROM jsonb_array_elements(COALESCE(p_payload->'items', '[]'::jsonb)) AS elem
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
      v_matched_var_name := '';

      IF v_prod.has_variants = true AND jsonb_typeof(v_prod.variants) = 'array' AND jsonb_array_length(v_prod.variants) > 0 THEN
        IF v_item.selected_variant = '' AND v_item.selected_variant_id IS NULL THEN
          RAISE EXCEPTION 'Silakan pilih varian produk "%" terlebih dahulu.', v_prod.name;
        END IF;

        SELECT elem INTO v_var_elem
        FROM jsonb_array_elements(v_prod.variants) AS elem
        WHERE (v_item.selected_variant_id IS NOT NULL AND (elem->>'id') = v_item.selected_variant_id)
           OR (btrim(COALESCE(elem->>'name', '')) = v_item.selected_variant)
        ORDER BY CASE WHEN v_item.selected_variant_id IS NOT NULL AND (elem->>'id') = v_item.selected_variant_id THEN 0 ELSE 1 END
        LIMIT 1;

        IF NOT FOUND OR v_var_elem IS NULL THEN
          RAISE EXCEPTION 'Varian "%" tidak valid untuk produk "%".', v_item.selected_variant, v_prod.name;
        END IF;

        v_matched_var_name := btrim(COALESCE(NULLIF(v_var_elem->>'name', ''), v_item.selected_variant));
        IF v_var_elem ? 'price' AND NULLIF(v_var_elem->>'price', '') IS NOT NULL AND (v_var_elem->>'price')::numeric > 0 THEN
          v_unit_price := (v_var_elem->>'price')::numeric;
        ELSE
          v_unit_price := v_prod.price + COALESCE(NULLIF(v_var_elem->>'price_diff', '')::numeric, 0);
        END IF;
        IF COALESCE(NULLIF(v_var_elem->>'cost_price', '')::numeric, 0) > 0 THEN
          v_unit_cost := (v_var_elem->>'cost_price')::numeric;
        END IF;

        v_var_stock := COALESCE(NULLIF(v_var_elem->>'stock', '')::int, v_prod.stock_quantity);
        v_var_key := v_prod.id::text || '::' || v_matched_var_name;
        v_acc_var_qty := COALESCE((v_var_qty_map->>v_var_key)::int, 0) + v_item.quantity;
        IF v_var_stock < v_acc_var_qty THEN
          RAISE EXCEPTION 'Stok varian "%" untuk "%" tersisa %.', v_matched_var_name, v_prod.name, v_var_stock;
        END IF;
        v_var_qty_map := jsonb_set(v_var_qty_map, ARRAY[v_var_key], to_jsonb(v_acc_var_qty), true);
      END IF;

      IF COALESCE(v_unit_price, 0) <= 0 THEN
        RAISE EXCEPTION 'Harga produk "%" tidak valid.', v_prod.name;
      END IF;

      v_acc_prod_qty := COALESCE((v_prod_qty_map->>v_prod.id::text)::int, 0) + v_item.quantity;
      IF v_prod.stock_quantity < v_acc_prod_qty THEN
        RAISE EXCEPTION 'Stok "%" tersisa %.', v_prod.name, v_prod.stock_quantity;
      END IF;
      v_prod_qty_map := jsonb_set(v_prod_qty_map, ARRAY[v_prod.id::text], to_jsonb(v_acc_prod_qty), true);

      v_line_total := v_unit_price * v_item.quantity;
      v_subtotal := v_subtotal + v_line_total;

      v_item_list := v_item_list || jsonb_build_object(
        'product_id', v_prod.id,
        'product_name', v_prod.name,
        'unit_price', v_unit_price,
        'unit_cost', v_unit_cost,
        'selected_variant', v_matched_var_name,
        'selected_variant_id', v_item.selected_variant_id,
        'quantity', v_item.quantity,
        'line_total', v_line_total
      );
    END LOOP;

    SELECT COALESCE(jsonb_agg(
      jsonb_build_object(
        'product_id', product_id,
        'product_name', product_name,
        'unit_price', unit_price,
        'unit_cost', unit_cost,
        'selected_variant', selected_variant,
        'quantity', qty_sum,
        'line_total', line_sum
      )
    ), '[]'::jsonb)
    INTO v_item_list
    FROM (
      SELECT
        (e->>'product_id')::bigint AS product_id,
        MAX(e->>'product_name') AS product_name,
        (e->>'unit_price')::numeric AS unit_price,
        MAX((e->>'unit_cost')::numeric) AS unit_cost,
        COALESCE(e->>'selected_variant', '') AS selected_variant,
        SUM((e->>'quantity')::int)::int AS qty_sum,
        SUM((e->>'line_total')::numeric) AS line_sum
      FROM jsonb_array_elements(v_item_list) AS e
      GROUP BY (e->>'product_id')::bigint, COALESCE(e->>'selected_variant', ''), (e->>'unit_price')::numeric
      ORDER BY 1, 5
    ) grouped_items;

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

      SELECT * INTO v_prod FROM public.products WHERE id = (v_vi->>'product_id')::bigint FOR UPDATE;
      v_new_variants := v_prod.variants;

      IF COALESCE(v_vi->>'selected_variant', '') <> '' AND v_prod.has_variants = true AND jsonb_typeof(v_prod.variants) = 'array' THEN
        SELECT COALESCE(jsonb_agg(
          CASE
            WHEN btrim(COALESCE(elem->>'name', '')) = (v_vi->>'selected_variant')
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
    v_limit := LEAST(500, GREATEST(1, COALESCE(NULLIF(p_params->>'limit', '')::int, 200)));
    v_offset := GREATEST(0, COALESCE(NULLIF(p_params->>'offset', '')::int, 0));

    WITH filtered_orders AS (
      SELECT o.*, v.store_name, u.name AS buyer_name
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
      )
    ),
    paged_orders AS (
      SELECT * FROM filtered_orders
      ORDER BY id DESC
      LIMIT v_limit OFFSET v_offset
    ),
    item_agg AS (
      SELECT
        oi.order_id,
        COALESCE(SUM(oi.quantity)::int, 0) AS total_qty,
        COUNT(*)::int AS distinct_cnt,
        (ARRAY_AGG(oi.product_name_snapshot ORDER BY oi.id ASC))[1] AS first_item_name,
        jsonb_agg(jsonb_build_object(
          'product_id', oi.product_id,
          'product_name', oi.product_name_snapshot,
          'variant_name_snapshot', oi.variant_name_snapshot,
          'quantity', oi.quantity,
          'unit_price', oi.unit_price_snapshot::float8,
          'line_total', oi.line_total::float8
        ) ORDER BY oi.id ASC) AS items_json
      FROM public.order_items oi
      WHERE oi.order_id IN (SELECT id FROM paged_orders)
      GROUP BY oi.order_id
    )
    SELECT
      (SELECT COUNT(*)::int FROM filtered_orders),
      COALESCE((
        SELECT jsonb_agg(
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
            'commission_type', COALESCE(o.commission_type, 'percent'),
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
            'refunded_at', o.refunded_at,
            'refund_reference', COALESCE(o.refund_reference, ''),
            'refund_note', COALESCE(o.refund_note, ''),
            'auto_completed', o.auto_completed,
            'return_window_days', v_ret_days,
            'paid_at', o.paid_at,
            'shipped_at', o.shipped_at,
            'completed_at', o.completed_at,
            'created_at', o.created_at,
            'store_name', COALESCE(o.store_name, 'Toko'),
            'buyer_name', COALESCE(o.buyer_name, 'Pembeli'),
            'has_sale_journal', CASE WHEN v_role = 'vendor' AND o.vendor_id = v_vid THEN EXISTS (
              SELECT 1 FROM public.journal_entries j
              WHERE j.vendor_id = o.vendor_id
                AND upper(btrim(j.order_reference_number)) = upper(btrim(o.order_number))
                AND j.status = 'posted'
                AND COALESCE(j.description, '') NOT ILIKE 'Pembalikan%'
                AND COALESCE(j.description, '') NOT ILIKE 'Pengakuan HPP%'
            ) ELSE false END,
            'linked_journals', CASE WHEN v_role = 'vendor' AND o.vendor_id = v_vid THEN COALESCE((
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
            ), '[]'::jsonb) ELSE '[]'::jsonb END,
            'item_count', COALESCE(ia.total_qty, 0),
            'total_quantity', COALESCE(ia.total_qty, 0),
            'distinct_item_count', COALESCE(ia.distinct_cnt, 0),
            'first_item_name', COALESCE(ia.first_item_name, 'Barang'),
            'items', COALESCE(ia.items_json, '[]'::jsonb)
          ) ORDER BY o.id DESC
        )
        FROM paged_orders o
        LEFT JOIN item_agg ia ON ia.order_id = o.id
      ), '[]'::jsonb)
    INTO v_total_count, v_orders_json;

    RETURN jsonb_build_object(
      'success', true,
      'orders', v_orders_json,
      'total_count', v_total_count,
      'limit', v_limit,
      'offset', v_offset
    );
  END IF;

  IF p_action = 'orders:detail' THEN
    PERFORM public.expire_unpaid_orders();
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
      'commission_type', COALESCE(o.commission_type, 'percent'),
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
      'refunded_at', o.refunded_at,
      'refund_reference', COALESCE(o.refund_reference, ''),
      'refund_note', COALESCE(o.refund_note, ''),
      'auto_completed', o.auto_completed,
      'return_window_days', v_ret_days,
      'paid_at', o.paid_at,
      'shipped_at', o.shipped_at,
      'completed_at', o.completed_at,
      'created_at', o.created_at,
      'store_name', COALESCE(v.store_name, 'Toko'),
      'whatsapp_number', COALESCE(v.whatsapp_number, ''),
      'buyer_name', COALESCE(u.name, 'Pembeli'),
      'buyer_email', CASE WHEN v_role = 'admin' OR o.buyer_user_id = v_uid THEN COALESCE(u.email, '') ELSE '' END,
      'net_vendor_amount', (o.subtotal - o.commission_amount)::float8,
      'has_sale_journal', CASE WHEN v_role = 'vendor' AND o.vendor_id = v_vid THEN EXISTS (
        SELECT 1 FROM public.journal_entries j
        WHERE j.vendor_id = o.vendor_id
          AND upper(btrim(j.order_reference_number)) = upper(btrim(o.order_number))
          AND j.status = 'posted'
          AND COALESCE(j.description, '') NOT ILIKE 'Pembalikan%'
          AND COALESCE(j.description, '') NOT ILIKE 'Pengakuan HPP%'
      ) ELSE false END,
      'linked_journals', CASE WHEN v_role = 'vendor' AND o.vendor_id = v_vid THEN COALESCE((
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
      ), '[]'::jsonb) ELSE '[]'::jsonb END,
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

  IF p_action IN ('orders:request_return', 'orders:escalate_return') THEN
    IF v_role NOT IN ('buyer', 'vendor') THEN
      RAISE EXCEPTION 'Hanya pembeli yang dapat mengajukan retur.';
    END IF;
    v_oid := COALESCE(NULLIF(p_payload->>'id', '')::bigint, NULLIF(p_payload->>'order_id', '')::bigint, 0);
    SELECT * INTO v_order FROM public.orders WHERE id = v_oid FOR UPDATE;
    IF NOT FOUND THEN RAISE EXCEPTION 'Pesanan tidak ditemukan.'; END IF;
    IF v_order.buyer_user_id <> v_uid THEN
      RAISE EXCEPTION 'Anda tidak memiliki akses ke pesanan ini.';
    END IF;

    v_prev_ret_status := COALESCE(v_order.return_request->>'status', '');
    v_escalate := (p_action = 'orders:escalate_return') OR COALESCE((p_payload->>'escalate')::boolean, false);

    IF NOT (
      v_order.order_status = 'dikirim'
      OR (v_order.order_status = 'mengajukan_retur' AND v_escalate AND v_prev_ret_status = 'menunggu_persetujuan')
    ) THEN
      RAISE EXCEPTION 'Pengajuan retur hanya dapat dilakukan saat barang berstatus dikirim (sebelum pesanan dikonfirmasi selesai dan dana Escrow dilepas).';
    END IF;

    IF v_prev_ret_status = 'ditolak_final' THEN
      RAISE EXCEPTION 'Keputusan mediasi Admin atas pengajuan retur pesanan ini bersifat final.';
    END IF;

    IF v_prev_ret_status = 'ditolak' AND NOT v_escalate THEN
      v_escalate := true;
    END IF;

    IF v_order.shipped_at IS NOT NULL
       AND now() > (COALESCE(v_order.completed_at, v_order.shipped_at + interval '12 days') + make_interval(days => GREATEST(1, COALESCE(v_ret_days, 2)))) THEN
      RAISE EXCEPTION 'Masa garansi pengajuan retur (% hari setelah batas estimasi pengiriman 12 hari) telah berakhir.', GREATEST(1, COALESCE(v_ret_days, 2));
    END IF;

    v_ret_proof := NULLIF(btrim(COALESCE(p_payload->>'proof_path', '')), '');
    IF v_ret_proof IS NOT NULL
       AND v_ret_proof !~ '^assets/[A-Za-z0-9._/\-]+$'
       AND v_ret_proof !~* ('^https://[a-z0-9-]+\.supabase\.co/storage/v1/object/authenticated/payment-proofs/u_' || v_uid::text || '/[a-z0-9_-]+/[0-9]+_[a-f0-9]+\.(jpg|jpeg|png|webp|gif)$') THEN
      RAISE EXCEPTION 'Foto bukti retur wajib diunggah melalui layanan resmi Prelovedia (JPG, PNG, WEBP, atau GIF maks. 5 MB).';
    END IF;

    IF v_escalate AND v_prev_ret_status IN ('ditolak', 'menunggu_persetujuan') THEN
      v_ret_req := COALESCE(v_order.return_request, '{}'::jsonb) || jsonb_build_object(
        'status', 'mediasi_admin',
        'escalated_at', now(),
        'escalation_notes', COALESCE(NULLIF(btrim(p_payload->>'notes'), ''), 'Pembeli meminta peninjauan mediasi Admin.')
      ) || CASE WHEN v_ret_proof IS NOT NULL THEN jsonb_build_object('proof_path', v_ret_proof) ELSE '{}'::jsonb END;
    ELSE
      v_ret_req := jsonb_build_object(
        'requested_at', now(),
        'reason', COALESCE(NULLIF(p_payload->>'reason', ''), 'Barang rusak / tidak sesuai'),
        'notes', COALESCE(p_payload->>'notes', ''),
        'proof_path', COALESCE(v_ret_proof, NULLIF(btrim(COALESCE(v_order.return_request->>'proof_path', '')), '')),
        'status', 'menunggu_persetujuan',
        'reviewed_at', NULL,
        'review_notes', NULL
      );
    END IF;

    UPDATE public.orders
    SET
      previous_status = CASE WHEN v_order.order_status = 'mengajukan_retur' THEN COALESCE(v_order.previous_status, 'dikirim') ELSE v_order.order_status END,
      order_status = 'mengajukan_retur',
      return_request = v_ret_req,
      updated_at = now()
    WHERE id = v_oid;

    RETURN jsonb_build_object(
      'success', true,
      'message', CASE
        WHEN (v_ret_req->>'status') = 'mediasi_admin' THEN 'Permintaan mediasi berhasil dikirim ke Admin Prelovedia.'
        ELSE 'Pengajuan retur berhasil dikirim. Menunggu persetujuan dari penjual toko.'
      END
    );
  END IF;

  IF p_action = 'orders:review_return' THEN
    IF v_role NOT IN ('vendor', 'admin') THEN
      RAISE EXCEPTION 'Hanya penjual toko atau Admin yang dapat menyetujui atau menolak retur.';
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
    IF v_role = 'vendor' AND COALESCE(v_order.return_request->>'status', '') = 'mediasi_admin' THEN
      RAISE EXCEPTION 'Sengketa retur ini sedang dalam mediasi Admin Prelovedia.';
    END IF;

    v_decision := lower(btrim(COALESCE(p_payload->>'decision', '')));
    v_ret_req := COALESCE(v_order.return_request, '{}'::jsonb) || jsonb_build_object(
      'reviewed_at', now(),
      'reviewed_by_role', v_role,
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
          IF COALESCE(v_oi.variant_name_snapshot, '') <> '' AND v_prod.has_variants = true AND jsonb_typeof(v_prod.variants) = 'array' AND jsonb_array_length(v_prod.variants) > 0 THEN
            SELECT COALESCE(jsonb_agg(
              CASE
                WHEN btrim(COALESCE(elem->>'name', '')) = btrim(v_oi.variant_name_snapshot)
                THEN jsonb_set(elem, '{stock}', to_jsonb(COALESCE((elem->>'stock')::int, 0) + v_oi.quantity))
                ELSE elem
              END
            ), '[]'::jsonb)
            INTO v_new_variants
            FROM jsonb_array_elements(v_prod.variants) AS elem;
          END IF;

          UPDATE public.products
          SET
            stock_quantity = CASE
              WHEN v_prod.has_variants = true AND jsonb_typeof(v_new_variants) = 'array' AND jsonb_array_length(v_new_variants) > 0
               AND EXISTS (SELECT 1 FROM jsonb_array_elements(v_new_variants) e WHERE btrim(COALESCE(e->>'name', '')) = btrim(COALESCE(v_oi.variant_name_snapshot, '')))
              THEN COALESCE((SELECT SUM(GREATEST(0, COALESCE((ve->>'stock')::int, 0)))::int FROM jsonb_array_elements(v_new_variants) ve), v_prod.stock_quantity + v_oi.quantity)
              ELSE v_prod.stock_quantity + v_oi.quantity
            END,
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

      IF v_role = 'admin' THEN
        PERFORM public.internal_log_admin_action(v_uid, 'review_return_approve', 'order', v_oid::text, jsonb_build_object('order_number', v_order.order_number));
      END IF;

      RETURN jsonb_build_object(
        'success', true,
        'message', 'Retur pesanan #' || v_order.order_number || ' disetujui. Stok dan jurnal akuntansi otomatis dipulihkan.'
      );
    ELSE
      v_new_status := COALESCE(v_order.previous_status::text, 'dikirim');
      IF v_new_status NOT IN ('dikirim', 'selesai') THEN
        v_new_status := 'dikirim';
      END IF;
      v_ret_req := v_ret_req || jsonb_build_object(
        'status', CASE WHEN v_role = 'admin' THEN 'ditolak_final' ELSE 'ditolak' END
      );
      UPDATE public.orders
      SET order_status = v_new_status::public.order_status_type, return_request = v_ret_req, updated_at = now()
      WHERE id = v_oid;

      IF v_role = 'admin' THEN
        PERFORM public.internal_log_admin_action(v_uid, 'review_return_reject', 'order', v_oid::text, jsonb_build_object('order_number', v_order.order_number));
      END IF;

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
      IF v_order.order_status IN ('dibatalkan', 'retur', 'selesai') THEN
        RAISE EXCEPTION 'Pesanan sudah berstatus final (%) dan tidak dapat diubah lagi.', v_order.order_status;
      END IF;
      IF v_new_status NOT IN ('selesai', 'dibatalkan') THEN
        RAISE EXCEPTION 'Admin hanya dapat menyelesaikan pesanan terkirim atau membatalkan pesanan yang belum dikirim.';
      END IF;
      IF v_new_status = 'selesai' AND v_order.order_status <> 'dikirim' THEN
        RAISE EXCEPTION 'Admin hanya dapat menyelesaikan pesanan yang sedang berstatus dikirim.';
      END IF;
      IF v_new_status = 'dibatalkan' AND v_order.order_status NOT IN ('menunggu_pembayaran', 'menunggu_konfirmasi', 'diproses') THEN
        RAISE EXCEPTION 'Pesanan yang sudah dikirim atau sedang mengajukan retur harus diproses melalui mekanisme Retur.';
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
      payment_status = CASE WHEN v_new_status = 'dibatalkan' AND COALESCE(escrow_status, 'unpaid') <> 'held' THEN 'dibatalkan'::public.payment_status_type ELSE payment_status END,
      escrow_status = CASE WHEN v_new_status = 'dibatalkan' AND escrow_status = 'waiting_approval' THEN 'unpaid' ELSE escrow_status END,
      cancellation_reason = CASE
        WHEN v_new_status = 'dibatalkan'
        THEN COALESCE(NULLIF(p_payload->>'reason', ''), 'Dibatalkan oleh ' || CASE WHEN v_role = 'buyer' THEN 'Pembeli' WHEN v_role = 'admin' THEN 'Admin' ELSE 'Penjual' END)
        ELSE cancellation_reason
      END,
      updated_at = now()
    WHERE id = v_oid;

    IF v_new_status = 'selesai' AND v_order.order_status <> 'selesai' THEN
      PERFORM public.auto_post_order_sale_journal(v_oid, v_uid);
    END IF;

    IF v_new_status = 'dibatalkan' AND v_order.order_status <> 'dibatalkan' THEN
      UPDATE public.payment_submissions
      SET status = 'ditolak'::public.payment_status_type, review_note = 'Pesanan dibatalkan', reviewed_at = now()
      WHERE order_id = v_oid AND status = 'menunggu_verifikasi';

      FOR v_oi IN SELECT * FROM public.order_items WHERE order_id = v_oid
      LOOP
        SELECT * INTO v_prod FROM public.products WHERE id = v_oi.product_id FOR UPDATE;
        IF FOUND THEN
          v_new_variants := v_prod.variants;
          IF COALESCE(v_oi.variant_name_snapshot, '') <> '' AND v_prod.has_variants = true AND jsonb_typeof(v_prod.variants) = 'array' AND jsonb_array_length(v_prod.variants) > 0 THEN
            SELECT COALESCE(jsonb_agg(
              CASE
                WHEN btrim(COALESCE(elem->>'name', '')) = btrim(v_oi.variant_name_snapshot)
                THEN jsonb_set(elem, '{stock}', to_jsonb(COALESCE((elem->>'stock')::int, 0) + v_oi.quantity))
                ELSE elem
              END
            ), '[]'::jsonb)
            INTO v_new_variants
            FROM jsonb_array_elements(v_prod.variants) AS elem;
          END IF;

          UPDATE public.products
          SET
            stock_quantity = CASE
              WHEN v_prod.has_variants = true AND jsonb_typeof(v_new_variants) = 'array' AND jsonb_array_length(v_new_variants) > 0
               AND EXISTS (SELECT 1 FROM jsonb_array_elements(v_new_variants) e WHERE btrim(COALESCE(e->>'name', '')) = btrim(COALESCE(v_oi.variant_name_snapshot, '')))
              THEN COALESCE((SELECT SUM(GREATEST(0, COALESCE((ve->>'stock')::int, 0)))::int FROM jsonb_array_elements(v_new_variants) ve), v_prod.stock_quantity + v_oi.quantity)
              ELSE v_prod.stock_quantity + v_oi.quantity
            END,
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

    IF v_role = 'admin' THEN
      PERFORM public.internal_log_admin_action(v_uid, 'order_update_status', 'order', v_oid::text, jsonb_build_object('order_number', v_order.order_number, 'new_status', v_new_status));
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
    PERFORM public.expire_unpaid_orders();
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
    IF v_proof_val IS NULL THEN
      IF COALESCE(btrim(p_payload->>'method_snapshot'), '') <> 'Konfirmasi via WhatsApp Admin'
         OR COALESCE(btrim(p_payload->>'notes'), '') = '' THEN
        RAISE EXCEPTION 'Silakan unggah foto bukti transfer atau isi catatan konfirmasi WhatsApp Admin.';
      END IF;
    ELSIF v_proof_val !~ '^assets/[A-Za-z0-9._/\-]+$'
       AND v_proof_val !~* ('^https://[a-z0-9-]+\.supabase\.co/storage/v1/object/authenticated/payment-proofs/u_' || v_uid::text || '/[a-z0-9_-]+/[0-9]+_[a-f0-9]+\.(jpg|jpeg|png|webp|gif)$') THEN
      RAISE EXCEPTION 'Bukti pembayaran wajib diunggah melalui layanan resmi Prelovedia (JPG, PNG, WEBP, atau GIF maks. 5 MB).';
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
    RETURN public.rpc_reviews_action('create', p_token, p_payload);
  END IF;

  RAISE EXCEPTION 'Aksi order tidak dikenal: %', p_action;
END;
$function$
;
