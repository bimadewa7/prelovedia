-- ============================================================================
-- Migration 037: Review Hardening, Anonymity, Vendor Replies & Admin Moderation
-- Additive only (no DROP statements).
-- ============================================================================

ALTER TABLE public.reviews
  ADD COLUMN IF NOT EXISTS is_anonymous boolean NOT NULL DEFAULT false,
  ADD COLUMN IF NOT EXISTS vendor_reply text DEFAULT '',
  ADD COLUMN IF NOT EXISTS vendor_replied_at timestamptz,
  ADD COLUMN IF NOT EXISTS moderated_by bigint REFERENCES public.users(id),
  ADD COLUMN IF NOT EXISTS moderated_at timestamptz,
  ADD COLUMN IF NOT EXISTS moderation_note text DEFAULT '';

CREATE OR REPLACE FUNCTION public.mask_reviewer_name(
  p_name text,
  p_is_anonymous boolean DEFAULT false
)
RETURNS text
LANGUAGE plpgsql
IMMUTABLE
SET search_path TO 'public', 'pg_temp'
AS $function$
DECLARE
  v_clean text := regexp_replace(btrim(COALESCE(p_name, '')), '\s+', ' ', 'g');
  v_parts text[];
  v_part text;
  v_out text[] := ARRAY[]::text[];
BEGIN
  IF v_clean = '' THEN
    RETURN CASE WHEN COALESCE(p_is_anonymous, false) THEN 'P*** T***' ELSE 'Pembeli Terverifikasi' END;
  END IF;
  IF NOT COALESCE(p_is_anonymous, false) THEN
    RETURN v_clean;
  END IF;

  v_parts := string_to_array(v_clean, ' ');
  FOREACH v_part IN ARRAY v_parts LOOP
    IF length(v_part) > 0 THEN
      v_out := array_append(v_out, left(v_part, 1) || '***');
    END IF;
  END LOOP;

  RETURN COALESCE(NULLIF(array_to_string(v_out, ' '), ''), 'P***');
END;
$function$;

CREATE OR REPLACE FUNCTION public.rpc_reviews_action(
  p_action text,
  p_token text DEFAULT NULL,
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
  v_vendor_owner_id bigint;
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
        'Ulasan Baru Produk (' || v_rating || '★)',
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
      'total', COUNT(*)::int,
      'avg_rating', COALESCE(ROUND(AVG(r.rating), 2)::float8, 0),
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

    SELECT r.*, p.vendor_id, p.name AS product_name, v.store_name
    INTO v_rev
    FROM public.reviews r
    JOIN public.products p ON p.id = r.product_id
    JOIN public.vendors v ON v.id = p.vendor_id
    WHERE r.id = v_rid;

    IF NOT FOUND OR v_rev.vendor_id <> v_vid THEN
      RAISE EXCEPTION 'Ulasan tidak ditemukan untuk toko Anda.';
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

    RETURN jsonb_build_object(
      'success', true,
      'message', CASE WHEN v_mod_status = 'disetujui' THEN 'Ulasan ditampilkan ke publik.' ELSE 'Ulasan disembunyikan dari publik.' END
    );
  END IF;

  RAISE EXCEPTION 'Aksi ulasan tidak dikenal: %', p_action;
END;
$function$;

GRANT EXECUTE ON FUNCTION public.mask_reviewer_name(text, boolean) TO anon, authenticated;
GRANT EXECUTE ON FUNCTION public.rpc_reviews_action(text, text, jsonb) TO anon, authenticated;

-- Update rpc_store_profile to respect is_anonymous masking and include vendor_reply (up to 24 reviews)
CREATE OR REPLACE FUNCTION public.rpc_store_profile(p_vendor_id bigint)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public', 'pg_temp'
AS $function$
DECLARE
  v_vendor record;
  v_reviews jsonb;
BEGIN
  IF p_vendor_id IS NULL OR p_vendor_id <= 0 THEN
    RETURN jsonb_build_object('success', false, 'error', 'ID toko tidak valid.');
  END IF;

  SELECT
    v.id,
    v.store_name,
    COALESCE(NULLIF(v.specialty, ''), 'Toko Kurasi') AS specialty,
    COALESCE(v.description, '') AS description,
    COALESCE(NULLIF(v.city, ''), 'Indonesia') AS city,
    COALESCE(v.whatsapp_number, '') AS whatsapp_number,
    COALESCE(v.cover_image_url, '') AS cover_image_url,
    v.created_at
  INTO v_vendor
  FROM public.vendors v
  WHERE v.id = p_vendor_id
    AND v.status = 'aktif'
  LIMIT 1;

  IF NOT FOUND THEN
    RETURN jsonb_build_object('success', false, 'error', 'Toko tidak ditemukan atau tidak aktif.');
  END IF;

  SELECT COALESCE(jsonb_agg(
    jsonb_build_object(
      'id', rev.id,
      'product_id', rev.product_id,
      'product_name', rev.product_name,
      'buyer_name', rev.buyer_name,
      'rating', rev.rating,
      'comment', rev.comment,
      'vendor_reply', rev.vendor_reply,
      'vendor_replied_at', rev.vendor_replied_at,
      'created_at', rev.created_at
    )
  ), '[]'::jsonb)
  INTO v_reviews
  FROM (
    SELECT
      r.id,
      r.product_id,
      pr.name AS product_name,
      public.mask_reviewer_name(u.name, r.is_anonymous) AS buyer_name,
      r.rating,
      r.comment,
      COALESCE(r.vendor_reply, '') AS vendor_reply,
      r.vendor_replied_at,
      r.created_at
    FROM public.reviews r
    JOIN public.products pr ON pr.id = r.product_id
    LEFT JOIN public.users u ON u.id = r.buyer_user_id
    WHERE pr.vendor_id = v_vendor.id
      AND r.moderation_status = 'disetujui'
    ORDER BY r.created_at DESC, r.id DESC
    LIMIT 24
  ) rev;

  RETURN jsonb_build_object(
    'success', true,
    'vendor', jsonb_build_object(
      'id', v_vendor.id,
      'store_name', v_vendor.store_name,
      'specialty', v_vendor.specialty,
      'description', v_vendor.description,
      'city', v_vendor.city,
      'whatsapp_number', v_vendor.whatsapp_number,
      'cover_image_url', v_vendor.cover_image_url,
      'created_at', v_vendor.created_at,
      'product_count', (
        SELECT COUNT(*)::int
        FROM public.products pr
        WHERE pr.vendor_id = v_vendor.id
          AND pr.is_active = true
          AND pr.status = 'aktif'
      ),
      'sold_count', COALESCE((
        SELECT SUM(oi.quantity)::int
        FROM public.order_items oi
        JOIN public.orders o ON o.id = oi.order_id
        JOIN public.products pr ON pr.id = oi.product_id
        WHERE pr.vendor_id = v_vendor.id
          AND o.order_status = 'selesai'
      ), 0),
      'avg_rating', COALESCE((
        SELECT ROUND(AVG(r.rating), 2)::float8
        FROM public.reviews r
        JOIN public.products pr ON pr.id = r.product_id
        WHERE pr.vendor_id = v_vendor.id
          AND r.moderation_status = 'disetujui'
      ), 0),
      'review_count', COALESCE((
        SELECT COUNT(*)::int
        FROM public.reviews r
        JOIN public.products pr ON pr.id = r.product_id
        WHERE pr.vendor_id = v_vendor.id
          AND r.moderation_status = 'disetujui'
      ), 0)
    ),
    'reviews', v_reviews
  );
END;
$function$;
