-- Migration: 20261204000018_profile_otp_email_password.sql
-- Enables 6-digit email OTP verification when changing email or password in user profile.

ALTER TABLE public.email_otps
  DROP CONSTRAINT IF EXISTS email_otps_purpose_check;

ALTER TABLE public.email_otps
  ADD CONSTRAINT email_otps_purpose_check
  CHECK (purpose = ANY (ARRAY['register'::text, 'reset_password'::text, 'change_email'::text, 'change_password'::text]));

CREATE OR REPLACE FUNCTION public.internal_issue_email_otp(
  p_email text,
  p_purpose text DEFAULT 'reset_password'::text
)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public', 'extensions'
AS $function$
DECLARE
  v_email TEXT;
  v_purpose TEXT;
  v_rl RECORD;
  v_bytes BYTEA;
  v_num BIGINT;
  v_code TEXT;
BEGIN
  v_email := lower(btrim(COALESCE(p_email, '')));
  v_purpose := lower(btrim(COALESCE(p_purpose, 'reset_password')));

  IF v_email !~ '^[a-z0-9][a-z0-9._%+-]*@gmail\.com$' THEN
    RETURN jsonb_build_object('success', false, 'message', 'Masukkan alamat email @gmail.com yang valid.');
  END IF;

  IF v_purpose NOT IN ('register', 'reset_password', 'change_email', 'change_password') THEN
    RETURN jsonb_build_object('success', false, 'message', 'Tujuan pengiriman OTP tidak valid.');
  END IF;

  IF v_purpose = 'reset_password' THEN
    IF NOT EXISTS (
      SELECT 1 FROM public.users
      WHERE lower(email) = v_email AND deleted_at IS NULL AND role <> 'admin'
    ) THEN
      RETURN jsonb_build_object('success', false, 'message', 'Alamat email tidak terdaftar pada akun aktif.');
    END IF;
  ELSIF v_purpose = 'change_password' THEN
    IF NOT EXISTS (
      SELECT 1 FROM public.users
      WHERE lower(email) = v_email AND deleted_at IS NULL
    ) THEN
      RETURN jsonb_build_object('success', false, 'message', 'Alamat email tidak terdaftar pada akun aktif.');
    END IF;
  ELSIF v_purpose = 'change_email' THEN
    IF EXISTS (
      SELECT 1 FROM public.users
      WHERE lower(email) = v_email AND deleted_at IS NULL
    ) THEN
      RETURN jsonb_build_object('success', false, 'message', 'Alamat email baru sudah digunakan oleh akun lain.');
    END IF;
  END IF;

  SELECT * INTO v_rl FROM public.auth_rate_limits
  WHERE identifier = v_email AND action_type = 'issue_otp';

  IF FOUND AND v_rl.locked_until IS NOT NULL AND v_rl.locked_until > now() THEN
    RETURN jsonb_build_object(
      'success', false,
      'message', format(
        'Terlalu banyak permintaan OTP. Silakan tunggu %s menit lagi.',
        GREATEST(1, CEIL(EXTRACT(EPOCH FROM (v_rl.locked_until - now())) / 60.0)::int)
      )
    );
  END IF;

  INSERT INTO public.auth_rate_limits (identifier, action_type, attempt_count, window_started_at, locked_until, updated_at)
  VALUES (v_email, 'issue_otp', 1, now(), NULL, now())
  ON CONFLICT (identifier, action_type) DO UPDATE
  SET
    attempt_count = CASE
      WHEN public.auth_rate_limits.window_started_at < now() - interval '10 minutes' THEN 1
      ELSE public.auth_rate_limits.attempt_count + 1
    END,
    window_started_at = CASE
      WHEN public.auth_rate_limits.window_started_at < now() - interval '10 minutes' THEN now()
      ELSE public.auth_rate_limits.window_started_at
    END,
    locked_until = CASE
      WHEN public.auth_rate_limits.window_started_at >= now() - interval '10 minutes'
        AND (public.auth_rate_limits.attempt_count + 1) >= 5
      THEN now() + interval '10 minutes'
      ELSE NULL
    END,
    updated_at = now();

  v_bytes := extensions.gen_random_bytes(4);
  v_num := (
    (get_byte(v_bytes, 0)::bigint << 24)
    | (get_byte(v_bytes, 1)::bigint << 16)
    | (get_byte(v_bytes, 2)::bigint << 8)
    | get_byte(v_bytes, 3)::bigint
  ) % 900000;
  v_code := (100000 + v_num)::text;

  UPDATE public.email_otps
  SET consumed_at = now()
  WHERE lower(email) = v_email AND purpose = v_purpose AND consumed_at IS NULL;

  INSERT INTO public.email_otps (email, purpose, otp_hash, attempt_count, expires_at)
  VALUES (
    v_email,
    v_purpose,
    extensions.crypt(v_code, extensions.gen_salt('bf')),
    0,
    now() + interval '10 minutes'
  );

  RETURN jsonb_build_object(
    'success', true,
    'email', v_email,
    'purpose', v_purpose,
    'otp_code', v_code,
    'expires_minutes', 10
  );
END;
$function$;

CREATE OR REPLACE FUNCTION public.internal_consume_email_otp(
  p_email text,
  p_purpose text,
  p_otp_code text
)
RETURNS void
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public', 'extensions'
AS $function$
DECLARE
  v_email TEXT := lower(btrim(COALESCE(p_email, '')));
  v_purpose TEXT := lower(btrim(COALESCE(p_purpose, '')));
  v_code TEXT := btrim(COALESCE(p_otp_code, ''));
  v_otp RECORD;
BEGIN
  IF v_code !~ '^[0-9]{6}$' THEN
    RAISE EXCEPTION 'Masukkan kode OTP 6 digit yang valid.';
  END IF;

  SELECT * INTO v_otp
  FROM public.email_otps
  WHERE lower(email) = v_email
    AND purpose = v_purpose
    AND consumed_at IS NULL
  ORDER BY id DESC
  LIMIT 1
  FOR UPDATE;

  IF NOT FOUND THEN
    RAISE EXCEPTION 'Kode OTP belum diminta atau sudah kedaluwarsa. Silakan kirim ulang kode OTP.';
  END IF;

  IF v_otp.expires_at <= now() THEN
    UPDATE public.email_otps SET consumed_at = now() WHERE id = v_otp.id;
    RAISE EXCEPTION 'Kode OTP sudah kedaluwarsa. Silakan minta kode OTP baru.';
  END IF;

  IF COALESCE(v_otp.attempt_count, 0) >= 5 THEN
    UPDATE public.email_otps SET consumed_at = now() WHERE id = v_otp.id;
    RAISE EXCEPTION 'Terlalu banyak percobaan kode OTP salah. Silakan minta kode OTP baru.';
  END IF;

  IF extensions.crypt(v_code, v_otp.otp_hash) <> v_otp.otp_hash THEN
    UPDATE public.email_otps
    SET attempt_count = COALESCE(attempt_count, 0) + 1
    WHERE id = v_otp.id;
    RAISE EXCEPTION 'Kode OTP tidak sesuai.';
  END IF;

  UPDATE public.email_otps
  SET consumed_at = now()
  WHERE id = v_otp.id;
END;
$function$;

CREATE OR REPLACE FUNCTION public.rpc_profile_security_action(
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
  v_vid BIGINT;
  v_user_rec RECORD;
  v_name TEXT;
  v_email TEXT;
  v_new_pwd TEXT;
  v_otp_code TEXT;
  v_otp_purpose TEXT;
  v_otp_target_email TEXT;
  v_phone TEXT;
  v_norm_phone TEXT;
  v_province TEXT;
  v_city TEXT;
  v_address TEXT;
  v_webhook_url TEXT;
  v_webhook_secret TEXT;
  v_otp_res JSONB;
  v_html_body TEXT;
BEGIN
  v_user := public.get_session_user(p_token);
  IF v_user IS NULL THEN
    RAISE EXCEPTION 'Harap login terlebih dahulu.';
  END IF;

  v_uid := (v_user->>'id')::bigint;
  v_vid := NULLIF(v_user->>'vendor_id', '')::bigint;

  SELECT * INTO v_user_rec FROM public.users WHERE id = v_uid FOR UPDATE;
  IF NOT FOUND OR v_user_rec.deleted_at IS NOT NULL THEN
    RAISE EXCEPTION 'Akun tidak ditemukan.';
  END IF;

  IF p_action = 'request_profile_otp' THEN
    v_email := lower(btrim(COALESCE(NULLIF(p_payload->>'email', ''), v_user_rec.email)));

    IF v_email <> lower(v_user_rec.email) THEN
      v_otp_purpose := 'change_email';
      v_otp_target_email := v_email;
    ELSE
      v_otp_purpose := 'change_password';
      v_otp_target_email := lower(v_user_rec.email);
    END IF;

    IF v_otp_target_email !~ '^[a-z0-9][a-z0-9._%+-]*@gmail\.com$' THEN
      RETURN jsonb_build_object(
        'success', false,
        'message', 'Pengiriman kode OTP hanya mendukung alamat @gmail.com yang valid.'
      );
    END IF;

    IF v_otp_purpose = 'change_email' AND EXISTS (
      SELECT 1 FROM public.users WHERE lower(email) = v_otp_target_email AND id <> v_uid AND deleted_at IS NULL
    ) THEN
      RETURN jsonb_build_object(
        'success', false,
        'message', 'Alamat email baru sudah digunakan oleh akun lain.'
      );
    END IF;

    SELECT btrim(COALESCE(value, '')) INTO v_webhook_url FROM public.private_system_secrets WHERE key = 'gas_otp_webhook_url';
    SELECT btrim(COALESCE(value, '')) INTO v_webhook_secret FROM public.private_system_secrets WHERE key = 'gas_otp_webhook_secret';

    IF COALESCE(v_webhook_url, '') = '' THEN
      RETURN jsonb_build_object(
        'success', false,
        'delivery', 'unconfigured',
        'message', 'Pengiriman email OTP belum diaktifkan pengelola. Hubungi Admin untuk mengaktifkan webhook OTP.'
      );
    END IF;

    v_otp_res := public.internal_issue_email_otp(v_otp_target_email, v_otp_purpose);
    IF COALESCE((v_otp_res->>'success')::boolean, false) = false THEN
      RETURN v_otp_res;
    END IF;

    v_html_body :=
      '<div style="font-family:Arial,Helvetica,sans-serif;max-width:520px;margin:0 auto;padding:24px;background:#F9FAFB;color:#1F2937;">'
      || '<div style="background:#FFFFFF;border:1px solid #E5E7EB;border-radius:14px;padding:24px;">'
      || '<div style="font-size:18px;font-weight:700;color:#1E3A8A;margin-bottom:8px;">'
      || CASE WHEN v_otp_purpose = 'change_email' THEN 'Verifikasi Perubahan Email Prelovedia' ELSE 'Verifikasi Perubahan Kata Sandi Prelovedia' END
      || '</div>'
      || '<p style="font-size:14px;line-height:1.5;color:#4B5563;margin:0 0 16px;">Gunakan kode OTP berikut untuk mengonfirmasi perubahan keamanan pada profil akun Anda:</p>'
      || '<div style="background:#EFF6FF;border:1px solid #BFDBFE;border-radius:10px;padding:16px;text-align:center;margin-bottom:16px;">'
      || '<span style="font-size:28px;font-weight:800;letter-spacing:6px;color:#1E3A8A;">' || (v_otp_res->>'otp_code') || '</span>'
      || '</div>'
      || '<p style="font-size:13px;line-height:1.5;color:#4B5563;margin:0;">Kode ini berlaku selama <strong>' || COALESCE(v_otp_res->>'expires_minutes', '10') || ' menit</strong> dan bersifat rahasia.</p>'
      || '</div></div>';

    PERFORM net.http_post(
      url := v_webhook_url,
      body := jsonb_build_object(
        'secret', COALESCE(v_webhook_secret, ''),
        'to', v_otp_res->>'email',
        'subject', 'Kode Verifikasi Prelovedia: ' || (v_otp_res->>'otp_code'),
        'html', v_html_body
      ),
      headers := '{"Content-Type": "application/json"}'::jsonb
    );

    RETURN jsonb_build_object(
      'success', true,
      'delivery', 'email',
      'purpose', v_otp_purpose,
      'target_email', v_otp_res->>'email',
      'message', format('Kode OTP 6 digit telah dikirim ke %s. Berlaku selama 10 menit.', v_otp_res->>'email')
    );
  END IF;

  IF p_action = 'update_profile' THEN
    v_name := btrim(COALESCE(NULLIF(p_payload->>'name', ''), v_user_rec.name));
    IF length(v_name) < 2 THEN
      RAISE EXCEPTION 'Nama lengkap minimal 2 karakter.';
    END IF;

    v_email := lower(btrim(COALESCE(NULLIF(p_payload->>'email', ''), v_user_rec.email)));
    v_new_pwd := btrim(COALESCE(p_payload->>'password', ''));
    v_otp_code := btrim(COALESCE(p_payload->>'otp_code', ''));

    IF v_email <> lower(v_user_rec.email) THEN
      IF v_email !~ '^[a-z0-9][a-z0-9._%+-]*@gmail\.com$' THEN
        RAISE EXCEPTION 'Alamat email baru harus menggunakan format @gmail.com yang valid.';
      END IF;
      IF EXISTS (SELECT 1 FROM public.users WHERE lower(email) = v_email AND id <> v_uid AND deleted_at IS NULL) THEN
        RAISE EXCEPTION 'Alamat email tersebut sudah digunakan oleh akun lain.';
      END IF;
    END IF;

    IF v_new_pwd <> '' AND length(v_new_pwd) < 6 THEN
      RAISE EXCEPTION 'Kata sandi baru minimal 6 karakter.';
    END IF;

    IF v_email <> lower(v_user_rec.email) OR v_new_pwd <> '' THEN
      IF v_email <> lower(v_user_rec.email) THEN
        v_otp_purpose := 'change_email';
        v_otp_target_email := v_email;
      ELSE
        v_otp_purpose := 'change_password';
        v_otp_target_email := lower(v_user_rec.email);
      END IF;
      PERFORM public.internal_consume_email_otp(v_otp_target_email, v_otp_purpose, v_otp_code);
    END IF;

    IF p_payload ? 'phone' OR p_payload ? 'whatsapp_number' THEN
      v_phone := btrim(COALESCE(NULLIF(p_payload->>'phone', ''), p_payload->>'whatsapp_number', ''));
    ELSE
      v_phone := COALESCE(v_user_rec.phone, '');
    END IF;

    IF v_phone <> '' THEN
      v_norm_phone := public.normalize_phone_id(v_phone);
      IF length(v_norm_phone) < 9 OR length(v_norm_phone) > 15 THEN
        RAISE EXCEPTION 'Nomor HP / WhatsApp harus terdiri dari 9 sampai 15 digit yang valid.';
      END IF;
      IF EXISTS (
        SELECT 1 FROM public.users
        WHERE deleted_at IS NULL AND id <> v_uid AND public.normalize_phone_id(phone) = v_norm_phone
      ) THEN
        RAISE EXCEPTION 'Nomor HP / WhatsApp sudah digunakan oleh akun lain.';
      END IF;
    END IF;

    v_province := CASE
      WHEN p_payload ? 'province' THEN btrim(COALESCE(p_payload->>'province', ''))
      ELSE COALESCE(v_user_rec.province, '')
    END;
    v_city := CASE
      WHEN p_payload ? 'city' THEN btrim(COALESCE(p_payload->>'city', ''))
      ELSE COALESCE(v_user_rec.city, '')
    END;
    v_address := CASE
      WHEN p_payload ? 'shipping_address' THEN btrim(COALESCE(p_payload->>'shipping_address', ''))
      ELSE COALESCE(v_user_rec.shipping_address, '')
    END;

    IF v_user_rec.role = 'vendor' THEN
      IF v_province = '' OR v_city = '' THEN
        RAISE EXCEPTION 'Penjual wajib melengkapi Provinsi dan Kota/Kabupaten lokasi toko.';
      END IF;
    END IF;

    UPDATE public.users
    SET
      name = v_name,
      email = v_email,
      phone = v_phone,
      province = v_province,
      city = v_city,
      shipping_address = v_address,
      password_hash = CASE
        WHEN v_new_pwd <> '' THEN extensions.crypt(v_new_pwd, extensions.gen_salt('bf'))
        ELSE password_hash
      END,
      updated_at = now()
    WHERE id = v_uid;

    IF v_user_rec.role = 'vendor' THEN
      UPDATE public.vendors
      SET
        store_name = COALESCE(NULLIF(btrim(p_payload->>'store_name'), ''), store_name),
        whatsapp_number = CASE WHEN p_payload ? 'whatsapp_number' THEN COALESCE(NULLIF(btrim(p_payload->>'whatsapp_number'), ''), whatsapp_number) ELSE whatsapp_number END,
        city = v_city,
        specialty = CASE WHEN p_payload ? 'specialty' THEN COALESCE(btrim(p_payload->>'specialty'), specialty) ELSE specialty END,
        description = CASE WHEN p_payload ? 'description' THEN COALESCE(p_payload->>'description', '') ELSE description END,
        updated_at = now()
      WHERE owner_user_id = v_uid;
    END IF;

    RETURN jsonb_build_object(
      'success', true,
      'message', 'Profil akun berhasil diperbarui.',
      'user', public.get_session_user(p_token)
    );
  END IF;

  RAISE EXCEPTION 'Aksi keamanan profil (%) tidak dikenal.', p_action;
END;
$function$;

GRANT EXECUTE ON FUNCTION public.rpc_profile_security_action(text, text, jsonb) TO anon, authenticated;
