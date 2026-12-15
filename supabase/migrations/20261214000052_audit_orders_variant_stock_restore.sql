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

    IF v_escalate AND v_prev_ret_status IN ('ditolak', 'menunggu_persetujuan') THEN
      v_ret_req := COALESCE(v_order.return_request, '{}'::jsonb) || jsonb_build_object(
        'status', 'mediasi_admin',
        'escalated_at', now(),
        'escalation_notes', COALESCE(NULLIF(btrim(p_payload->>'notes'), ''), 'Pembeli meminta peninjauan mediasi Admin.')
      );
    ELSE
      v_ret_req := jsonb_build_object(
        'requested_at', now(),
        'reason', COALESCE(NULLIF(p_payload->>'reason', ''), 'Barang rusak / tidak sesuai'),
        'notes', COALESCE(p_payload->>'notes', ''),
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
      payment_status = CASE WHEN v_new_status = 'dibatalkan' THEN 'dibatalkan'::public.payment_status_type ELSE payment_status END,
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
$function$;
