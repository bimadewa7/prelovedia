-- =====================================================================
-- Prelovedia PostgreSQL Migration 003:
-- RPCs for Orders, Payments, Reviews, Vendor, Inventory, Accounting (SAK EMKM), and Admin
-- =====================================================================

-- 1. Orders, Payments & Reviews RPC
CREATE OR REPLACE FUNCTION public.rpc_orders_action(
  p_action TEXT,
  p_token TEXT DEFAULT NULL,
  p_params JSONB DEFAULT '{}'::jsonb,
  p_payload JSONB DEFAULT '{}'::jsonb
)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, extensions
AS $$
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
  v_past_hours INT;
  v_pid BIGINT;
  v_rating INT;
  v_exists BOOLEAN;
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
        SUM(GREATEST(1, COALESCE(NULLIF(elem->>'quantity', '')::int, 1)))::int AS quantity,
        MAX(NULLIF(elem->>'unit_price', '')::numeric) AS unit_price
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

      IF v_vendor_id IS NULL THEN
        v_vendor_id := v_prod.vendor_id;
      ELSIF v_vendor_id <> v_prod.vendor_id THEN
        RAISE EXCEPTION 'Pesanan hanya boleh dari satu toko yang sama.';
      END IF;

      v_unit_price := v_prod.price;
      v_var_found := false;

      IF v_item.selected_variant <> '' AND v_prod.has_variants = true AND jsonb_typeof(v_prod.variants) = 'array' THEN
        SELECT elem INTO v_var_elem
        FROM jsonb_array_elements(v_prod.variants) AS elem
        WHERE (elem->>'name') = v_item.selected_variant
           OR (v_item.selected_variant_id IS NOT NULL AND (elem->>'id') = v_item.selected_variant_id)
        LIMIT 1;

        IF FOUND AND v_var_elem IS NOT NULL THEN
          v_var_found := true;
          IF v_var_elem ? 'price' AND NULLIF(v_var_elem->>'price', '') IS NOT NULL THEN
            v_unit_price := (v_var_elem->>'price')::numeric;
          ELSE
            v_unit_price := v_prod.price + COALESCE(NULLIF(v_var_elem->>'price_diff', '')::numeric, 0);
          END IF;
          v_var_stock := COALESCE(NULLIF(v_var_elem->>'stock', '')::int, v_prod.stock_quantity);
          IF v_var_stock < v_item.quantity THEN
            RAISE EXCEPTION 'Stok varian "%" tersisa %.', v_item.selected_variant, v_var_stock;
          END IF;
        END IF;
      ELSIF v_item.unit_price IS NOT NULL THEN
        v_unit_price := v_item.unit_price;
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
        'selected_variant', v_item.selected_variant,
        'selected_variant_id', v_item.selected_variant_id,
        'quantity', v_item.quantity,
        'line_total', v_line_total
      );
    END LOOP;

    v_comm_amount := ROUND(v_subtotal * (v_comm_rate / 100.0));

    INSERT INTO public.orders (
      order_number, buyer_user_id, vendor_id, recipient_name, recipient_phone,
      shipping_address, shipping_notes, subtotal, commission_rate_snapshot,
      commission_amount, total, order_status, payment_status
    )
    VALUES (
      'ORD-TMP-' || encode(extensions.gen_random_bytes(4), 'hex'),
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
    )
    RETURNING id INTO v_oid;

    v_order_num := 'ORD-' || to_char(CURRENT_DATE, 'YYYYMMDD') || '-' || lpad(v_oid::text, 3, '0');
    UPDATE public.orders SET order_number = v_order_num WHERE id = v_oid;

    FOR v_vi IN SELECT * FROM jsonb_array_elements(v_item_list)
    LOOP
      INSERT INTO public.order_items (
        order_id, product_id, product_name_snapshot, unit_price_snapshot,
        variant_name_snapshot, quantity, line_total
      )
      VALUES (
        v_oid,
        (v_vi->>'product_id')::bigint,
        v_vi->>'product_name',
        (v_vi->>'unit_price')::numeric,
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
    UPDATE public.orders
    SET
      order_status = 'selesai',
      completed_at = COALESCE(completed_at, now()),
      auto_completed = true,
      updated_at = now()
    WHERE order_status = 'dikirim'
      AND shipped_at IS NOT NULL
      AND (now() - shipped_at) >= make_interval(days => v_auto_days);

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
        'previous_status', o.previous_status::text,
        'courier_name', o.courier_name,
        'tracking_number', o.tracking_number,
        'cancellation_reason', o.cancellation_reason,
        'rejection_reason', o.rejection_reason,
        'return_request', o.return_request,
        'auto_completed', o.auto_completed,
        'paid_at', o.paid_at,
        'shipped_at', o.shipped_at,
        'completed_at', o.completed_at,
        'created_at', o.created_at,
        'store_name', COALESCE(v.store_name, 'Toko'),
        'buyer_name', COALESCE(u.name, 'Pembeli'),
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
    WHERE (v_role = 'admin')
       OR (v_role = 'buyer' AND o.buyer_user_id = v_uid)
       OR (v_role = 'vendor' AND o.vendor_id = v_vid);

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
    ELSIF v_role = 'vendor' AND v_order.vendor_id <> v_vid THEN
      RAISE EXCEPTION 'Pesanan ini bukan milik toko Anda.';
    END IF;

    IF v_order.order_status = 'dikirim' AND v_order.shipped_at IS NOT NULL
       AND (now() - v_order.shipped_at) >= make_interval(days => v_auto_days) THEN
      UPDATE public.orders
      SET order_status = 'selesai', completed_at = COALESCE(completed_at, now()), auto_completed = true, updated_at = now()
      WHERE id = v_oid
      RETURNING * INTO v_order;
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
      'previous_status', o.previous_status::text,
      'courier_name', o.courier_name,
      'tracking_number', o.tracking_number,
      'cancellation_reason', o.cancellation_reason,
      'rejection_reason', o.rejection_reason,
      'return_request', o.return_request,
      'auto_completed', o.auto_completed,
      'paid_at', o.paid_at,
      'shipped_at', o.shipped_at,
      'completed_at', o.completed_at,
      'created_at', o.created_at,
      'store_name', COALESCE(v.store_name, 'Toko'),
      'whatsapp_number', COALESCE(v.whatsapp_number, ''),
      'buyer_name', COALESCE(u.name, 'Pembeli'),
      'buyer_email', COALESCE(u.email, ''),
      'net_vendor_amount', (o.subtotal - o.commission_amount)::float8,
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
    SELECT * INTO v_order FROM public.orders WHERE id = v_oid FOR UPDATE;
    IF NOT FOUND THEN RAISE EXCEPTION 'Pesanan tidak ditemukan.'; END IF;
    IF NOT (v_role = 'admin' OR (v_role = 'vendor' AND v_order.vendor_id = v_vid)) THEN
      RAISE EXCEPTION 'Hanya penjual pemilik toko yang dapat menandai pesanan lunas.';
    END IF;

    UPDATE public.orders
    SET payment_status = 'diterima', order_status = 'diproses', paid_at = now(), updated_at = now()
    WHERE id = v_oid;

    INSERT INTO public.payment_submissions (
      order_id, method_snapshot, proof_path, notes, status, reviewed_by, reviewed_at, review_note
    )
    VALUES (
      v_oid,
      'Verifikasi Langsung Penjual (Lunas)',
      'assets/images/proof-sample.svg',
      COALESCE(NULLIF(p_payload->>'note', ''), 'Pembayaran diverifikasi lunas secara langsung oleh toko.'),
      'diterima',
      v_uid,
      now(),
      'Dikonfirmasi lunas oleh penjual.'
    );

    RETURN jsonb_build_object(
      'success', true,
      'message', 'Pesanan #' || v_order.order_number || ' berhasil ditandai Lunas dan siap diproses.'
    );
  END IF;

  IF p_action = 'orders:simulate_auto_complete' THEN
    v_oid := COALESCE(NULLIF(p_payload->>'id', '')::bigint, NULLIF(p_payload->>'order_id', '')::bigint, 0);
    SELECT * INTO v_order FROM public.orders WHERE id = v_oid FOR UPDATE;
    IF NOT FOUND THEN RAISE EXCEPTION 'Pesanan tidak ditemukan.'; END IF;
    IF v_role = 'vendor' AND v_order.vendor_id <> v_vid THEN
      RAISE EXCEPTION 'Pesanan ini bukan milik toko Anda.';
    END IF;

    v_past_hours := (v_auto_days * 24) + 1;
    UPDATE public.orders
    SET
      shipped_at = now() - make_interval(hours => v_past_hours),
      order_status = 'selesai',
      completed_at = now(),
      auto_completed = true,
      updated_at = now()
    WHERE id = v_oid;

    RETURN jsonb_build_object(
      'success', true,
      'message', 'Simulasi berhasil! Pesanan #' || v_order.order_number || ' telah melewati batas ' || v_auto_days || ' hari (' || v_past_hours || ' jam) dan otomatis selesai.'
    );
  END IF;

  IF p_action = 'orders:request_return' THEN
    IF v_role <> 'buyer' THEN
      RAISE EXCEPTION 'Hanya pembeli yang dapat mengajukan retur.';
    END IF;
    v_oid := COALESCE(NULLIF(p_payload->>'id', '')::bigint, NULLIF(p_payload->>'order_id', '')::bigint, 0);
    SELECT * INTO v_order FROM public.orders WHERE id = v_oid FOR UPDATE;
    IF NOT FOUND THEN RAISE EXCEPTION 'Pesanan tidak ditemukan.'; END IF;
    IF v_order.buyer_user_id <> v_uid THEN
      RAISE EXCEPTION 'Anda tidak memiliki akses ke pesanan ini.';
    END IF;

    IF v_order.order_status NOT IN ('dikirim', 'selesai') THEN
      RAISE EXCEPTION 'Pengajuan retur hanya dapat dilakukan saat barang dikirim atau dalam masa garansi % hari setelah selesai.', v_ret_days;
    END IF;

    IF v_order.order_status = 'selesai' AND v_order.completed_at IS NOT NULL
       AND (now() - v_order.completed_at) > make_interval(days => v_ret_days) THEN
      RAISE EXCEPTION 'Batas waktu pengajuan retur telah kadaluarsa (maksimal % hari setelah pesanan selesai).', v_ret_days;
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
      'review_notes', COALESCE(p_payload->>'notes', '')
    );

    IF v_decision IN ('disetujui', 'setuju') THEN
      v_ret_req := v_ret_req || jsonb_build_object('status', 'disetujui');
      UPDATE public.orders
      SET order_status = 'retur', return_request = v_ret_req, updated_at = now()
      WHERE id = v_oid;

      FOR v_oi IN SELECT * FROM public.order_items WHERE order_id = v_oid
      LOOP
        UPDATE public.products
        SET stock_quantity = stock_quantity + v_oi.quantity, updated_at = now()
        WHERE id = v_oi.product_id;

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

      RETURN jsonb_build_object(
        'success', true,
        'message', 'Retur pesanan #' || v_order.order_number || ' disetujui. Stok barang otomatis dipulihkan ke toko.'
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

    IF v_role = 'buyer' THEN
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
    ELSIF v_role <> 'admin' THEN
      RAISE EXCEPTION 'Akses ditolak.';
    END IF;

    UPDATE public.orders
    SET
      order_status = v_new_status::public.order_status_type,
      courier_name = COALESCE(NULLIF(p_payload->>'courier_name', ''), courier_name),
      tracking_number = COALESCE(NULLIF(p_payload->>'tracking_number', ''), tracking_number),
      shipped_at = CASE WHEN v_new_status = 'dikirim' THEN now() ELSE shipped_at END,
      completed_at = CASE WHEN v_new_status = 'selesai' THEN now() ELSE completed_at END,
      payment_status = CASE WHEN v_new_status = 'dibatalkan' THEN 'dibatalkan'::public.payment_status_type ELSE payment_status END,
      cancellation_reason = CASE
        WHEN v_new_status = 'dibatalkan'
        THEN COALESCE(NULLIF(p_payload->>'reason', ''), 'Dibatalkan oleh ' || CASE WHEN v_role = 'buyer' THEN 'Pembeli' ELSE 'Penjual' END)
        ELSE cancellation_reason
      END,
      updated_at = now()
    WHERE id = v_oid;

    IF v_new_status = 'dibatalkan' THEN
      FOR v_oi IN SELECT * FROM public.order_items WHERE order_id = v_oid
      LOOP
        UPDATE public.products
        SET stock_quantity = stock_quantity + v_oi.quantity, updated_at = now()
        WHERE id = v_oi.product_id;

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
    END IF;

    RETURN jsonb_build_object('success', true, 'message', 'Status pesanan berhasil diubah menjadi ' || v_new_status || '.');
  END IF;

  IF p_action = 'payments:submit_proof' THEN
    v_oid := COALESCE(NULLIF(p_payload->>'order_id', '')::bigint, 0);
    SELECT * INTO v_order FROM public.orders WHERE id = v_oid FOR UPDATE;
    IF NOT FOUND THEN RAISE EXCEPTION 'Pesanan tidak ditemukan.'; END IF;
    IF v_order.buyer_user_id <> v_uid THEN
      RAISE EXCEPTION 'Anda tidak memiliki akses untuk mengunggah bukti bayar pesanan ini.';
    END IF;
    IF v_order.order_status <> 'menunggu_pembayaran' AND v_order.payment_status <> 'ditolak' THEN
      RAISE EXCEPTION 'Bukti pembayaran tidak dapat diunggah pada status pesanan saat ini.';
    END IF;

    INSERT INTO public.payment_submissions (
      order_id, method_snapshot, proof_path, notes, status
    )
    VALUES (
      v_oid,
      COALESCE(NULLIF(p_payload->>'method_snapshot', ''), 'Transfer Bank / QRIS'),
      COALESCE(NULLIF(p_payload->>'proof_path', ''), 'assets/images/proof-sample.svg'),
      COALESCE(p_payload->>'notes', ''),
      'menunggu_verifikasi'
    );

    UPDATE public.orders
    SET order_status = 'menunggu_konfirmasi', payment_status = 'menunggu_verifikasi', updated_at = now()
    WHERE id = v_oid;

    RETURN jsonb_build_object('success', true, 'message', 'Bukti pembayaran berhasil diunggah. Menunggu verifikasi toko.');
  END IF;

  IF p_action = 'payments:review_payment' THEN
    IF v_role <> 'vendor' THEN
      RAISE EXCEPTION 'Hanya penjual yang dapat memverifikasi pembayaran.';
    END IF;
    v_oid := COALESCE(NULLIF(p_payload->>'order_id', '')::bigint, 0);
    SELECT * INTO v_order FROM public.orders WHERE id = v_oid FOR UPDATE;
    IF NOT FOUND THEN RAISE EXCEPTION 'Pesanan tidak ditemukan.'; END IF;
    IF v_order.vendor_id <> v_vid THEN
      RAISE EXCEPTION 'Pesanan ini bukan milik toko Anda.';
    END IF;

    v_decision := lower(btrim(COALESCE(p_payload->>'decision', '')));

    SELECT * INTO v_sub FROM public.payment_submissions WHERE order_id = v_oid ORDER BY id DESC LIMIT 1;
    IF FOUND THEN
      UPDATE public.payment_submissions
      SET
        status = v_decision::public.payment_status_type,
        reviewed_by = v_uid,
        reviewed_at = now(),
        review_note = COALESCE(p_payload->>'note', '')
      WHERE id = v_sub.id;
    END IF;

    IF v_decision = 'diterima' THEN
      UPDATE public.orders
      SET payment_status = 'diterima', order_status = 'diproses', paid_at = COALESCE(paid_at, now()), updated_at = now()
      WHERE id = v_oid;
      RETURN jsonb_build_object('success', true, 'message', 'Pembayaran diterima dan pesanan diproses.');
    ELSE
      UPDATE public.orders
      SET payment_status = 'ditolak', order_status = 'menunggu_pembayaran', rejection_reason = COALESCE(p_payload->>'note', ''), updated_at = now()
      WHERE id = v_oid;
      RETURN jsonb_build_object('success', true, 'message', 'Bukti pembayaran ditolak.');
    END IF;
  END IF;

  IF p_action = 'reviews:create' THEN
    v_oid := COALESCE(NULLIF(p_payload->>'order_id', '')::bigint, 0);
    v_pid := COALESCE(NULLIF(p_payload->>'product_id', '')::bigint, 0);
    v_rating := LEAST(5, GREATEST(1, COALESCE(NULLIF(p_payload->>'rating', '')::int, 5)));

    SELECT * INTO v_order FROM public.orders WHERE id = v_oid;
    IF NOT FOUND THEN RAISE EXCEPTION 'Pesanan tidak ditemukan.'; END IF;
    IF v_order.buyer_user_id <> v_uid THEN RAISE EXCEPTION 'Anda tidak dapat mengulas pesanan ini.'; END IF;
    IF v_order.order_status <> 'selesai' THEN RAISE EXCEPTION 'Ulasan hanya dapat diberikan setelah pesanan selesai.'; END IF;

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
$$;

-- 2. Vendor Profile & Inventory RPC
CREATE OR REPLACE FUNCTION public.rpc_vendor_inventory_action(
  p_action TEXT,
  p_token TEXT DEFAULT NULL,
  p_params JSONB DEFAULT '{}'::jsonb,
  p_payload JSONB DEFAULT '{}'::jsonb
)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, extensions
AS $$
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

    UPDATE public.vendors
    SET
      store_name = COALESCE(NULLIF(btrim(p_payload->>'store_name'), ''), store_name),
      description = COALESCE(p_payload->>'description', description),
      whatsapp_number = COALESCE(NULLIF(btrim(p_payload->>'whatsapp_number'), ''), whatsapp_number),
      status = v_status::public.vendor_status,
      updated_at = now()
    WHERE id = v_vid;

    RETURN jsonb_build_object('success', true, 'message', 'Profil toko berhasil diperbarui.');
  END IF;

  IF p_action = 'vendor:save_payment_method' THEN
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
      NULLIF(p_payload->>'qr_image_path', ''),
      true
    );
    RETURN jsonb_build_object('success', true, 'message', 'Metode pembayaran berhasil ditambahkan.');
  END IF;

  IF p_action = 'vendor:delete_payment_method' THEN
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
      'stock_quantity', p.stock_quantity,
      'status', p.status::text,
      'image_path', COALESCE((
        SELECT pi.image_path FROM public.product_images pi
        WHERE pi.product_id = p.id AND pi.is_active = true
        ORDER BY pi.is_primary DESC, pi.sort_order ASC LIMIT 1
      ), 'assets/images/denim-jacket.svg'),
      'total_sold', COALESCE((
        SELECT SUM(ABS(sm.quantity))::int FROM public.stock_movements sm
        WHERE sm.product_id = p.id AND sm.movement_type = 'penjualan'
      ), 0)
    ) ORDER BY p.id ASC), '[]'::jsonb)
    INTO v_stocks
    FROM public.products p
    WHERE p.vendor_id = v_vid AND p.is_active = true;

    RETURN jsonb_build_object('success', true, 'stocks', v_stocks);
  END IF;

  IF p_action = 'inventory:movements' THEN
    SELECT COALESCE(jsonb_agg(jsonb_build_object(
      'id', sm.id,
      'vendor_id', sm.vendor_id,
      'product_id', sm.product_id,
      'product_name', COALESCE(p.name, 'Produk'),
      'movement_type', sm.movement_type::text,
      'quantity', sm.quantity,
      'reference_type', sm.reference_type,
      'reference_id', sm.reference_id,
      'reason', sm.reason,
      'created_by', sm.created_by,
      'created_at', sm.created_at
    ) ORDER BY sm.id DESC), '[]'::jsonb)
    INTO v_moves
    FROM public.stock_movements sm
    LEFT JOIN public.products p ON p.id = sm.product_id
    WHERE sm.vendor_id = v_vid;

    RETURN jsonb_build_object('success', true, 'movements', v_moves);
  END IF;

  IF p_action = 'inventory:adjust_stock' THEN
    v_pid := COALESCE(NULLIF(p_payload->>'product_id', '')::bigint, 0);
    v_qty := COALESCE(NULLIF(p_payload->>'quantity', '')::int, 0);

    SELECT * INTO v_prod FROM public.products
    WHERE id = v_pid AND vendor_id = v_vid AND is_active = true
    FOR UPDATE;
    IF NOT FOUND THEN
      RAISE EXCEPTION 'Produk tidak ditemukan.';
    END IF;

    IF (v_prod.stock_quantity + v_qty) < 0 THEN
      RAISE EXCEPTION 'Penyesuaian ditolak: stok saat ini % unit, pengurangan % unit akan menghasilkan stok negatif.', v_prod.stock_quantity, ABS(v_qty);
    END IF;

    v_new_stock := v_prod.stock_quantity + v_qty;
    UPDATE public.products
    SET stock_quantity = v_new_stock, updated_at = now()
    WHERE id = v_pid;

    INSERT INTO public.stock_movements (
      vendor_id, product_id, movement_type, quantity,
      reference_type, reference_id, reason, created_by
    )
    VALUES (
      v_vid, v_pid, 'penyesuaian', v_qty,
      'manual_adjustment', NULL,
      COALESCE(NULLIF(p_payload->>'reason', ''), 'Penyesuaian stok manual'),
      v_uid
    );

    RETURN jsonb_build_object(
      'success', true,
      'message', 'Stok produk "' || v_prod.name || '" berhasil diubah menjadi ' || v_new_stock || '.',
      'new_stock', v_new_stock
    );
  END IF;

  RAISE EXCEPTION 'Aksi vendor/inventaris tidak dikenal: %', p_action;
END;
$$;

-- 3. Accounting SAK EMKM RPC (Vendor Only)
CREATE OR REPLACE FUNCTION public.rpc_accounting_action(
  p_action TEXT,
  p_token TEXT DEFAULT NULL,
  p_params JSONB DEFAULT '{}'::jsonb,
  p_payload JSONB DEFAULT '{}'::jsonb
)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, extensions
AS $$
DECLARE
  v_session JSONB;
  v_uid BIGINT;
  v_role TEXT;
  v_vid BIGINT;
  v_code TEXT;
  v_aid BIGINT;
  v_acc RECORD;
  v_accs_json JSONB;
  v_entries_json JSONB;
  v_lines JSONB;
  v_tot_deb NUMERIC(14,2) := 0;
  v_tot_crd NUMERIC(14,2) := 0;
  v_line JSONB;
  v_line_acc_ok BOOLEAN;
  v_jrn_id BIGINT;
  v_entry_num TEXT;
  v_overview_json JSONB;
  v_total_mut INT := 0;
  v_start_date TEXT;
  v_end_date TEXT;
  v_is_deb_norm BOOLEAN;
  v_opening NUMERIC(14,2) := 0;
  v_period_deb NUMERIC(14,2) := 0;
  v_period_crd NUMERIC(14,2) := 0;
  v_running NUMERIC(14,2) := 0;
  v_gl_entries JSONB := '[]'::jsonb;
  v_row RECORD;
  v_tb_rows JSONB := '[]'::jsonb;
  v_grand_deb NUMERIC(14,2) := 0;
  v_grand_crd NUMERIC(14,2) := 0;
  v_bal_deb NUMERIC(14,2);
  v_bal_crd NUMERIC(14,2);
  v_net NUMERIC(14,2);
  v_revenues JSONB;
  v_cogs JSONB;
  v_expenses JSONB;
  v_tot_rev NUMERIC(14,2);
  v_tot_cogs NUMERIC(14,2);
  v_gross_profit NUMERIC(14,2);
  v_tot_exp NUMERIC(14,2);
  v_net_income NUMERIC(14,2);
  v_assets JSONB;
  v_liabs JSONB;
  v_equities JSONB;
  v_tot_assets NUMERIC(14,2);
  v_tot_liab NUMERIC(14,2);
  v_tot_eq_base NUMERIC(14,2);
  v_curr_earnings NUMERIC(14,2);
  v_tot_equity NUMERIC(14,2);
BEGIN
  v_session := public.get_session_user(p_token);
  v_uid := NULLIF(v_session->>'id', '')::bigint;
  v_role := v_session->>'role';
  v_vid := NULLIF(v_session->>'vendor_id', '')::bigint;

  IF v_uid IS NULL OR v_role <> 'vendor' OR v_vid IS NULL THEN
    RAISE EXCEPTION 'Akses diblokir: Hanya penjual toko yang dapat mengakses pembukuan akuntansi ME.';
  END IF;

  IF p_action = 'accounts' THEN
    SELECT COALESCE(jsonb_agg(jsonb_build_object(
      'id', a.id,
      'vendor_id', a.vendor_id,
      'code', a.code,
      'name', a.name,
      'account_type', a.account_type::text,
      'is_active', CASE WHEN a.is_active THEN 1 ELSE 0 END,
      'transaction_count', COALESCE((SELECT COUNT(*)::int FROM public.journal_lines jl WHERE jl.account_id = a.id), 0)
    ) ORDER BY a.code ASC), '[]'::jsonb)
    INTO v_accs_json
    FROM public.accounts a
    WHERE a.vendor_id = v_vid;

    RETURN jsonb_build_object('success', true, 'accounts', v_accs_json);
  END IF;

  IF p_action = 'save_account' THEN
    v_code := btrim(COALESCE(p_payload->>'code', ''));
    IF v_code = '' THEN
      RAISE EXCEPTION 'Kode akun tidak boleh kosong.';
    END IF;
    IF EXISTS (SELECT 1 FROM public.accounts WHERE vendor_id = v_vid AND code = v_code) THEN
      RAISE EXCEPTION 'Kode akun "%" sudah digunakan.', v_code;
    END IF;

    INSERT INTO public.accounts (vendor_id, code, name, account_type, is_active)
    VALUES (
      v_vid,
      v_code,
      btrim(COALESCE(p_payload->>'name', 'Akun Baru')),
      (p_payload->>'account_type')::public.coa_type,
      true
    );

    RETURN jsonb_build_object('success', true, 'message', 'Akun baru "' || btrim(COALESCE(p_payload->>'name', '')) || '" berhasil ditambahkan.');
  END IF;

  IF p_action = 'toggle_account_status' THEN
    v_aid := COALESCE(NULLIF(p_payload->>'id', '')::bigint, 0);
    UPDATE public.accounts
    SET is_active = NOT is_active
    WHERE id = v_aid AND vendor_id = v_vid;
    RETURN jsonb_build_object('success', true, 'message', 'Status akun berhasil diperbarui.');
  END IF;

  IF p_action = 'journal_entries' THEN
    SELECT COALESCE(jsonb_agg(jsonb_build_object(
      'id', j.id,
      'vendor_id', j.vendor_id,
      'entry_number', j.entry_number,
      'entry_date', to_char(j.entry_date, 'YYYY-MM-DD'),
      'description', j.description,
      'source_type', j.source_type::text,
      'order_reference_number', j.order_reference_number,
      'status', j.status::text,
      'created_by', j.created_by,
      'created_at', j.created_at,
      'total_amount', COALESCE((SELECT SUM(jl.debit)::float8 FROM public.journal_lines jl WHERE jl.journal_entry_id = j.id), 0),
      'lines', COALESCE((
        SELECT jsonb_agg(jsonb_build_object(
          'id', jl.id,
          'journal_entry_id', jl.journal_entry_id,
          'account_id', jl.account_id,
          'debit', jl.debit::float8,
          'credit', jl.credit::float8,
          'code', COALESCE(a.code, ''),
          'account_name', COALESCE(a.name, ''),
          'account_type', COALESCE(a.account_type::text, '')
        ) ORDER BY jl.id ASC)
        FROM public.journal_lines jl
        LEFT JOIN public.accounts a ON a.id = jl.account_id
        WHERE jl.journal_entry_id = j.id
      ), '[]'::jsonb)
    ) ORDER BY j.id DESC), '[]'::jsonb)
    INTO v_entries_json
    FROM public.journal_entries j
    WHERE j.vendor_id = v_vid;

    RETURN jsonb_build_object('success', true, 'entries', v_entries_json);
  END IF;

  IF p_action = 'create_journal_entry' THEN
    v_lines := COALESCE(p_payload->'lines', '[]'::jsonb);
    IF jsonb_typeof(v_lines) <> 'array' OR jsonb_array_length(v_lines) < 2 THEN
      RAISE EXCEPTION 'Jurnal minimal memiliki 2 baris akun.';
    END IF;

    v_tot_deb := 0;
    v_tot_crd := 0;
    FOR v_line IN SELECT * FROM jsonb_array_elements(v_lines)
    LOOP
      v_tot_deb := v_tot_deb + COALESCE(NULLIF(v_line->>'debit', '')::numeric, 0);
      v_tot_crd := v_tot_crd + COALESCE(NULLIF(v_line->>'credit', '')::numeric, 0);

      SELECT EXISTS (
        SELECT 1 FROM public.accounts
        WHERE id = COALESCE(NULLIF(v_line->>'account_id', '')::bigint, 0) AND vendor_id = v_vid
      ) INTO v_line_acc_ok;
      IF NOT v_line_acc_ok THEN
        RAISE EXCEPTION 'Akun pada baris jurnal tidak ditemukan untuk toko Anda.';
      END IF;
    END LOOP;

    IF ABS(v_tot_deb - v_tot_crd) > 0.01 OR v_tot_deb <= 0 THEN
      RAISE EXCEPTION 'Debit dan kredit harus seimbang sebelum transaksi diposting. (Debit: Rp % | Kredit: Rp %)', v_tot_deb, v_tot_crd;
    END IF;

    INSERT INTO public.journal_entries (
      vendor_id, entry_number, entry_date, description, source_type,
      order_reference_number, status, created_by
    )
    VALUES (
      v_vid,
      'JRN-TMP-' || encode(extensions.gen_random_bytes(4), 'hex'),
      COALESCE(NULLIF(p_payload->>'entry_date', '')::date, CURRENT_DATE),
      COALESCE(NULLIF(p_payload->>'description', ''), 'Transaksi Jurnal Umum'),
      CASE WHEN NULLIF(p_payload->>'order_reference_number', '') IS NOT NULL THEN 'order_ref'::public.journal_source_type ELSE 'manual'::public.journal_source_type END,
      NULLIF(p_payload->>'order_reference_number', ''),
      'posted',
      v_uid
    )
    RETURNING id INTO v_jrn_id;

    v_entry_num := 'JRN-' || to_char(CURRENT_DATE, 'YYYYMM') || '-' || lpad(v_jrn_id::text, 3, '0');
    UPDATE public.journal_entries SET entry_number = v_entry_num WHERE id = v_jrn_id;

    FOR v_line IN SELECT * FROM jsonb_array_elements(v_lines)
    LOOP
      INSERT INTO public.journal_lines (journal_entry_id, account_id, debit, credit)
      VALUES (
        v_jrn_id,
        (v_line->>'account_id')::bigint,
        COALESCE(NULLIF(v_line->>'debit', '')::numeric, 0),
        COALESCE(NULLIF(v_line->>'credit', '')::numeric, 0)
      );
    END LOOP;

    RETURN jsonb_build_object('success', true, 'message', 'Transaksi berhasil diposting ke jurnal (#' || v_entry_num || ').');
  END IF;

  IF p_action = 'general_ledger_overview'
     OR (p_action = 'general_ledger' AND COALESCE(p_params->>'overview', '') = '1') THEN
    SELECT COALESCE(jsonb_agg(sub.obj ORDER BY sub.code ASC), '[]'::jsonb),
           COALESCE(SUM(sub.mut_count), 0)::int
    INTO v_overview_json, v_total_mut
    FROM (
      SELECT
        a.code,
        COALESCE(COUNT(je.id), 0)::int AS mut_count,
        jsonb_build_object(
          'id', a.id,
          'code', a.code,
          'name', a.name,
          'account_type', a.account_type::text,
          'is_active', CASE WHEN a.is_active THEN 1 ELSE 0 END,
          'is_debit_normal', (a.account_type::text IN ('aset', 'beban', 'hpp')),
          'mutation_count', COALESCE(COUNT(je.id), 0)::int,
          'total_debit', COALESCE(SUM(jl.debit), 0)::float8,
          'total_credit', COALESCE(SUM(jl.credit), 0)::float8,
          'closing_balance', (CASE
            WHEN a.account_type::text IN ('aset', 'beban', 'hpp')
            THEN COALESCE(SUM(jl.debit), 0) - COALESCE(SUM(jl.credit), 0)
            ELSE COALESCE(SUM(jl.credit), 0) - COALESCE(SUM(jl.debit), 0)
          END)::float8,
          'current_balance', (CASE
            WHEN a.account_type::text IN ('aset', 'beban', 'hpp')
            THEN COALESCE(SUM(jl.debit), 0) - COALESCE(SUM(jl.credit), 0)
            ELSE COALESCE(SUM(jl.credit), 0) - COALESCE(SUM(jl.debit), 0)
          END)::float8
        ) AS obj
      FROM public.accounts a
      LEFT JOIN public.journal_lines jl ON jl.account_id = a.id
      LEFT JOIN public.journal_entries je ON je.id = jl.journal_entry_id AND je.status = 'posted'
      WHERE a.vendor_id = v_vid AND a.is_active = true
      GROUP BY a.id
    ) AS sub;

    RETURN jsonb_build_object(
      'success', true,
      'overview', v_overview_json,
      'total_accounts', jsonb_array_length(v_overview_json),
      'total_mutations', v_total_mut
    );
  END IF;

  IF p_action = 'general_ledger' THEN
    v_aid := COALESCE(NULLIF(p_params->>'account_id', '')::bigint, 0);
    IF v_aid = 0 THEN
      SELECT id INTO v_aid FROM public.accounts WHERE vendor_id = v_vid AND is_active = true ORDER BY code ASC LIMIT 1;
    END IF;

    SELECT * INTO v_acc FROM public.accounts WHERE id = v_aid AND vendor_id = v_vid;
    IF NOT FOUND THEN
      RAISE EXCEPTION 'Akun tidak ditemukan.';
    END IF;

    v_start_date := COALESCE(p_params->>'start_date', '');
    v_end_date := COALESCE(p_params->>'end_date', '');
    v_is_deb_norm := v_acc.account_type::text IN ('aset', 'beban', 'hpp');

    IF v_start_date <> '' THEN
      SELECT COALESCE(SUM(
        CASE WHEN v_is_deb_norm THEN (jl.debit - jl.credit) ELSE (jl.credit - jl.debit) END
      ), 0)
      INTO v_opening
      FROM public.journal_lines jl
      JOIN public.journal_entries je ON je.id = jl.journal_entry_id
      WHERE jl.account_id = v_aid
        AND je.status = 'posted'
        AND to_char(je.entry_date, 'YYYY-MM-DD') < v_start_date;
    END IF;

    v_running := v_opening;
    v_gl_entries := '[]'::jsonb;

    FOR v_row IN
      SELECT
        je.id,
        je.entry_number,
        to_char(je.entry_date, 'YYYY-MM-DD') AS entry_date_str,
        je.description,
        jl.debit::float8 AS debit,
        jl.credit::float8 AS credit
      FROM public.journal_lines jl
      JOIN public.journal_entries je ON je.id = jl.journal_entry_id
      WHERE jl.account_id = v_aid
        AND je.status = 'posted'
        AND (v_start_date = '' OR to_char(je.entry_date, 'YYYY-MM-DD') >= v_start_date)
        AND (v_end_date = '' OR to_char(je.entry_date, 'YYYY-MM-DD') <= v_end_date)
      ORDER BY je.entry_date ASC, je.id ASC
    LOOP
      v_period_deb := v_period_deb + v_row.debit;
      v_period_crd := v_period_crd + v_row.credit;
      IF v_is_deb_norm THEN
        v_running := v_running + (v_row.debit - v_row.credit);
      ELSE
        v_running := v_running + (v_row.credit - v_row.debit);
      END IF;

      v_gl_entries := v_gl_entries || jsonb_build_object(
        'id', v_row.id,
        'entry_number', v_row.entry_number,
        'entry_date', v_row.entry_date_str,
        'description', v_row.description,
        'debit', v_row.debit,
        'credit', v_row.credit,
        'running_balance', v_running::float8
      );
    END LOOP;

    RETURN jsonb_build_object(
      'success', true,
      'account', jsonb_build_object(
        'id', v_acc.id,
        'vendor_id', v_acc.vendor_id,
        'code', v_acc.code,
        'name', v_acc.name,
        'account_type', v_acc.account_type::text,
        'is_active', CASE WHEN v_acc.is_active THEN 1 ELSE 0 END
      ),
      'is_debit_normal', v_is_deb_norm,
      'opening_balance', v_opening::float8,
      'total_period_debit', v_period_deb::float8,
      'total_period_credit', v_period_crd::float8,
      'closing_balance', v_running::float8,
      'entries', v_gl_entries,
      'filter_start_date', v_start_date,
      'filter_end_date', v_end_date
    );
  END IF;

  IF p_action = 'trial_balance' THEN
    FOR v_row IN
      SELECT
        a.*,
        COALESCE(SUM(jl.debit), 0) AS deb_sum,
        COALESCE(SUM(jl.credit), 0) AS crd_sum
      FROM public.accounts a
      LEFT JOIN public.journal_lines jl ON jl.account_id = a.id
      LEFT JOIN public.journal_entries je ON je.id = jl.journal_entry_id AND je.status = 'posted'
      WHERE a.vendor_id = v_vid
      GROUP BY a.id
      ORDER BY a.code ASC
    LOOP
      v_is_deb_norm := v_row.account_type::text IN ('aset', 'beban', 'hpp');
      v_bal_deb := 0;
      v_bal_crd := 0;
      IF v_is_deb_norm THEN
        v_net := v_row.deb_sum - v_row.crd_sum;
        IF v_net >= 0 THEN v_bal_deb := v_net; ELSE v_bal_crd := ABS(v_net); END IF;
      ELSE
        v_net := v_row.crd_sum - v_row.deb_sum;
        IF v_net >= 0 THEN v_bal_crd := v_net; ELSE v_bal_deb := ABS(v_net); END IF;
      END IF;

      v_grand_deb := v_grand_deb + v_bal_deb;
      v_grand_crd := v_grand_crd + v_bal_crd;

      v_tb_rows := v_tb_rows || jsonb_build_object(
        'id', v_row.id,
        'vendor_id', v_row.vendor_id,
        'code', v_row.code,
        'name', v_row.name,
        'account_type', v_row.account_type::text,
        'is_active', CASE WHEN v_row.is_active THEN 1 ELSE 0 END,
        'balance_debit', v_bal_deb::float8,
        'balance_credit', v_bal_crd::float8
      );
    END LOOP;

    RETURN jsonb_build_object(
      'success', true,
      'as_of_date', to_char(CURRENT_DATE, 'YYYY-MM-DD'),
      'is_balanced', ABS(v_grand_deb - v_grand_crd) < 0.01,
      'grand_debit', v_grand_deb::float8,
      'grand_credit', v_grand_crd::float8,
      'rows', v_tb_rows
    );
  END IF;

  IF p_action = 'income_statement' THEN
    SELECT
      COALESCE(jsonb_agg(jsonb_build_object('code', s.code, 'name', s.name, 'amount', s.amt::float8) ORDER BY s.code ASC), '[]'::jsonb),
      COALESCE(SUM(s.amt), 0)
    INTO v_revenues, v_tot_rev
    FROM (
      SELECT a.code, a.name, (COALESCE(SUM(jl.credit), 0) - COALESCE(SUM(jl.debit), 0)) AS amt
      FROM public.accounts a
      LEFT JOIN public.journal_lines jl ON jl.account_id = a.id
      LEFT JOIN public.journal_entries je ON je.id = jl.journal_entry_id AND je.status = 'posted'
      WHERE a.vendor_id = v_vid AND a.account_type = 'pendapatan'
      GROUP BY a.id
    ) s;

    SELECT
      COALESCE(jsonb_agg(jsonb_build_object('code', s.code, 'name', s.name, 'amount', s.amt::float8) ORDER BY s.code ASC), '[]'::jsonb),
      COALESCE(SUM(s.amt), 0)
    INTO v_cogs, v_tot_cogs
    FROM (
      SELECT a.code, a.name, (COALESCE(SUM(jl.debit), 0) - COALESCE(SUM(jl.credit), 0)) AS amt
      FROM public.accounts a
      LEFT JOIN public.journal_lines jl ON jl.account_id = a.id
      LEFT JOIN public.journal_entries je ON je.id = jl.journal_entry_id AND je.status = 'posted'
      WHERE a.vendor_id = v_vid AND a.account_type = 'hpp'
      GROUP BY a.id
    ) s;

    SELECT
      COALESCE(jsonb_agg(jsonb_build_object('code', s.code, 'name', s.name, 'amount', s.amt::float8) ORDER BY s.code ASC), '[]'::jsonb),
      COALESCE(SUM(s.amt), 0)
    INTO v_expenses, v_tot_exp
    FROM (
      SELECT a.code, a.name, (COALESCE(SUM(jl.debit), 0) - COALESCE(SUM(jl.credit), 0)) AS amt
      FROM public.accounts a
      LEFT JOIN public.journal_lines jl ON jl.account_id = a.id
      LEFT JOIN public.journal_entries je ON je.id = jl.journal_entry_id AND je.status = 'posted'
      WHERE a.vendor_id = v_vid AND a.account_type = 'beban'
      GROUP BY a.id
    ) s;

    v_gross_profit := v_tot_rev - v_tot_cogs;
    v_net_income := v_gross_profit - v_tot_exp;

    RETURN jsonb_build_object(
      'success', true,
      'start_date', to_char(CURRENT_DATE, 'YYYY-MM') || '-01',
      'end_date', to_char(CURRENT_DATE, 'YYYY-MM-DD'),
      'revenues', v_revenues,
      'total_revenue', v_tot_rev::float8,
      'cogs', v_cogs,
      'total_cogs', v_tot_cogs::float8,
      'gross_profit', v_gross_profit::float8,
      'expenses', v_expenses,
      'total_expense', v_tot_exp::float8,
      'net_income', v_net_income::float8
    );
  END IF;

  IF p_action = 'balance_sheet' THEN
    SELECT
      COALESCE(jsonb_agg(jsonb_build_object('code', s.code, 'name', s.name, 'amount', s.amt::float8) ORDER BY s.code ASC), '[]'::jsonb),
      COALESCE(SUM(s.amt), 0)
    INTO v_assets, v_tot_assets
    FROM (
      SELECT a.code, a.name, (COALESCE(SUM(jl.debit), 0) - COALESCE(SUM(jl.credit), 0)) AS amt
      FROM public.accounts a
      LEFT JOIN public.journal_lines jl ON jl.account_id = a.id
      LEFT JOIN public.journal_entries je ON je.id = jl.journal_entry_id AND je.status = 'posted'
      WHERE a.vendor_id = v_vid AND a.account_type = 'aset'
      GROUP BY a.id
    ) s;

    SELECT
      COALESCE(jsonb_agg(jsonb_build_object('code', s.code, 'name', s.name, 'amount', s.amt::float8) ORDER BY s.code ASC), '[]'::jsonb),
      COALESCE(SUM(s.amt), 0)
    INTO v_liabs, v_tot_liab
    FROM (
      SELECT a.code, a.name, (COALESCE(SUM(jl.credit), 0) - COALESCE(SUM(jl.debit), 0)) AS amt
      FROM public.accounts a
      LEFT JOIN public.journal_lines jl ON jl.account_id = a.id
      LEFT JOIN public.journal_entries je ON je.id = jl.journal_entry_id AND je.status = 'posted'
      WHERE a.vendor_id = v_vid AND a.account_type = 'liabilitas'
      GROUP BY a.id
    ) s;

    SELECT
      COALESCE(jsonb_agg(jsonb_build_object('code', s.code, 'name', s.name, 'amount', s.amt::float8) ORDER BY s.code ASC), '[]'::jsonb),
      COALESCE(SUM(s.amt), 0)
    INTO v_equities, v_tot_eq_base
    FROM (
      SELECT a.code, a.name, (COALESCE(SUM(jl.credit), 0) - COALESCE(SUM(jl.debit), 0)) AS amt
      FROM public.accounts a
      LEFT JOIN public.journal_lines jl ON jl.account_id = a.id
      LEFT JOIN public.journal_entries je ON je.id = jl.journal_entry_id AND je.status = 'posted'
      WHERE a.vendor_id = v_vid AND a.account_type = 'ekuitas'
      GROUP BY a.id
    ) s;

    SELECT COALESCE(SUM(jl.credit - jl.debit), 0)
    INTO v_tot_rev
    FROM public.journal_lines jl
    JOIN public.accounts a ON a.id = jl.account_id
    JOIN public.journal_entries je ON je.id = jl.journal_entry_id
    WHERE a.vendor_id = v_vid AND a.account_type = 'pendapatan' AND je.status = 'posted';

    SELECT COALESCE(SUM(jl.debit - jl.credit), 0)
    INTO v_tot_exp
    FROM public.journal_lines jl
    JOIN public.accounts a ON a.id = jl.account_id
    JOIN public.journal_entries je ON je.id = jl.journal_entry_id
    WHERE a.vendor_id = v_vid AND a.account_type IN ('beban', 'hpp') AND je.status = 'posted';

    v_curr_earnings := v_tot_rev - v_tot_exp;
    v_tot_equity := v_tot_eq_base + v_curr_earnings;

    RETURN jsonb_build_object(
      'success', true,
      'as_of_date', to_char(CURRENT_DATE, 'YYYY-MM-DD'),
      'assets', v_assets,
      'total_assets', v_tot_assets::float8,
      'liabilities', v_liabs,
      'total_liabilities', v_tot_liab::float8,
      'equities', v_equities,
      'total_equity_base', v_tot_eq_base::float8,
      'current_period_earnings', v_curr_earnings::float8,
      'total_equity', v_tot_equity::float8,
      'total_liab_equity', (v_tot_liab + v_tot_equity)::float8,
      'is_balanced', ABS(v_tot_assets - (v_tot_liab + v_tot_equity)) < 0.01
    );
  END IF;

  RAISE EXCEPTION 'Aksi akuntansi tidak dikenal: %', p_action;
END;
$$;

-- 4. Admin Operations RPC
CREATE OR REPLACE FUNCTION public.rpc_admin_action(
  p_action TEXT,
  p_token TEXT DEFAULT NULL,
  p_payload JSONB DEFAULT '{}'::jsonb
)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, extensions
AS $$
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
  v_vid BIGINT;
  v_status TEXT;
  v_auto_days INT;
  v_ret_days INT;
  v_img_url TEXT;
BEGIN
  v_session := public.get_session_user(p_token);
  v_role := v_session->>'role';

  IF v_session IS NULL OR v_role <> 'admin' THEN
    RAISE EXCEPTION 'Akses ditolak.';
  END IF;

  IF p_action = 'overview' THEN
    SELECT COUNT(*)::int INTO v_buyers FROM public.users WHERE role = 'buyer';
    SELECT COUNT(*)::int INTO v_vendors FROM public.vendors;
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
        'login_showcase_image', COALESCE(v_cfg.login_showcase_image, 'mascot:rotate')
      )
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
      'status', v.status::text,
      'created_at', v.created_at,
      'owner_name', COALESCE(u.name, ''),
      'owner_email', COALESCE(u.email, ''),
      'total_products', COALESCE((SELECT COUNT(*)::int FROM public.products p WHERE p.vendor_id = v.id AND p.is_active = true), 0),
      'total_orders', COALESCE((SELECT COUNT(*)::int FROM public.orders o WHERE o.vendor_id = v.id), 0)
    ) ORDER BY v.id ASC), '[]'::jsonb)
    INTO v_vendors_json
    FROM public.vendors v
    LEFT JOIN public.users u ON u.id = v.owner_user_id;

    RETURN jsonb_build_object('success', true, 'vendors', v_vendors_json);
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

  RAISE EXCEPTION 'Aksi admin tidak dikenal: %', p_action;
END;
$$;

GRANT EXECUTE ON FUNCTION public.rpc_orders_action(TEXT, TEXT, JSONB, JSONB) TO anon, authenticated;
GRANT EXECUTE ON FUNCTION public.rpc_vendor_inventory_action(TEXT, TEXT, JSONB, JSONB) TO anon, authenticated;
GRANT EXECUTE ON FUNCTION public.rpc_accounting_action(TEXT, TEXT, JSONB, JSONB) TO anon, authenticated;
GRANT EXECUTE ON FUNCTION public.rpc_admin_action(TEXT, TEXT, JSONB) TO anon, authenticated;
