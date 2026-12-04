-- Migration 013: Custom Store Banner (Vendor & Admin Upload) + Toko Populer Curation (Manual / Random)

ALTER TABLE public.vendors
  ADD COLUMN IF NOT EXISTS cover_image_url TEXT DEFAULT '',
  ADD COLUMN IF NOT EXISTS is_featured BOOLEAN DEFAULT false,
  ADD COLUMN IF NOT EXISTS featured_order INT DEFAULT 0;

ALTER TABLE public.marketplace_config
  ADD COLUMN IF NOT EXISTS trending_stores_mode VARCHAR(16) DEFAULT 'random',
  ADD COLUMN IF NOT EXISTS trending_stores_limit INT DEFAULT 4;

UPDATE public.marketplace_config
SET
  trending_stores_mode = COALESCE(NULLIF(trending_stores_mode, ''), 'random'),
  trending_stores_limit = COALESCE(trending_stores_limit, 4)
WHERE id = 1;

-- 1. Update rpc_catalog_action: return cover_image_url, is_featured, featured_order & trending config
CREATE OR REPLACE FUNCTION public.rpc_catalog_action(
  p_action TEXT,
  p_token TEXT DEFAULT NULL,
  p_params JSONB DEFAULT '{}'::jsonb,
  p_payload JSONB DEFAULT '{}'::jsonb
)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, extensions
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
      INSERT INTO public.products (vendor_id, name, category, condition_desc, price, cost_price, stock_quantity, status, description, has_variants, variant_name, variants)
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
        COALESCE(p_payload->'variants', '[]'::jsonb)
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
        IF jsonb_typeof(v_img) = 'string' THEN
          INSERT INTO public.product_images (product_id, image_path, sort_order, is_primary, is_active)
          VALUES (v_pid, trim(both '"' from v_img::text), v_idx, v_idx = 1, true);
        ELSIF COALESCE(v_img->>'path', '') <> '' THEN
          INSERT INTO public.product_images (product_id, image_path, sort_order, is_primary, is_active)
          VALUES (v_pid, v_img->>'path', v_idx, COALESCE((v_img->>'is_primary')::int, CASE WHEN v_idx = 1 THEN 1 ELSE 0 END) = 1, true);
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
    IF v_uid IS NULL OR v_role IN ('admin', 'vendor') THEN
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
    IF v_role IN ('admin', 'vendor') THEN RAISE EXCEPTION 'Akun Penjual/Admin tidak diizinkan menyimpan barang favorit.'; END IF;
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
$function$;

GRANT EXECUTE ON FUNCTION public.rpc_catalog_action(TEXT, TEXT, JSONB, JSONB) TO anon, authenticated;

-- 2. Update rpc_vendor_inventory_action: expose & update cover_image_url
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
  v_funding TEXT;
  v_auto_jrn BOOLEAN;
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

    UPDATE public.vendors
    SET
      store_name = COALESCE(NULLIF(btrim(p_payload->>'store_name'), ''), store_name),
      description = COALESCE(p_payload->>'description', description),
      whatsapp_number = COALESCE(NULLIF(btrim(p_payload->>'whatsapp_number'), ''), whatsapp_number),
      cover_image_url = CASE
        WHEN p_payload ? 'cover_image_url' THEN COALESCE(btrim(p_payload->>'cover_image_url'), '')
        ELSE cover_image_url
      END,
      status = v_status::public.vendor_status,
      updated_at = now()
    WHERE id = v_vid;

    RETURN jsonb_build_object('success', true, 'message', 'Profil & banner toko berhasil diperbarui.');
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
      'cost_price', COALESCE(p.cost_price, 0)::float8,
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
    v_funding := COALESCE(NULLIF(lower(btrim(p_payload->>'funding_source')), ''), 'kas');
    v_auto_jrn := COALESCE((p_payload->>'auto_journal')::boolean, true);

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

    IF v_auto_jrn AND COALESCE(v_prod.cost_price, 0) > 0 AND v_qty <> 0 THEN
      PERFORM public.auto_post_inventory_journal(
        v_vid, v_uid, v_prod.name, v_qty, v_prod.cost_price,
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
$$;

-- 3. Update rpc_admin_action: trending stores curation & vendor banner management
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
        'accounts', COALESCE((SELECT jsonb_agg(to_jsonb(t) ORDER BY t.id) FROM public.accounts t), '[]'::jsonb),
        'journal_entries', COALESCE((SELECT jsonb_agg(to_jsonb(t) ORDER BY t.id) FROM public.journal_entries t), '[]'::jsonb),
        'journal_lines', COALESCE((SELECT jsonb_agg(to_jsonb(t) ORDER BY t.id) FROM public.journal_lines t), '[]'::jsonb),
        'reviews', COALESCE((SELECT jsonb_agg(to_jsonb(t) ORDER BY t.id) FROM public.reviews t), '[]'::jsonb),
        'banners', COALESCE((SELECT jsonb_agg(to_jsonb(t) ORDER BY t.id) FROM public.banners t), '[]'::jsonb)
      )
    );
  END IF;

  RAISE EXCEPTION 'Aksi admin tidak dikenal: %', p_action;
END;
$$;

GRANT EXECUTE ON FUNCTION public.rpc_admin_action(TEXT, TEXT, JSONB) TO anon, authenticated;
