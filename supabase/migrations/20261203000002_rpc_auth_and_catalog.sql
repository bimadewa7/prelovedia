CREATE OR REPLACE FUNCTION public.get_session_user(p_token text)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public', 'extensions'
AS $function$
DECLARE
  v_user RECORD;
  v_vendor RECORD;
BEGIN
  IF p_token IS NULL OR btrim(p_token) = '' THEN
    RETURN NULL;
  END IF;

  SELECT u.*
  INTO v_user
  FROM public.user_sessions s
  JOIN public.users u ON u.id = s.user_id
  WHERE s.token = p_token
    AND s.expires_at > now()
    AND u.status = 'active'
  LIMIT 1;

  IF NOT FOUND THEN
    RETURN NULL;
  END IF;

  SELECT v.* INTO v_vendor
  FROM public.vendors v
  WHERE v.owner_user_id = v_user.id
  LIMIT 1;

  RETURN jsonb_build_object(
    'id', v_user.id,
    'name', v_user.name,
    'email', v_user.email,
    'phone', COALESCE(v_user.phone, ''),
    'role', v_user.role::text,
    'status', v_user.status::text,
    'city', COALESCE(v_user.city, ''),
    'shipping_address', COALESCE(v_user.shipping_address, ''),
    'vendor_id', v_vendor.id,
    'store_name', v_vendor.store_name,
    'store_status', CASE WHEN v_vendor.id IS NOT NULL THEN v_vendor.status::text ELSE NULL END,
    'store_specialty', v_vendor.specialty,
    'store_city', v_vendor.city,
    'whatsapp_number', COALESCE(v_vendor.whatsapp_number, v_user.phone),
    'created_at', v_user.created_at
  );
END;
$function$
;

CREATE OR REPLACE FUNCTION public.rpc_auth_action(p_action text, p_token text DEFAULT NULL::text, p_payload jsonb DEFAULT '{}'::jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public', 'extensions'
AS $function$
DECLARE
  v_user JSONB;
  v_user_rec RECORD;
  v_raw_id TEXT;
  v_id_lower TEXT;
  v_digits TEXT;
  v_norm_phone TEXT;
  v_pwd TEXT;
  v_expected_role TEXT;
  v_token TEXT;
  v_role TEXT;
  v_name TEXT;
  v_email TEXT;
  v_phone TEXT;
  v_store_name TEXT;
  v_specialty TEXT;
  v_city TEXT;
  v_desc TEXT;
  v_pay_type public.payment_method_type;
  v_pay_provider TEXT;
  v_pay_number TEXT;
  v_pay_holder TEXT;
  v_init_cap NUMERIC(14,2);
  v_new_uid BIGINT;
  v_new_vid BIGINT;
  v_cash_acc_id BIGINT;
  v_cap_acc_id BIGINT;
  v_new_jrn_id BIGINT;
  v_entry_num TEXT;
  v_showcase TEXT;
BEGIN
  IF p_action = 'login_config' THEN
    SELECT COALESCE(login_showcase_image, 'mascot:rotate') INTO v_showcase
    FROM public.marketplace_config WHERE id = 1;
    RETURN jsonb_build_object('success', true, 'login_showcase_image', COALESCE(v_showcase, 'mascot:rotate'));
  END IF;

  IF p_action = 'me' THEN
    v_user := public.get_session_user(p_token);
    RETURN jsonb_build_object('success', true, 'user', v_user);
  END IF;

  IF p_action = 'logout' THEN
    IF p_token IS NOT NULL AND btrim(p_token) <> '' THEN
      UPDATE public.user_sessions SET expires_at = now() - interval '1 second' WHERE token = p_token;
    END IF;
    RETURN jsonb_build_object('success', true, 'message', 'Berhasil keluar.');
  END IF;

  IF p_action = 'login' THEN
    v_raw_id := btrim(COALESCE(p_payload->>'identifier', p_payload->>'email', ''));
    v_id_lower := lower(v_raw_id);
    v_digits := regexp_replace(v_raw_id, '[^0-9]', '', 'g');
    v_norm_phone := CASE WHEN length(v_digits) >= 8 THEN public.normalize_phone_id(v_raw_id) ELSE '' END;
    v_pwd := COALESCE(p_payload->>'password', '');
    v_expected_role := btrim(COALESCE(p_payload->>'expected_role', ''));

    SELECT * INTO v_user_rec FROM public.users WHERE lower(email) = v_id_lower LIMIT 1;

    IF NOT FOUND AND v_norm_phone <> '' THEN
      SELECT u.* INTO v_user_rec
      FROM public.users u
      LEFT JOIN public.vendors v ON v.owner_user_id = u.id
      WHERE public.normalize_phone_id(u.phone) = v_norm_phone
         OR public.normalize_phone_id(v.whatsapp_number) = v_norm_phone
      LIMIT 1;
    END IF;

    IF NOT FOUND AND v_raw_id <> '' THEN
      SELECT u.* INTO v_user_rec
      FROM public.vendors v
      JOIN public.users u ON u.id = v.owner_user_id
      WHERE lower(v.store_name) = v_id_lower
      LIMIT 1;
    END IF;

    IF NOT FOUND THEN
      RAISE EXCEPTION 'Akun atau kata sandi tidak sesuai.';
    END IF;

    IF v_user_rec.password_hash IS NULL OR extensions.crypt(v_pwd, v_user_rec.password_hash) <> v_user_rec.password_hash THEN
      RAISE EXCEPTION 'Akun atau kata sandi tidak sesuai.';
    END IF;

    IF v_user_rec.status = 'suspended' THEN
      RAISE EXCEPTION 'Akun Anda sedang ditangguhkan.';
    END IF;

    IF v_expected_role = 'vendor' AND v_user_rec.role = 'buyer' THEN
      RAISE EXCEPTION 'Akun ini terdaftar sebagai Pembeli. Silakan masuk melalui tab Pembeli atau daftar akun Penjual baru.';
    END IF;
    IF v_expected_role = 'buyer' AND v_user_rec.role = 'vendor' THEN
      RAISE EXCEPTION 'Akun ini terdaftar sebagai Penjual Toko. Silakan masuk melalui tab Penjual / Toko.';
    END IF;

    v_token := encode(extensions.gen_random_bytes(32), 'hex');
    INSERT INTO public.user_sessions (token, user_id) VALUES (v_token, v_user_rec.id);

    RETURN jsonb_build_object(
      'success', true,
      'message', 'Berhasil masuk.',
      'token', v_token,
      'user', public.get_session_user(v_token)
    );
  END IF;

  IF p_action = 'register' THEN
    v_role := CASE WHEN p_payload->>'role' = 'vendor' THEN 'vendor' ELSE 'buyer' END;
    v_name := btrim(COALESCE(p_payload->>'name', ''));
    v_email := lower(btrim(COALESCE(p_payload->>'email', '')));
    v_pwd := COALESCE(p_payload->>'password', '');

    IF length(v_name) < 2 THEN
      RAISE EXCEPTION 'Nama lengkap minimal 2 karakter.';
    END IF;
    IF v_email !~ '^[^[:space:]@]+@[^[:space:]@]+\.[^[:space:]@]+$' THEN
      RAISE EXCEPTION 'Format alamat email tidak valid.';
    END IF;
    IF EXISTS (SELECT 1 FROM public.users WHERE lower(email) = v_email) THEN
      RAISE EXCEPTION 'Email sudah terdaftar. Silakan masuk atau gunakan email lain.';
    END IF;
    IF length(v_pwd) < 6 THEN
      RAISE EXCEPTION 'Kata sandi minimal 6 karakter.';
    END IF;

    IF v_role = 'buyer' THEN
      v_phone := btrim(COALESCE(p_payload->>'phone', ''));
      v_norm_phone := public.normalize_phone_id(v_phone);
      IF length(v_norm_phone) < 9 OR length(v_norm_phone) > 15 THEN
        RAISE EXCEPTION 'Nomor HP / WhatsApp pembeli wajib valid (9 sampai 15 digit).';
      END IF;
      IF EXISTS (SELECT 1 FROM public.users WHERE public.normalize_phone_id(phone) = v_norm_phone) THEN
        RAISE EXCEPTION 'Nomor HP / WhatsApp sudah terdaftar. Silakan masuk ke akun Anda.';
      END IF;

      INSERT INTO public.users (name, email, phone, password_hash, role, status, city, shipping_address)
      VALUES (
        v_name,
        v_email,
        v_phone,
        extensions.crypt(v_pwd, extensions.gen_salt('bf')),
        'buyer',
        'active',
        btrim(COALESCE(p_payload->>'city', '')),
        btrim(COALESCE(p_payload->>'shipping_address', ''))
      )
      RETURNING id INTO v_new_uid;

      INSERT INTO public.notifications (user_id, type, title, body, target_type, target_id)
      VALUES (
        v_new_uid,
        'welcome_buyer',
        'Selamat Datang di Prelovedia',
        format('Halo %s, akun pembeli Anda aktif dan siap digunakan untuk berbelanja.', v_name),
        'catalog',
        0
      );

      v_token := encode(extensions.gen_random_bytes(32), 'hex');
      INSERT INTO public.user_sessions (token, user_id) VALUES (v_token, v_new_uid);

      RETURN jsonb_build_object(
        'success', true,
        'message', 'Akun pembeli berhasil dibuat dan langsung aktif.',
        'token', v_token,
        'user', public.get_session_user(v_token)
      );
    END IF;

    v_phone := btrim(COALESCE(p_payload->>'whatsapp_number', p_payload->>'phone', ''));
    v_norm_phone := public.normalize_phone_id(v_phone);
    v_store_name := btrim(COALESCE(p_payload->>'store_name', ''));
    v_specialty := btrim(COALESCE(p_payload->>'specialty', 'Fashion Kurasi'));
    v_city := btrim(COALESCE(p_payload->>'city', ''));
    v_desc := btrim(COALESCE(p_payload->>'description', ''));
    v_pay_type := CASE WHEN p_payload->>'payment_type' = 'ewallet' THEN 'ewallet'::public.payment_method_type ELSE 'bank_transfer'::public.payment_method_type END;
    v_pay_provider := btrim(COALESCE(p_payload->>'payment_provider', ''));
    v_pay_number := btrim(COALESCE(p_payload->>'payment_account_number', ''));
    v_pay_holder := btrim(COALESCE(NULLIF(p_payload->>'payment_account_name', ''), v_name));
    v_init_cap := COALESCE(NULLIF(btrim(p_payload->>'initial_capital'), '')::numeric, 0);

    IF length(v_norm_phone) < 9 OR length(v_norm_phone) > 15 THEN
      RAISE EXCEPTION 'Nomor WhatsApp toko wajib valid (9 sampai 15 digit).';
    END IF;
    IF EXISTS (SELECT 1 FROM public.users WHERE public.normalize_phone_id(phone) = v_norm_phone)
       OR EXISTS (SELECT 1 FROM public.vendors WHERE public.normalize_phone_id(whatsapp_number) = v_norm_phone) THEN
      RAISE EXCEPTION 'Nomor WhatsApp ini sudah digunakan akun lain.';
    END IF;
    IF length(v_store_name) < 3 THEN
      RAISE EXCEPTION 'Nama toko preloved minimal 3 karakter.';
    END IF;
    IF EXISTS (SELECT 1 FROM public.vendors WHERE lower(store_name) = lower(v_store_name)) THEN
      RAISE EXCEPTION 'Nama toko sudah digunakan. Silakan pilih nama toko lain.';
    END IF;
    IF v_city = '' THEN
      RAISE EXCEPTION 'Kota asal pengiriman toko wajib diisi.';
    END IF;
    IF length(v_desc) < 10 THEN
      RAISE EXCEPTION 'Deskripsi kurasi toko minimal 10 karakter.';
    END IF;
    IF v_pay_provider = '' OR v_pay_number = '' OR v_pay_holder = '' THEN
      RAISE EXCEPTION 'Lengkapi nama bank/e-wallet, nomor rekening, dan nama pemilik rekening.';
    END IF;

    INSERT INTO public.users (name, email, phone, password_hash, role, status, city)
    VALUES (
      v_name,
      v_email,
      v_phone,
      extensions.crypt(v_pwd, extensions.gen_salt('bf')),
      'vendor',
      'active',
      v_city
    )
    RETURNING id INTO v_new_uid;

    INSERT INTO public.vendors (owner_user_id, store_name, specialty, city, description, whatsapp_number, status)
    VALUES (v_new_uid, v_store_name, v_specialty, v_city, v_desc, v_phone, 'aktif')
    RETURNING id INTO v_new_vid;

    PERFORM public.seed_vendor_standard_accounts(v_new_vid);

    INSERT INTO public.vendor_payment_methods (vendor_id, type, display_name, account_name, account_number, instructions, is_active)
    VALUES (
      v_new_vid,
      v_pay_type,
      v_pay_provider,
      v_pay_holder,
      v_pay_number,
      COALESCE(NULLIF(btrim(p_payload->>'payment_instructions'), ''), format('Transfer ke %s (%s) a.n. %s, lalu unggah bukti pembayaran.', v_pay_provider, v_pay_number, v_pay_holder)),
      true
    );

    IF v_init_cap > 0 THEN
      SELECT id INTO v_cash_acc_id FROM public.accounts WHERE vendor_id = v_new_vid AND code = '1101' LIMIT 1;
      SELECT id INTO v_cap_acc_id FROM public.accounts WHERE vendor_id = v_new_vid AND code = '3101' LIMIT 1;
      IF v_cash_acc_id IS NOT NULL AND v_cap_acc_id IS NOT NULL THEN
        v_entry_num := 'JRN-' || to_char(CURRENT_DATE, 'YYYYMMDD') || '-001';
        INSERT INTO public.journal_entries (vendor_id, entry_number, entry_date, description, source_type, status, created_by)
        VALUES (
          v_new_vid,
          v_entry_num,
          CURRENT_DATE,
          format('Setoran modal kerja awal pembukaan toko %s', v_store_name),
          'manual',
          'posted',
          v_new_uid
        )
        RETURNING id INTO v_new_jrn_id;

        INSERT INTO public.journal_lines (journal_entry_id, account_id, debit, credit)
        VALUES
          (v_new_jrn_id, v_cash_acc_id, v_init_cap, 0),
          (v_new_jrn_id, v_cap_acc_id, 0, v_init_cap);
      END IF;
    END IF;

    INSERT INTO public.notifications (user_id, type, title, body, target_type, target_id)
    VALUES (
      v_new_uid,
      'welcome_vendor',
      'Toko Berhasil Dibuka',
      format('Toko "%s" beserta rekening pembayaran dan 13 akun pembukuan SAK EMKM siap digunakan.', v_store_name),
      'vendor',
      v_new_vid
    );

    v_token := encode(extensions.gen_random_bytes(32), 'hex');
    INSERT INTO public.user_sessions (token, user_id) VALUES (v_token, v_new_uid);

    RETURN jsonb_build_object(
      'success', true,
      'message', format('Toko "%s" berhasil dibuka dan siap menerima pesanan.', v_store_name),
      'token', v_token,
      'user', public.get_session_user(v_token)
    );
  END IF;

  IF p_action = 'update_profile' THEN
    v_user := public.get_session_user(p_token);
    IF v_user IS NULL THEN
      RAISE EXCEPTION 'Harap login terlebih dahulu.';
    END IF;

    UPDATE public.users
    SET
      name = COALESCE(NULLIF(btrim(p_payload->>'name'), ''), name),
      phone = CASE WHEN p_payload ? 'phone' THEN COALESCE(btrim(p_payload->>'phone'), '') ELSE phone END,
      city = CASE WHEN p_payload ? 'city' THEN COALESCE(btrim(p_payload->>'city'), '') ELSE city END,
      shipping_address = CASE WHEN p_payload ? 'shipping_address' THEN COALESCE(btrim(p_payload->>'shipping_address'), '') ELSE shipping_address END,
      password_hash = CASE WHEN length(btrim(COALESCE(p_payload->>'password', ''))) >= 6 THEN extensions.crypt(btrim(p_payload->>'password'), extensions.gen_salt('bf')) ELSE password_hash END,
      updated_at = now()
    WHERE id = (v_user->>'id')::bigint;

    IF v_user->>'role' = 'vendor' THEN
      UPDATE public.vendors
      SET
        store_name = COALESCE(NULLIF(btrim(p_payload->>'store_name'), ''), store_name),
        whatsapp_number = CASE WHEN p_payload ? 'whatsapp_number' THEN COALESCE(NULLIF(btrim(p_payload->>'whatsapp_number'), ''), whatsapp_number) ELSE whatsapp_number END,
        city = CASE WHEN p_payload ? 'city' THEN COALESCE(btrim(p_payload->>'city'), '') ELSE city END,
        specialty = CASE WHEN p_payload ? 'specialty' THEN COALESCE(btrim(p_payload->>'specialty'), specialty) ELSE specialty END,
        description = CASE WHEN p_payload ? 'description' THEN COALESCE(p_payload->>'description', '') ELSE description END,
        updated_at = now()
      WHERE owner_user_id = (v_user->>'id')::bigint;
    END IF;

    RETURN jsonb_build_object(
      'success', true,
      'message', 'Profil akun berhasil diperbarui.',
      'user', public.get_session_user(p_token)
    );
  END IF;

  RAISE EXCEPTION 'Aksi auth tidak dikenal: %', p_action;
END;
$function$
;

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
  v_pid BIGINT;
  v_old_stock INT;
  v_new_stock INT;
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
      END IF;
    ELSE
      INSERT INTO public.products (vendor_id, name, category, condition_desc, price, stock_quantity, status, description, has_variants, variant_name, variants)
      VALUES (
        v_vid,
        btrim(p_payload->>'name'),
        COALESCE(NULLIF(btrim(p_payload->>'category'), ''), 'Pakaian'),
        COALESCE(btrim(p_payload->>'condition_desc'), 'Baik'),
        (p_payload->>'price')::numeric,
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
$function$
;

GRANT EXECUTE ON FUNCTION public.get_session_user(TEXT) TO anon, authenticated;
GRANT EXECUTE ON FUNCTION public.seed_vendor_standard_accounts(BIGINT) TO anon, authenticated;
GRANT EXECUTE ON FUNCTION public.rpc_auth_action(TEXT, TEXT, JSONB) TO anon, authenticated;
GRANT EXECUTE ON FUNCTION public.rpc_catalog_action(TEXT, TEXT, JSONB, JSONB) TO anon, authenticated;
