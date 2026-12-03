-- Migration 013: Profile Management (Customer & Vendor) + Province Location
-- Adds province column to users and vendors, updates get_session_user,
-- and provides atomic rpc_profile_action (update_profile & change_password).

ALTER TABLE public.users
  ADD COLUMN IF NOT EXISTS province VARCHAR(80) DEFAULT '';

ALTER TABLE public.vendors
  ADD COLUMN IF NOT EXISTS province VARCHAR(80) DEFAULT '';

-- Backfill demo stores with accurate Indonesian provinces if empty
UPDATE public.vendors SET province = 'Jawa Barat' WHERE lower(city) LIKE '%bandung%' AND COALESCE(province, '') = '';
UPDATE public.vendors SET province = 'DKI Jakarta' WHERE lower(city) LIKE '%jakarta%' AND COALESCE(province, '') = '';
UPDATE public.vendors SET province = 'DI Yogyakarta' WHERE lower(city) LIKE '%yogyakarta%' AND COALESCE(province, '') = '';
UPDATE public.vendors SET province = 'Jawa Timur' WHERE lower(city) LIKE '%surabaya%' AND COALESCE(province, '') = '';

-- Sync owner user province from vendor if user province is empty
UPDATE public.users u
SET province = v.province
FROM public.vendors v
WHERE v.owner_user_id = u.id
  AND COALESCE(u.province, '') = ''
  AND COALESCE(v.province, '') <> '';

-- Update get_session_user to include province & store_province
CREATE OR REPLACE FUNCTION public.get_session_user(p_token TEXT)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, extensions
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
    AND u.deleted_at IS NULL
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
    'province', COALESCE(v_user.province, ''),
    'city', COALESCE(v_user.city, ''),
    'shipping_address', COALESCE(v_user.shipping_address, ''),
    'vendor_id', v_vendor.id,
    'store_name', v_vendor.store_name,
    'store_status', CASE WHEN v_vendor.id IS NOT NULL THEN v_vendor.status::text ELSE NULL END,
    'store_specialty', v_vendor.specialty,
    'store_province', COALESCE(v_vendor.province, ''),
    'store_city', COALESCE(v_vendor.city, ''),
    'whatsapp_number', COALESCE(v_vendor.whatsapp_number, v_user.phone),
    'has_recovery_code', (v_user.recovery_code_hash IS NOT NULL),
    'email_verified', (v_user.email_verified_at IS NOT NULL),
    'created_at', v_user.created_at
  );
END;
$function$;

GRANT EXECUTE ON FUNCTION public.get_session_user(TEXT) TO anon, authenticated;

-- Dedicated RPC for Profile Update & Password Change (Customer & Vendor)
CREATE OR REPLACE FUNCTION public.rpc_profile_action(
  p_action TEXT,
  p_token TEXT DEFAULT NULL,
  p_payload JSONB DEFAULT '{}'::jsonb
)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, extensions
AS $function$
DECLARE
  v_session JSONB;
  v_uid BIGINT;
  v_user RECORD;
  v_vendor RECORD;
  v_name TEXT;
  v_email TEXT;
  v_phone TEXT;
  v_norm_phone TEXT;
  v_province TEXT;
  v_city TEXT;
  v_address TEXT;
  v_cur_pw TEXT;
  v_new_pw TEXT;
  v_email_changed BOOLEAN := false;
BEGIN
  v_session := public.get_session_user(p_token);
  IF v_session IS NULL THEN
    RETURN jsonb_build_object('success', false, 'message', 'Sesi tidak valid. Silakan masuk kembali.');
  END IF;

  v_uid := (v_session->>'id')::bigint;
  SELECT * INTO v_user FROM public.users WHERE id = v_uid AND deleted_at IS NULL LIMIT 1;
  IF NOT FOUND THEN
    RETURN jsonb_build_object('success', false, 'message', 'Akun tidak ditemukan.');
  END IF;

  SELECT * INTO v_vendor FROM public.vendors WHERE owner_user_id = v_uid LIMIT 1;

  IF p_action = 'update_profile' THEN
    v_name := btrim(COALESCE(p_payload->>'name', v_user.name));
    v_email := lower(btrim(COALESCE(p_payload->>'email', v_user.email)));
    v_phone := btrim(COALESCE(p_payload->>'phone', COALESCE(v_user.phone, '')));
    v_province := btrim(COALESCE(p_payload->>'province', COALESCE(v_user.province, '')));
    v_city := btrim(COALESCE(p_payload->>'city', COALESCE(v_user.city, '')));
    v_address := btrim(COALESCE(p_payload->>'shipping_address', COALESCE(v_user.shipping_address, '')));
    v_cur_pw := COALESCE(p_payload->>'current_password', '');

    IF length(v_name) < 2 THEN
      RETURN jsonb_build_object('success', false, 'message', 'Nama lengkap minimal 2 karakter.');
    END IF;

    IF v_email = '' OR v_email !~ '^[a-z0-9._%+\-]+@[a-z0-9.\-]+\.[a-z]{2,}$' THEN
      RETURN jsonb_build_object('success', false, 'message', 'Format email tidak valid.');
    END IF;

    v_email_changed := (v_email <> lower(v_user.email));
    IF v_email_changed THEN
      IF v_email !~ '^[a-z0-9._%+\-]+@gmail\.com$' AND v_user.role::text <> 'admin' THEN
        RETURN jsonb_build_object('success', false, 'message', 'Email baru harus menggunakan akun @gmail.com.');
      END IF;
      IF v_cur_pw = '' OR crypt(v_cur_pw, v_user.password_hash) <> v_user.password_hash THEN
        RETURN jsonb_build_object('success', false, 'message', 'Kata sandi saat ini wajib benar untuk mengubah alamat email.');
      END IF;
      IF EXISTS (SELECT 1 FROM public.users WHERE lower(email) = v_email AND id <> v_uid AND deleted_at IS NULL) THEN
        RETURN jsonb_build_object('success', false, 'message', 'Email tersebut sudah digunakan oleh akun lain.');
      END IF;
    END IF;

    IF v_phone <> '' THEN
      v_norm_phone := public.normalize_phone_id(v_phone);
      IF length(v_norm_phone) < 9 OR length(v_norm_phone) > 15 THEN
        RETURN jsonb_build_object('success', false, 'message', 'Nomor HP tidak valid (9 hingga 15 digit).');
      END IF;
      IF EXISTS (
        SELECT 1 FROM public.users
        WHERE public.normalize_phone_id(phone) = v_norm_phone
          AND id <> v_uid AND deleted_at IS NULL
      ) THEN
        RETURN jsonb_build_object('success', false, 'message', 'Nomor HP tersebut sudah terdaftar di akun lain.');
      END IF;
    END IF;

    -- Vendor location rule: Province and City are REQUIRED; detail address is optional
    IF v_user.role::text = 'vendor' OR v_vendor.id IS NOT NULL THEN
      IF v_province = '' OR v_city = '' THEN
        RETURN jsonb_build_object('success', false, 'message', 'Untuk akun penjual (Vendor), Provinsi dan Kota/Kabupaten wajib diisi agar pembeli mengetahui lokasi toko.');
      END IF;
    END IF;

    UPDATE public.users
    SET name = v_name,
        email = v_email,
        phone = v_phone,
        province = v_province,
        city = v_city,
        shipping_address = v_address,
        updated_at = now()
    WHERE id = v_uid;

    IF v_vendor.id IS NOT NULL THEN
      UPDATE public.vendors
      SET province = v_province,
          city = v_city,
          whatsapp_number = CASE WHEN v_phone <> '' THEN v_phone ELSE whatsapp_number END,
          updated_at = now()
      WHERE id = v_vendor.id;
    END IF;

    RETURN jsonb_build_object(
      'success', true,
      'message', 'Profil berhasil diperbarui.',
      'user', public.get_session_user(p_token)
    );
  END IF;

  IF p_action = 'change_password' THEN
    v_cur_pw := COALESCE(p_payload->>'current_password', '');
    v_new_pw := COALESCE(p_payload->>'new_password', '');

    IF v_cur_pw = '' OR crypt(v_cur_pw, v_user.password_hash) <> v_user.password_hash THEN
      RETURN jsonb_build_object('success', false, 'message', 'Kata sandi saat ini tidak sesuai.');
    END IF;

    IF length(v_new_pw) < 8 THEN
      RETURN jsonb_build_object('success', false, 'message', 'Kata sandi baru minimal 8 karakter.');
    END IF;

    IF v_new_pw = v_cur_pw THEN
      RETURN jsonb_build_object('success', false, 'message', 'Kata sandi baru harus berbeda dari kata sandi saat ini.');
    END IF;

    UPDATE public.users
    SET password_hash = crypt(v_new_pw, gen_salt('bf')),
        updated_at = now()
    WHERE id = v_uid;

    RETURN jsonb_build_object(
      'success', true,
      'message', 'Kata sandi berhasil diperbarui.'
    );
  END IF;

  RETURN jsonb_build_object('success', false, 'message', 'Aksi profil tidak dikenal.');
END;
$function$;

GRANT EXECUTE ON FUNCTION public.rpc_profile_action(TEXT, TEXT, JSONB) TO anon, authenticated;
