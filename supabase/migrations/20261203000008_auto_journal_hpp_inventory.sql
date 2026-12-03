-- =====================================================================
-- Prelovedia PostgreSQL Migration 008:
-- Automatic SAK EMKM Journaling for Inventory Additions, Sales, HPP & Returns
-- =====================================================================

-- 1. Schema updates: add per-product cost_price (Harga Modal / HPP) and order_items unit_cost_snapshot
ALTER TABLE public.products
  ADD COLUMN IF NOT EXISTS cost_price NUMERIC(14, 2) NOT NULL DEFAULT 0 CHECK (cost_price >= 0);

ALTER TABLE public.order_items
  ADD COLUMN IF NOT EXISTS unit_cost_snapshot NUMERIC(14, 2) NOT NULL DEFAULT 0;

-- Backfill existing seeded products so HPP values align with journal seeds
UPDATE public.products SET cost_price = 110000 WHERE id = 1 AND cost_price = 0;
UPDATE public.products SET cost_price = 55000  WHERE id = 3 AND cost_price = 0;
UPDATE public.products
SET cost_price = ROUND((price * 0.60) / 1000.0) * 1000
WHERE cost_price = 0 AND price > 0;

UPDATE public.order_items oi
SET unit_cost_snapshot = COALESCE(p.cost_price, 0)
FROM public.products p
WHERE p.id = oi.product_id AND oi.unit_cost_snapshot = 0;

-- 2. Helper: Auto-post Inventory Addition / Opname Reduction Journal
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
  v_entry_num TEXT;
  v_jrn_id BIGINT;
  v_src TEXT;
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
    IF v_src = 'utang' THEN
      v_credit_acc := v_ap_acc;
    ELSIF v_src = 'modal' THEN
      v_credit_acc := v_cap_acc;
    ELSE
      v_credit_acc := v_cash_acc;
    END IF;

    IF v_inv_acc IS NULL OR v_credit_acc IS NULL THEN
      RETURN NULL;
    END IF;

    INSERT INTO public.journal_entries (
      vendor_id, entry_number, entry_date, description, source_type, status, created_by
    )
    VALUES (
      p_vendor_id,
      v_entry_num,
      CURRENT_DATE,
      'Penambahan persediaan otomatis: ' || COALESCE(NULLIF(btrim(p_product_name), ''), 'Produk')
        || ' (+' || p_qty_delta || ' unit @ Rp' || to_char(p_unit_cost, 'FM999G999G999') || ') - '
        || COALESCE(NULLIF(btrim(p_reason), ''), 'Stok masuk'),
      'manual',
      'posted',
      p_user_id
    )
    RETURNING id INTO v_jrn_id;

    INSERT INTO public.journal_lines (journal_entry_id, account_id, debit, credit)
    VALUES
      (v_jrn_id, v_inv_acc, v_amount, 0),
      (v_jrn_id, v_credit_acc, 0, v_amount);
  ELSE
    IF v_hpp_acc IS NULL OR v_inv_acc IS NULL THEN
      RETURN NULL;
    END IF;

    INSERT INTO public.journal_entries (
      vendor_id, entry_number, entry_date, description, source_type, status, created_by
    )
    VALUES (
      p_vendor_id,
      v_entry_num,
      CURRENT_DATE,
      'Pengurangan persediaan opname otomatis: ' || COALESCE(NULLIF(btrim(p_product_name), ''), 'Produk')
        || ' (' || p_qty_delta || ' unit @ Rp' || to_char(p_unit_cost, 'FM999G999G999') || ') - '
        || COALESCE(NULLIF(btrim(p_reason), ''), 'Penyesuaian stok'),
      'manual',
      'posted',
      p_user_id
    )
    RETURNING id INTO v_jrn_id;

    INSERT INTO public.journal_lines (journal_entry_id, account_id, debit, credit)
    VALUES
      (v_jrn_id, v_hpp_acc, v_amount, 0),
      (v_jrn_id, v_inv_acc, 0, v_amount);
  END IF;

  RETURN v_jrn_id;
END;
$$;

-- 3. Helper: Auto-post Order Sale, Commission & HPP Journals
CREATE OR REPLACE FUNCTION public.auto_post_order_sale_journal(
  p_order_id BIGINT,
  p_user_id BIGINT DEFAULT NULL
)
RETURNS VOID
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, extensions
AS $$
DECLARE
  v_order RECORD;
  v_cash_acc BIGINT;
  v_rev_acc BIGINT;
  v_comm_exp_acc BIGINT;
  v_comm_liab_acc BIGINT;
  v_hpp_acc BIGINT;
  v_inv_acc BIGINT;
  v_total_hpp NUMERIC(14, 2) := 0;
  v_jrn_id BIGINT;
  v_entry_num TEXT;
  v_actor BIGINT;
BEGIN
  SELECT * INTO v_order FROM public.orders WHERE id = p_order_id;
  IF NOT FOUND THEN
    RETURN;
  END IF;

  -- Idempotency check
  IF EXISTS (
    SELECT 1 FROM public.journal_entries
    WHERE vendor_id = v_order.vendor_id
      AND order_reference_number = v_order.order_number
      AND source_type = 'order_ref'
      AND description NOT ILIKE 'Pembalikan Retur%'
  ) THEN
    RETURN;
  END IF;

  PERFORM public.seed_vendor_standard_accounts(v_order.vendor_id);

  SELECT id INTO v_cash_acc      FROM public.accounts WHERE vendor_id = v_order.vendor_id AND code = '1101' ORDER BY id ASC LIMIT 1;
  SELECT id INTO v_rev_acc       FROM public.accounts WHERE vendor_id = v_order.vendor_id AND code = '4101' ORDER BY id ASC LIMIT 1;
  SELECT id INTO v_comm_exp_acc  FROM public.accounts WHERE vendor_id = v_order.vendor_id AND code = '6101' ORDER BY id ASC LIMIT 1;
  SELECT id INTO v_comm_liab_acc FROM public.accounts WHERE vendor_id = v_order.vendor_id AND code = '2102' ORDER BY id ASC LIMIT 1;
  SELECT id INTO v_hpp_acc       FROM public.accounts WHERE vendor_id = v_order.vendor_id AND code = '5101' ORDER BY id ASC LIMIT 1;
  SELECT id INTO v_inv_acc       FROM public.accounts WHERE vendor_id = v_order.vendor_id AND code = '1103' ORDER BY id ASC LIMIT 1;

  v_actor := COALESCE(p_user_id, v_order.buyer_user_id);

  -- A. Sale & Platform Commission Journal
  IF COALESCE(v_order.subtotal, 0) > 0 AND v_cash_acc IS NOT NULL AND v_rev_acc IS NOT NULL THEN
    v_entry_num := 'JRN-' || to_char(CURRENT_DATE, 'YYYYMMDD') || '-S' || upper(encode(extensions.gen_random_bytes(3), 'hex'));
    INSERT INTO public.journal_entries (
      vendor_id, entry_number, entry_date, description, source_type, order_reference_number, status, created_by
    )
    VALUES (
      v_order.vendor_id,
      v_entry_num,
      CURRENT_DATE,
      'Penjualan otomatis pesanan #' || v_order.order_number,
      'order_ref',
      v_order.order_number,
      'posted',
      v_actor
    )
    RETURNING id INTO v_jrn_id;

    INSERT INTO public.journal_lines (journal_entry_id, account_id, debit, credit)
    VALUES
      (v_jrn_id, v_cash_acc, v_order.subtotal, 0),
      (v_jrn_id, v_rev_acc, 0, v_order.subtotal);

    IF COALESCE(v_order.commission_amount, 0) > 0 AND v_comm_exp_acc IS NOT NULL AND v_comm_liab_acc IS NOT NULL THEN
      INSERT INTO public.journal_lines (journal_entry_id, account_id, debit, credit)
      VALUES
        (v_jrn_id, v_comm_exp_acc, v_order.commission_amount, 0),
        (v_jrn_id, v_comm_liab_acc, 0, v_order.commission_amount);
    END IF;
  END IF;

  -- B. HPP Recognition Journal
  SELECT COALESCE(SUM(oi.quantity * COALESCE(NULLIF(oi.unit_cost_snapshot, 0), p.cost_price, 0)), 0)
  INTO v_total_hpp
  FROM public.order_items oi
  LEFT JOIN public.products p ON p.id = oi.product_id
  WHERE oi.order_id = p_order_id;

  IF v_total_hpp > 0 AND v_hpp_acc IS NOT NULL AND v_inv_acc IS NOT NULL THEN
    v_entry_num := 'JRN-' || to_char(CURRENT_DATE, 'YYYYMMDD') || '-H' || upper(encode(extensions.gen_random_bytes(3), 'hex'));
    INSERT INTO public.journal_entries (
      vendor_id, entry_number, entry_date, description, source_type, order_reference_number, status, created_by
    )
    VALUES (
      v_order.vendor_id,
      v_entry_num,
      CURRENT_DATE,
      'Pengakuan HPP otomatis pesanan #' || v_order.order_number,
      'order_ref',
      v_order.order_number,
      'posted',
      v_actor
    )
    RETURNING id INTO v_jrn_id;

    INSERT INTO public.journal_lines (journal_entry_id, account_id, debit, credit)
    VALUES
      (v_jrn_id, v_hpp_acc, v_total_hpp, 0),
      (v_jrn_id, v_inv_acc, 0, v_total_hpp);
  END IF;
END;
$$;

-- 4. Helper: Auto-reverse Sale, Commission & HPP Journals on Approved Return
CREATE OR REPLACE FUNCTION public.auto_post_order_return_journal(
  p_order_id BIGINT,
  p_user_id BIGINT DEFAULT NULL
)
RETURNS VOID
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, extensions
AS $$
DECLARE
  v_order RECORD;
  v_cash_acc BIGINT;
  v_rev_acc BIGINT;
  v_comm_exp_acc BIGINT;
  v_comm_liab_acc BIGINT;
  v_hpp_acc BIGINT;
  v_inv_acc BIGINT;
  v_total_hpp NUMERIC(14, 2) := 0;
  v_jrn_id BIGINT;
  v_entry_num TEXT;
  v_actor BIGINT;
BEGIN
  SELECT * INTO v_order FROM public.orders WHERE id = p_order_id;
  IF NOT FOUND THEN
    RETURN;
  END IF;

  -- Only reverse if a sale journal exists and reversal was not yet posted
  IF NOT EXISTS (
    SELECT 1 FROM public.journal_entries
    WHERE vendor_id = v_order.vendor_id
      AND order_reference_number = v_order.order_number
      AND source_type = 'order_ref'
      AND description NOT ILIKE 'Pembalikan Retur%'
  ) THEN
    RETURN;
  END IF;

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

  SELECT id INTO v_cash_acc      FROM public.accounts WHERE vendor_id = v_order.vendor_id AND code = '1101' ORDER BY id ASC LIMIT 1;
  SELECT id INTO v_rev_acc       FROM public.accounts WHERE vendor_id = v_order.vendor_id AND code = '4101' ORDER BY id ASC LIMIT 1;
  SELECT id INTO v_comm_exp_acc  FROM public.accounts WHERE vendor_id = v_order.vendor_id AND code = '6101' ORDER BY id ASC LIMIT 1;
  SELECT id INTO v_comm_liab_acc FROM public.accounts WHERE vendor_id = v_order.vendor_id AND code = '2102' ORDER BY id ASC LIMIT 1;
  SELECT id INTO v_hpp_acc       FROM public.accounts WHERE vendor_id = v_order.vendor_id AND code = '5101' ORDER BY id ASC LIMIT 1;
  SELECT id INTO v_inv_acc       FROM public.accounts WHERE vendor_id = v_order.vendor_id AND code = '1103' ORDER BY id ASC LIMIT 1;

  v_actor := COALESCE(p_user_id, v_order.buyer_user_id);

  -- Reverse Sale & Commission
  IF COALESCE(v_order.subtotal, 0) > 0 AND v_rev_acc IS NOT NULL AND v_cash_acc IS NOT NULL THEN
    v_entry_num := 'JRN-' || to_char(CURRENT_DATE, 'YYYYMMDD') || '-R' || upper(encode(extensions.gen_random_bytes(3), 'hex'));
    INSERT INTO public.journal_entries (
      vendor_id, entry_number, entry_date, description, source_type, order_reference_number, status, created_by
    )
    VALUES (
      v_order.vendor_id,
      v_entry_num,
      CURRENT_DATE,
      'Pembalikan Retur penjualan pesanan #' || v_order.order_number,
      'order_ref',
      v_order.order_number,
      'posted',
      v_actor
    )
    RETURNING id INTO v_jrn_id;

    INSERT INTO public.journal_lines (journal_entry_id, account_id, debit, credit)
    VALUES
      (v_jrn_id, v_rev_acc, v_order.subtotal, 0),
      (v_jrn_id, v_cash_acc, 0, v_order.subtotal);

    IF COALESCE(v_order.commission_amount, 0) > 0 AND v_comm_liab_acc IS NOT NULL AND v_comm_exp_acc IS NOT NULL THEN
      INSERT INTO public.journal_lines (journal_entry_id, account_id, debit, credit)
      VALUES
        (v_jrn_id, v_comm_liab_acc, v_order.commission_amount, 0),
        (v_jrn_id, v_comm_exp_acc, 0, v_order.commission_amount);
    END IF;
  END IF;

  -- Reverse HPP back into Inventory (1103)
  SELECT COALESCE(SUM(oi.quantity * COALESCE(NULLIF(oi.unit_cost_snapshot, 0), p.cost_price, 0)), 0)
  INTO v_total_hpp
  FROM public.order_items oi
  LEFT JOIN public.products p ON p.id = oi.product_id
  WHERE oi.order_id = p_order_id;

  IF v_total_hpp > 0 AND v_inv_acc IS NOT NULL AND v_hpp_acc IS NOT NULL THEN
    v_entry_num := 'JRN-' || to_char(CURRENT_DATE, 'YYYYMMDD') || '-RH' || upper(encode(extensions.gen_random_bytes(2), 'hex'));
    INSERT INTO public.journal_entries (
      vendor_id, entry_number, entry_date, description, source_type, order_reference_number, status, created_by
    )
    VALUES (
      v_order.vendor_id,
      v_entry_num,
      CURRENT_DATE,
      'Pembalikan Retur HPP & pemulihan persediaan #' || v_order.order_number,
      'order_ref',
      v_order.order_number,
      'posted',
      v_actor
    )
    RETURNING id INTO v_jrn_id;

    INSERT INTO public.journal_lines (journal_entry_id, account_id, debit, credit)
    VALUES
      (v_jrn_id, v_inv_acc, v_total_hpp, 0),
      (v_jrn_id, v_hpp_acc, 0, v_total_hpp);
  END IF;
END;
$$;

-- 5. Update rpc_catalog_action: support cost_price & auto_post_inventory_journal on products:save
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
BEGIN
  v_user := public.get_session_user(p_token);
  v_uid := CASE WHEN v_user IS NOT NULL THEN (v_user->>'id')::bigint ELSE NULL END;
  v_vid := CASE WHEN v_user IS NOT NULL AND v_user->>'vendor_id' IS NOT NULL THEN (v_user->>'vendor_id')::bigint ELSE NULL END;
  v_role := COALESCE(v_user->>'role', 'guest');

  IF p_action = 'products:list' THEN
    v_search := lower(btrim(COALESCE(p_params->>'search', '')));
    v_category := COALESCE(p_params->>'category', '');
    v_sort := COALESCE(p_params->>'sort', 'newest');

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
        COALESCE(pb.rev_avg, 4.5 + (pb.id % 5) * 0.1) AS calc_rating,
        (pb.id * 3 + pb.rev_count * 4 + 4)::int AS calc_sold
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
        'variants', pc.variants,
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
        'product_count', (SELECT COUNT(*)::int FROM public.products pr WHERE pr.vendor_id = v.id AND pr.is_active = true AND pr.status = 'aktif'),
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
      ORDER BY v.id ASC
    ), '[]'::jsonb) INTO v_vendors
    FROM public.vendors v WHERE v.status = 'aktif';

    RETURN jsonb_build_object('success', true, 'products', v_products, 'categories', v_categories, 'vendors', v_vendors);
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
        'cost_price', COALESCE(p.cost_price, 0)::float8,
        'stock_quantity', p.stock_quantity,
        'status', p.status::text,
        'has_variants', p.has_variants,
        'variant_name', p.variant_name,
        'variants', p.variants,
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
        'avg_rating', COALESCE((SELECT ROUND(AVG(r.rating), 2)::float8 FROM public.reviews r WHERE r.product_id = p.id AND r.moderation_status = 'disetujui'), 4.8),
        'sold_count', (p.id * 3 + (SELECT COUNT(*)::int FROM public.reviews r WHERE r.product_id = p.id AND r.moderation_status = 'disetujui') * 4 + 4),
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

-- 6. Update rpc_vendor_inventory_action: include cost_price and auto_post_inventory_journal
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

-- 7. Update rpc_orders_action: snapshot unit_cost_snapshot & auto-post Sale/HPP/Return journals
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
        'unit_cost', COALESCE(v_prod.cost_price, 0),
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
    SET payment_status = 'diterima', order_status = 'diproses', paid_at = COALESCE(paid_at, now()), updated_at = now()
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

    PERFORM public.auto_post_order_sale_journal(v_oid, v_uid);

    RETURN jsonb_build_object(
      'success', true,
      'message', 'Pesanan #' || v_order.order_number || ' berhasil ditandai Lunas dan jurnal penjualan/HPP dicatat otomatis.'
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

      PERFORM public.auto_post_order_sale_journal(v_oid, v_uid);

      RETURN jsonb_build_object('success', true, 'message', 'Pembayaran diterima, pesanan diproses, dan jurnal penjualan/HPP dicatat otomatis.');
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

GRANT EXECUTE ON FUNCTION public.auto_post_inventory_journal(BIGINT, BIGINT, TEXT, INT, NUMERIC, TEXT, TEXT) TO anon, authenticated;
GRANT EXECUTE ON FUNCTION public.auto_post_order_sale_journal(BIGINT, BIGINT) TO anon, authenticated;
GRANT EXECUTE ON FUNCTION public.auto_post_order_return_journal(BIGINT, BIGINT) TO anon, authenticated;
GRANT EXECUTE ON FUNCTION public.rpc_catalog_action(TEXT, TEXT, JSONB, JSONB) TO anon, authenticated;
GRANT EXECUTE ON FUNCTION public.rpc_vendor_inventory_action(TEXT, TEXT, JSONB, JSONB) TO anon, authenticated;
GRANT EXECUTE ON FUNCTION public.rpc_orders_action(TEXT, TEXT, JSONB, JSONB) TO anon, authenticated;
