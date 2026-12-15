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
  v_city_filter TEXT;
  v_min_price NUMERIC(14, 2);
  v_max_price NUMERIC(14, 2);
  v_limit INT;
  v_offset INT;
  v_pid BIGINT;
  v_old_prod RECORD;
  v_vendor_rec RECORD;
  v_new_stock INT;
  v_old_inv_val NUMERIC(14, 2) := 0;
  v_new_inv_val NUMERIC(14, 2) := 0;
  v_inv_delta_val NUMERIC(14, 2) := 0;
  v_cost_price NUMERIC(14, 2);
  v_sell_price NUMERIC(14, 2);
  v_orig_price NUMERIC(14, 2);
  v_has_variants BOOLEAN;
  v_variants JSONB;
  v_var_el JSONB;
  v_var_stock INT;
  v_var_price NUMERIC(14, 2);
  v_var_cost NUMERIC(14, 2);
  v_funding TEXT;
  v_auto_jrn BOOLEAN;
  v_bid BIGINT;
  v_is_fav BOOLEAN;
  v_products JSONB;
  v_vendors JSONB;
  v_categories JSONB;
  v_favorite_ids JSONB;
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
  v_banner_img TEXT;
BEGIN
  v_user := public.get_session_user(p_token);
  v_uid := CASE WHEN v_user IS NOT NULL THEN (v_user->>'id')::bigint ELSE NULL END;
  v_vid := CASE WHEN v_user IS NOT NULL AND v_user->>'vendor_id' IS NOT NULL THEN (v_user->>'vendor_id')::bigint ELSE NULL END;
  v_role := COALESCE(v_user->>'role', 'guest');

  IF p_action = 'products:list' THEN
    v_search := lower(btrim(COALESCE(p_params->>'search', '')));
    v_category := COALESCE(p_params->>'category', '');
    v_sort := COALESCE(p_params->>'sort', 'newest');
    v_city_filter := lower(btrim(COALESCE(p_params->>'city', '')));
    v_min_price := NULLIF(p_params->>'min_price', '')::numeric;
    v_max_price := NULLIF(p_params->>'max_price', '')::numeric;
    v_limit := LEAST(300, GREATEST(1, COALESCE(NULLIF(p_params->>'limit', '')::int, 200)));
    v_offset := GREATEST(0, COALESCE(NULLIF(p_params->>'offset', '')::int, 0));

    SELECT
      COALESCE(NULLIF(trending_stores_mode, ''), 'random'),
      COALESCE(trending_stores_limit, 4)
    INTO v_trending_mode, v_trending_limit
    FROM public.marketplace_config WHERE id = 1;

    WITH img_prim AS (
      SELECT DISTINCT ON (pi.product_id) pi.product_id, pi.image_path
      FROM public.product_images pi
      WHERE pi.is_active = true
      ORDER BY pi.product_id, pi.is_primary DESC, pi.sort_order ASC, pi.id ASC
    ),
    rev_agg AS (
      SELECT r.product_id, COUNT(*)::int AS rev_count, COALESCE(AVG(r.rating), 0)::numeric AS rev_avg
      FROM public.reviews r
      WHERE r.moderation_status = 'disetujui'
      GROUP BY r.product_id
    ),
    sold_agg AS (
      SELECT oi.product_id, COALESCE(SUM(oi.quantity), 0)::int AS sold_qty
      FROM public.order_items oi
      JOIN public.orders o ON o.id = oi.order_id
      WHERE o.order_status = 'selesai'
      GROUP BY oi.product_id
    ),
    prod_base AS (
      SELECT
        p.*,
        v.store_name,
        v.city AS vendor_city,
        v.whatsapp_number,
        COALESCE(ip.image_path, 'assets/images/denim-jacket.svg') AS primary_image,
        COALESCE(ra.rev_count, 0) AS rev_count,
        COALESCE(ra.rev_avg, 0) AS calc_rating,
        COALESCE(sa.sold_qty, 0) AS calc_sold
      FROM public.products p
      JOIN public.vendors v ON v.id = p.vendor_id
      LEFT JOIN img_prim ip ON ip.product_id = p.id
      LEFT JOIN rev_agg ra ON ra.product_id = p.id
      LEFT JOIN sold_agg sa ON sa.product_id = p.id
      WHERE p.status = 'aktif'
        AND p.is_active = true
        AND v.status = 'aktif'
        AND (v_category = '' OR v_category = 'Semua' OR p.category = v_category)
        AND (v_city_filter = '' OR lower(COALESCE(v.city, '')) LIKE '%' || v_city_filter || '%')
        AND (v_min_price IS NULL OR p.price >= v_min_price)
        AND (v_max_price IS NULL OR p.price <= v_max_price)
        AND (
          v_search = '' OR
          lower(p.name || ' ' || p.description || ' ' || p.condition_desc || ' ' || p.category || ' ' || v.store_name) LIKE '%' || v_search || '%'
        )
      ORDER BY
        CASE WHEN p.stock_quantity > 0 THEN 0 ELSE 1 END ASC,
        CASE WHEN v_sort = 'price_asc' THEN p.price END ASC NULLS LAST,
        CASE WHEN v_sort = 'price_desc' THEN p.price END DESC NULLS LAST,
        CASE WHEN v_sort = 'name_asc' THEN p.name END ASC NULLS LAST,
        CASE WHEN v_sort = 'sold_desc' THEN COALESCE(sa.sold_qty, 0) END DESC NULLS LAST,
        CASE WHEN v_sort = 'rating_desc' THEN COALESCE(ra.rev_avg, 0) END DESC NULLS LAST,
        p.id DESC
      LIMIT v_limit OFFSET v_offset
    )
    SELECT COALESCE(jsonb_agg(
      jsonb_build_object(
        'id', pb.id,
        'vendor_id', pb.vendor_id,
        'name', pb.name,
        'category', pb.category,
        'description', pb.description,
        'condition_desc', pb.condition_desc,
        'price', pb.price::float8,
        'stock_quantity', pb.stock_quantity,
        'status', pb.status::text,
        'is_active', pb.is_active,
        'has_variants', pb.has_variants,
        'variant_name', pb.variant_name,
        'variants', CASE
          WHEN v_role = 'vendor' AND v_vid = pb.vendor_id THEN pb.variants
          WHEN jsonb_typeof(pb.variants) = 'array' THEN COALESCE((SELECT jsonb_agg(ve - 'cost_price') FROM jsonb_array_elements(pb.variants) AS ve), '[]'::jsonb)
          ELSE pb.variants
        END,
        'store_name', pb.store_name,
        'store_city', COALESCE(NULLIF(pb.vendor_city, ''), 'Indonesia'),
        'whatsapp_number', pb.whatsapp_number,
        'primary_image', pb.primary_image,
        'avg_rating', ROUND(pb.calc_rating, 2)::float8,
        'review_count', pb.rev_count,
        'original_price', CASE WHEN pb.original_price IS NOT NULL AND pb.original_price > pb.price THEN pb.original_price::float8 ELSE NULL END,
        'discount_percent', CASE WHEN pb.original_price IS NOT NULL AND pb.original_price > pb.price AND pb.price > 0 THEN LEAST(90, ROUND(((pb.original_price - pb.price) / pb.original_price) * 100)::int) ELSE 0 END,
        'sold_count', pb.calc_sold,
        'created_at', pb.created_at
      )
      ORDER BY
        CASE WHEN pb.stock_quantity > 0 THEN 0 ELSE 1 END ASC,
        CASE WHEN v_sort = 'price_asc' THEN pb.price END ASC NULLS LAST,
        CASE WHEN v_sort = 'price_desc' THEN pb.price END DESC NULLS LAST,
        CASE WHEN v_sort = 'name_asc' THEN pb.name END ASC NULLS LAST,
        CASE WHEN v_sort = 'sold_desc' THEN pb.calc_sold END DESC NULLS LAST,
        CASE WHEN v_sort = 'rating_desc' THEN pb.calc_rating END DESC NULLS LAST,
        pb.id DESC
    ), '[]'::jsonb) INTO v_products
    FROM prod_base pb;

    SELECT COALESCE(jsonb_agg(DISTINCT p.category), '[]'::jsonb)
    INTO v_categories
    FROM public.products p
    JOIN public.vendors v ON v.id = p.vendor_id
    WHERE p.status = 'aktif' AND p.is_active = true AND v.status = 'aktif';

    IF v_uid IS NOT NULL AND v_role <> 'admin' THEN
      SELECT COALESCE(jsonb_agg(f.product_id), '[]'::jsonb)
      INTO v_favorite_ids
      FROM public.favorites f
      WHERE f.buyer_user_id = v_uid AND f.is_active = true;
    ELSE
      v_favorite_ids := '[]'::jsonb;
    END IF;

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
      'favorite_ids', v_favorite_ids,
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
        'original_price', CASE WHEN p.original_price IS NOT NULL THEN p.original_price::float8 ELSE NULL END,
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
        'cost_price', CASE WHEN v_role = 'vendor' AND v_vid = p.vendor_id THEN COALESCE(p.cost_price, 0)::float8 ELSE NULL END,
        'stock_quantity', p.stock_quantity,
        'status', p.status::text,
        'has_variants', p.has_variants,
        'low_stock_alert', COALESCE(p.low_stock_alert, false),
        'variant_name', p.variant_name,
        'variants', CASE
          WHEN v_role = 'vendor' AND v_vid = p.vendor_id THEN p.variants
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
          SELECT jsonb_agg(jsonb_build_object('id', r.id, 'rating', r.rating, 'comment', r.comment, 'buyer_name', public.mask_reviewer_name(u.name, r.is_anonymous), 'is_anonymous', COALESCE(r.is_anonymous, false), 'vendor_reply', COALESCE(r.vendor_reply, ''), 'vendor_replied_at', r.vendor_replied_at, 'created_at', r.created_at) ORDER BY r.id DESC)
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
        'original_price', CASE WHEN p.original_price IS NOT NULL AND p.original_price > p.price THEN p.original_price::float8 ELSE NULL END,
        'discount_percent', CASE WHEN p.original_price IS NOT NULL AND p.original_price > p.price AND p.price > 0 THEN LEAST(90, ROUND(((p.original_price - p.price) / p.original_price) * 100)::int) ELSE 0 END
      ) INTO v_product
    FROM public.products p
    JOIN public.vendors v ON v.id = p.vendor_id
    WHERE p.id = v_pid
      AND (v_role = 'admin' OR (v_role = 'vendor' AND v_vid = p.vendor_id) OR (p.status = 'aktif' AND p.is_active = true AND v.status = 'aktif'));

    IF v_product IS NULL THEN
      RAISE EXCEPTION 'Produk tidak ditemukan.';
    END IF;
    RETURN jsonb_build_object('success', true, 'product', v_product);
  END IF;

  IF p_action = 'products:save' THEN
    IF v_role <> 'vendor' OR v_vid IS NULL THEN
      RAISE EXCEPTION 'Hanya penjual yang dapat menyimpan produk.';
    END IF;
    SELECT * INTO v_vendor_rec FROM public.vendors WHERE id = v_vid;
    IF NOT FOUND OR v_vendor_rec.status = 'ditangguhkan' THEN
      RAISE EXCEPTION 'Toko Anda sedang ditangguhkan oleh administrator sehingga tidak dapat mengelola produk.';
    END IF;

    v_pid := COALESCE(NULLIF(p_payload->>'id', '')::bigint, 0);
    v_sell_price := COALESCE(NULLIF(p_payload->>'price', '')::numeric, 0);
    IF v_sell_price < 1000 THEN
      RAISE EXCEPTION 'Harga jual produk minimal Rp 1.000.';
    END IF;
    v_orig_price := NULLIF(p_payload->>'original_price', '')::numeric;
    IF v_orig_price IS NOT NULL AND v_orig_price <= v_sell_price THEN
      v_orig_price := NULL;
    END IF;

    v_new_stock := COALESCE((p_payload->>'stock_quantity')::int, 1);
    IF v_new_stock < 0 THEN
      RAISE EXCEPTION 'Stok produk tidak boleh negatif.';
    END IF;
    v_cost_price := GREATEST(0, COALESCE(NULLIF(p_payload->>'cost_price', '')::numeric, 0));
    v_funding := COALESCE(NULLIF(lower(btrim(p_payload->>'funding_source')), ''), 'kas');
    v_auto_jrn := COALESCE((p_payload->>'auto_journal')::boolean, true);
    v_has_variants := COALESCE((p_payload->>'has_variants')::boolean, false);
    v_variants := COALESCE(p_payload->'variants', '[]'::jsonb);

    IF v_has_variants THEN
      IF jsonb_typeof(v_variants) <> 'array' OR jsonb_array_length(v_variants) = 0 THEN
        RAISE EXCEPTION 'Produk bervarian wajib memiliki minimal 1 opsi varian.';
      END IF;
      v_new_stock := 0;
      v_new_inv_val := 0;
      FOR v_var_el IN SELECT * FROM jsonb_array_elements(v_variants) LOOP
        v_var_price := COALESCE(NULLIF(v_var_el->>'price', '')::numeric, 0);
        v_var_stock := COALESCE(NULLIF(v_var_el->>'stock', '')::int, -1);
        v_var_cost := GREATEST(0, COALESCE(NULLIF(v_var_el->>'cost_price', '')::numeric, v_cost_price));
        IF v_var_price < 1000 THEN
          RAISE EXCEPTION 'Harga setiap varian produk minimal Rp 1.000.';
        END IF;
        IF v_var_stock < 0 THEN
          RAISE EXCEPTION 'Stok setiap varian tidak boleh negatif.';
        END IF;
        v_new_stock := v_new_stock + v_var_stock;
        v_new_inv_val := v_new_inv_val + (v_var_stock * v_var_cost);
      END LOOP;
    ELSE
      v_variants := '[]'::jsonb;
      v_new_inv_val := v_new_stock * v_cost_price;
    END IF;

    IF v_pid > 0 THEN
      SELECT * INTO v_old_prod FROM public.products WHERE id = v_pid AND vendor_id = v_vid FOR UPDATE;
      IF NOT FOUND THEN
        RAISE EXCEPTION 'Produk tidak ditemukan.';
      END IF;

      IF p_payload ? 'loaded_stock_quantity'
         AND v_old_prod.stock_quantity <> COALESCE(NULLIF(p_payload->>'loaded_stock_quantity', '')::int, v_old_prod.stock_quantity) THEN
        RAISE EXCEPTION 'Stok produk baru saja berubah akibat transaksi pesanan. Muat ulang data produk terlebih dahulu sebelum menyimpan.';
      END IF;

      IF v_old_prod.has_variants = true AND jsonb_typeof(v_old_prod.variants) = 'array' AND jsonb_array_length(v_old_prod.variants) > 0 THEN
        SELECT COALESCE(SUM(
          GREATEST(0, COALESCE(NULLIF(ve->>'stock', '')::int, 0))
          * GREATEST(0, COALESCE(NULLIF(ve->>'cost_price', '')::numeric, COALESCE(v_old_prod.cost_price, 0)))
        ), 0)
        INTO v_old_inv_val
        FROM jsonb_array_elements(v_old_prod.variants) AS ve;
      ELSE
        v_old_inv_val := COALESCE(v_old_prod.stock_quantity, 0) * COALESCE(v_old_prod.cost_price, 0);
      END IF;

      UPDATE public.products
      SET
        name = btrim(p_payload->>'name'),
        category = COALESCE(NULLIF(btrim(p_payload->>'category'), ''), category),
        condition_desc = COALESCE(btrim(p_payload->>'condition_desc'), condition_desc),
        price = v_sell_price,
        original_price = v_orig_price,
        cost_price = v_cost_price,
        stock_quantity = v_new_stock,
        status = COALESCE((p_payload->>'status')::public.product_status, status),
        description = COALESCE(p_payload->>'description', description),
        has_variants = v_has_variants,
        low_stock_alert = CASE WHEN p_payload ? 'low_stock_alert' THEN COALESCE((p_payload->>'low_stock_alert')::boolean, false) ELSE low_stock_alert END,
        variant_name = CASE WHEN v_has_variants THEN COALESCE(p_payload->>'variant_name', '') ELSE '' END,
        variants = v_variants,
        updated_at = now()
      WHERE id = v_pid AND vendor_id = v_vid;

      IF v_new_stock <> v_old_prod.stock_quantity THEN
        INSERT INTO public.stock_movements (vendor_id, product_id, movement_type, quantity, reference_type, reason, created_by)
        VALUES (v_vid, v_pid, 'penyesuaian', v_new_stock - v_old_prod.stock_quantity, 'product_form', 'Penyesuaian stok form produk', v_uid);
      ELSIF v_has_variants AND v_variants IS DISTINCT FROM v_old_prod.variants THEN
        INSERT INTO public.stock_movements (vendor_id, product_id, movement_type, quantity, reference_type, reason, created_by)
        VALUES (v_vid, v_pid, 'penyesuaian', 0, 'product_form', 'Pembaruan varian / HPP produk', v_uid);
      END IF;

      v_inv_delta_val := v_new_inv_val - v_old_inv_val;
      IF v_auto_jrn AND ABS(v_inv_delta_val) > 0 THEN
        IF NOT v_has_variants AND NOT COALESCE(v_old_prod.has_variants, false)
           AND v_cost_price = COALESCE(v_old_prod.cost_price, 0)
           AND v_new_stock <> v_old_prod.stock_quantity THEN
          PERFORM public.auto_post_inventory_journal(
            v_vid,
            v_uid,
            btrim(p_payload->>'name'),
            v_new_stock - v_old_prod.stock_quantity,
            v_cost_price,
            'Penyesuaian stok form produk',
            v_funding
          );
        ELSE
          PERFORM public.auto_post_inventory_journal(
            v_vid,
            v_uid,
            btrim(p_payload->>'name'),
            CASE WHEN v_inv_delta_val > 0 THEN 1 ELSE -1 END,
            ABS(v_inv_delta_val),
            CASE WHEN v_new_stock = v_old_prod.stock_quantity THEN 'Revaluasi nilai HPP persediaan form produk' ELSE 'Penyesuaian nilai persediaan form produk' END,
            v_funding
          );
        END IF;
      END IF;
    ELSE
      INSERT INTO public.products (vendor_id, name, category, condition_desc, price, original_price, cost_price, stock_quantity, status, description, has_variants, variant_name, variants, low_stock_alert)
      VALUES (
        v_vid,
        btrim(p_payload->>'name'),
        COALESCE(NULLIF(btrim(p_payload->>'category'), ''), 'Pakaian'),
        COALESCE(btrim(p_payload->>'condition_desc'), 'Baik'),
        v_sell_price,
        v_orig_price,
        v_cost_price,
        v_new_stock,
        COALESCE((p_payload->>'status')::public.product_status, 'aktif'),
        COALESCE(p_payload->>'description', ''),
        v_has_variants,
        CASE WHEN v_has_variants THEN COALESCE(p_payload->>'variant_name', '') ELSE '' END,
        v_variants,
        COALESCE((p_payload->>'low_stock_alert')::boolean, false)
      )
      RETURNING id INTO v_pid;

      IF v_new_stock > 0 THEN
        INSERT INTO public.stock_movements (vendor_id, product_id, movement_type, quantity, reference_type, reason, created_by)
        VALUES (v_vid, v_pid, 'stok_awal', v_new_stock, 'initial_stock', 'Pemasukan stok awal produk baru', v_uid);

        IF v_auto_jrn AND v_new_inv_val > 0 THEN
          IF NOT v_has_variants THEN
            PERFORM public.auto_post_inventory_journal(
              v_vid, v_uid, btrim(p_payload->>'name'), v_new_stock, v_cost_price, 'Stok awal produk baru', v_funding
            );
          ELSE
            PERFORM public.auto_post_inventory_journal(
              v_vid, v_uid, btrim(p_payload->>'name'), 1, v_new_inv_val, 'Stok awal produk baru (akumulasi varian)', v_funding
            );
          END IF;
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
          IF v_img_path ~ '[''"<>]' OR (
            v_img_path !~ '^assets/images/[A-Za-z0-9._/\-]+$'
            AND v_img_path !~* '^https://[a-z0-9-]+\.supabase\.co/storage/v1/object/public/product-images/[^\s"''<>]+$'
            AND v_img_path !~* '^https://images\.unsplash\.com/[^\s"''<>]+$'
          ) THEN
            RAISE EXCEPTION 'Gambar produk wajib diunggah melalui media penyimpanan resmi Prelovedia.';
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
    SELECT * INTO v_vendor_rec FROM public.vendors WHERE id = v_vid;
    IF NOT FOUND OR v_vendor_rec.status = 'ditangguhkan' THEN
      RAISE EXCEPTION 'Toko Anda sedang ditangguhkan oleh administrator.';
    END IF;
    v_pid := (p_payload->>'id')::bigint;
    UPDATE public.products SET status = 'diarsipkan', updated_at = now() WHERE id = v_pid AND vendor_id = v_vid;
    IF NOT FOUND THEN
      RAISE EXCEPTION 'Produk tidak ditemukan atau bukan milik toko Anda.';
    END IF;
    RETURN jsonb_build_object('success', true, 'message', 'Produk berhasil diarsipkan.');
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
    v_banner_img := NULLIF(btrim(COALESCE(p_payload->>'image_url', '')), '');
    IF v_banner_img IS NOT NULL AND (
      v_banner_img ~ '[''"<>]' OR (
        v_banner_img !~ '^assets/images/[A-Za-z0-9._/\-]+$'
        AND v_banner_img !~* '^https://[a-z0-9-]+\.supabase\.co/storage/v1/object/public/(?:cms-banners|product-images)/[^\s"''<>]+$'
        AND v_banner_img !~* '^https://images\.unsplash\.com/[^\s"''<>]+$'
      )
    ) THEN
      RAISE EXCEPTION 'URL gambar banner tidak valid.';
    END IF;

    IF v_bid IS NOT NULL THEN
      UPDATE public.banners
      SET
        title = COALESCE(NULLIF(p_payload->>'title', ''), title),
        subtitle = COALESCE(p_payload->>'subtitle', subtitle),
        image_url = COALESCE(v_banner_img, image_url),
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
        COALESCE(v_banner_img, 'assets/images/banner-editorial.svg'),
        COALESCE(NULLIF(p_payload->>'cta_text', ''), 'Jelajahi Sekarang'),
        COALESCE(NULLIF(p_payload->>'target_action', ''), 'category:Pakaian'),
        COALESCE(NULLIF(p_payload->>'placement', ''), 'home'),
        true
      ) RETURNING id INTO v_bid;
    END IF;
    PERFORM public.internal_log_admin_action(v_uid, 'banner_save', 'banner', COALESCE(v_bid::text, ''), jsonb_build_object('title', COALESCE(p_payload->>'title', '')));
    RETURN jsonb_build_object('success', true, 'message', 'Banner berhasil disimpan.');
  END IF;

  IF p_action = 'banners:toggle' THEN
    IF v_role <> 'admin' THEN RAISE EXCEPTION 'Akses ditolak.'; END IF;
    v_bid := (p_payload->>'id')::bigint;
    UPDATE public.banners SET is_active = NOT is_active WHERE id = v_bid;
    PERFORM public.internal_log_admin_action(v_uid, 'banner_toggle', 'banner', v_bid::text, '{}'::jsonb);
    RETURN jsonb_build_object('success', true, 'message', 'Status banner berhasil diubah.');
  END IF;

  IF p_action = 'banners:delete' THEN
    IF v_role <> 'admin' THEN RAISE EXCEPTION 'Akses ditolak.'; END IF;
    v_bid := (p_payload->>'id')::bigint;
    UPDATE public.banners SET is_deleted = true, is_active = false WHERE id = v_bid;
    PERFORM public.internal_log_admin_action(v_uid, 'banner_delete', 'banner', v_bid::text, '{}'::jsonb);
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
    WHERE f.buyer_user_id = v_uid AND f.is_active = true AND p.status = 'aktif' AND p.is_active = true AND v.status = 'aktif';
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
    v_limit := LEAST(200, GREATEST(1, COALESCE(NULLIF(p_params->>'limit', '')::int, 100)));
    SELECT
      COALESCE((
        SELECT jsonb_agg(jsonb_build_object(
          'id', nr.id, 'type', nr.type, 'title', nr.title, 'body', nr.body,
          'target_type', nr.target_type, 'target_id', nr.target_id,
          'is_read', CASE WHEN nr.is_read THEN 1 ELSE 0 END, 'created_at', nr.created_at
        ) ORDER BY nr.id DESC)
        FROM (SELECT * FROM public.notifications WHERE user_id = v_uid ORDER BY id DESC LIMIT v_limit) nr
      ), '[]'::jsonb),
      COALESCE((SELECT COUNT(*)::int FROM public.notifications n WHERE n.user_id = v_uid AND NOT n.is_read), 0)
    INTO v_notifs, v_unread;
    RETURN jsonb_build_object('success', true, 'notifications', v_notifs, 'unread_count', v_unread);
  END IF;

  RAISE EXCEPTION 'Aksi catalog tidak dikenal: %', p_action;
END;
$function$;
