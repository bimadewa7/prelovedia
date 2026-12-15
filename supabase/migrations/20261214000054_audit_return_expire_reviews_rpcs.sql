CREATE OR REPLACE FUNCTION public.auto_post_order_return_journal(p_order_id bigint, p_user_id bigint DEFAULT NULL::bigint)
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public', 'extensions'
AS $function$
DECLARE
  v_order RECORD;
  v_orig_jrn_id BIGINT;
  v_hpp_acc BIGINT;
  v_inv_acc BIGINT;
  v_total_hpp NUMERIC(14, 2) := 0;
  v_jrn_id BIGINT;
  v_entry_num TEXT;
  v_actor BIGINT;
  v_line RECORD;
BEGIN
  SELECT * INTO v_order FROM public.orders WHERE id = p_order_id;
  IF NOT FOUND THEN RETURN; END IF;

  SELECT id INTO v_orig_jrn_id
  FROM public.journal_entries
  WHERE vendor_id = v_order.vendor_id
    AND order_reference_number = v_order.order_number
    AND source_type = 'order_ref'
    AND description NOT ILIKE 'Pembalikan Retur%'
    AND description NOT ILIKE 'Pengakuan HPP%'
  ORDER BY id ASC LIMIT 1;

  IF v_orig_jrn_id IS NULL THEN RETURN; END IF;

  IF EXISTS (
    SELECT 1 FROM public.journal_entries
    WHERE vendor_id = v_order.vendor_id
      AND order_reference_number = v_order.order_number
      AND source_type = 'order_ref'
      AND description ILIKE 'Pembalikan Retur%'
  ) THEN
    RETURN;
  END IF;

  PERFORM public.seed_vendor_standard_accounts(v_order.vendor_id);
  SELECT id INTO v_hpp_acc FROM public.accounts WHERE vendor_id = v_order.vendor_id AND code = '5101' ORDER BY id ASC LIMIT 1;
  SELECT id INTO v_inv_acc FROM public.accounts WHERE vendor_id = v_order.vendor_id AND code = '1103' ORDER BY id ASC LIMIT 1;
  v_actor := COALESCE(p_user_id, v_order.buyer_user_id);

  v_entry_num := 'JRN-' || to_char(CURRENT_DATE, 'YYYYMMDD') || '-R' || upper(encode(extensions.gen_random_bytes(3), 'hex'));
  INSERT INTO public.journal_entries (
    vendor_id, entry_number, entry_date, description, source_type, order_reference_number, status, created_by
  )
  VALUES (
    v_order.vendor_id, v_entry_num, CURRENT_DATE,
    'Pembalikan Retur penjualan pesanan #' || v_order.order_number, 'order_ref', v_order.order_number, 'posted', v_actor
  )
  RETURNING id INTO v_jrn_id;

  FOR v_line IN SELECT account_id, debit, credit FROM public.journal_lines WHERE journal_entry_id = v_orig_jrn_id LOOP
    INSERT INTO public.journal_lines (journal_entry_id, account_id, debit, credit)
    VALUES (v_jrn_id, v_line.account_id, v_line.credit, v_line.debit);
  END LOOP;

  SELECT COALESCE(SUM(oi.quantity * COALESCE(NULLIF(oi.unit_cost_snapshot, 0), p.cost_price, 0)), 0)
  INTO v_total_hpp
  FROM public.order_items oi
  LEFT JOIN public.products p ON p.id = oi.product_id
  WHERE oi.order_id = p_order_id;

  IF v_total_hpp > 0 AND v_inv_acc IS NOT NULL AND v_hpp_acc IS NOT NULL
     AND EXISTS (
       SELECT 1 FROM public.journal_entries
       WHERE vendor_id = v_order.vendor_id
         AND upper(btrim(order_reference_number)) = upper(btrim(v_order.order_number))
         AND description ILIKE 'Pengakuan HPP%'
     ) THEN
    v_entry_num := 'JRN-' || to_char(CURRENT_DATE, 'YYYYMMDD') || '-RH' || upper(encode(extensions.gen_random_bytes(2), 'hex'));
    INSERT INTO public.journal_entries (
      vendor_id, entry_number, entry_date, description, source_type, order_reference_number, status, created_by
    )
    VALUES (
      v_order.vendor_id, v_entry_num, CURRENT_DATE,
      'Pembalikan Retur HPP & pemulihan persediaan #' || v_order.order_number, 'order_ref', v_order.order_number, 'posted', v_actor
    )
    RETURNING id INTO v_jrn_id;

    INSERT INTO public.journal_lines (journal_entry_id, account_id, debit, credit)
    VALUES (v_jrn_id, v_inv_acc, v_total_hpp, 0), (v_jrn_id, v_hpp_acc, 0, v_total_hpp);
  END IF;
END;
$function$;

CREATE OR REPLACE FUNCTION public.expire_unpaid_orders()
 RETURNS integer
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public', 'extensions'
AS $function$
DECLARE
  v_ord RECORD;
  v_oi RECORD;
  v_prod RECORD;
  v_new_variants JSONB;
  v_expired_count INT := 0;
BEGIN
  PERFORM public.auto_complete_delivered_orders();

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

CREATE OR REPLACE FUNCTION public.rpc_reviews_action(p_action text, p_token text DEFAULT NULL::text, p_payload jsonb DEFAULT '{}'::jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public', 'extensions'
AS $function$
DECLARE
  v_user jsonb;
  v_uid bigint;
  v_role text;
  v_vid bigint;
  v_oid bigint;
  v_pid bigint;
  v_rid bigint;
  v_limit int;
  v_rating int;
  v_comment text;
  v_reply text;
  v_is_anon boolean;
  v_order record;
  v_prod record;
  v_rev record;
  v_mod_status text;
  v_mod_note text;
  v_exists boolean;
  v_reviews jsonb;
  v_summary jsonb;
BEGIN
  IF p_action = 'product_reviews' THEN
    v_pid := COALESCE(NULLIF(p_payload->>'product_id', '')::bigint, 0);
    v_limit := LEAST(50, GREATEST(1, COALESCE(NULLIF(p_payload->>'limit', '')::int, 20)));
    IF v_pid <= 0 THEN
      RETURN jsonb_build_object('success', true, 'reviews', '[]'::jsonb, 'total', 0);
    END IF;

    SELECT COALESCE(jsonb_agg(
      jsonb_build_object(
        'id', row_item.id,
        'rating', row_item.rating,
        'comment', row_item.comment,
        'buyer_name', row_item.buyer_name,
        'is_anonymous', row_item.is_anonymous,
        'vendor_reply', row_item.vendor_reply,
        'vendor_replied_at', row_item.vendor_replied_at,
        'created_at', row_item.created_at
      )
    ), '[]'::jsonb)
    INTO v_reviews
    FROM (
      SELECT
        r.id,
        r.rating,
        r.comment,
        public.mask_reviewer_name(u.name, r.is_anonymous) AS buyer_name,
        COALESCE(r.is_anonymous, false) AS is_anonymous,
        COALESCE(r.vendor_reply, '') AS vendor_reply,
        r.vendor_replied_at,
        r.created_at
      FROM public.reviews r
      LEFT JOIN public.users u ON u.id = r.buyer_user_id
      WHERE r.product_id = v_pid
        AND r.moderation_status = 'disetujui'
      ORDER BY r.id DESC
      LIMIT v_limit
    ) row_item;

    RETURN jsonb_build_object(
      'success', true,
      'reviews', v_reviews,
      'total', (
        SELECT COUNT(*)::int
        FROM public.reviews r
        WHERE r.product_id = v_pid
          AND r.moderation_status = 'disetujui'
      )
    );
  END IF;

  v_user := public.get_session_user(p_token);
  v_uid := NULLIF(v_user->>'id', '')::bigint;
  v_role := COALESCE(v_user->>'role', '');
  IF v_uid IS NULL THEN
    RAISE EXCEPTION 'Autentikasi diperlukan.';
  END IF;

  IF p_action = 'create' THEN
    v_oid := COALESCE(NULLIF(p_payload->>'order_id', '')::bigint, 0);
    v_pid := COALESCE(NULLIF(p_payload->>'product_id', '')::bigint, 0);
    v_rating := LEAST(5, GREATEST(1, COALESCE(NULLIF(p_payload->>'rating', '')::int, 5)));
    v_comment := btrim(COALESCE(p_payload->>'comment', ''));
    v_is_anon := CASE WHEN jsonb_typeof(p_payload->'is_anonymous') = 'boolean' THEN (p_payload->>'is_anonymous')::boolean ELSE false END;

    IF length(v_comment) < 5 THEN
      RAISE EXCEPTION 'Ulasan minimal 5 karakter agar membantu pembeli lain.';
    END IF;
    IF length(v_comment) > 1000 THEN
      RAISE EXCEPTION 'Ulasan maksimal 1000 karakter.';
    END IF;

    SELECT * INTO v_order FROM public.orders WHERE id = v_oid;
    IF NOT FOUND THEN
      RAISE EXCEPTION 'Pesanan tidak ditemukan.';
    END IF;
    IF v_order.buyer_user_id <> v_uid THEN
      RAISE EXCEPTION 'Anda tidak dapat mengulas pesanan ini.';
    END IF;
    IF v_order.order_status <> 'selesai' THEN
      RAISE EXCEPTION 'Ulasan hanya dapat diberikan setelah pesanan selesai.';
    END IF;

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
      buyer_user_id, product_id, order_id, rating, comment, moderation_status, is_anonymous
    )
    VALUES (
      v_uid, v_pid, v_oid, v_rating, v_comment, 'disetujui', v_is_anon
    );

    SELECT p.name, v.owner_user_id
    INTO v_prod
    FROM public.products p
    JOIN public.vendors v ON v.id = p.vendor_id
    WHERE p.id = v_pid;

    IF FOUND AND v_prod.owner_user_id IS NOT NULL THEN
      INSERT INTO public.notifications (user_id, type, title, body, target_type, target_id)
      VALUES (
        v_prod.owner_user_id,
        'review_new',
        'Ulasan Baru Produk (' || v_rating || ' bintang)',
        'Pembeli mengulas "' || left(COALESCE(v_prod.name, 'Produk'), 70) || '": "' || left(v_comment, 100) || '"',
        'product',
        v_pid
      );
    END IF;

    RETURN jsonb_build_object('success', true, 'message', 'Ulasan Anda berhasil disimpan.');
  END IF;

  IF p_action = 'vendor_list' THEN
    IF v_role <> 'vendor' THEN
      RAISE EXCEPTION 'Hanya pemilik toko yang dapat mengakses ulasan toko.';
    END IF;
    SELECT id INTO v_vid FROM public.vendors WHERE owner_user_id = v_uid LIMIT 1;
    IF v_vid IS NULL THEN
      RAISE EXCEPTION 'Profil toko tidak ditemukan.';
    END IF;

    SELECT jsonb_build_object(
      'total', COUNT(*) FILTER (WHERE r.moderation_status = 'disetujui')::int,
      'avg_rating', COALESCE(ROUND(AVG(r.rating) FILTER (WHERE r.moderation_status = 'disetujui'), 2)::float8, 0),
      'unreplied', COUNT(*) FILTER (WHERE COALESCE(btrim(r.vendor_reply), '') = '' AND r.moderation_status = 'disetujui')::int
    )
    INTO v_summary
    FROM public.reviews r
    JOIN public.products p ON p.id = r.product_id
    WHERE p.vendor_id = v_vid;

    SELECT COALESCE(jsonb_agg(
      jsonb_build_object(
        'id', row_item.id,
        'product_id', row_item.product_id,
        'product_name', row_item.product_name,
        'order_number', row_item.order_number,
        'buyer_name', row_item.buyer_name,
        'rating', row_item.rating,
        'comment', row_item.comment,
        'moderation_status', row_item.moderation_status,
        'vendor_reply', row_item.vendor_reply,
        'vendor_replied_at', row_item.vendor_replied_at,
        'created_at', row_item.created_at
      )
    ), '[]'::jsonb)
    INTO v_reviews
    FROM (
      SELECT
        r.id,
        r.product_id,
        p.name AS product_name,
        o.order_number,
        public.mask_reviewer_name(u.name, r.is_anonymous) AS buyer_name,
        r.rating,
        r.comment,
        r.moderation_status::text AS moderation_status,
        COALESCE(r.vendor_reply, '') AS vendor_reply,
        r.vendor_replied_at,
        r.created_at
      FROM public.reviews r
      JOIN public.products p ON p.id = r.product_id
      LEFT JOIN public.orders o ON o.id = r.order_id
      LEFT JOIN public.users u ON u.id = r.buyer_user_id
      WHERE p.vendor_id = v_vid
      ORDER BY r.created_at DESC, r.id DESC
      LIMIT 100
    ) row_item;

    RETURN jsonb_build_object(
      'success', true,
      'summary', v_summary,
      'reviews', v_reviews
    );
  END IF;

  IF p_action = 'vendor_reply' THEN
    IF v_role <> 'vendor' THEN
      RAISE EXCEPTION 'Hanya pemilik toko yang dapat membalas ulasan.';
    END IF;
    SELECT id INTO v_vid FROM public.vendors WHERE owner_user_id = v_uid LIMIT 1;
    IF v_vid IS NULL THEN
      RAISE EXCEPTION 'Profil toko tidak ditemukan.';
    END IF;

    v_rid := COALESCE(NULLIF(p_payload->>'review_id', '')::bigint, 0);
    v_reply := btrim(COALESCE(p_payload->>'reply', ''));
    IF length(v_reply) < 3 OR length(v_reply) > 600 THEN
      RAISE EXCEPTION 'Balasan ulasan harus 3 sampai 600 karakter.';
    END IF;

    SELECT r.*, p.vendor_id, p.name AS product_name, v.store_name, v.status::text AS vendor_status
    INTO v_rev
    FROM public.reviews r
    JOIN public.products p ON p.id = r.product_id
    JOIN public.vendors v ON v.id = p.vendor_id
    WHERE r.id = v_rid;

    IF NOT FOUND OR v_rev.vendor_id <> v_vid THEN
      RAISE EXCEPTION 'Ulasan tidak ditemukan untuk toko Anda.';
    END IF;
    IF v_rev.vendor_status = 'ditangguhkan' THEN
      RAISE EXCEPTION 'Toko sedang ditangguhkan sehingga tidak dapat membalas ulasan.';
    END IF;
    IF v_rev.moderation_status::text <> 'disetujui' THEN
      RAISE EXCEPTION 'Ulasan yang disembunyikan tidak dapat dibalas.';
    END IF;

    UPDATE public.reviews
    SET vendor_reply = v_reply,
        vendor_replied_at = now()
    WHERE id = v_rid;

    IF v_rev.buyer_user_id IS NOT NULL THEN
      INSERT INTO public.notifications (user_id, type, title, body, target_type, target_id)
      VALUES (
        v_rev.buyer_user_id,
        'review_reply',
        'Balasan Penjual atas Ulasan Anda',
        COALESCE(v_rev.store_name, 'Toko') || ' membalas ulasan Anda pada "' || left(COALESCE(v_rev.product_name, 'Produk'), 60) || '".',
        'order',
        v_rev.order_id
      );
    END IF;

    RETURN jsonb_build_object('success', true, 'message', 'Balasan ulasan berhasil disimpan.');
  END IF;

  IF p_action = 'admin_list' THEN
    IF v_role <> 'admin' THEN
      RAISE EXCEPTION 'Akses ditolak. Khusus Administrator.';
    END IF;

    SELECT COALESCE(jsonb_agg(
      jsonb_build_object(
        'id', row_item.id,
        'product_id', row_item.product_id,
        'product_name', row_item.product_name,
        'store_name', row_item.store_name,
        'order_number', row_item.order_number,
        'buyer_name', row_item.buyer_name,
        'is_anonymous', row_item.is_anonymous,
        'rating', row_item.rating,
        'comment', row_item.comment,
        'vendor_reply', row_item.vendor_reply,
        'moderation_status', row_item.moderation_status,
        'moderation_note', row_item.moderation_note,
        'created_at', row_item.created_at
      )
    ), '[]'::jsonb)
    INTO v_reviews
    FROM (
      SELECT
        r.id,
        r.product_id,
        p.name AS product_name,
        v.store_name,
        o.order_number,
        COALESCE(NULLIF(u.name, ''), 'Pembeli') AS buyer_name,
        COALESCE(r.is_anonymous, false) AS is_anonymous,
        r.rating,
        r.comment,
        COALESCE(r.vendor_reply, '') AS vendor_reply,
        r.moderation_status::text AS moderation_status,
        COALESCE(r.moderation_note, '') AS moderation_note,
        r.created_at
      FROM public.reviews r
      JOIN public.products p ON p.id = r.product_id
      JOIN public.vendors v ON v.id = p.vendor_id
      LEFT JOIN public.orders o ON o.id = r.order_id
      LEFT JOIN public.users u ON u.id = r.buyer_user_id
      ORDER BY r.created_at DESC, r.id DESC
      LIMIT 150
    ) row_item;

    RETURN jsonb_build_object('success', true, 'reviews', v_reviews);
  END IF;

  IF p_action = 'admin_moderate' THEN
    IF v_role <> 'admin' THEN
      RAISE EXCEPTION 'Akses ditolak. Khusus Administrator.';
    END IF;

    v_rid := COALESCE(NULLIF(p_payload->>'review_id', '')::bigint, 0);
    v_mod_status := COALESCE(p_payload->>'moderation_status', '');
    v_mod_note := left(btrim(COALESCE(p_payload->>'moderation_note', '')), 300);
    IF v_mod_status NOT IN ('disetujui', 'ditolak', 'menunggu') THEN
      RAISE EXCEPTION 'Status moderasi tidak valid.';
    END IF;

    UPDATE public.reviews
    SET moderation_status = v_mod_status::public.review_mod_status,
        moderated_by = v_uid,
        moderated_at = now(),
        moderation_note = v_mod_note
    WHERE id = v_rid;

    IF NOT FOUND THEN
      RAISE EXCEPTION 'Ulasan tidak ditemukan.';
    END IF;

    PERFORM public.internal_log_admin_action(
      v_uid,
      'moderate_review',
      'review',
      v_rid::text,
      jsonb_build_object('status', v_mod_status, 'note', v_mod_note)
    );

    RETURN jsonb_build_object(
      'success', true,
      'message', CASE WHEN v_mod_status = 'disetujui' THEN 'Ulasan ditampilkan ke publik.' ELSE 'Ulasan disembunyikan dari publik.' END
    );
  END IF;

  RAISE EXCEPTION 'Aksi ulasan tidak dikenal: %', p_action;
END;
$function$;
