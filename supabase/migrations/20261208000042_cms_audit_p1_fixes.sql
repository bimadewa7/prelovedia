-- ============================================================================
-- Migration 042: CMS Category Audit P1 Fixes
-- 1. Enforce at least 1 active category so vendors can always add products.
-- 2. Propagate category renames to banners.target_action,
--    site_pages.announcement.action, site_pages.home.quick_buttons,
--    and explore_banners.target_category alongside products.category.
-- 3. Safely support PostgREST schema reload notification.
-- ============================================================================

CREATE OR REPLACE FUNCTION public.rpc_cms_categories(
  p_action text,
  p_token text DEFAULT NULL::text,
  p_payload jsonb DEFAULT '{}'::jsonb
)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public', 'extensions'
AS $function$
DECLARE
  v_user JSONB;
  v_uid BIGINT;
  v_raw JSONB;
  v_default JSONB;
  v_in JSONB;
  v_renames JSONB;
  v_ren_item JSONB;
  v_from_cat TEXT;
  v_to_cat TEXT;
  v_clean JSONB := '[]'::jsonb;
  v_seen TEXT[] := ARRAY[]::text[];
  v_item JSONB;
  v_name TEXT;
  v_name_lower TEXT;
  v_label TEXT;
  v_short_label TEXT;
  v_icon TEXT;
  v_show_quick BOOLEAN;
  v_show_home BOOLEAN;
  v_show_explore BOOLEAN;
  v_is_active BOOLEAN;
  v_active_count INT := 0;
  v_idx INT := 0;
  v_site_pages JSONB;
  v_explore_banners JSONB;
BEGIN
  v_default := jsonb_build_array(
    jsonb_build_object('name', 'Pakaian', 'label', 'Pakaian Vintage', 'short_label', 'Pakaian', 'icon', 'shirt', 'show_quick_bar', true, 'show_home_card', true, 'show_explore', true, 'is_active', true, 'sort_order', 1),
    jsonb_build_object('name', 'Tas & Aksesori', 'label', 'Tas & Aksesori', 'short_label', 'Tas', 'icon', 'bag', 'show_quick_bar', true, 'show_home_card', true, 'show_explore', true, 'is_active', true, 'sort_order', 2),
    jsonb_build_object('name', 'Sepatu', 'label', 'Sepatu & Boots', 'short_label', 'Sepatu', 'icon', 'shoe', 'show_quick_bar', true, 'show_home_card', true, 'show_explore', true, 'is_active', true, 'sort_order', 3),
    jsonb_build_object('name', 'Elektronik & Gadget', 'label', 'Audio & Kamera', 'short_label', 'Elektronik', 'icon', 'camera', 'show_quick_bar', true, 'show_home_card', true, 'show_explore', true, 'is_active', true, 'sort_order', 4),
    jsonb_build_object('name', 'Hobi & Koleksi', 'label', 'Hobi & Koleksi', 'short_label', 'Hobi', 'icon', 'sparkle', 'show_quick_bar', false, 'show_home_card', true, 'show_explore', true, 'is_active', true, 'sort_order', 5),
    jsonb_build_object('name', 'Umum', 'label', 'Umum', 'short_label', 'Umum', 'icon', 'tag', 'show_quick_bar', false, 'show_home_card', false, 'show_explore', false, 'is_active', true, 'sort_order', 6)
  );

  IF p_action = 'list' THEN
    SELECT custom_categories INTO v_raw FROM public.marketplace_config WHERE id = 1;
    IF v_raw IS NULL OR jsonb_typeof(v_raw) <> 'array' OR jsonb_array_length(v_raw) = 0 THEN
      v_raw := v_default;
    END IF;
    RETURN jsonb_build_object(
      'success', true,
      'categories', v_raw
    );
  END IF;

  IF p_action = 'save' THEN
    v_user := public.get_session_user(p_token);
    v_uid := NULLIF(COALESCE(v_user->>'id', ''), '')::bigint;
    IF v_user IS NULL OR COALESCE(v_user->>'role', '') <> 'admin' OR v_uid IS NULL THEN
      RAISE EXCEPTION 'Akses ditolak. Hanya Administrator yang dapat mengatur kategori.';
    END IF;

    v_in := COALESCE(p_payload->'categories', '[]'::jsonb);
    IF jsonb_typeof(v_in) <> 'array' OR jsonb_array_length(v_in) < 1 OR jsonb_array_length(v_in) > 24 THEN
      RAISE EXCEPTION 'Daftar kategori harus berisi 1 sampai 24 kategori.';
    END IF;

    FOR v_item IN SELECT value FROM jsonb_array_elements(v_in) LOOP
      v_name := left(btrim(COALESCE(v_item->>'name', '')), 50);
      IF length(v_name) < 2 THEN
        RAISE EXCEPTION 'Nama setiap kategori minimal 2 karakter.';
      END IF;
      v_name_lower := lower(v_name);
      IF v_name_lower = ANY(v_seen) THEN
        RAISE EXCEPTION 'Nama kategori "%" tidak boleh duplikat.', v_name;
      END IF;
      v_seen := array_append(v_seen, v_name_lower);

      v_idx := v_idx + 1;
      v_label := COALESCE(NULLIF(left(btrim(COALESCE(v_item->>'label', '')), 60), ''), v_name);
      v_short_label := COALESCE(NULLIF(left(btrim(COALESCE(v_item->>'short_label', '')), 24), ''), v_name);
      v_icon := lower(btrim(COALESCE(v_item->>'icon', 'tag')));
      IF v_icon NOT IN ('shirt', 'bag', 'shoe', 'camera', 'sparkle', 'tag', 'watch', 'home', 'book', 'music', 'gift', 'star') THEN
        v_icon := 'tag';
      END IF;

      v_show_quick := CASE WHEN jsonb_typeof(v_item->'show_quick_bar') = 'boolean' THEN (v_item->>'show_quick_bar')::boolean ELSE true END;
      v_show_home := CASE WHEN jsonb_typeof(v_item->'show_home_card') = 'boolean' THEN (v_item->>'show_home_card')::boolean ELSE true END;
      v_show_explore := CASE WHEN jsonb_typeof(v_item->'show_explore') = 'boolean' THEN (v_item->>'show_explore')::boolean ELSE true END;
      v_is_active := CASE WHEN jsonb_typeof(v_item->'is_active') = 'boolean' THEN (v_item->>'is_active')::boolean ELSE true END;

      IF v_is_active THEN
        v_active_count := v_active_count + 1;
      END IF;

      v_clean := v_clean || jsonb_build_array(jsonb_build_object(
        'name', v_name,
        'label', v_label,
        'short_label', v_short_label,
        'icon', v_icon,
        'show_quick_bar', v_show_quick,
        'show_home_card', v_show_home,
        'show_explore', v_show_explore,
        'is_active', v_is_active,
        'sort_order', v_idx
      ));
    END LOOP;

    IF v_active_count < 1 THEN
      RAISE EXCEPTION 'Minimal harus ada 1 kategori yang aktif agar penjual dapat menambahkan produk.';
    END IF;

    SELECT site_pages, explore_banners
    INTO v_site_pages, v_explore_banners
    FROM public.marketplace_config
    WHERE id = 1;

    v_renames := COALESCE(p_payload->'renames', '[]'::jsonb);
    IF jsonb_typeof(v_renames) = 'array' THEN
      FOR v_ren_item IN SELECT value FROM jsonb_array_elements(v_renames) LOOP
        v_from_cat := btrim(COALESCE(v_ren_item->>'from', ''));
        v_to_cat := left(btrim(COALESCE(v_ren_item->>'to', '')), 50);
        IF v_from_cat <> '' AND length(v_to_cat) >= 2 AND v_from_cat <> v_to_cat AND lower(v_to_cat) = ANY(v_seen) THEN
          UPDATE public.products
          SET category = v_to_cat, updated_at = now()
          WHERE category = v_from_cat;

          UPDATE public.banners
          SET target_action = 'category:' || v_to_cat
          WHERE target_action = 'category:' || v_from_cat;

          IF jsonb_typeof(v_site_pages) = 'object' THEN
            IF COALESCE(v_site_pages->'announcement'->>'action', '') = 'category:' || v_from_cat THEN
              v_site_pages := jsonb_set(
                v_site_pages,
                '{announcement,action}',
                to_jsonb('category:' || v_to_cat),
                true
              );
            END IF;

            IF jsonb_typeof(v_site_pages->'home'->'quick_buttons') = 'array' THEN
              v_site_pages := jsonb_set(
                v_site_pages,
                '{home,quick_buttons}',
                COALESCE(
                  (
                    SELECT jsonb_agg(
                      CASE
                        WHEN COALESCE(elem->>'action', '') = 'category:' || v_from_cat
                          THEN jsonb_set(elem, '{action}', to_jsonb('category:' || v_to_cat), true)
                        ELSE elem
                      END
                    )
                    FROM jsonb_array_elements(v_site_pages->'home'->'quick_buttons') elem
                  ),
                  '[]'::jsonb
                ),
                true
              );
            END IF;
          END IF;

          IF jsonb_typeof(v_explore_banners) = 'array' THEN
            v_explore_banners := COALESCE(
              (
                SELECT jsonb_agg(
                  CASE
                    WHEN COALESCE(card->>'target_category', '') = v_from_cat
                      THEN jsonb_set(card, '{target_category}', to_jsonb(v_to_cat), true)
                    ELSE card
                  END
                )
                FROM jsonb_array_elements(v_explore_banners) card
              ),
              v_explore_banners
            );
          END IF;
        END IF;
      END LOOP;
    END IF;

    UPDATE public.marketplace_config
    SET custom_categories = v_clean,
        site_pages = COALESCE(v_site_pages, site_pages),
        explore_banners = COALESCE(v_explore_banners, explore_banners),
        updated_at = now()
    WHERE id = 1;

    PERFORM public.internal_log_admin_action(
      v_uid,
      'save_categories',
      'marketplace_config',
      '1',
      jsonb_build_object('count', jsonb_array_length(v_clean), 'active_count', v_active_count)
    );

    RETURN jsonb_build_object(
      'success', true,
      'categories', v_clean
    );
  END IF;

  RAISE EXCEPTION 'Aksi kategori CMS tidak dikenal: %', p_action;
END;
$function$;

GRANT EXECUTE ON FUNCTION public.rpc_cms_categories(text, text, jsonb) TO anon, authenticated, service_role;
NOTIFY pgrst, 'reload schema';
