-- ============================================================================
-- Migration 036: Flexible CMS Site Pages Configuration (additive only)
-- Allows Admin CMS to customize announcement bar, section visibility,
-- section headings across Beranda/Jelajahi/Deals, and Footer text.
-- ============================================================================

ALTER TABLE public.marketplace_config
  ADD COLUMN IF NOT EXISTS site_pages jsonb;

CREATE OR REPLACE FUNCTION public.rpc_cms_site_pages(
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
  v_role text;
  v_uid bigint;
  v_pages jsonb;
  v_in jsonb;
  v_ann jsonb;
  v_home jsonb;
  v_exp jsonb;
  v_deals jsonb;
  v_footer jsonb;
  v_clean jsonb;
  v_defaults jsonb := jsonb_build_object(
    'announcement', jsonb_build_object(
      'enabled', false,
      'text', 'Gratis Ongkir Kurasi Mingguan & Perlindungan Rekening Escrow Aman',
      'action', 'deals'
    ),
    'home', jsonb_build_object(
      'show_quick_cats', true,
      'show_hero', true,
      'show_trending_stores', true,
      'show_featured_products', true,
      'trending_title', 'Toko Populer',
      'featured_title', 'Produk Unggulan',
      'catalog_title', 'Semua Pilihan Kurasi'
    ),
    'explore', jsonb_build_object(
      'page_title', 'Jelajahi',
      'show_editorial', true,
      'show_categories', true,
      'show_stores', true,
      'categories_title', 'Telusuri Kategori',
      'stores_title', 'Toko Pilihan'
    ),
    'deals', jsonb_build_object(
      'section_title', 'Promo Kurasi Eksklusif',
      'stock_badge', 'Stok Terbatas (1-3 Unit)'
    ),
    'footer', jsonb_build_object(
      'brand_desc', 'Marketplace barang preloved UMKM terkurasi dengan kondisi transparan dan transaksi aman.',
      'copyright_text', '© 2026 Prelovedia. Marketplace Preloved Terkurasi.'
    )
  );
BEGIN
  IF p_action = 'get' THEN
    SELECT COALESCE(site_pages, v_defaults)
    INTO v_pages
    FROM public.marketplace_config
    WHERE id = 1;

    RETURN jsonb_build_object(
      'success', true,
      'pages', COALESCE(v_pages, v_defaults)
    );
  END IF;

  IF p_action = 'save' THEN
    v_user := public.get_session_user(p_token);
    v_role := COALESCE(v_user->>'role', '');
    v_uid := NULLIF(v_user->>'id', '')::bigint;
    IF v_role <> 'admin' OR v_uid IS NULL THEN
      RAISE EXCEPTION 'Akses ditolak. Hanya Administrator yang dapat menyimpan pengaturan halaman.';
    END IF;

    v_in := COALESCE(p_payload->'pages', p_payload, '{}'::jsonb);
    IF jsonb_typeof(v_in) <> 'object' THEN
      RAISE EXCEPTION 'Format pengaturan halaman tidak valid.';
    END IF;

    v_ann := COALESCE(v_in->'announcement', '{}'::jsonb);
    v_home := COALESCE(v_in->'home', '{}'::jsonb);
    v_exp := COALESCE(v_in->'explore', '{}'::jsonb);
    v_deals := COALESCE(v_in->'deals', '{}'::jsonb);
    v_footer := COALESCE(v_in->'footer', '{}'::jsonb);

    v_clean := jsonb_build_object(
      'announcement', jsonb_build_object(
        'enabled', CASE WHEN jsonb_typeof(v_ann->'enabled') = 'boolean' THEN (v_ann->>'enabled')::boolean ELSE false END,
        'text', left(btrim(COALESCE(v_ann->>'text', 'Gratis Ongkir Kurasi Mingguan & Perlindungan Rekening Escrow Aman')), 180),
        'action', left(btrim(COALESCE(v_ann->>'action', 'deals')), 120)
      ),
      'home', jsonb_build_object(
        'show_quick_cats', CASE WHEN jsonb_typeof(v_home->'show_quick_cats') = 'boolean' THEN (v_home->>'show_quick_cats')::boolean ELSE true END,
        'show_hero', CASE WHEN jsonb_typeof(v_home->'show_hero') = 'boolean' THEN (v_home->>'show_hero')::boolean ELSE true END,
        'show_trending_stores', CASE WHEN jsonb_typeof(v_home->'show_trending_stores') = 'boolean' THEN (v_home->>'show_trending_stores')::boolean ELSE true END,
        'show_featured_products', CASE WHEN jsonb_typeof(v_home->'show_featured_products') = 'boolean' THEN (v_home->>'show_featured_products')::boolean ELSE true END,
        'trending_title', COALESCE(NULLIF(left(btrim(COALESCE(v_home->>'trending_title', '')), 80), ''), 'Toko Populer'),
        'featured_title', COALESCE(NULLIF(left(btrim(COALESCE(v_home->>'featured_title', '')), 80), ''), 'Produk Unggulan'),
        'catalog_title', COALESCE(NULLIF(left(btrim(COALESCE(v_home->>'catalog_title', '')), 80), ''), 'Semua Pilihan Kurasi')
      ),
      'explore', jsonb_build_object(
        'page_title', COALESCE(NULLIF(left(btrim(COALESCE(v_exp->>'page_title', '')), 60), ''), 'Jelajahi'),
        'show_editorial', CASE WHEN jsonb_typeof(v_exp->'show_editorial') = 'boolean' THEN (v_exp->>'show_editorial')::boolean ELSE true END,
        'show_categories', CASE WHEN jsonb_typeof(v_exp->'show_categories') = 'boolean' THEN (v_exp->>'show_categories')::boolean ELSE true END,
        'show_stores', CASE WHEN jsonb_typeof(v_exp->'show_stores') = 'boolean' THEN (v_exp->>'show_stores')::boolean ELSE true END,
        'categories_title', COALESCE(NULLIF(left(btrim(COALESCE(v_exp->>'categories_title', '')), 80), ''), 'Telusuri Kategori'),
        'stores_title', COALESCE(NULLIF(left(btrim(COALESCE(v_exp->>'stores_title', '')), 80), ''), 'Toko Pilihan')
      ),
      'deals', jsonb_build_object(
        'section_title', COALESCE(NULLIF(left(btrim(COALESCE(v_deals->>'section_title', '')), 80), ''), 'Promo Kurasi Eksklusif'),
        'stock_badge', COALESCE(NULLIF(left(btrim(COALESCE(v_deals->>'stock_badge', '')), 60), ''), 'Stok Terbatas (1-3 Unit)')
      ),
      'footer', jsonb_build_object(
        'brand_desc', COALESCE(NULLIF(left(btrim(COALESCE(v_footer->>'brand_desc', '')), 260), ''), 'Marketplace barang preloved UMKM terkurasi dengan kondisi transparan dan transaksi aman.'),
        'copyright_text', COALESCE(NULLIF(left(btrim(COALESCE(v_footer->>'copyright_text', '')), 120), ''), '© 2026 Prelovedia. Marketplace Preloved Terkurasi.')
      )
    );

    UPDATE public.marketplace_config
    SET site_pages = v_clean,
        updated_at = now()
    WHERE id = 1;

    RETURN jsonb_build_object(
      'success', true,
      'pages', v_clean
    );
  END IF;

  RAISE EXCEPTION 'Aksi CMS halaman tidak dikenali: %', p_action;
END;
$function$;

GRANT EXECUTE ON FUNCTION public.rpc_cms_site_pages(text, text, jsonb) TO anon, authenticated;
