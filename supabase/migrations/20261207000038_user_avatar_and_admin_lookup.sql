-- 038: User Profile Avatar (RPC + Schema) & Admin User Account Lookup
-- Adds public.users.avatar_url, updates get_session_user &
-- rpc_profile_security_action, and adds rpc_admin_list_users for account recovery help.

ALTER TABLE public.users
  ADD COLUMN IF NOT EXISTS avatar_url TEXT;

CREATE OR REPLACE FUNCTION public.get_session_user(p_token text)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public', 'extensions'
AS $function$
DECLARE
  v_user RECORD;
  v_vendor RECORD;
  v_token_hash TEXT;
  v_last_act TIMESTAMPTZ;
BEGIN
  IF p_token IS NULL OR btrim(p_token) = '' THEN
    RETURN NULL;
  END IF;

  v_token_hash := public.hash_session_token(p_token);

  SELECT u.*, s.last_activity_at AS session_last_act
  INTO v_user
  FROM public.user_sessions s
  JOIN public.users u ON u.id = s.user_id
  WHERE s.token = v_token_hash
    AND s.expires_at > now()
    AND COALESCE(s.last_activity_at, s.created_at) >= now() - interval '45 minutes'
    AND u.status = 'active'
    AND u.deleted_at IS NULL
  LIMIT 1;

  IF NOT FOUND THEN
    RETURN NULL;
  END IF;

  v_last_act := v_user.session_last_act;
  IF v_last_act IS NULL OR v_last_act < now() - interval '1 minute' THEN
    UPDATE public.user_sessions
    SET last_activity_at = now()
    WHERE token = v_token_hash;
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
    'avatar_url', COALESCE(v_user.avatar_url, ''),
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
    'payout_bank_name', COALESCE(v_vendor.payout_bank_name, ''),
    'payout_account_number', COALESCE(v_vendor.payout_account_number, ''),
    'payout_account_holder', COALESCE(v_vendor.payout_account_holder, ''),
    'wallet_balance', COALESCE(v_vendor.wallet_balance, 0)::float8,
    'has_recovery_code', (v_user.recovery_code_hash IS NOT NULL),
    'email_verified', (v_user.email_verified_at IS NOT NULL),
    'created_at', v_user.created_at
  );
END;
$function$;

CREATE OR REPLACE FUNCTION public.rpc_profile_security_action(p_action text, p_token text DEFAULT NULL::text, p_payload jsonb DEFAULT '{}'::jsonb)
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
  v_vendor_rec RECORD;
  v_name TEXT;
  v_email TEXT;
  v_new_pwd TEXT;
  v_cur_pwd TEXT;
  v_otp_code TEXT;
  v_otp_purpose TEXT;
  v_otp_target_email TEXT;
  v_phone TEXT;
  v_norm_phone TEXT;
  v_province TEXT;
  v_city TEXT;
  v_address TEXT;
  v_avatar_url TEXT;
  v_webhook_url TEXT;
  v_webhook_secret TEXT;
  v_otp_res JSONB;
  v_html_body TEXT;
  v_store_name TEXT;
  v_specialty TEXT;
  v_desc TEXT;
  v_pay_type TEXT;
  v_pay_provider TEXT;
  v_pay_number TEXT;
  v_pay_holder TEXT;
  v_new_vid BIGINT;
  v_rl RECORD;
  v_wa TEXT;
  v_wa_norm TEXT;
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

  IF p_action = 'upgrade_to_vendor' THEN
    IF v_user_rec.role <> 'buyer' THEN
      RAISE EXCEPTION 'Akun Anda sudah memiliki peran %.', v_user_rec.role;
    END IF;
    IF EXISTS (SELECT 1 FROM public.vendors WHERE owner_user_id = v_uid) THEN
      RAISE EXCEPTION 'Akun Anda sudah terdaftar memiliki toko.';
    END IF;

    v_store_name := btrim(COALESCE(p_payload->>'store_name', ''));
    IF length(v_store_name) < 3 THEN
      RAISE EXCEPTION 'Nama toko minimal 3 karakter.';
    END IF;
    IF EXISTS (SELECT 1 FROM public.vendors WHERE lower(store_name) = lower(v_store_name)) THEN
      RAISE EXCEPTION 'Nama toko "%" sudah digunakan. Pilih nama toko lain.', v_store_name;
    END IF;

    v_phone := btrim(COALESCE(NULLIF(p_payload->>'whatsapp_number', ''), NULLIF(p_payload->>'phone', ''), v_user_rec.phone, ''));
    v_norm_phone := public.normalize_phone_id(v_phone);
    IF length(v_norm_phone) < 9 OR length(v_norm_phone) > 15 THEN
      RAISE EXCEPTION 'Nomor WhatsApp toko wajib diisi (9 sampai 15 digit yang valid).';
    END IF;
    IF EXISTS (
      SELECT 1 FROM public.users
      WHERE deleted_at IS NULL AND id <> v_uid AND public.normalize_phone_id(phone) = v_norm_phone
    ) OR EXISTS (
      SELECT 1 FROM public.vendors
      WHERE owner_user_id <> v_uid AND public.normalize_phone_id(whatsapp_number) = v_norm_phone
    ) THEN
      RAISE EXCEPTION 'Nomor WhatsApp sudah digunakan oleh akun atau toko lain.';
    END IF;

    v_province := btrim(COALESCE(NULLIF(p_payload->>'province', ''), v_user_rec.province, ''));
    v_city := btrim(COALESCE(NULLIF(p_payload->>'city', ''), v_user_rec.city, ''));
    IF v_province = '' OR v_city = '' THEN
      RAISE EXCEPTION 'Provinsi dan Kota/Kabupaten lokasi toko wajib diisi.';
    END IF;

    v_specialty := COALESCE(NULLIF(btrim(p_payload->>'specialty'), ''), 'Kurasi Preloved');
    v_desc := COALESCE(NULLIF(btrim(p_payload->>'description'), ''), 'Toko preloved terpercaya di Prelovedia.');
    v_pay_type := CASE lower(btrim(COALESCE(p_payload->>'payment_type', '')))
      WHEN 'ewallet' THEN 'ewallet'
      WHEN 'qris' THEN 'qris'
      ELSE 'bank_transfer'
    END;
    v_pay_provider := COALESCE(NULLIF(btrim(p_payload->>'payout_bank_name'), ''), 'BCA');
    v_pay_number := btrim(COALESCE(p_payload->>'payout_account_number', ''));
    v_pay_holder := COALESCE(NULLIF(btrim(p_payload->>'payout_account_holder'), ''), v_user_rec.name);

    UPDATE public.users
    SET
      role = 'vendor'::public.user_role,
      province = v_province,
      city = v_city,
      phone = CASE WHEN COALESCE(btrim(phone), '') = '' THEN v_phone ELSE phone END,
      updated_at = now()
    WHERE id = v_uid;

    INSERT INTO public.vendors (
      owner_user_id, store_name, specialty, province, city, description, whatsapp_number, status,
      payout_bank_name, payout_account_number, payout_account_holder
    )
    VALUES (
      v_uid, v_store_name, v_specialty, v_province, v_city, v_desc, v_phone, 'aktif',
      v_pay_provider, COALESCE(v_pay_number, ''), v_pay_holder
    )
    RETURNING id INTO v_new_vid;

    PERFORM public.seed_vendor_standard_accounts(v_new_vid);

    IF v_pay_number <> '' THEN
      INSERT INTO public.vendor_payment_methods (vendor_id, type, display_name, account_name, account_number, instructions, is_active)
      VALUES (
        v_new_vid,
        v_pay_type::public.payment_method_type,
        v_pay_provider,
        v_pay_holder,
        v_pay_number,
        format('Transfer ke %s (%s) a.n. %s, lalu unggah bukti pembayaran.', v_pay_provider, v_pay_number, v_pay_holder),
        true
      );
    END IF;

    RETURN jsonb_build_object(
      'success', true,
      'message', format('Toko "%s" berhasil dibuka! Anda sekarang dapat berjualan sekaligus tetap berbelanja di toko lain.', v_store_name),
      'user', public.get_session_user(p_token)
    );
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
    v_cur_pwd := COALESCE(p_payload->>'current_password', '');
    v_otp_code := btrim(COALESCE(p_payload->>'otp_code', ''));

    IF v_email <> lower(v_user_rec.email) THEN
      IF v_email !~ '^[a-z0-9][a-z0-9._%+-]*@gmail\.com$' THEN
        RAISE EXCEPTION 'Alamat email baru harus menggunakan format @gmail.com yang valid.';
      END IF;
      IF EXISTS (SELECT 1 FROM public.users WHERE lower(email) = v_email AND id <> v_uid AND deleted_at IS NULL) THEN
        RAISE EXCEPTION 'Alamat email tersebut sudah digunakan oleh akun lain.';
      END IF;
    END IF;

    IF v_new_pwd <> '' AND length(v_new_pwd) < 8 THEN
      RAISE EXCEPTION 'Kata sandi baru minimal 8 karakter.';
    END IF;

    IF v_email <> lower(v_user_rec.email) OR v_new_pwd <> '' THEN
      SELECT * INTO v_rl FROM public.auth_rate_limits WHERE identifier = ('uid:' || v_uid::text) AND action_type = 'password_check';
      IF FOUND AND v_rl.locked_until IS NOT NULL AND v_rl.locked_until > now() THEN
        RAISE EXCEPTION 'Terlalu banyak percobaan kata sandi saat ini yang salah. Silakan tunggu 10 menit.';
      END IF;
      IF v_cur_pwd = '' OR v_user_rec.password_hash IS NULL OR extensions.crypt(v_cur_pwd, v_user_rec.password_hash) <> v_user_rec.password_hash THEN
        INSERT INTO public.auth_rate_limits (identifier, action_type, attempt_count, window_started_at, locked_until, updated_at)
        VALUES ('uid:' || v_uid::text, 'password_check', 1, now(), NULL, now())
        ON CONFLICT (identifier, action_type) DO UPDATE SET
          attempt_count = CASE WHEN public.auth_rate_limits.window_started_at < now() - interval '10 minutes' THEN 1 ELSE public.auth_rate_limits.attempt_count + 1 END,
          window_started_at = CASE WHEN public.auth_rate_limits.window_started_at < now() - interval '10 minutes' THEN now() ELSE public.auth_rate_limits.window_started_at END,
          locked_until = CASE WHEN public.auth_rate_limits.window_started_at >= now() - interval '10 minutes' AND (public.auth_rate_limits.attempt_count + 1) >= 5 THEN now() + interval '10 minutes' ELSE NULL END,
          updated_at = now();
        RAISE EXCEPTION 'Masukkan kata sandi saat ini yang benar untuk mengubah email atau kata sandi.';
      END IF;
      UPDATE public.auth_rate_limits SET attempt_count = 0, locked_until = NULL, updated_at = now() WHERE identifier = ('uid:' || v_uid::text) AND action_type = 'password_check';
      IF v_email <> lower(v_user_rec.email) THEN
        v_otp_purpose := 'change_email';
        v_otp_target_email := v_email;
      ELSE
        v_otp_purpose := 'change_password';
        v_otp_target_email := lower(v_user_rec.email);
      END IF;
      v_otp_res := public.internal_consume_email_otp(v_otp_target_email, v_otp_purpose, v_otp_code);
      IF NOT COALESCE((v_otp_res->>'success')::boolean, false) THEN
        RETURN v_otp_res;
      END IF;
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

    IF p_payload ? 'avatar_url' THEN
      v_avatar_url := btrim(COALESCE(p_payload->>'avatar_url', ''));
      IF v_avatar_url <> '' THEN
        IF length(v_avatar_url) > 1000 OR v_avatar_url !~* '^https?://' THEN
          RAISE EXCEPTION 'URL foto profil tidak valid.';
        END IF;
      END IF;
    ELSE
      v_avatar_url := COALESCE(v_user_rec.avatar_url, '');
    END IF;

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
      avatar_url = NULLIF(v_avatar_url, ''),
      password_hash = CASE
        WHEN v_new_pwd <> '' THEN extensions.crypt(v_new_pwd, extensions.gen_salt('bf'))
        ELSE password_hash
      END,
      updated_at = now()
    WHERE id = v_uid;

    IF v_new_pwd <> '' OR v_email <> lower(v_user_rec.email) THEN
      UPDATE public.user_sessions
      SET expires_at = now() - interval '1 second'
      WHERE user_id = v_uid AND token <> public.hash_session_token(p_token) AND expires_at > now();
    END IF;

    IF v_user_rec.role = 'vendor' THEN
      SELECT * INTO v_vendor_rec FROM public.vendors WHERE owner_user_id = v_uid FOR UPDATE;
      IF v_vendor_rec.status = 'ditangguhkan' THEN
        IF p_payload ? 'store_name' OR p_payload ? 'whatsapp_number' OR p_payload ? 'specialty' OR p_payload ? 'description' THEN
          RAISE EXCEPTION 'Toko Anda sedang ditangguhkan sehingga profil toko tidak dapat diubah.';
        END IF;
      ELSE
        v_wa := btrim(COALESCE(p_payload->>'whatsapp_number', ''));
        IF p_payload ? 'whatsapp_number' AND v_wa <> '' THEN
          v_wa_norm := public.normalize_phone_id(v_wa);
          IF length(v_wa_norm) < 9 OR length(v_wa_norm) > 15 THEN
            RAISE EXCEPTION 'Nomor WhatsApp toko harus terdiri dari 9 sampai 15 digit yang valid.';
          END IF;
          IF EXISTS (SELECT 1 FROM public.vendors WHERE owner_user_id <> v_uid AND public.normalize_phone_id(whatsapp_number) = v_wa_norm)
             OR EXISTS (SELECT 1 FROM public.users WHERE deleted_at IS NULL AND id <> v_uid AND public.normalize_phone_id(phone) = v_wa_norm) THEN
            RAISE EXCEPTION 'Nomor WhatsApp toko sudah digunakan oleh akun lain.';
          END IF;
        END IF;
        UPDATE public.vendors
        SET
          store_name = COALESCE(NULLIF(btrim(p_payload->>'store_name'), ''), store_name),
          whatsapp_number = CASE WHEN p_payload ? 'whatsapp_number' THEN COALESCE(NULLIF(v_wa, ''), whatsapp_number) ELSE whatsapp_number END,
          city = v_city,
          specialty = CASE WHEN p_payload ? 'specialty' THEN COALESCE(btrim(p_payload->>'specialty'), specialty) ELSE specialty END,
          description = CASE WHEN p_payload ? 'description' THEN COALESCE(p_payload->>'description', '') ELSE description END,
          updated_at = now()
        WHERE owner_user_id = v_uid;
      END IF;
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

CREATE OR REPLACE FUNCTION public.rpc_admin_list_users(p_token text)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public', 'extensions'
AS $function$
DECLARE
  v_user JSONB;
  v_users_json JSONB;
BEGIN
  v_user := public.get_session_user(p_token);
  IF v_user IS NULL OR COALESCE(v_user->>'role', '') <> 'admin' THEN
    RAISE EXCEPTION 'Akses ditolak. Hanya administrator yang dapat melihat data pengguna.';
  END IF;

  SELECT COALESCE(jsonb_agg(jsonb_build_object(
    'id', u.id,
    'name', u.name,
    'email', u.email,
    'phone', COALESCE(u.phone, ''),
    'avatar_url', COALESCE(u.avatar_url, ''),
    'role', u.role::text,
    'status', u.status::text,
    'province', COALESCE(u.province, ''),
    'city', COALESCE(u.city, ''),
    'shipping_address', COALESCE(u.shipping_address, ''),
    'ban_reason', COALESCE(u.ban_reason, ''),
    'vendor_id', v.id,
    'store_name', COALESCE(v.store_name, ''),
    'whatsapp_number', COALESCE(v.whatsapp_number, ''),
    'vendor_status', CASE WHEN v.id IS NOT NULL THEN v.status::text ELSE NULL END,
    'email_verified', (u.email_verified_at IS NOT NULL),
    'has_recovery_code', (u.recovery_code_hash IS NOT NULL),
    'total_orders', CASE
      WHEN u.role = 'vendor' AND v.id IS NOT NULL THEN (SELECT COUNT(*)::int FROM public.orders o WHERE o.vendor_id = v.id)
      ELSE (SELECT COUNT(*)::int FROM public.orders o WHERE o.buyer_user_id = u.id)
    END,
    'created_at', u.created_at
  ) ORDER BY u.id DESC), '[]'::jsonb)
  INTO v_users_json
  FROM public.users u
  LEFT JOIN public.vendors v ON v.owner_user_id = u.id
  WHERE u.role <> 'admin' AND u.deleted_at IS NULL;

  RETURN jsonb_build_object('success', true, 'users', v_users_json);
END;
$function$;

GRANT EXECUTE ON FUNCTION public.rpc_admin_list_users(text) TO anon, authenticated;
