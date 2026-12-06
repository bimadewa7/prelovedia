-- ============================================================================
-- Migration 034 (P5-C): CMS Explore Editorial Spotlight Banners
-- Allows Admin CMS to customize the 3 Explore editorial spotlight cards
-- (image, badge, title, subtitle, target category) via marketplace_config.
-- ============================================================================

ALTER TABLE public.marketplace_config
  ADD COLUMN IF NOT EXISTS explore_banners jsonb;

UPDATE public.marketplace_config
SET explore_banners = jsonb_build_array(
  jsonb_build_object(
    'slot', 1,
    'badge', 'Pilihan Kurator',
    'title', 'Gaya Kasual Vintage Pilihan',
    'subtitle', 'Kurasi jaket denim & kemeja linen terawat.',
    'image_url', 'assets/images/denim-jacket.svg',
    'target_category', 'Pakaian'
  ),
  jsonb_build_object(
    'slot', 2,
    'badge', 'Pilihan Kurator',
    'title', 'Kamera & Audio Analog Klasik',
    'subtitle', 'Kamera Canonet QL17 & Walkman klasik.',
    'image_url', 'assets/images/canon-camera.svg',
    'target_category', 'Elektronik & Gadget'
  ),
  jsonb_build_object(
    'slot', 3,
    'badge', 'Sorotan Koleksi',
    'title', 'Kulit Patina & Jam Mekanik',
    'subtitle', 'Tas kulit asli & jam tangan Seiko otomatis.',
    'image_url', 'assets/images/vintage-watch.svg',
    'target_category', 'Tas & Aksesori'
  )
)
WHERE id = 1 AND explore_banners IS NULL;

CREATE OR REPLACE FUNCTION public.rpc_cms_explore_banners(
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
  v_cards jsonb;
  v_clean jsonb := '[]'::jsonb;
  v_item jsonb;
  v_idx int := 0;
  v_img text;
  v_badge text;
  v_title text;
  v_sub text;
  v_cat text;
  v_defaults jsonb := jsonb_build_array(
    jsonb_build_object('slot', 1, 'badge', 'Pilihan Kurator', 'title', 'Gaya Kasual Vintage Pilihan', 'subtitle', 'Kurasi jaket denim & kemeja linen terawat.', 'image_url', 'assets/images/denim-jacket.svg', 'target_category', 'Pakaian'),
    jsonb_build_object('slot', 2, 'badge', 'Pilihan Kurator', 'title', 'Kamera & Audio Analog Klasik', 'subtitle', 'Kamera Canonet QL17 & Walkman klasik.', 'image_url', 'assets/images/canon-camera.svg', 'target_category', 'Elektronik & Gadget'),
    jsonb_build_object('slot', 3, 'badge', 'Sorotan Koleksi', 'title', 'Kulit Patina & Jam Mekanik', 'subtitle', 'Tas kulit asli & jam tangan Seiko otomatis.', 'image_url', 'assets/images/vintage-watch.svg', 'target_category', 'Tas & Aksesori')
  );
BEGIN
  IF p_action = 'list' THEN
    SELECT COALESCE(explore_banners, v_defaults)
    INTO v_cards
    FROM public.marketplace_config
    WHERE id = 1;

    RETURN jsonb_build_object(
      'success', true,
      'cards', COALESCE(v_cards, v_defaults)
    );
  END IF;

  IF p_action = 'save' THEN
    v_user := public.get_session_user(p_token);
    v_role := COALESCE(v_user->>'role', '');
    v_uid := NULLIF(v_user->>'id', '')::bigint;
    IF v_role <> 'admin' OR v_uid IS NULL THEN
      RAISE EXCEPTION 'Akses ditolak. Hanya Administrator yang dapat mengubah banner halaman Jelajahi.';
    END IF;

    v_cards := p_payload->'cards';
    IF v_cards IS NULL OR jsonb_typeof(v_cards) <> 'array' OR jsonb_array_length(v_cards) < 1 OR jsonb_array_length(v_cards) > 6 THEN
      RAISE EXCEPTION 'Daftar kartu editorial Jelajahi harus berisi 1 sampai 6 kartu.';
    END IF;

    FOR v_item IN SELECT * FROM jsonb_array_elements(v_cards) LOOP
      v_idx := v_idx + 1;
      v_badge := left(btrim(COALESCE(v_item->>'badge', 'Pilihan Kurator')), 40);
      v_title := left(btrim(COALESCE(v_item->>'title', '')), 90);
      v_sub := left(btrim(COALESCE(v_item->>'subtitle', '')), 140);
      v_cat := left(btrim(COALESCE(v_item->>'target_category', 'Pakaian')), 60);
      v_img := NULLIF(btrim(COALESCE(v_item->>'image_url', '')), '');

      IF v_title = '' THEN
        RAISE EXCEPTION 'Judul kartu editorial #% tidak boleh kosong.', v_idx;
      END IF;
      IF v_img IS NULL THEN
        RAISE EXCEPTION 'Foto kartu editorial #% wajib diisi.', v_idx;
      END IF;
      IF v_img ~ '[''"<>]' OR (
        v_img !~ '^assets/images/[A-Za-z0-9._/\-]+$'
        AND v_img !~* '^https://[a-z0-9-]+\.supabase\.co/storage/v1/object/public/(?:cms-banners|product-images)/[^\s"''<>]+$'
        AND v_img !~* '^https://images\.unsplash\.com/[^\s"''<>]+$'
      ) THEN
        RAISE EXCEPTION 'URL foto kartu editorial #% tidak valid.', v_idx;
      END IF;

      v_clean := v_clean || jsonb_build_array(jsonb_build_object(
        'slot', v_idx,
        'badge', COALESCE(NULLIF(v_badge, ''), 'Pilihan Kurator'),
        'title', v_title,
        'subtitle', v_sub,
        'image_url', v_img,
        'target_category', COALESCE(NULLIF(v_cat, ''), 'Pakaian')
      ));
    END LOOP;

    UPDATE public.marketplace_config
    SET explore_banners = v_clean, updated_at = now()
    WHERE id = 1;

    PERFORM public.internal_log_admin_action(
      v_uid,
      'cms_explore_banners_save',
      'marketplace_config',
      '1',
      jsonb_build_object('count', jsonb_array_length(v_clean))
    );

    RETURN jsonb_build_object(
      'success', true,
      'message', 'Banner editorial halaman Jelajahi berhasil disimpan.',
      'cards', v_clean
    );
  END IF;

  RAISE EXCEPTION 'Aksi CMS explore banners tidak dikenali: %', p_action;
END;
$function$;

REVOKE ALL ON FUNCTION public.rpc_cms_explore_banners(text, text, jsonb) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.rpc_cms_explore_banners(text, text, jsonb) TO anon, authenticated, service_role;

NOTIFY pgrst, 'reload schema';
