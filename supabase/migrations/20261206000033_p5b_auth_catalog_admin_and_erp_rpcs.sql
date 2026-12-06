-- ============================================================================
-- Migration 033 (P5-B): Hardened Auth, OTP, Catalog, Vendor, Admin & ERP RPCs
-- Applied live via MCP migrations p5a_* & p5b_*.
-- ============================================================================

-- Function: public.internal_issue_email_otp(p_email text, p_purpose text)
CREATE OR REPLACE FUNCTION public.internal_issue_email_otp(p_email text, p_purpose text DEFAULT 'reset_password'::text)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public', 'extensions'
AS $function$
DECLARE
  v_email TEXT;
  v_purpose TEXT;
  v_rl RECORD;
  v_global_rl JSONB;
  v_bytes BYTEA;
  v_num BIGINT;
  v_code TEXT;
  v_account_exists BOOLEAN := true;
BEGIN
  v_email := lower(btrim(COALESCE(p_email, '')));
  v_purpose := lower(btrim(COALESCE(p_purpose, 'reset_password')));

  IF v_email !~ '^[a-z0-9][a-z0-9._%+-]*@gmail\.com$' THEN
    RETURN jsonb_build_object('success', false, 'message', 'Masukkan alamat email @gmail.com yang valid.');
  END IF;

  IF v_purpose NOT IN ('register', 'reset_password', 'change_email', 'change_password') THEN
    RETURN jsonb_build_object('success', false, 'message', 'Tujuan pengiriman OTP tidak valid.');
  END IF;

  v_global_rl := public.internal_check_rate_limit('global:otp', 'issue_otp', 45, 60, 15);
  IF NOT COALESCE((v_global_rl->>'allowed')::boolean, false) THEN
    RETURN jsonb_build_object(
      'success', false,
      'message', 'Layanan pengiriman OTP sedang sibuk. Silakan coba lagi dalam beberapa menit.'
    );
  END IF;

  IF v_purpose = 'reset_password' THEN
    SELECT EXISTS (
      SELECT 1 FROM public.users
      WHERE lower(email) = v_email AND deleted_at IS NULL AND role <> 'admin'
    ) INTO v_account_exists;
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

  IF v_purpose = 'reset_password' AND NOT v_account_exists THEN
    RETURN jsonb_build_object(
      'success', true,
      'simulated', true,
      'email', v_email,
      'purpose', v_purpose,
      'expires_minutes', 10
    );
  END IF;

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
    'simulated', false,
    'email', v_email,
    'purpose', v_purpose,
    'otp_code', v_code,
    'expires_minutes', 10
  );
END;
$function$;

REVOKE ALL ON FUNCTION public.internal_issue_email_otp(p_email text, p_purpose text) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.internal_issue_email_otp(p_email text, p_purpose text) TO service_role;

-- Function: public.rpc_auth_action(p_action text, p_token text, p_payload jsonb)
CREATE OR REPLACE FUNCTION public.rpc_auth_action(p_action text, p_token text DEFAULT NULL::text, p_payload jsonb DEFAULT '{}'::jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public', 'extensions', 'net'
AS $function$
DECLARE
  v_user JSONB;
  v_user_rec RECORD;
  v_raw_id TEXT;
  v_id_lower TEXT;
  v_rl_key TEXT;
  v_rl RECORD;
  v_reg_rl JSONB;
  v_digits TEXT;
  v_norm_phone TEXT;
  v_pwd TEXT;
  v_new_pwd TEXT;
  v_expected_role TEXT;
  v_token TEXT;
  v_role TEXT;
  v_name TEXT;
  v_email TEXT;
  v_phone TEXT;
  v_store_name TEXT;
  v_specialty TEXT;
  v_province TEXT;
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
  v_uid BIGINT;
  v_vid BIGINT;
  v_has_open_orders BOOLEAN;
  v_rec_code TEXT;
  v_norm_rec TEXT;
  v_otp_input TEXT;
  v_otp_rec RECORD;
  v_purpose TEXT;
  v_webhook_url TEXT;
  v_webhook_secret TEXT;
  v_otp_res JSONB;
  v_html_body TEXT;
  v_has_escrow_block BOOLEAN;
  v_uid_rl RECORD;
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
    v_token := COALESCE(NULLIF(btrim(p_token), ''), NULLIF(btrim(p_payload->>'token'), ''));
    IF v_token IS NOT NULL THEN
      UPDATE public.user_sessions SET expires_at = now() - interval '1 second' WHERE token = public.hash_session_token(v_token);
    END IF;
    RETURN jsonb_build_object('success', true, 'message', 'Berhasil keluar.');
  END IF;

  IF p_action = 'request_email_otp' THEN
    v_email := lower(btrim(COALESCE(p_payload->>'email', '')));
    v_purpose := lower(btrim(COALESCE(p_payload->>'purpose', 'reset_password')));

    IF v_purpose NOT IN ('register', 'reset_password') THEN
      RETURN jsonb_build_object('success', false, 'message', 'Tujuan OTP tidak valid.');
    END IF;

    IF v_email !~ '^[a-z0-9][a-z0-9._%+-]*@gmail\.com$' THEN
      RETURN jsonb_build_object('success', false, 'message', 'Masukkan alamat email @gmail.com yang valid.');
    END IF;

    IF v_purpose = 'register' AND EXISTS (SELECT 1 FROM public.users WHERE lower(email) = v_email AND deleted_at IS NULL) THEN
      RETURN jsonb_build_object('success', false, 'message', 'Email sudah terdaftar. Silakan masuk ke akun Anda.');
    END IF;

    SELECT btrim(COALESCE(value, '')) INTO v_webhook_url FROM public.private_system_secrets WHERE key = 'gas_otp_webhook_url';
    SELECT btrim(COALESCE(value, '')) INTO v_webhook_secret FROM public.private_system_secrets WHERE key = 'gas_otp_webhook_secret';

    IF COALESCE(v_webhook_url, '') = '' THEN
      RETURN jsonb_build_object(
        'success', false,
        'delivery', 'unconfigured',
        'fallback_available', true,
        'message', 'Pengiriman email OTP belum diaktifkan pengelola. Gunakan Kode Pemulihan 8 karakter atau hubungi Admin.'
      );
    END IF;

    v_otp_res := public.internal_issue_email_otp(v_email, v_purpose);
    IF COALESCE((v_otp_res->>'success')::boolean, false) = false THEN
      RETURN v_otp_res;
    END IF;

    IF NOT COALESCE((v_otp_res->>'simulated')::boolean, false) THEN
      v_html_body :=
        '<div style="font-family:Arial,Helvetica,sans-serif;max-width:520px;margin:0 auto;padding:24px;background:#F9FAFB;color:#1F2937;">'
        || '<div style="background:#FFFFFF;border:1px solid #E5E7EB;border-radius:14px;padding:24px;">'
        || '<div style="font-size:18px;font-weight:700;color:#1E3A8A;margin-bottom:8px;">'
        || CASE WHEN v_purpose = 'register' THEN 'Verifikasi Alamat Email Prelovedia' ELSE 'Atur Ulang Kata Sandi Prelovedia' END
        || '</div>'
        || '<p style="font-size:14px;line-height:1.5;color:#4B5563;margin:0 0 16px;">Gunakan kode OTP berikut untuk melanjutkan proses keamanan akun Anda di Prelovedia:</p>'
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
    END IF;

    RETURN jsonb_build_object(
      'success', true,
      'delivery', 'email',
      'message', CASE
        WHEN v_purpose = 'reset_password' THEN format('Jika %s terdaftar pada akun aktif, kode OTP 6 digit telah dikirim. Berlaku selama 10 menit.', v_email)
        ELSE format('Kode OTP 6 digit telah dikirim ke %s. Berlaku selama 10 menit.', v_otp_res->>'email')
      END
    );
  END IF;

  IF p_action = 'login' THEN
    v_raw_id := btrim(COALESCE(p_payload->>'identifier', p_payload->>'email', ''));
    v_id_lower := lower(v_raw_id);
    v_digits := regexp_replace(v_raw_id, '[^0-9]', '', 'g');
    v_norm_phone := CASE WHEN length(v_digits) >= 8 AND position('@' in v_raw_id) = 0 THEN public.normalize_phone_id(v_raw_id) ELSE '' END;
    v_rl_key := CASE WHEN v_norm_phone <> '' THEN v_norm_phone ELSE COALESCE(NULLIF(v_id_lower, ''), 'empty') END;
    v_pwd := COALESCE(p_payload->>'password', '');
    v_expected_role := btrim(COALESCE(p_payload->>'expected_role', ''));

    SELECT * INTO v_rl FROM public.auth_rate_limits
    WHERE identifier = v_rl_key AND action_type = 'login';

    IF FOUND AND v_rl.locked_until IS NOT NULL AND v_rl.locked_until > now() THEN
      RETURN jsonb_build_object(
        'success', false,
        'message', format(
          'Terlalu banyak percobaan masuk gagal. Silakan tunggu %s menit lagi atau gunakan menu Lupa kata sandi.',
          GREATEST(1, CEIL(EXTRACT(EPOCH FROM (v_rl.locked_until - now())) / 60.0)::int)
        )
      );
    END IF;

    SELECT * INTO v_user_rec FROM public.users WHERE lower(email) = v_id_lower AND deleted_at IS NULL LIMIT 1;

    IF NOT FOUND AND v_norm_phone <> '' THEN
      SELECT u.* INTO v_user_rec
      FROM public.users u
      LEFT JOIN public.vendors v ON v.owner_user_id = u.id
      WHERE u.deleted_at IS NULL
        AND (public.normalize_phone_id(u.phone) = v_norm_phone
         OR public.normalize_phone_id(v.whatsapp_number) = v_norm_phone)
      ORDER BY (public.normalize_phone_id(u.phone) = v_norm_phone) DESC, u.id ASC
      LIMIT 1;
    END IF;

    IF NOT FOUND AND v_raw_id <> '' THEN
      SELECT u.* INTO v_user_rec
      FROM public.vendors v
      JOIN public.users u ON u.id = v.owner_user_id
      WHERE u.deleted_at IS NULL AND lower(v.store_name) = v_id_lower
      LIMIT 1;
    END IF;

    IF FOUND AND v_user_rec.id IS NOT NULL THEN
      SELECT * INTO v_uid_rl FROM public.auth_rate_limits
      WHERE identifier = ('uid:' || v_user_rec.id::text) AND action_type = 'login';
      IF FOUND AND v_uid_rl.locked_until IS NOT NULL AND v_uid_rl.locked_until > now() THEN
        RETURN jsonb_build_object(
          'success', false,
          'message', format('Akun dikunci sementara karena terlalu banyak percobaan masuk gagal. Tunggu %s menit lagi.', GREATEST(1, CEIL(EXTRACT(EPOCH FROM (v_uid_rl.locked_until - now())) / 60.0)::int))
        );
      END IF;
    END IF;

    IF NOT FOUND OR v_user_rec.deleted_at IS NOT NULL
       OR v_user_rec.password_hash IS NULL
       OR extensions.crypt(v_pwd, v_user_rec.password_hash) <> v_user_rec.password_hash THEN
      IF v_user_rec.id IS NOT NULL THEN
        INSERT INTO public.auth_rate_limits (identifier, action_type, attempt_count, window_started_at, locked_until, updated_at)
        VALUES ('uid:' || v_user_rec.id::text, 'login', 1, now(), NULL, now())
        ON CONFLICT (identifier, action_type) DO UPDATE
        SET
          attempt_count = CASE WHEN public.auth_rate_limits.window_started_at < now() - interval '10 minutes' THEN 1 ELSE public.auth_rate_limits.attempt_count + 1 END,
          window_started_at = CASE WHEN public.auth_rate_limits.window_started_at < now() - interval '10 minutes' THEN now() ELSE public.auth_rate_limits.window_started_at END,
          locked_until = CASE WHEN public.auth_rate_limits.window_started_at >= now() - interval '10 minutes' AND (public.auth_rate_limits.attempt_count + 1) >= 8 THEN now() + interval '10 minutes' ELSE NULL END,
          updated_at = now();
      END IF;
      INSERT INTO public.auth_rate_limits (identifier, action_type, attempt_count, window_started_at, locked_until, updated_at)
      VALUES (v_rl_key, 'login', 1, now(), NULL, now())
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

      RETURN jsonb_build_object('success', false, 'message', 'Akun atau kata sandi tidak sesuai.');
    END IF;

    IF v_user_rec.status = 'suspended' THEN
      IF NULLIF(btrim(COALESCE(v_user_rec.ban_reason, '')), '') IS NOT NULL THEN
        RAISE EXCEPTION 'Akun Anda sedang ditangguhkan: %', v_user_rec.ban_reason;
      ELSE
        RAISE EXCEPTION 'Akun Anda sedang ditangguhkan oleh administrator.';
      END IF;
    END IF;

    IF v_expected_role = 'vendor' AND v_user_rec.role = 'buyer' THEN
      RAISE EXCEPTION 'Akun ini terdaftar sebagai Pembeli. Silakan masuk melalui tab Pembeli atau daftar akun Penjual baru.';
    END IF;
    IF v_expected_role = 'buyer' AND v_user_rec.role = 'vendor' THEN
      RAISE EXCEPTION 'Akun ini terdaftar sebagai Penjual Toko. Silakan masuk melalui tab Penjual / Toko.';
    END IF;

    UPDATE public.auth_rate_limits
    SET attempt_count = 0, locked_until = NULL, updated_at = now()
    WHERE identifier IN (v_rl_key, 'uid:' || v_user_rec.id::text) AND action_type = 'login';

    v_token := encode(extensions.gen_random_bytes(32), 'hex');
    INSERT INTO public.user_sessions (token, user_id, expires_at, last_activity_at, token_hashed)
    VALUES (
      public.hash_session_token(v_token),
      v_user_rec.id,
      CASE WHEN v_user_rec.role = 'admin' THEN now() + interval '12 hours' ELSE now() + interval '7 days' END,
      now(),
      true
    );

    RETURN jsonb_build_object(
      'success', true,
      'message', 'Berhasil masuk.',
      'token', v_token,
      'user', public.get_session_user(v_token)
    );
  END IF;

  IF p_action = 'register' THEN
    v_reg_rl := public.internal_check_rate_limit('global:register', 'register', 25, 10, 10);
    IF NOT COALESCE((v_reg_rl->>'allowed')::boolean, false) THEN
      RAISE EXCEPTION 'Pendaftaran sedang padat. Silakan coba lagi dalam % menit.', COALESCE(v_reg_rl->>'retry_after_minutes', '5');
    END IF;

    v_role := CASE WHEN p_payload->>'role' = 'vendor' THEN 'vendor' ELSE 'buyer' END;
    v_name := btrim(COALESCE(p_payload->>'name', ''));
    v_email := lower(btrim(COALESCE(p_payload->>'email', '')));
    v_pwd := COALESCE(p_payload->>'password', '');

    IF length(v_name) < 2 THEN
      RAISE EXCEPTION 'Nama lengkap minimal 2 karakter.';
    END IF;
    IF v_email !~ '^[a-z0-9][a-z0-9._%+-]*@gmail\.com$' THEN
      RAISE EXCEPTION 'Pendaftaran wajib menggunakan alamat email @gmail.com yang valid.';
    END IF;
    IF EXISTS (SELECT 1 FROM public.users WHERE lower(email) = v_email) THEN
      RAISE EXCEPTION 'Email sudah terdaftar. Silakan masuk atau gunakan email lain.';
    END IF;
    IF length(v_pwd) < 8 THEN
      RAISE EXCEPTION 'Kata sandi minimal 8 karakter.';
    END IF;

    v_rec_code := public.internal_generate_recovery_code();

    IF v_role = 'buyer' THEN
      v_phone := btrim(COALESCE(p_payload->>'phone', ''));
      v_norm_phone := public.normalize_phone_id(v_phone);
      IF length(v_norm_phone) < 9 OR length(v_norm_phone) > 15 THEN
        RAISE EXCEPTION 'Nomor HP / WhatsApp pembeli wajib valid (9 sampai 15 digit).';
      END IF;
      IF EXISTS (SELECT 1 FROM public.users WHERE deleted_at IS NULL AND public.normalize_phone_id(phone) = v_norm_phone) THEN
        RAISE EXCEPTION 'Nomor HP / WhatsApp sudah terdaftar. Silakan masuk ke akun Anda.';
      END IF;

      INSERT INTO public.users (name, email, phone, password_hash, recovery_code_hash, role, status, province, city, shipping_address)
      VALUES (
        v_name,
        v_email,
        v_phone,
        extensions.crypt(v_pwd, extensions.gen_salt('bf')),
        extensions.crypt(replace(v_rec_code, '-', ''), extensions.gen_salt('bf')),
        'buyer',
        'active',
        btrim(COALESCE(p_payload->>'province', '')),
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
      INSERT INTO public.user_sessions (token, user_id, expires_at, last_activity_at, token_hashed)
      VALUES (public.hash_session_token(v_token), v_new_uid, now() + interval '7 days', now(), true);

      RETURN jsonb_build_object(
        'success', true,
        'message', 'Akun pembeli berhasil dibuat dan langsung aktif.',
        'recovery_code', v_rec_code,
        'token', v_token,
        'user', public.get_session_user(v_token)
      );
    END IF;

    v_phone := btrim(COALESCE(p_payload->>'whatsapp_number', p_payload->>'phone', ''));
    v_norm_phone := public.normalize_phone_id(v_phone);
    v_store_name := btrim(COALESCE(p_payload->>'store_name', ''));
    v_specialty := btrim(COALESCE(p_payload->>'specialty', 'Fashion Kurasi'));
    v_province := btrim(COALESCE(p_payload->>'province', ''));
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
    IF EXISTS (SELECT 1 FROM public.users WHERE deleted_at IS NULL AND public.normalize_phone_id(phone) = v_norm_phone)
       OR EXISTS (SELECT 1 FROM public.vendors v JOIN public.users u ON u.id = v.owner_user_id WHERE u.deleted_at IS NULL AND public.normalize_phone_id(v.whatsapp_number) = v_norm_phone) THEN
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

    INSERT INTO public.users (name, email, phone, password_hash, recovery_code_hash, role, status, province, city)
    VALUES (
      v_name,
      v_email,
      v_phone,
      extensions.crypt(v_pwd, extensions.gen_salt('bf')),
      extensions.crypt(replace(v_rec_code, '-', ''), extensions.gen_salt('bf')),
      'vendor',
      'active',
      v_province,
      v_city
    )
    RETURNING id INTO v_new_uid;

    INSERT INTO public.vendors (
      owner_user_id, store_name, specialty, province, city, description, whatsapp_number, status,
      payout_bank_name, payout_account_number, payout_account_holder
    )
    VALUES (
      v_new_uid, v_store_name, v_specialty, v_province, v_city, v_desc, v_phone, 'aktif',
      v_pay_provider, v_pay_number, v_pay_holder
    )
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
      format('Toko "%s" beserta rekening pembayaran dan 12 akun pembukuan SAK EMKM siap digunakan.', v_store_name),
      'vendor',
      v_new_vid
    );

    v_token := encode(extensions.gen_random_bytes(32), 'hex');
    INSERT INTO public.user_sessions (token, user_id, expires_at, last_activity_at, token_hashed)
    VALUES (public.hash_session_token(v_token), v_new_uid, now() + interval '7 days', now(), true);

    RETURN jsonb_build_object(
      'success', true,
      'message', format('Toko "%s" berhasil dibuka dan siap menerima pesanan.', v_store_name),
      'recovery_code', v_rec_code,
      'token', v_token,
      'user', public.get_session_user(v_token)
    );
  END IF;

  IF p_action = 'verify_email_otp' THEN
    v_email := lower(btrim(COALESCE(p_payload->>'email', '')));
    v_otp_input := btrim(COALESCE(p_payload->>'otp_code', ''));
    v_rl_key := COALESCE(NULLIF(v_email, ''), 'empty');

    SELECT * INTO v_rl FROM public.auth_rate_limits WHERE identifier = v_rl_key AND action_type = 'verify_otp';
    IF FOUND AND v_rl.locked_until IS NOT NULL AND v_rl.locked_until > now() THEN
      RETURN jsonb_build_object(
        'success', false,
        'message', format(
          'Terlalu banyak percobaan OTP salah. Tunggu %s menit lagi.',
          GREATEST(1, CEIL(EXTRACT(EPOCH FROM (v_rl.locked_until - now())) / 60.0)::int)
        )
      );
    END IF;

    SELECT * INTO v_otp_rec
    FROM public.email_otps
    WHERE lower(email) = v_email
      AND purpose = 'register'
      AND consumed_at IS NULL
      AND expires_at > now()
      AND attempt_count < 5
    ORDER BY id DESC
    LIMIT 1
    FOR UPDATE;

    IF NOT FOUND OR extensions.crypt(v_otp_input, v_otp_rec.otp_hash) <> v_otp_rec.otp_hash THEN
      IF FOUND THEN
        UPDATE public.email_otps SET attempt_count = attempt_count + 1 WHERE id = v_otp_rec.id;
      END IF;
      INSERT INTO public.auth_rate_limits (identifier, action_type, attempt_count, window_started_at, locked_until, updated_at)
      VALUES (v_rl_key, 'verify_otp', 1, now(), NULL, now())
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
      RETURN jsonb_build_object('success', false, 'message', 'Kode OTP salah atau sudah kedaluwarsa.');
    END IF;

    UPDATE public.email_otps SET consumed_at = now() WHERE id = v_otp_rec.id;
    UPDATE public.users SET email_verified_at = now(), updated_at = now()
    WHERE lower(email) = v_email AND deleted_at IS NULL;
    UPDATE public.auth_rate_limits
    SET attempt_count = 0, locked_until = NULL, updated_at = now()
    WHERE identifier = v_rl_key AND action_type = 'verify_otp';

    RETURN jsonb_build_object(
      'success', true,
      'message', 'Alamat email @gmail.com berhasil diverifikasi.',
      'user', CASE WHEN p_token IS NOT NULL THEN public.get_session_user(p_token) ELSE NULL END
    );
  END IF;

  IF p_action = 'reset_password_recovery' THEN
    v_email := lower(btrim(COALESCE(p_payload->>'email', '')));
    v_norm_rec := upper(regexp_replace(COALESCE(p_payload->>'recovery_code', ''), '[^A-Za-z0-9]', '', 'g'));
    v_new_pwd := COALESCE(p_payload->>'new_password', '');
    v_rl_key := COALESCE(NULLIF(v_email, ''), 'empty');

    SELECT * INTO v_rl FROM public.auth_rate_limits WHERE identifier = v_rl_key AND action_type = 'reset_password';
    IF FOUND AND v_rl.locked_until IS NOT NULL AND v_rl.locked_until > now() THEN
      RETURN jsonb_build_object(
        'success', false,
        'message', format(
          'Terlalu banyak percobaan pemulihan gagal. Silakan tunggu %s menit lagi.',
          GREATEST(1, CEIL(EXTRACT(EPOCH FROM (v_rl.locked_until - now())) / 60.0)::int)
        )
      );
    END IF;

    IF length(btrim(v_new_pwd)) < 8 THEN
      RAISE EXCEPTION 'Kata sandi baru minimal 8 karakter.';
    END IF;

    SELECT * INTO v_user_rec FROM public.users
    WHERE lower(email) = v_email AND deleted_at IS NULL AND role <> 'admin'
    LIMIT 1;

    IF NOT FOUND OR v_user_rec.recovery_code_hash IS NULL OR v_norm_rec = ''
       OR extensions.crypt(v_norm_rec, v_user_rec.recovery_code_hash) <> v_user_rec.recovery_code_hash THEN
      INSERT INTO public.auth_rate_limits (identifier, action_type, attempt_count, window_started_at, locked_until, updated_at)
      VALUES (v_rl_key, 'reset_password', 1, now(), NULL, now())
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
      RETURN jsonb_build_object('success', false, 'message', 'Email atau Kode Pemulihan tidak sesuai.');
    END IF;

    v_rec_code := public.internal_generate_recovery_code();
    UPDATE public.users
    SET
      password_hash = extensions.crypt(btrim(v_new_pwd), extensions.gen_salt('bf')),
      recovery_code_hash = extensions.crypt(replace(v_rec_code, '-', ''), extensions.gen_salt('bf')),
      updated_at = now()
    WHERE id = v_user_rec.id;

    UPDATE public.user_sessions SET expires_at = now() - interval '1 second' WHERE user_id = v_user_rec.id;
    UPDATE public.auth_rate_limits
    SET attempt_count = 0, locked_until = NULL, updated_at = now()
    WHERE identifier IN (v_rl_key, 'uid:' || v_user_rec.id::text) AND action_type IN ('login', 'reset_password');

    RETURN jsonb_build_object(
      'success', true,
      'new_recovery_code', v_rec_code,
      'message', 'Kata sandi berhasil diatur ulang. Simpan Kode Pemulihan baru Anda untuk pemakaian berikutnya.'
    );
  END IF;

  IF p_action = 'reset_password_otp' THEN
    v_email := lower(btrim(COALESCE(p_payload->>'email', '')));
    v_otp_input := btrim(COALESCE(p_payload->>'otp_code', ''));
    v_new_pwd := COALESCE(p_payload->>'new_password', '');
    v_rl_key := COALESCE(NULLIF(v_email, ''), 'empty');

    SELECT * INTO v_rl FROM public.auth_rate_limits WHERE identifier = v_rl_key AND action_type = 'verify_otp';
    IF FOUND AND v_rl.locked_until IS NOT NULL AND v_rl.locked_until > now() THEN
      RETURN jsonb_build_object(
        'success', false,
        'message', format(
          'Terlalu banyak percobaan OTP salah. Tunggu %s menit lagi.',
          GREATEST(1, CEIL(EXTRACT(EPOCH FROM (v_rl.locked_until - now())) / 60.0)::int)
        )
      );
    END IF;

    IF length(btrim(v_new_pwd)) < 8 THEN
      RAISE EXCEPTION 'Kata sandi baru minimal 8 karakter.';
    END IF;

    SELECT * INTO v_user_rec FROM public.users
    WHERE lower(email) = v_email AND deleted_at IS NULL AND role <> 'admin'
    LIMIT 1;

    SELECT * INTO v_otp_rec
    FROM public.email_otps
    WHERE lower(email) = v_email
      AND purpose = 'reset_password'
      AND consumed_at IS NULL
      AND expires_at > now()
      AND attempt_count < 5
    ORDER BY id DESC
    LIMIT 1
    FOR UPDATE;

    IF v_user_rec.id IS NULL OR v_otp_rec.id IS NULL OR extensions.crypt(v_otp_input, v_otp_rec.otp_hash) <> v_otp_rec.otp_hash THEN
      IF v_otp_rec.id IS NOT NULL THEN
        UPDATE public.email_otps SET attempt_count = attempt_count + 1 WHERE id = v_otp_rec.id;
      END IF;
      INSERT INTO public.auth_rate_limits (identifier, action_type, attempt_count, window_started_at, locked_until, updated_at)
      VALUES (v_rl_key, 'verify_otp', 1, now(), NULL, now())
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
      RETURN jsonb_build_object('success', false, 'message', 'Email atau kode OTP salah atau sudah kedaluwarsa.');
    END IF;

    UPDATE public.email_otps SET consumed_at = now() WHERE id = v_otp_rec.id;
    UPDATE public.users
    SET
      password_hash = extensions.crypt(btrim(v_new_pwd), extensions.gen_salt('bf')),
      email_verified_at = COALESCE(email_verified_at, now()),
      updated_at = now()
    WHERE id = v_user_rec.id;

    UPDATE public.user_sessions SET expires_at = now() - interval '1 second' WHERE user_id = v_user_rec.id;
    UPDATE public.auth_rate_limits
    SET attempt_count = 0, locked_until = NULL, updated_at = now()
    WHERE identifier IN (v_rl_key, 'uid:' || v_user_rec.id::text) AND action_type IN ('login', 'verify_otp');

    RETURN jsonb_build_object(
      'success', true,
      'message', 'Kata sandi berhasil diatur ulang via OTP Gmail. Silakan masuk dengan kata sandi baru Anda.'
    );
  END IF;

  IF p_action = 'regenerate_recovery_code' THEN
    v_user := public.get_session_user(p_token);
    IF v_user IS NULL THEN
      RAISE EXCEPTION 'Silakan masuk terlebih dahulu.';
    END IF;
    v_uid := (v_user->>'id')::bigint;
    IF v_user->>'role' = 'admin' THEN
      RAISE EXCEPTION 'Pengaturan ini tidak berlaku untuk akun administrator.';
    END IF;

    SELECT * INTO v_uid_rl FROM public.auth_rate_limits WHERE identifier = ('uid:' || v_uid::text) AND action_type = 'password_check';
    IF FOUND AND v_uid_rl.locked_until IS NOT NULL AND v_uid_rl.locked_until > now() THEN
      RAISE EXCEPTION 'Terlalu banyak percobaan kata sandi salah. Silakan tunggu 10 menit.';
    END IF;
    SELECT * INTO v_user_rec FROM public.users WHERE id = v_uid FOR UPDATE;
    v_pwd := COALESCE(p_payload->>'password', '');
    IF v_pwd = '' OR v_user_rec.password_hash IS NULL OR extensions.crypt(v_pwd, v_user_rec.password_hash) <> v_user_rec.password_hash THEN
      INSERT INTO public.auth_rate_limits (identifier, action_type, attempt_count, window_started_at, locked_until, updated_at)
      VALUES ('uid:' || v_uid::text, 'password_check', 1, now(), NULL, now())
      ON CONFLICT (identifier, action_type) DO UPDATE SET
        attempt_count = CASE WHEN public.auth_rate_limits.window_started_at < now() - interval '10 minutes' THEN 1 ELSE public.auth_rate_limits.attempt_count + 1 END,
        window_started_at = CASE WHEN public.auth_rate_limits.window_started_at < now() - interval '10 minutes' THEN now() ELSE public.auth_rate_limits.window_started_at END,
        locked_until = CASE WHEN public.auth_rate_limits.window_started_at >= now() - interval '10 minutes' AND (public.auth_rate_limits.attempt_count + 1) >= 5 THEN now() + interval '10 minutes' ELSE NULL END,
        updated_at = now();
      RAISE EXCEPTION 'Kata sandi konfirmasi tidak sesuai.';
    END IF;
    UPDATE public.auth_rate_limits SET attempt_count = 0, locked_until = NULL, updated_at = now() WHERE identifier = ('uid:' || v_uid::text) AND action_type = 'password_check';

    v_rec_code := public.internal_generate_recovery_code();
    UPDATE public.users
    SET
      recovery_code_hash = extensions.crypt(replace(v_rec_code, '-', ''), extensions.gen_salt('bf')),
      updated_at = now()
    WHERE id = v_uid;

    RETURN jsonb_build_object(
      'success', true,
      'recovery_code', v_rec_code,
      'user', public.get_session_user(p_token),
      'message', 'Kode Pemulihan baru berhasil dibuat. Simpan di tempat yang aman.'
    );
  END IF;

  IF p_action = 'update_profile' THEN
    RETURN jsonb_build_object('success', false, 'message', 'Pembaruan profil wajib melalui jalur keamanan OTP terbaru.');
  END IF;

  IF p_action = 'delete_account' THEN
    v_user := public.get_session_user(p_token);
    IF v_user IS NULL THEN
      RAISE EXCEPTION 'Silakan masuk terlebih dahulu.';
    END IF;

    v_uid := (v_user->>'id')::bigint;
    v_vid := NULLIF(v_user->>'vendor_id', '')::bigint;

    IF v_user->>'role' = 'admin' THEN
      RAISE EXCEPTION 'Akun administrator tidak dapat dihapus sendiri.';
    END IF;

    SELECT * INTO v_uid_rl FROM public.auth_rate_limits WHERE identifier = ('uid:' || v_uid::text) AND action_type = 'password_check';
    IF FOUND AND v_uid_rl.locked_until IS NOT NULL AND v_uid_rl.locked_until > now() THEN
      RAISE EXCEPTION 'Terlalu banyak percobaan kata sandi salah. Silakan tunggu 10 menit.';
    END IF;
    SELECT * INTO v_user_rec FROM public.users WHERE id = v_uid FOR UPDATE;
    v_pwd := COALESCE(p_payload->>'password', '');
    IF v_pwd = '' OR v_user_rec.password_hash IS NULL OR extensions.crypt(v_pwd, v_user_rec.password_hash) <> v_user_rec.password_hash THEN
      INSERT INTO public.auth_rate_limits (identifier, action_type, attempt_count, window_started_at, locked_until, updated_at)
      VALUES ('uid:' || v_uid::text, 'password_check', 1, now(), NULL, now())
      ON CONFLICT (identifier, action_type) DO UPDATE SET
        attempt_count = CASE WHEN public.auth_rate_limits.window_started_at < now() - interval '10 minutes' THEN 1 ELSE public.auth_rate_limits.attempt_count + 1 END,
        window_started_at = CASE WHEN public.auth_rate_limits.window_started_at < now() - interval '10 minutes' THEN now() ELSE public.auth_rate_limits.window_started_at END,
        locked_until = CASE WHEN public.auth_rate_limits.window_started_at >= now() - interval '10 minutes' AND (public.auth_rate_limits.attempt_count + 1) >= 5 THEN now() + interval '10 minutes' ELSE NULL END,
        updated_at = now();
      RAISE EXCEPTION 'Kata sandi konfirmasi tidak sesuai.';
    END IF;

    SELECT EXISTS (
      SELECT 1 FROM public.orders o
      WHERE (o.buyer_user_id = v_uid OR (v_vid IS NOT NULL AND o.vendor_id = v_vid))
        AND o.order_status IN ('menunggu_pembayaran', 'menunggu_konfirmasi', 'diproses', 'dikirim', 'mengajukan_retur')
    ) INTO v_has_open_orders;

    IF v_has_open_orders THEN
      RAISE EXCEPTION 'Akun tidak dapat dihapus karena masih memiliki pesanan aktif yang belum selesai.';
    END IF;

    SELECT (
      EXISTS (SELECT 1 FROM public.orders o WHERE o.buyer_user_id = v_uid AND o.escrow_status = 'held')
      OR (v_vid IS NOT NULL AND (
        EXISTS (SELECT 1 FROM public.vendors v WHERE v.id = v_vid AND COALESCE(v.wallet_balance, 0) > 0)
        OR EXISTS (SELECT 1 FROM public.vendor_withdrawals w WHERE w.vendor_id = v_vid AND w.status = 'pending')
      ))
    ) INTO v_has_escrow_block;

    IF v_has_escrow_block THEN
      RAISE EXCEPTION 'Akun tidak dapat dihapus karena masih memiliki saldo dompet/withdraw pending atau dana Escrow yang menunggu proses refund.';
    END IF;

    UPDATE public.users
    SET
      status = 'suspended',
      deleted_at = now(),
      ban_reason = 'Dihapus oleh pengguna',
      email = 'deleted_' || v_uid || '_' || floor(extract(epoch from now()))::bigint || '@deleted.prelovedia',
      phone = '',
      updated_at = now()
    WHERE id = v_uid;

    IF v_vid IS NOT NULL THEN
      UPDATE public.vendors
      SET
        status = 'tutup',
        store_name = store_name || ' (Nonaktif #' || v_vid || ')',
        updated_at = now()
      WHERE id = v_vid;

      UPDATE public.products
      SET status = 'diarsipkan', is_active = false, updated_at = now()
      WHERE vendor_id = v_vid;
    END IF;

    UPDATE public.user_sessions
    SET expires_at = now() - interval '1 second'
    WHERE user_id = v_uid;

    RETURN jsonb_build_object(
      'success', true,
      'message', 'Akun Anda berhasil dinonaktifkan dan dihapus dari layanan aktif.'
    );
  END IF;

  RAISE EXCEPTION 'Aksi auth tidak dikenal: %', p_action;
END;
$function$;

REVOKE ALL ON FUNCTION public.rpc_auth_action(p_action text, p_token text, p_payload jsonb) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.rpc_auth_action(p_action text, p_token text, p_payload jsonb) TO anon, authenticated, service_role;

-- Function: public.rpc_catalog_action(p_action text, p_token text, p_params jsonb, p_payload jsonb)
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
          WHEN v_role = 'admin' OR (v_role = 'vendor' AND v_vid = pb.vendor_id) THEN pb.variants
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
        'cost_price', CASE WHEN v_role = 'admin' OR (v_role = 'vendor' AND v_vid = p.vendor_id) THEN COALESCE(p.cost_price, 0)::float8 ELSE NULL END,
        'stock_quantity', p.stock_quantity,
        'status', p.status::text,
        'has_variants', p.has_variants,
        'low_stock_alert', COALESCE(p.low_stock_alert, false),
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

        v_inv_delta_val := v_new_inv_val - v_old_inv_val;
        IF v_auto_jrn AND ABS(v_inv_delta_val) > 0 THEN
          PERFORM public.auto_post_inventory_journal(
            v_vid,
            v_uid,
            btrim(p_payload->>'name'),
            CASE WHEN v_inv_delta_val > 0 THEN 1 ELSE -1 END,
            ABS(v_inv_delta_val),
            'Penyesuaian stok form produk',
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
          PERFORM public.auto_post_inventory_journal(
            v_vid, v_uid, btrim(p_payload->>'name'), 1, v_new_inv_val, 'Stok awal produk baru', v_funding
          );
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

REVOKE ALL ON FUNCTION public.rpc_catalog_action(p_action text, p_token text, p_params jsonb, p_payload jsonb) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.rpc_catalog_action(p_action text, p_token text, p_params jsonb, p_payload jsonb) TO anon, authenticated, service_role;

-- Function: public.rpc_profile_security_action(p_action text, p_token text, p_payload jsonb)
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

REVOKE ALL ON FUNCTION public.rpc_profile_security_action(p_action text, p_token text, p_payload jsonb) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.rpc_profile_security_action(p_action text, p_token text, p_payload jsonb) TO anon, authenticated, service_role;

-- Function: public.rpc_accounting_action(p_action text, p_token text, p_params jsonb, p_payload jsonb)
CREATE OR REPLACE FUNCTION public.rpc_accounting_action(p_action text, p_token text DEFAULT NULL::text, p_params jsonb DEFAULT '{}'::jsonb, p_payload jsonb DEFAULT '{}'::jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public', 'extensions'
AS $function$
DECLARE
  v_session JSONB;
  v_uid BIGINT;
  v_role TEXT;
  v_vid BIGINT;
  v_code TEXT;
  v_aid BIGINT;
  v_acc RECORD;
  v_accs_json JSONB;
  v_entries_json JSONB;
  v_lines JSONB;
  v_tot_deb NUMERIC(14,2) := 0;
  v_tot_crd NUMERIC(14,2) := 0;
  v_line JSONB;
  v_line_acc_ok BOOLEAN;
  v_jrn_id BIGINT;
  v_entry_num TEXT;
  v_overview_json JSONB;
  v_total_mut INT := 0;
  v_start_date TEXT;
  v_end_date TEXT;
  v_eff_start TEXT;
  v_eff_end TEXT;
  v_is_deb_norm BOOLEAN;
  v_opening NUMERIC(14,2) := 0;
  v_period_deb NUMERIC(14,2) := 0;
  v_period_crd NUMERIC(14,2) := 0;
  v_running NUMERIC(14,2) := 0;
  v_gl_entries JSONB := '[]'::jsonb;
  v_row RECORD;
  v_tb_rows JSONB := '[]'::jsonb;
  v_grand_deb NUMERIC(14,2) := 0;
  v_grand_crd NUMERIC(14,2) := 0;
  v_bal_deb NUMERIC(14,2);
  v_bal_crd NUMERIC(14,2);
  v_net NUMERIC(14,2);
  v_revenues JSONB;
  v_cogs JSONB;
  v_expenses JSONB;
  v_tot_rev NUMERIC(14,2);
  v_tot_cogs NUMERIC(14,2);
  v_gross_profit NUMERIC(14,2);
  v_tot_exp NUMERIC(14,2);
  v_net_income NUMERIC(14,2);
  v_assets JSONB;
  v_liabs JSONB;
  v_equities JSONB;
  v_tot_assets NUMERIC(14,2);
  v_tot_liab NUMERIC(14,2);
  v_tot_eq_base NUMERIC(14,2);
  v_ret_rev NUMERIC(14,2) := 0;
  v_ret_exp NUMERIC(14,2) := 0;
  v_retained_earnings NUMERIC(14,2) := 0;
  v_curr_earnings NUMERIC(14,2) := 0;
  v_tot_equity NUMERIC(14,2) := 0;
  v_order_ref TEXT;
  v_ref_order_status TEXT;
  v_limit INT;
  v_offset INT;
BEGIN
  v_session := public.get_session_user(p_token);
  v_uid := NULLIF(v_session->>'id', '')::bigint;
  v_role := v_session->>'role';
  v_vid := NULLIF(v_session->>'vendor_id', '')::bigint;

  IF v_uid IS NULL OR v_role <> 'vendor' OR v_vid IS NULL THEN
    RAISE EXCEPTION 'Akses diblokir: Hanya penjual toko yang dapat mengakses pembukuan akuntansi UMKM.';
  END IF;

  v_start_date := COALESCE(NULLIF(btrim(p_params->>'start_date'), ''), '');
  v_end_date := COALESCE(NULLIF(btrim(p_params->>'end_date'), ''), '');

  IF p_action = 'accounts' THEN
    SELECT COALESCE(jsonb_agg(jsonb_build_object(
      'id', a.id,
      'vendor_id', a.vendor_id,
      'code', a.code,
      'name', a.name,
      'account_type', a.account_type::text,
      'is_active', CASE WHEN a.is_active THEN 1 ELSE 0 END,
      'transaction_count', COALESCE((SELECT COUNT(*)::int FROM public.journal_lines jl WHERE jl.account_id = a.id), 0)
    ) ORDER BY a.code ASC), '[]'::jsonb)
    INTO v_accs_json
    FROM public.accounts a
    WHERE a.vendor_id = v_vid;

    RETURN jsonb_build_object('success', true, 'accounts', v_accs_json);
  END IF;

  IF p_action = 'save_account' THEN
    v_code := btrim(COALESCE(p_payload->>'code', ''));
    IF v_code = '' THEN
      RAISE EXCEPTION 'Kode akun tidak boleh kosong.';
    END IF;
    IF EXISTS (SELECT 1 FROM public.accounts WHERE vendor_id = v_vid AND code = v_code) THEN
      RAISE EXCEPTION 'Kode akun "%" sudah digunakan.', v_code;
    END IF;

    INSERT INTO public.accounts (vendor_id, code, name, account_type, is_active)
    VALUES (
      v_vid,
      v_code,
      btrim(COALESCE(p_payload->>'name', 'Akun Baru')),
      (p_payload->>'account_type')::public.coa_type,
      true
    );

    RETURN jsonb_build_object('success', true, 'message', 'Akun baru "' || btrim(COALESCE(p_payload->>'name', '')) || '" berhasil ditambahkan.');
  END IF;

  IF p_action = 'toggle_account_status' THEN
    v_aid := COALESCE(NULLIF(p_payload->>'id', '')::bigint, 0);
    SELECT * INTO v_acc FROM public.accounts WHERE id = v_aid AND vendor_id = v_vid FOR UPDATE;
    IF NOT FOUND THEN RAISE EXCEPTION 'Akun tidak ditemukan.'; END IF;
    IF v_acc.is_active THEN
      IF v_acc.code IN ('1101', '1102', '1103', '2102', '3101', '4101', '5101', '6101') THEN
        RAISE EXCEPTION 'Akun standar otomatis (%) tidak dapat dinonaktifkan.', v_acc.code;
      END IF;
      IF EXISTS (SELECT 1 FROM public.journal_lines jl JOIN public.journal_entries je ON je.id = jl.journal_entry_id WHERE jl.account_id = v_aid AND je.status = 'posted' GROUP BY jl.account_id HAVING COALESCE(SUM(jl.debit - jl.credit), 0) <> 0) THEN
        RAISE EXCEPTION 'Akun (%) masih memiliki saldo aktif sehingga tidak dapat dinonaktifkan.', v_acc.code;
      END IF;
    END IF;
    UPDATE public.accounts
    SET is_active = NOT is_active
    WHERE id = v_aid AND vendor_id = v_vid;
    RETURN jsonb_build_object('success', true, 'message', 'Status akun berhasil diperbarui.');
  END IF;

  IF p_action = 'journal_entries' THEN
    v_limit := LEAST(500, GREATEST(1, COALESCE(NULLIF(p_params->>'limit', '')::int, 300)));
    v_offset := GREATEST(0, COALESCE(NULLIF(p_params->>'offset', '')::int, 0));

    SELECT COALESCE(jsonb_agg(jsonb_build_object(
      'id', j.id,
      'vendor_id', j.vendor_id,
      'entry_number', j.entry_number,
      'entry_date', to_char(j.entry_date, 'YYYY-MM-DD'),
      'description', j.description,
      'source_type', j.source_type::text,
      'order_reference_number', j.order_reference_number,
      'status', j.status::text,
      'created_by', j.created_by,
      'created_at', j.created_at,
      'total_amount', COALESCE((SELECT SUM(jl.debit)::float8 FROM public.journal_lines jl WHERE jl.journal_entry_id = j.id), 0),
      'lines', COALESCE((
        SELECT jsonb_agg(jsonb_build_object(
          'id', jl.id,
          'journal_entry_id', jl.journal_entry_id,
          'account_id', jl.account_id,
          'debit', jl.debit::float8,
          'credit', jl.credit::float8,
          'code', COALESCE(a.code, ''),
          'account_name', COALESCE(a.name, ''),
          'account_type', COALESCE(a.account_type::text, '')
        ) ORDER BY jl.id ASC)
        FROM public.journal_lines jl
        LEFT JOIN public.accounts a ON a.id = jl.account_id
        WHERE jl.journal_entry_id = j.id
      ), '[]'::jsonb)
    ) ORDER BY j.entry_date DESC, j.id DESC), '[]'::jsonb)
    INTO v_entries_json
    FROM (
      SELECT *
      FROM public.journal_entries je
      WHERE je.vendor_id = v_vid
        AND (v_start_date = '' OR to_char(je.entry_date, 'YYYY-MM-DD') >= v_start_date)
        AND (v_end_date = '' OR to_char(je.entry_date, 'YYYY-MM-DD') <= v_end_date)
      ORDER BY je.entry_date DESC, je.id DESC
      LIMIT v_limit OFFSET v_offset
    ) j;

    RETURN jsonb_build_object(
      'success', true,
      'entries', v_entries_json,
      'filter_start_date', v_start_date,
      'filter_end_date', v_end_date
    );
  END IF;

  IF p_action = 'create_journal_entry' THEN
    v_lines := COALESCE(p_payload->'lines', '[]'::jsonb);
    IF jsonb_typeof(v_lines) <> 'array' OR jsonb_array_length(v_lines) < 2 THEN
      RAISE EXCEPTION 'Jurnal minimal memiliki 2 baris akun.';
    END IF;

    v_order_ref := NULLIF(btrim(COALESCE(p_payload->>'order_reference_number', '')), '');
    IF v_order_ref IS NOT NULL THEN
      SELECT order_status::text INTO v_ref_order_status
      FROM public.orders
      WHERE vendor_id = v_vid AND upper(btrim(order_number)) = upper(v_order_ref)
      LIMIT 1;
      IF FOUND AND v_ref_order_status <> 'selesai' THEN
        RAISE EXCEPTION 'Jurnal penjualan pesanan Escrow dicatat otomatis saat pesanan selesai. Kosongkan nomor referensi pesanan untuk jurnal umum manual.';
      END IF;
    END IF;

    v_tot_deb := 0;
    v_tot_crd := 0;
    FOR v_line IN SELECT * FROM jsonb_array_elements(v_lines)
    LOOP
      v_tot_deb := v_tot_deb + COALESCE(NULLIF(v_line->>'debit', '')::numeric, 0);
      v_tot_crd := v_tot_crd + COALESCE(NULLIF(v_line->>'credit', '')::numeric, 0);

      IF COALESCE(NULLIF(v_line->>'debit', '')::numeric, 0) > 0 AND COALESCE(NULLIF(v_line->>'credit', '')::numeric, 0) > 0 THEN
        RAISE EXCEPTION 'Satu baris jurnal hanya boleh mengisi Debit atau Kredit, bukan keduanya.';
      END IF;
      SELECT EXISTS (
        SELECT 1 FROM public.accounts
        WHERE id = COALESCE(NULLIF(v_line->>'account_id', '')::bigint, 0) AND vendor_id = v_vid AND is_active = true
      ) INTO v_line_acc_ok;
      IF NOT v_line_acc_ok THEN
        RAISE EXCEPTION 'Akun pada baris jurnal tidak ditemukan atau sedang nonaktif.';
      END IF;
    END LOOP;

    IF v_tot_deb <> v_tot_crd OR v_tot_deb <= 0 THEN
      RAISE EXCEPTION 'Debit dan kredit harus seimbang eksak sebelum transaksi diposting. (Debit: Rp % | Kredit: Rp %)', v_tot_deb, v_tot_crd;
    END IF;

    INSERT INTO public.journal_entries (
      vendor_id, entry_number, entry_date, description, source_type,
      order_reference_number, status, created_by
    )
    VALUES (
      v_vid,
      'JRN-TMP-' || encode(extensions.gen_random_bytes(4), 'hex'),
      COALESCE(NULLIF(p_payload->>'entry_date', '')::date, CURRENT_DATE),
      COALESCE(NULLIF(p_payload->>'description', ''), 'Transaksi Jurnal Umum'),
      CASE WHEN v_order_ref IS NOT NULL THEN 'order_ref'::public.journal_source_type ELSE 'manual'::public.journal_source_type END,
      v_order_ref,
      'posted',
      v_uid
    )
    RETURNING id INTO v_jrn_id;

    v_entry_num := 'JRN-' || to_char(CURRENT_DATE, 'YYYYMM') || '-' || lpad(v_jrn_id::text, 3, '0');
    UPDATE public.journal_entries SET entry_number = v_entry_num WHERE id = v_jrn_id;

    FOR v_line IN SELECT * FROM jsonb_array_elements(v_lines)
    LOOP
      INSERT INTO public.journal_lines (journal_entry_id, account_id, debit, credit)
      VALUES (
        v_jrn_id,
        (v_line->>'account_id')::bigint,
        COALESCE(NULLIF(v_line->>'debit', '')::numeric, 0),
        COALESCE(NULLIF(v_line->>'credit', '')::numeric, 0)
      );
    END LOOP;

    RETURN jsonb_build_object('success', true, 'message', 'Transaksi berhasil diposting ke jurnal (#' || v_entry_num || ').');
  END IF;

  IF p_action = 'general_ledger_overview'
     OR (p_action = 'general_ledger' AND COALESCE(p_params->>'overview', '') = '1') THEN
    SELECT COALESCE(jsonb_agg(sub.obj ORDER BY sub.code ASC), '[]'::jsonb),
           COALESCE(SUM(sub.mut_count), 0)::int
    INTO v_overview_json, v_total_mut
    FROM (
      SELECT
        a.code,
        COALESCE(COUNT(je.id) FILTER (
          WHERE (v_start_date = '' OR to_char(je.entry_date, 'YYYY-MM-DD') >= v_start_date)
            AND (v_end_date = '' OR to_char(je.entry_date, 'YYYY-MM-DD') <= v_end_date)
        ), 0)::int AS mut_count,
        jsonb_build_object(
          'id', a.id,
          'code', a.code,
          'name', a.name,
          'account_type', a.account_type::text,
          'is_active', CASE WHEN a.is_active THEN 1 ELSE 0 END,
          'is_debit_normal', (a.account_type::text IN ('aset', 'beban', 'hpp')),
          'mutation_count', COALESCE(COUNT(je.id) FILTER (
            WHERE (v_start_date = '' OR to_char(je.entry_date, 'YYYY-MM-DD') >= v_start_date)
              AND (v_end_date = '' OR to_char(je.entry_date, 'YYYY-MM-DD') <= v_end_date)
          ), 0)::int,
          'total_debit', COALESCE(SUM(jl.debit) FILTER (
            WHERE je.id IS NOT NULL
              AND (v_start_date = '' OR to_char(je.entry_date, 'YYYY-MM-DD') >= v_start_date)
              AND (v_end_date = '' OR to_char(je.entry_date, 'YYYY-MM-DD') <= v_end_date)
          ), 0)::float8,
          'total_credit', COALESCE(SUM(jl.credit) FILTER (
            WHERE je.id IS NOT NULL
              AND (v_start_date = '' OR to_char(je.entry_date, 'YYYY-MM-DD') >= v_start_date)
              AND (v_end_date = '' OR to_char(je.entry_date, 'YYYY-MM-DD') <= v_end_date)
          ), 0)::float8,
          'closing_balance', (CASE
            WHEN a.account_type::text IN ('aset', 'beban', 'hpp')
            THEN COALESCE(SUM(jl.debit) FILTER (WHERE je.id IS NOT NULL AND (v_end_date = '' OR to_char(je.entry_date, 'YYYY-MM-DD') <= v_end_date)), 0)
               - COALESCE(SUM(jl.credit) FILTER (WHERE je.id IS NOT NULL AND (v_end_date = '' OR to_char(je.entry_date, 'YYYY-MM-DD') <= v_end_date)), 0)
            ELSE COALESCE(SUM(jl.credit) FILTER (WHERE je.id IS NOT NULL AND (v_end_date = '' OR to_char(je.entry_date, 'YYYY-MM-DD') <= v_end_date)), 0)
               - COALESCE(SUM(jl.debit) FILTER (WHERE je.id IS NOT NULL AND (v_end_date = '' OR to_char(je.entry_date, 'YYYY-MM-DD') <= v_end_date)), 0)
          END)::float8,
          'current_balance', (CASE
            WHEN a.account_type::text IN ('aset', 'beban', 'hpp')
            THEN COALESCE(SUM(jl.debit) FILTER (WHERE je.id IS NOT NULL AND (v_end_date = '' OR to_char(je.entry_date, 'YYYY-MM-DD') <= v_end_date)), 0)
               - COALESCE(SUM(jl.credit) FILTER (WHERE je.id IS NOT NULL AND (v_end_date = '' OR to_char(je.entry_date, 'YYYY-MM-DD') <= v_end_date)), 0)
            ELSE COALESCE(SUM(jl.credit) FILTER (WHERE je.id IS NOT NULL AND (v_end_date = '' OR to_char(je.entry_date, 'YYYY-MM-DD') <= v_end_date)), 0)
               - COALESCE(SUM(jl.debit) FILTER (WHERE je.id IS NOT NULL AND (v_end_date = '' OR to_char(je.entry_date, 'YYYY-MM-DD') <= v_end_date)), 0)
          END)::float8
        ) AS obj
      FROM public.accounts a
      LEFT JOIN public.journal_lines jl ON jl.account_id = a.id
      LEFT JOIN public.journal_entries je ON je.id = jl.journal_entry_id AND je.status = 'posted'
      WHERE a.vendor_id = v_vid AND (a.is_active = true OR EXISTS (SELECT 1 FROM public.journal_lines jl2 JOIN public.journal_entries je2 ON je2.id = jl2.journal_entry_id WHERE jl2.account_id = a.id AND je2.status = 'posted'))
      GROUP BY a.id
    ) AS sub;

    RETURN jsonb_build_object(
      'success', true,
      'overview', v_overview_json,
      'total_accounts', jsonb_array_length(v_overview_json),
      'total_mutations', v_total_mut,
      'filter_start_date', v_start_date,
      'filter_end_date', v_end_date
    );
  END IF;

  IF p_action = 'general_ledger' THEN
    v_aid := COALESCE(NULLIF(p_params->>'account_id', '')::bigint, 0);
    IF v_aid = 0 THEN
      SELECT id INTO v_aid FROM public.accounts WHERE vendor_id = v_vid AND is_active = true ORDER BY code ASC LIMIT 1;
    END IF;

    SELECT * INTO v_acc FROM public.accounts WHERE id = v_aid AND vendor_id = v_vid;
    IF NOT FOUND THEN
      RAISE EXCEPTION 'Akun tidak ditemukan.';
    END IF;

    v_is_deb_norm := v_acc.account_type::text IN ('aset', 'beban', 'hpp');

    IF v_start_date <> '' THEN
      SELECT COALESCE(SUM(
        CASE WHEN v_is_deb_norm THEN (jl.debit - jl.credit) ELSE (jl.credit - jl.debit) END
      ), 0)
      INTO v_opening
      FROM public.journal_lines jl
      JOIN public.journal_entries je ON je.id = jl.journal_entry_id
      WHERE jl.account_id = v_aid
        AND je.status = 'posted'
        AND to_char(je.entry_date, 'YYYY-MM-DD') < v_start_date;
    END IF;

    v_running := v_opening;
    v_gl_entries := '[]'::jsonb;

    FOR v_row IN
      SELECT
        je.id,
        je.entry_number,
        to_char(je.entry_date, 'YYYY-MM-DD') AS entry_date_str,
        je.description,
        jl.debit::float8 AS debit,
        jl.credit::float8 AS credit
      FROM public.journal_lines jl
      JOIN public.journal_entries je ON je.id = jl.journal_entry_id
      WHERE jl.account_id = v_aid
        AND je.status = 'posted'
        AND (v_start_date = '' OR to_char(je.entry_date, 'YYYY-MM-DD') >= v_start_date)
        AND (v_end_date = '' OR to_char(je.entry_date, 'YYYY-MM-DD') <= v_end_date)
      ORDER BY je.entry_date ASC, je.id ASC
    LOOP
      v_period_deb := v_period_deb + v_row.debit;
      v_period_crd := v_period_crd + v_row.credit;
      IF v_is_deb_norm THEN
        v_running := v_running + (v_row.debit - v_row.credit);
      ELSE
        v_running := v_running + (v_row.credit - v_row.debit);
      END IF;

      v_gl_entries := v_gl_entries || jsonb_build_object(
        'id', v_row.id,
        'entry_number', v_row.entry_number,
        'entry_date', v_row.entry_date_str,
        'description', v_row.description,
        'debit', v_row.debit,
        'credit', v_row.credit,
        'running_balance', v_running::float8
      );
    END LOOP;

    RETURN jsonb_build_object(
      'success', true,
      'account', jsonb_build_object(
        'id', v_acc.id,
        'vendor_id', v_acc.vendor_id,
        'code', v_acc.code,
        'name', v_acc.name,
        'account_type', v_acc.account_type::text,
        'is_active', CASE WHEN v_acc.is_active THEN 1 ELSE 0 END
      ),
      'is_debit_normal', v_is_deb_norm,
      'opening_balance', v_opening::float8,
      'total_period_debit', v_period_deb::float8,
      'total_period_credit', v_period_crd::float8,
      'closing_balance', v_running::float8,
      'entries', v_gl_entries,
      'filter_start_date', v_start_date,
      'filter_end_date', v_end_date
    );
  END IF;

  IF p_action = 'trial_balance' THEN
    FOR v_row IN
      SELECT
        a.*,
        COALESCE(SUM(jl.debit) FILTER (WHERE je.id IS NOT NULL), 0) AS deb_sum,
        COALESCE(SUM(jl.credit) FILTER (WHERE je.id IS NOT NULL), 0) AS crd_sum
      FROM public.accounts a
      LEFT JOIN public.journal_lines jl ON jl.account_id = a.id
      LEFT JOIN public.journal_entries je ON je.id = jl.journal_entry_id
        AND je.status = 'posted'
        AND (v_end_date = '' OR to_char(je.entry_date, 'YYYY-MM-DD') <= v_end_date)
      WHERE a.vendor_id = v_vid
      GROUP BY a.id
      ORDER BY a.code ASC
    LOOP
      v_is_deb_norm := v_row.account_type::text IN ('aset', 'beban', 'hpp');
      v_bal_deb := 0;
      v_bal_crd := 0;
      IF v_is_deb_norm THEN
        v_net := v_row.deb_sum - v_row.crd_sum;
        IF v_net >= 0 THEN v_bal_deb := v_net; ELSE v_bal_crd := ABS(v_net); END IF;
      ELSE
        v_net := v_row.crd_sum - v_row.deb_sum;
        IF v_net >= 0 THEN v_bal_crd := v_net; ELSE v_bal_deb := ABS(v_net); END IF;
      END IF;

      v_grand_deb := v_grand_deb + v_bal_deb;
      v_grand_crd := v_grand_crd + v_bal_crd;

      v_tb_rows := v_tb_rows || jsonb_build_object(
        'id', v_row.id,
        'vendor_id', v_row.vendor_id,
        'code', v_row.code,
        'name', v_row.name,
        'account_type', v_row.account_type::text,
        'is_active', CASE WHEN v_row.is_active THEN 1 ELSE 0 END,
        'balance_debit', v_bal_deb::float8,
        'balance_credit', v_bal_crd::float8
      );
    END LOOP;

    RETURN jsonb_build_object(
      'success', true,
      'as_of_date', CASE WHEN v_end_date <> '' THEN v_end_date ELSE to_char(CURRENT_DATE, 'YYYY-MM-DD') END,
      'is_balanced', v_grand_deb = v_grand_crd,
      'grand_debit', v_grand_deb::float8,
      'grand_credit', v_grand_crd::float8,
      'rows', v_tb_rows
    );
  END IF;

  IF p_action = 'income_statement' THEN
    SELECT
      COALESCE(NULLIF(v_start_date, ''), COALESCE(MIN(to_char(entry_date, 'YYYY-MM-DD')), to_char(CURRENT_DATE, 'YYYY-MM-01'))),
      COALESCE(NULLIF(v_end_date, ''), COALESCE(MAX(to_char(entry_date, 'YYYY-MM-DD')), to_char(CURRENT_DATE, 'YYYY-MM-DD')))
    INTO v_eff_start, v_eff_end
    FROM public.journal_entries
    WHERE vendor_id = v_vid AND status = 'posted';

    SELECT
      COALESCE(jsonb_agg(jsonb_build_object('code', s.code, 'name', s.name, 'amount', s.amt::float8) ORDER BY s.code ASC), '[]'::jsonb),
      COALESCE(SUM(s.amt), 0)
    INTO v_revenues, v_tot_rev
    FROM (
      SELECT
        a.code,
        a.name,
        (COALESCE(SUM(jl.credit) FILTER (WHERE je.id IS NOT NULL), 0) - COALESCE(SUM(jl.debit) FILTER (WHERE je.id IS NOT NULL), 0)) AS amt
      FROM public.accounts a
      LEFT JOIN public.journal_lines jl ON jl.account_id = a.id
      LEFT JOIN public.journal_entries je ON je.id = jl.journal_entry_id
        AND je.status = 'posted'
        AND (v_start_date = '' OR to_char(je.entry_date, 'YYYY-MM-DD') >= v_start_date)
        AND (v_end_date = '' OR to_char(je.entry_date, 'YYYY-MM-DD') <= v_end_date)
      WHERE a.vendor_id = v_vid AND a.account_type = 'pendapatan'
      GROUP BY a.id
    ) s;

    SELECT
      COALESCE(jsonb_agg(jsonb_build_object('code', s.code, 'name', s.name, 'amount', s.amt::float8) ORDER BY s.code ASC), '[]'::jsonb),
      COALESCE(SUM(s.amt), 0)
    INTO v_cogs, v_tot_cogs
    FROM (
      SELECT
        a.code,
        a.name,
        (COALESCE(SUM(jl.debit) FILTER (WHERE je.id IS NOT NULL), 0) - COALESCE(SUM(jl.credit) FILTER (WHERE je.id IS NOT NULL), 0)) AS amt
      FROM public.accounts a
      LEFT JOIN public.journal_lines jl ON jl.account_id = a.id
      LEFT JOIN public.journal_entries je ON je.id = jl.journal_entry_id
        AND je.status = 'posted'
        AND (v_start_date = '' OR to_char(je.entry_date, 'YYYY-MM-DD') >= v_start_date)
        AND (v_end_date = '' OR to_char(je.entry_date, 'YYYY-MM-DD') <= v_end_date)
      WHERE a.vendor_id = v_vid AND a.account_type = 'hpp'
      GROUP BY a.id
    ) s;

    SELECT
      COALESCE(jsonb_agg(jsonb_build_object('code', s.code, 'name', s.name, 'amount', s.amt::float8) ORDER BY s.code ASC), '[]'::jsonb),
      COALESCE(SUM(s.amt), 0)
    INTO v_expenses, v_tot_exp
    FROM (
      SELECT
        a.code,
        a.name,
        (COALESCE(SUM(jl.debit) FILTER (WHERE je.id IS NOT NULL), 0) - COALESCE(SUM(jl.credit) FILTER (WHERE je.id IS NOT NULL), 0)) AS amt
      FROM public.accounts a
      LEFT JOIN public.journal_lines jl ON jl.account_id = a.id
      LEFT JOIN public.journal_entries je ON je.id = jl.journal_entry_id
        AND je.status = 'posted'
        AND (v_start_date = '' OR to_char(je.entry_date, 'YYYY-MM-DD') >= v_start_date)
        AND (v_end_date = '' OR to_char(je.entry_date, 'YYYY-MM-DD') <= v_end_date)
      WHERE a.vendor_id = v_vid AND a.account_type = 'beban'
      GROUP BY a.id
    ) s;

    v_gross_profit := v_tot_rev - v_tot_cogs;
    v_net_income := v_gross_profit - v_tot_exp;

    RETURN jsonb_build_object(
      'success', true,
      'start_date', v_eff_start,
      'end_date', v_eff_end,
      'revenues', v_revenues,
      'total_revenue', v_tot_rev::float8,
      'cogs', v_cogs,
      'total_cogs', v_tot_cogs::float8,
      'gross_profit', v_gross_profit::float8,
      'expenses', v_expenses,
      'total_expense', v_tot_exp::float8,
      'net_income', v_net_income::float8
    );
  END IF;

  IF p_action = 'balance_sheet' THEN
    SELECT
      COALESCE(jsonb_agg(jsonb_build_object('code', s.code, 'name', s.name, 'amount', s.amt::float8) ORDER BY s.code ASC), '[]'::jsonb),
      COALESCE(SUM(s.amt), 0)
    INTO v_assets, v_tot_assets
    FROM (
      SELECT
        a.code,
        a.name,
        (COALESCE(SUM(jl.debit) FILTER (WHERE je.id IS NOT NULL), 0) - COALESCE(SUM(jl.credit) FILTER (WHERE je.id IS NOT NULL), 0)) AS amt
      FROM public.accounts a
      LEFT JOIN public.journal_lines jl ON jl.account_id = a.id
      LEFT JOIN public.journal_entries je ON je.id = jl.journal_entry_id
        AND je.status = 'posted'
        AND (v_end_date = '' OR to_char(je.entry_date, 'YYYY-MM-DD') <= v_end_date)
      WHERE a.vendor_id = v_vid AND a.account_type = 'aset'
      GROUP BY a.id
    ) s;

    SELECT
      COALESCE(jsonb_agg(jsonb_build_object('code', s.code, 'name', s.name, 'amount', s.amt::float8) ORDER BY s.code ASC), '[]'::jsonb),
      COALESCE(SUM(s.amt), 0)
    INTO v_liabs, v_tot_liab
    FROM (
      SELECT
        a.code,
        a.name,
        (COALESCE(SUM(jl.credit) FILTER (WHERE je.id IS NOT NULL), 0) - COALESCE(SUM(jl.debit) FILTER (WHERE je.id IS NOT NULL), 0)) AS amt
      FROM public.accounts a
      LEFT JOIN public.journal_lines jl ON jl.account_id = a.id
      LEFT JOIN public.journal_entries je ON je.id = jl.journal_entry_id
        AND je.status = 'posted'
        AND (v_end_date = '' OR to_char(je.entry_date, 'YYYY-MM-DD') <= v_end_date)
      WHERE a.vendor_id = v_vid AND a.account_type = 'liabilitas'
      GROUP BY a.id
    ) s;

    SELECT
      COALESCE(jsonb_agg(jsonb_build_object('code', s.code, 'name', s.name, 'amount', s.amt::float8) ORDER BY s.code ASC), '[]'::jsonb),
      COALESCE(SUM(s.amt), 0)
    INTO v_equities, v_tot_eq_base
    FROM (
      SELECT
        a.code,
        a.name,
        (COALESCE(SUM(jl.credit) FILTER (WHERE je.id IS NOT NULL), 0) - COALESCE(SUM(jl.debit) FILTER (WHERE je.id IS NOT NULL), 0)) AS amt
      FROM public.accounts a
      LEFT JOIN public.journal_lines jl ON jl.account_id = a.id
      LEFT JOIN public.journal_entries je ON je.id = jl.journal_entry_id
        AND je.status = 'posted'
        AND (v_end_date = '' OR to_char(je.entry_date, 'YYYY-MM-DD') <= v_end_date)
      WHERE a.vendor_id = v_vid AND a.account_type = 'ekuitas'
      GROUP BY a.id
    ) s;

    IF v_start_date <> '' THEN
      SELECT COALESCE(SUM(jl.credit - jl.debit), 0)
      INTO v_ret_rev
      FROM public.journal_lines jl
      JOIN public.accounts a ON a.id = jl.account_id
      JOIN public.journal_entries je ON je.id = jl.journal_entry_id
      WHERE a.vendor_id = v_vid AND a.account_type = 'pendapatan' AND je.status = 'posted'
        AND to_char(je.entry_date, 'YYYY-MM-DD') < v_start_date;

      SELECT COALESCE(SUM(jl.debit - jl.credit), 0)
      INTO v_ret_exp
      FROM public.journal_lines jl
      JOIN public.accounts a ON a.id = jl.account_id
      JOIN public.journal_entries je ON je.id = jl.journal_entry_id
      WHERE a.vendor_id = v_vid AND a.account_type IN ('beban', 'hpp') AND je.status = 'posted'
        AND to_char(je.entry_date, 'YYYY-MM-DD') < v_start_date;

      v_retained_earnings := v_ret_rev - v_ret_exp;
    END IF;

    SELECT COALESCE(SUM(jl.credit - jl.debit), 0)
    INTO v_tot_rev
    FROM public.journal_lines jl
    JOIN public.accounts a ON a.id = jl.account_id
    JOIN public.journal_entries je ON je.id = jl.journal_entry_id
    WHERE a.vendor_id = v_vid AND a.account_type = 'pendapatan' AND je.status = 'posted'
      AND (v_start_date = '' OR to_char(je.entry_date, 'YYYY-MM-DD') >= v_start_date)
      AND (v_end_date = '' OR to_char(je.entry_date, 'YYYY-MM-DD') <= v_end_date);

    SELECT COALESCE(SUM(jl.debit - jl.credit), 0)
    INTO v_tot_exp
    FROM public.journal_lines jl
    JOIN public.accounts a ON a.id = jl.account_id
    JOIN public.journal_entries je ON je.id = jl.journal_entry_id
    WHERE a.vendor_id = v_vid AND a.account_type IN ('beban', 'hpp') AND je.status = 'posted'
      AND (v_start_date = '' OR to_char(je.entry_date, 'YYYY-MM-DD') >= v_start_date)
      AND (v_end_date = '' OR to_char(je.entry_date, 'YYYY-MM-DD') <= v_end_date);

    v_curr_earnings := v_tot_rev - v_tot_exp;
    v_tot_equity := v_tot_eq_base + v_retained_earnings + v_curr_earnings;

    RETURN jsonb_build_object(
      'success', true,
      'as_of_date', CASE WHEN v_end_date <> '' THEN v_end_date ELSE to_char(CURRENT_DATE, 'YYYY-MM-DD') END,
      'assets', v_assets,
      'total_assets', v_tot_assets::float8,
      'liabilities', v_liabs,
      'total_liabilities', v_tot_liab::float8,
      'equities', v_equities,
      'total_equity_base', v_tot_eq_base::float8,
      'retained_earnings', v_retained_earnings::float8,
      'current_period_earnings', v_curr_earnings::float8,
      'total_equity', v_tot_equity::float8,
      'total_liab_equity', (v_tot_liab + v_tot_equity)::float8,
      'is_balanced', v_tot_assets = (v_tot_liab + v_tot_equity)
    );
  END IF;

  RAISE EXCEPTION 'Aksi akuntansi tidak dikenal: %', p_action;
END;
$function$;

REVOKE ALL ON FUNCTION public.rpc_accounting_action(p_action text, p_token text, p_params jsonb, p_payload jsonb) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.rpc_accounting_action(p_action text, p_token text, p_params jsonb, p_payload jsonb) TO anon, authenticated, service_role;

-- Function: public.rpc_admin_accounting_action(p_action text, p_token text, p_params jsonb, p_payload jsonb)
CREATE OR REPLACE FUNCTION public.rpc_admin_accounting_action(p_action text, p_token text DEFAULT NULL::text, p_params jsonb DEFAULT '{}'::jsonb, p_payload jsonb DEFAULT '{}'::jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public', 'extensions'
AS $function$
DECLARE
  v_session JSONB;
  v_uid BIGINT;
  v_role TEXT;
  v_code TEXT;
  v_raw_type TEXT;
  v_db_type TEXT;
  v_aid BIGINT;
  v_acc RECORD;
  v_accs_json JSONB;
  v_entries_json JSONB;
  v_lines JSONB;
  v_tot_deb NUMERIC(14,2) := 0;
  v_tot_crd NUMERIC(14,2) := 0;
  v_line JSONB;
  v_line_acc_ok BOOLEAN;
  v_jrn_id BIGINT;
  v_entry_num TEXT;
  v_overview_json JSONB;
  v_total_mut INT := 0;
  v_start_date TEXT;
  v_end_date TEXT;
  v_eff_end TEXT;
  v_is_deb_norm BOOLEAN;
  v_opening NUMERIC(14,2) := 0;
  v_period_deb NUMERIC(14,2) := 0;
  v_period_crd NUMERIC(14,2) := 0;
  v_running NUMERIC(14,2) := 0;
  v_gl_entries JSONB := '[]'::jsonb;
  v_row RECORD;
  v_tb_rows JSONB := '[]'::jsonb;
  v_grand_deb NUMERIC(14,2) := 0;
  v_grand_crd NUMERIC(14,2) := 0;
  v_bal_deb NUMERIC(14,2);
  v_bal_crd NUMERIC(14,2);
  v_net NUMERIC(14,2);
  v_revenues JSONB;
  v_expenses JSONB;
  v_tot_rev NUMERIC(14,2);
  v_tot_exp NUMERIC(14,2);
  v_net_income NUMERIC(14,2);
  v_assets JSONB;
  v_liabs JSONB;
  v_equities JSONB;
  v_tot_assets NUMERIC(14,2);
  v_tot_liab NUMERIC(14,2);
  v_tot_eq_base NUMERIC(14,2);
  v_ret_rev NUMERIC(14,2) := 0;
  v_ret_exp NUMERIC(14,2) := 0;
  v_curr_earnings NUMERIC(14,2) := 0;
  v_tot_equity NUMERIC(14,2) := 0;
  v_retained NUMERIC(14,2) := 0;
  v_prior_rev NUMERIC(14,2) := 0;
  v_prior_exp NUMERIC(14,2) := 0;
  v_limit INT;
  v_offset INT;
BEGIN
  v_session := public.get_session_user(p_token);
  v_uid := NULLIF(v_session->>'id', '')::bigint;
  v_role := v_session->>'role';

  IF v_uid IS NULL OR v_role <> 'admin' THEN
    RAISE EXCEPTION 'Akses diblokir: Hanya administrator yang dapat mengakses Mini ERP Admin.';
  END IF;

  v_start_date := COALESCE(NULLIF(btrim(p_params->>'start_date'), ''), '');
  v_end_date := COALESCE(NULLIF(btrim(p_params->>'end_date'), ''), '');

  IF p_action = 'accounts' THEN
    SELECT COALESCE(jsonb_agg(jsonb_build_object(
      'id', a.id,
      'code', a.code,
      'name', a.name,
      'account_type', CASE a.account_type
        WHEN 'asset' THEN 'aset'
        WHEN 'liability' THEN 'liabilitas'
        WHEN 'equity' THEN 'ekuitas'
        WHEN 'revenue' THEN 'pendapatan'
        WHEN 'expense' THEN 'beban'
        ELSE a.account_type
      END,
      'is_active', CASE WHEN a.is_active THEN 1 ELSE 0 END,
      'transaction_count', COALESCE((SELECT COUNT(*)::int FROM public.platform_journal_lines jl WHERE jl.account_id = a.id), 0)
    ) ORDER BY a.code ASC), '[]'::jsonb)
    INTO v_accs_json
    FROM public.platform_accounts a;

    RETURN jsonb_build_object('success', true, 'accounts', v_accs_json);
  END IF;

  IF p_action = 'save_account' THEN
    v_code := btrim(COALESCE(p_payload->>'code', ''));
    IF v_code = '' THEN
      RAISE EXCEPTION 'Kode akun tidak boleh kosong.';
    END IF;
    IF EXISTS (SELECT 1 FROM public.platform_accounts WHERE code = v_code) THEN
      RAISE EXCEPTION 'Kode akun "%" sudah digunakan.', v_code;
    END IF;

    v_raw_type := lower(btrim(COALESCE(p_payload->>'account_type', 'expense')));
    v_db_type := CASE v_raw_type
      WHEN 'aset' THEN 'asset'
      WHEN 'asset' THEN 'asset'
      WHEN 'liabilitas' THEN 'liability'
      WHEN 'liability' THEN 'liability'
      WHEN 'ekuitas' THEN 'equity'
      WHEN 'equity' THEN 'equity'
      WHEN 'pendapatan' THEN 'revenue'
      WHEN 'revenue' THEN 'revenue'
      WHEN 'beban' THEN 'expense'
      WHEN 'expense' THEN 'expense'
      ELSE 'expense'
    END;

    INSERT INTO public.platform_accounts (code, name, account_type, is_active)
    VALUES (
      v_code,
      btrim(COALESCE(p_payload->>'name', 'Akun Baru')),
      v_db_type,
      true
    );

    PERFORM public.internal_log_admin_action(v_uid, 'admin_save_account', 'platform_account', v_code, jsonb_build_object('name', btrim(COALESCE(p_payload->>'name', '')), 'type', v_db_type));
    RETURN jsonb_build_object('success', true, 'message', 'Akun platform "' || btrim(COALESCE(p_payload->>'name', '')) || '" berhasil ditambahkan.');
  END IF;

  IF p_action = 'toggle_account_status' THEN
    v_aid := COALESCE(NULLIF(p_payload->>'id', '')::bigint, 0);
    SELECT * INTO v_acc FROM public.platform_accounts WHERE id = v_aid FOR UPDATE;
    IF NOT FOUND THEN RAISE EXCEPTION 'Akun platform tidak ditemukan.'; END IF;
    IF v_acc.is_active THEN
      IF v_acc.code IN ('1101', '2101', '2103', '4101', '4102') THEN
        RAISE EXCEPTION 'Akun inti platform (%) tidak dapat dinonaktifkan.', v_acc.code;
      END IF;
      IF EXISTS (SELECT 1 FROM public.platform_journal_lines WHERE account_id = v_aid GROUP BY account_id HAVING COALESCE(SUM(debit - credit), 0) <> 0) THEN
        RAISE EXCEPTION 'Akun (%) masih memiliki saldo aktif sehingga tidak dapat dinonaktifkan.', v_acc.code;
      END IF;
    END IF;
    UPDATE public.platform_accounts SET is_active = NOT is_active WHERE id = v_aid;
    PERFORM public.internal_log_admin_action(v_uid, 'admin_toggle_account', 'platform_account', v_aid::text, '{}'::jsonb);
    RETURN jsonb_build_object('success', true, 'message', 'Status akun berhasil diperbarui.');
  END IF;

  IF p_action = 'journal_entries' THEN
    v_limit := LEAST(500, GREATEST(1, COALESCE(NULLIF(p_params->>'limit', '')::int, 300)));
    v_offset := GREATEST(0, COALESCE(NULLIF(p_params->>'offset', '')::int, 0));

    SELECT COALESCE(jsonb_agg(jsonb_build_object(
      'id', j.id,
      'entry_number', j.entry_number,
      'entry_date', to_char(j.entry_date, 'YYYY-MM-DD'),
      'description', j.description,
      'source_type', COALESCE(j.source_type, 'manual'),
      'order_reference_number', j.reference_code,
      'created_by', j.created_by,
      'created_at', j.created_at,
      'total_amount', COALESCE((SELECT SUM(jl.debit)::float8 FROM public.platform_journal_lines jl WHERE jl.journal_entry_id = j.id), 0),
      'lines', COALESCE((
        SELECT jsonb_agg(jsonb_build_object(
          'id', jl.id,
          'journal_entry_id', jl.journal_entry_id,
          'account_id', jl.account_id,
          'debit', jl.debit::float8,
          'credit', jl.credit::float8,
          'code', COALESCE(a.code, ''),
          'account_name', COALESCE(a.name, ''),
          'account_type', CASE a.account_type
            WHEN 'asset' THEN 'aset'
            WHEN 'liability' THEN 'liabilitas'
            WHEN 'equity' THEN 'ekuitas'
            WHEN 'revenue' THEN 'pendapatan'
            WHEN 'expense' THEN 'beban'
            ELSE COALESCE(a.account_type, '')
          END
        ) ORDER BY jl.id ASC)
        FROM public.platform_journal_lines jl
        LEFT JOIN public.platform_accounts a ON a.id = jl.account_id
        WHERE jl.journal_entry_id = j.id
      ), '[]'::jsonb)
    ) ORDER BY j.entry_date DESC, j.id DESC), '[]'::jsonb)
    INTO v_entries_json
    FROM (
      SELECT *
      FROM public.platform_journal_entries pj
      WHERE (v_start_date = '' OR to_char(pj.entry_date, 'YYYY-MM-DD') >= v_start_date)
        AND (v_end_date = '' OR to_char(pj.entry_date, 'YYYY-MM-DD') <= v_end_date)
      ORDER BY pj.entry_date DESC, pj.id DESC
      LIMIT v_limit OFFSET v_offset
    ) j;

    RETURN jsonb_build_object(
      'success', true,
      'entries', v_entries_json,
      'filter_start_date', v_start_date,
      'filter_end_date', v_end_date
    );
  END IF;

  IF p_action = 'create_journal_entry' THEN
    v_lines := COALESCE(p_payload->'lines', '[]'::jsonb);
    IF jsonb_typeof(v_lines) <> 'array' OR jsonb_array_length(v_lines) < 2 THEN
      RAISE EXCEPTION 'Jurnal minimal memiliki 2 baris akun.';
    END IF;

    v_tot_deb := 0;
    v_tot_crd := 0;
    FOR v_line IN SELECT * FROM jsonb_array_elements(v_lines)
    LOOP
      v_tot_deb := v_tot_deb + COALESCE(NULLIF(v_line->>'debit', '')::numeric, 0);
      v_tot_crd := v_tot_crd + COALESCE(NULLIF(v_line->>'credit', '')::numeric, 0);

      IF COALESCE(NULLIF(v_line->>'debit', '')::numeric, 0) > 0 AND COALESCE(NULLIF(v_line->>'credit', '')::numeric, 0) > 0 THEN
        RAISE EXCEPTION 'Satu baris jurnal hanya boleh mengisi Debit atau Kredit, bukan keduanya.';
      END IF;
      SELECT EXISTS (
        SELECT 1 FROM public.platform_accounts
        WHERE id = COALESCE(NULLIF(v_line->>'account_id', '')::bigint, 0) AND is_active = true
      ) INTO v_line_acc_ok;
      IF NOT v_line_acc_ok THEN
        RAISE EXCEPTION 'Akun pada baris jurnal tidak ditemukan atau sedang nonaktif.';
      END IF;
    END LOOP;

    IF v_tot_deb <> v_tot_crd OR v_tot_deb <= 0 THEN
      RAISE EXCEPTION 'Debit dan kredit harus seimbang eksak sebelum transaksi diposting. (Debit: Rp % | Kredit: Rp %)', v_tot_deb, v_tot_crd;
    END IF;

    INSERT INTO public.platform_journal_entries (
      entry_number, entry_date, description, source_type, reference_code, created_by
    )
    VALUES (
      'PLF-TMP-' || encode(extensions.gen_random_bytes(4), 'hex'),
      COALESCE(NULLIF(p_payload->>'entry_date', '')::date, CURRENT_DATE),
      COALESCE(NULLIF(p_payload->>'description', ''), 'Transaksi Jurnal Platform'),
      CASE WHEN NULLIF(p_payload->>'order_reference_number', '') IS NOT NULL THEN 'order_ref' ELSE 'manual' END,
      NULLIF(p_payload->>'order_reference_number', ''),
      v_uid
    )
    RETURNING id INTO v_jrn_id;

    v_entry_num := 'PLF-' || to_char(CURRENT_DATE, 'YYYYMM') || '-' || lpad(v_jrn_id::text, 3, '0');
    UPDATE public.platform_journal_entries SET entry_number = v_entry_num WHERE id = v_jrn_id;

    FOR v_line IN SELECT * FROM jsonb_array_elements(v_lines)
    LOOP
      INSERT INTO public.platform_journal_lines (journal_entry_id, account_id, debit, credit)
      VALUES (
        v_jrn_id,
        (v_line->>'account_id')::bigint,
        COALESCE(NULLIF(v_line->>'debit', '')::numeric, 0),
        COALESCE(NULLIF(v_line->>'credit', '')::numeric, 0)
      );
    END LOOP;

    PERFORM public.internal_log_admin_action(v_uid, 'admin_create_journal', 'platform_journal', v_entry_num, jsonb_build_object('total', v_tot_deb));
    RETURN jsonb_build_object('success', true, 'message', 'Transaksi platform berhasil diposting (#' || v_entry_num || ').');
  END IF;

  IF p_action = 'general_ledger_overview'
     OR (p_action = 'general_ledger' AND COALESCE(p_params->>'overview', '') = '1') THEN
    SELECT COALESCE(jsonb_agg(sub.obj ORDER BY sub.code ASC), '[]'::jsonb),
           COALESCE(SUM(sub.mut_count), 0)::int
    INTO v_overview_json, v_total_mut
    FROM (
      SELECT
        a.code,
        COUNT(jl.id) FILTER (WHERE je.id IS NOT NULL AND (v_start_date = '' OR to_char(je.entry_date, 'YYYY-MM-DD') >= v_start_date))::int AS mut_count,
        jsonb_build_object(
          'id', a.id,
          'code', a.code,
          'name', a.name,
          'account_type', CASE a.account_type
            WHEN 'asset' THEN 'aset'
            WHEN 'liability' THEN 'liabilitas'
            WHEN 'equity' THEN 'ekuitas'
            WHEN 'revenue' THEN 'pendapatan'
            WHEN 'expense' THEN 'beban'
            ELSE a.account_type
          END,
          'total_debit', COALESCE(SUM(jl.debit) FILTER (WHERE je.id IS NOT NULL AND (v_start_date = '' OR to_char(je.entry_date, 'YYYY-MM-DD') >= v_start_date)), 0)::float8,
          'total_credit', COALESCE(SUM(jl.credit) FILTER (WHERE je.id IS NOT NULL AND (v_start_date = '' OR to_char(je.entry_date, 'YYYY-MM-DD') >= v_start_date)), 0)::float8,
          'mutation_count', COUNT(jl.id) FILTER (WHERE je.id IS NOT NULL AND (v_start_date = '' OR to_char(je.entry_date, 'YYYY-MM-DD') >= v_start_date))::int,
          'ending_balance', CASE
            WHEN a.account_type IN ('asset', 'expense')
            THEN (COALESCE(SUM(jl.debit) FILTER (WHERE je.id IS NOT NULL), 0) - COALESCE(SUM(jl.credit) FILTER (WHERE je.id IS NOT NULL), 0))::float8
            ELSE (COALESCE(SUM(jl.credit) FILTER (WHERE je.id IS NOT NULL), 0) - COALESCE(SUM(jl.debit) FILTER (WHERE je.id IS NOT NULL), 0))::float8
          END
        ) AS obj
      FROM public.platform_accounts a
      LEFT JOIN public.platform_journal_lines jl ON jl.account_id = a.id
      LEFT JOIN public.platform_journal_entries je ON je.id = jl.journal_entry_id
        AND (v_end_date = '' OR to_char(je.entry_date, 'YYYY-MM-DD') <= v_end_date)
      GROUP BY a.id, a.code, a.name, a.account_type
    ) sub;

    RETURN jsonb_build_object(
      'success', true,
      'accounts', v_overview_json,
      'total_mutations', v_total_mut
    );
  END IF;

  IF p_action = 'general_ledger' THEN
    v_aid := COALESCE(NULLIF(p_params->>'account_id', '')::bigint, 0);
    SELECT * INTO v_acc FROM public.platform_accounts WHERE id = v_aid;
    IF NOT FOUND THEN
      RAISE EXCEPTION 'Akun tidak ditemukan.';
    END IF;

    v_is_deb_norm := v_acc.account_type IN ('asset', 'expense');
    v_opening := 0;

    IF v_start_date <> '' THEN
      SELECT
        CASE WHEN v_is_deb_norm
          THEN COALESCE(SUM(jl.debit), 0) - COALESCE(SUM(jl.credit), 0)
          ELSE COALESCE(SUM(jl.credit), 0) - COALESCE(SUM(jl.debit), 0)
        END
      INTO v_opening
      FROM public.platform_journal_lines jl
      JOIN public.platform_journal_entries je ON je.id = jl.journal_entry_id
      WHERE jl.account_id = v_aid AND to_char(je.entry_date, 'YYYY-MM-DD') < v_start_date;
    END IF;

    v_running := v_opening;
    v_period_deb := 0;
    v_period_crd := 0;
    v_gl_entries := '[]'::jsonb;

    FOR v_row IN
      SELECT je.id AS entry_id, je.entry_number, to_char(je.entry_date, 'YYYY-MM-DD') AS entry_date,
             je.description, je.reference_code, jl.debit, jl.credit
      FROM public.platform_journal_lines jl
      JOIN public.platform_journal_entries je ON je.id = jl.journal_entry_id
      WHERE jl.account_id = v_aid
        AND (v_start_date = '' OR to_char(je.entry_date, 'YYYY-MM-DD') >= v_start_date)
        AND (v_end_date = '' OR to_char(je.entry_date, 'YYYY-MM-DD') <= v_end_date)
      ORDER BY je.entry_date ASC, je.id ASC, jl.id ASC
    LOOP
      v_period_deb := v_period_deb + v_row.debit;
      v_period_crd := v_period_crd + v_row.credit;
      IF v_is_deb_norm THEN
        v_running := v_running + (v_row.debit - v_row.credit);
      ELSE
        v_running := v_running + (v_row.credit - v_row.debit);
      END IF;

      v_gl_entries := v_gl_entries || jsonb_build_object(
        'entry_id', v_row.entry_id,
        'entry_number', v_row.entry_number,
        'entry_date', v_row.entry_date,
        'description', v_row.description,
        'order_reference_number', v_row.reference_code,
        'debit', v_row.debit::float8,
        'credit', v_row.credit::float8,
        'running_balance', v_running::float8
      );
    END LOOP;

    RETURN jsonb_build_object(
      'success', true,
      'account', jsonb_build_object(
        'id', v_acc.id, 'code', v_acc.code, 'name', v_acc.name,
        'account_type', CASE v_acc.account_type
          WHEN 'asset' THEN 'aset'
          WHEN 'liability' THEN 'liabilitas'
          WHEN 'equity' THEN 'ekuitas'
          WHEN 'revenue' THEN 'pendapatan'
          WHEN 'expense' THEN 'beban'
          ELSE v_acc.account_type
        END,
        'normal_balance', CASE WHEN v_is_deb_norm THEN 'Debit' ELSE 'Kredit' END
      ),
      'opening_balance', v_opening::float8,
      'period_debit', v_period_deb::float8,
      'period_credit', v_period_crd::float8,
      'ending_balance', v_running::float8,
      'entries', v_gl_entries
    );
  END IF;

  IF p_action = 'trial_balance' THEN
    v_tb_rows := '[]'::jsonb;
    v_grand_deb := 0;
    v_grand_crd := 0;

    FOR v_row IN
      SELECT a.id, a.code, a.name, a.account_type,
             COALESCE(SUM(jl.debit) FILTER (WHERE je.id IS NOT NULL), 0) AS total_debit,
             COALESCE(SUM(jl.credit) FILTER (WHERE je.id IS NOT NULL), 0) AS total_credit
      FROM public.platform_accounts a
      LEFT JOIN public.platform_journal_lines jl ON jl.account_id = a.id
      LEFT JOIN public.platform_journal_entries je ON je.id = jl.journal_entry_id
        AND (v_end_date = '' OR to_char(je.entry_date, 'YYYY-MM-DD') <= v_end_date)
      GROUP BY a.id, a.code, a.name, a.account_type
      ORDER BY a.code ASC
    LOOP
      v_net := v_row.total_debit - v_row.total_credit;
      v_bal_deb := CASE WHEN v_net > 0 THEN v_net ELSE 0 END;
      v_bal_crd := CASE WHEN v_net < 0 THEN ABS(v_net) ELSE 0 END;
      v_grand_deb := v_grand_deb + v_bal_deb;
      v_grand_crd := v_grand_crd + v_bal_crd;

      v_tb_rows := v_tb_rows || jsonb_build_object(
        'id', v_row.id,
        'code', v_row.code,
        'name', v_row.name,
        'account_type', CASE v_row.account_type
          WHEN 'asset' THEN 'aset'
          WHEN 'liability' THEN 'liabilitas'
          WHEN 'equity' THEN 'ekuitas'
          WHEN 'revenue' THEN 'pendapatan'
          WHEN 'expense' THEN 'beban'
          ELSE v_row.account_type
        END,
        'total_debit', v_row.total_debit::float8,
        'total_credit', v_row.total_credit::float8,
        'balance_debit', v_bal_deb::float8,
        'balance_credit', v_bal_crd::float8
      );
    END LOOP;

    RETURN jsonb_build_object(
      'success', true,
      'rows', v_tb_rows,
      'total_debit', v_grand_deb::float8,
      'total_credit', v_grand_crd::float8,
      'is_balanced', v_grand_deb = v_grand_crd
    );
  END IF;

  IF p_action = 'income_statement' THEN
    WITH acc_sums AS (
      SELECT a.id, a.code, a.name, a.account_type,
             COALESCE(SUM(jl.debit) FILTER (WHERE je.id IS NOT NULL), 0) AS sum_deb,
             COALESCE(SUM(jl.credit) FILTER (WHERE je.id IS NOT NULL), 0) AS sum_crd
      FROM public.platform_accounts a
      LEFT JOIN public.platform_journal_lines jl ON jl.account_id = a.id
      LEFT JOIN public.platform_journal_entries je ON je.id = jl.journal_entry_id
        AND (v_start_date = '' OR to_char(je.entry_date, 'YYYY-MM-DD') >= v_start_date)
        AND (v_end_date = '' OR to_char(je.entry_date, 'YYYY-MM-DD') <= v_end_date)
      WHERE a.account_type IN ('revenue', 'expense')
      GROUP BY a.id, a.code, a.name, a.account_type
    )
    SELECT
      COALESCE((SELECT jsonb_agg(jsonb_build_object('code', code, 'name', name, 'amount', (sum_crd - sum_deb)::float8) ORDER BY code) FROM acc_sums WHERE account_type = 'revenue'), '[]'::jsonb),
      COALESCE((SELECT SUM(sum_crd - sum_deb) FROM acc_sums WHERE account_type = 'revenue'), 0),
      COALESCE((SELECT jsonb_agg(jsonb_build_object('code', code, 'name', name, 'amount', (sum_deb - sum_crd)::float8) ORDER BY code) FROM acc_sums WHERE account_type = 'expense'), '[]'::jsonb),
      COALESCE((SELECT SUM(sum_deb - sum_crd) FROM acc_sums WHERE account_type = 'expense'), 0)
    INTO v_revenues, v_tot_rev, v_expenses, v_tot_exp;

    v_net_income := v_tot_rev - v_tot_exp;

    RETURN jsonb_build_object(
      'success', true,
      'revenues', v_revenues,
      'total_revenue', v_tot_rev::float8,
      'cogs', '[]'::jsonb,
      'total_cogs', 0,
      'gross_profit', v_tot_rev::float8,
      'expenses', v_expenses,
      'total_expense', v_tot_exp::float8,
      'net_income', v_net_income::float8
    );
  END IF;

  IF p_action = 'balance_sheet' THEN
    v_eff_end := v_end_date;

    WITH acc_sums AS (
      SELECT a.id, a.code, a.name, a.account_type,
             COALESCE(SUM(jl.debit) FILTER (WHERE je.id IS NOT NULL), 0) AS sum_deb,
             COALESCE(SUM(jl.credit) FILTER (WHERE je.id IS NOT NULL), 0) AS sum_crd
      FROM public.platform_accounts a
      LEFT JOIN public.platform_journal_lines jl ON jl.account_id = a.id
      LEFT JOIN public.platform_journal_entries je ON je.id = jl.journal_entry_id
        AND (v_eff_end = '' OR to_char(je.entry_date, 'YYYY-MM-DD') <= v_eff_end)
      GROUP BY a.id, a.code, a.name, a.account_type
    )
    SELECT
      COALESCE((SELECT jsonb_agg(jsonb_build_object('code', code, 'name', name, 'amount', (sum_deb - sum_crd)::float8) ORDER BY code) FROM acc_sums WHERE account_type = 'asset'), '[]'::jsonb),
      COALESCE((SELECT SUM(sum_deb - sum_crd) FROM acc_sums WHERE account_type = 'asset'), 0),
      COALESCE((SELECT jsonb_agg(jsonb_build_object('code', code, 'name', name, 'amount', (sum_crd - sum_deb)::float8) ORDER BY code) FROM acc_sums WHERE account_type = 'liability'), '[]'::jsonb),
      COALESCE((SELECT SUM(sum_crd - sum_deb) FROM acc_sums WHERE account_type = 'liability'), 0),
      COALESCE((SELECT jsonb_agg(jsonb_build_object('code', code, 'name', name, 'amount', (sum_crd - sum_deb)::float8) ORDER BY code) FROM acc_sums WHERE account_type = 'equity'), '[]'::jsonb),
      COALESCE((SELECT SUM(sum_crd - sum_deb) FROM acc_sums WHERE account_type = 'equity'), 0),
      COALESCE((SELECT SUM(sum_crd - sum_deb) FROM acc_sums WHERE account_type = 'revenue'), 0),
      COALESCE((SELECT SUM(sum_deb - sum_crd) FROM acc_sums WHERE account_type = 'expense'), 0)
    INTO v_assets, v_tot_assets, v_liabs, v_tot_liab, v_equities, v_tot_eq_base, v_ret_rev, v_ret_exp;

    IF v_start_date <> '' THEN
      SELECT
        COALESCE(SUM(CASE WHEN a.account_type = 'revenue' THEN jl.credit - jl.debit ELSE 0 END), 0),
        COALESCE(SUM(CASE WHEN a.account_type = 'expense' THEN jl.debit - jl.credit ELSE 0 END), 0)
      INTO v_prior_rev, v_prior_exp
      FROM public.platform_journal_lines jl
      JOIN public.platform_journal_entries je ON je.id = jl.journal_entry_id
      JOIN public.platform_accounts a ON a.id = jl.account_id
      WHERE to_char(je.entry_date, 'YYYY-MM-DD') < v_start_date
        AND a.account_type IN ('revenue', 'expense');

      v_retained := v_prior_rev - v_prior_exp;
      v_curr_earnings := (v_ret_rev - v_ret_exp) - v_retained;
    ELSE
      v_retained := 0;
      v_curr_earnings := v_ret_rev - v_ret_exp;
    END IF;

    v_tot_equity := v_tot_eq_base + v_retained + v_curr_earnings;

    RETURN jsonb_build_object(
      'success', true,
      'assets', v_assets,
      'total_assets', v_tot_assets::float8,
      'liabilities', v_liabs,
      'total_liabilities', v_tot_liab::float8,
      'equities', v_equities,
      'current_earnings', v_curr_earnings::float8,
      'retained_earnings', v_retained::float8,
      'total_equity', v_tot_equity::float8,
      'total_liabilities_and_equity', (v_tot_liab + v_tot_equity)::float8,
      'is_balanced', v_tot_assets = (v_tot_liab + v_tot_equity)
    );
  END IF;

  RAISE EXCEPTION 'Aksi akuntansi admin tidak dikenal: %', p_action;
END;
$function$;

REVOKE ALL ON FUNCTION public.rpc_admin_accounting_action(p_action text, p_token text, p_params jsonb, p_payload jsonb) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.rpc_admin_accounting_action(p_action text, p_token text, p_params jsonb, p_payload jsonb) TO anon, authenticated, service_role;

-- Function: public.rpc_admin_action(p_action text, p_token text, p_payload jsonb)
CREATE OR REPLACE FUNCTION public.rpc_admin_action(p_action text, p_token text DEFAULT NULL::text, p_payload jsonb DEFAULT '{}'::jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public', 'extensions'
AS $function$
DECLARE
  v_session JSONB;
  v_uid BIGINT;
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
  v_audit_json JSONB;
  v_vid BIGINT;
  v_target_uid BIGINT;
  v_target_user RECORD;
  v_status TEXT;
  v_reason TEXT;
  v_new_pwd TEXT;
  v_auto_days INT;
  v_ret_days INT;
  v_img_url TEXT;
  v_cover_url TEXT;
  v_wurl TEXT;
  v_wsec TEXT;
  v_tmode TEXT;
  v_tlimit INT;
  v_comm_val NUMERIC(6,2);
BEGIN
  v_session := public.get_session_user(p_token);
  v_uid := NULLIF(v_session->>'id', '')::bigint;
  v_role := v_session->>'role';

  IF v_session IS NULL OR v_role <> 'admin' THEN
    RAISE EXCEPTION 'Akses ditolak.';
  END IF;

  IF p_action = 'overview' THEN
    SELECT COUNT(*)::int INTO v_buyers FROM public.users WHERE role = 'buyer' AND deleted_at IS NULL;
    SELECT COUNT(*)::int INTO v_vendors FROM public.vendors v JOIN public.users u ON u.id = v.owner_user_id WHERE u.deleted_at IS NULL AND v.status = 'aktif';
    SELECT COUNT(*)::int INTO v_prods FROM public.products p JOIN public.vendors v ON v.id = p.vendor_id WHERE p.status = 'aktif' AND p.is_active = true AND v.status = 'aktif';
    SELECT COUNT(*)::int INTO v_orders FROM public.orders;
    SELECT
      COALESCE(SUM(total) FILTER (WHERE payment_status = 'diterima' AND order_status NOT IN ('dibatalkan', 'retur')), 0),
      COALESCE(SUM(commission_amount) FILTER (WHERE order_status = 'selesai'), 0)
    INTO v_gmv, v_comm
    FROM public.orders;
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

  IF p_action = 'audit_logs' THEN
    SELECT COALESCE(jsonb_agg(jsonb_build_object(
      'id', sub.id,
      'admin_user_id', sub.admin_user_id,
      'admin_name', sub.admin_name,
      'action_name', sub.action_name,
      'target_type', sub.target_type,
      'target_id', sub.target_id,
      'details', sub.details,
      'created_at', sub.created_at
    ) ORDER BY sub.id DESC), '[]'::jsonb)
    INTO v_audit_json
    FROM (
      SELECT l.*, COALESCE(u.name, 'Admin') AS admin_name
      FROM public.admin_audit_logs l
      LEFT JOIN public.users u ON u.id = l.admin_user_id
      ORDER BY l.id DESC
      LIMIT 200
    ) sub;

    RETURN jsonb_build_object('success', true, 'logs', v_audit_json);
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

    PERFORM public.internal_log_admin_action(v_uid, 'update_trending_stores_config', 'marketplace_config', '1', jsonb_build_object('mode', v_tmode, 'limit', v_tlimit));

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

    v_cover_url := btrim(COALESCE(p_payload->>'cover_image_url', ''));
    IF p_payload ? 'cover_image_url' AND v_cover_url <> '' AND (
      v_cover_url ~ '[''"<>]' OR (
        v_cover_url !~ '^assets/images/[A-Za-z0-9._/\-]+$'
        AND v_cover_url !~* '^https://[a-z0-9-]+\.supabase\.co/storage/v1/object/public/(?:cms-banners|product-images)/[^\s"''<>]+$'
        AND v_cover_url !~* '^https://images\.unsplash\.com/[^\s"''<>]+$'
      )
    ) THEN
      RAISE EXCEPTION 'URL cover image toko tidak valid.';
    END IF;

    UPDATE public.vendors
    SET
      is_featured = CASE WHEN p_payload ? 'is_featured' THEN COALESCE((p_payload->>'is_featured')::boolean, is_featured) ELSE is_featured END,
      featured_order = CASE WHEN p_payload ? 'featured_order' THEN GREATEST(0, COALESCE(NULLIF(p_payload->>'featured_order', '')::int, featured_order)) ELSE featured_order END,
      cover_image_url = CASE WHEN p_payload ? 'cover_image_url' THEN v_cover_url ELSE cover_image_url END,
      updated_at = now()
    WHERE id = v_vid;

    IF NOT FOUND THEN
      RAISE EXCEPTION 'Toko tidak ditemukan.';
    END IF;

    PERFORM public.internal_log_admin_action(v_uid, 'update_vendor_trending', 'vendor', v_vid::text, p_payload);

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

    PERFORM public.internal_log_admin_action(v_uid, 'update_otp_webhook', 'system_secret', 'gas_otp_webhook', jsonb_build_object('configured', (v_wurl <> '')));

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

    PERFORM public.internal_log_admin_action(v_uid, 'update_user_status', 'user', v_target_uid::text, jsonb_build_object('status', v_status, 'reason', COALESCE(v_reason, '')));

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

    PERFORM public.internal_log_admin_action(v_uid, 'reset_user_password', 'user', v_target_uid::text, jsonb_build_object('email', v_target_user.email));

    RETURN jsonb_build_object(
      'success', true,
      'message', 'Kata sandi untuk "' || v_target_user.name || '" berhasil direset dan sesinya dicabut.'
    );
  END IF;

  IF p_action = 'update_vendor_status' THEN
    v_vid := COALESCE(NULLIF(p_payload->>'vendor_id', '')::bigint, 0);
    v_status := lower(btrim(COALESCE(p_payload->>'status', 'aktif')));
    UPDATE public.vendors
    SET status = v_status::public.vendor_status, updated_at = now()
    WHERE id = v_vid;
    PERFORM public.internal_log_admin_action(v_uid, 'update_vendor_status', 'vendor', v_vid::text, jsonb_build_object('status', v_status));
    RETURN jsonb_build_object('success', true, 'message', 'Status toko diubah menjadi ' || v_status || '.');
  END IF;

  IF p_action = 'update_commission' THEN
    v_comm_val := COALESCE(NULLIF(p_payload->>'commission_value', '')::numeric, 5.0);
    IF v_comm_val < 0 OR v_comm_val > 50 THEN
      RAISE EXCEPTION 'Tarif komisi harus antara 0%% sampai 50%%.';
    END IF;
    UPDATE public.marketplace_config
    SET commission_value = v_comm_val, updated_at = now()
    WHERE id = 1;
    PERFORM public.internal_log_admin_action(v_uid, 'update_commission', 'marketplace_config', '1', jsonb_build_object('commission_value', v_comm_val));
    RETURN jsonb_build_object('success', true, 'message', 'Tarif komisi diubah menjadi ' || v_comm_val || '%.');
  END IF;

  IF p_action = 'update_order_rules' THEN
    v_auto_days := GREATEST(1, COALESCE(NULLIF(p_payload->>'auto_complete_days', '')::int, 2));
    v_ret_days := GREATEST(1, COALESCE(NULLIF(p_payload->>'return_window_days', '')::int, 2));
    UPDATE public.marketplace_config
    SET auto_complete_days = v_auto_days, return_window_days = v_ret_days, updated_at = now()
    WHERE id = 1;

    PERFORM public.internal_log_admin_action(v_uid, 'update_order_rules', 'marketplace_config', '1', jsonb_build_object('auto_complete_days', v_auto_days, 'return_window_days', v_ret_days));

    RETURN jsonb_build_object(
      'success', true,
      'message', 'Kebijakan pesanan berhasil disimpan: Otomatis selesai dalam ' || v_auto_days || ' hari setelah masa kirim, masa garansi retur ' || v_ret_days || ' hari.',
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
    IF v_img_url ~ '[''"<>]' OR (
      v_img_url !~ '^mascot:[a-z0-9_-]+$'
      AND v_img_url !~ '^assets/images/[A-Za-z0-9._/\-]+$'
      AND v_img_url !~* '^https://[a-z0-9-]+\.supabase\.co/storage/v1/object/public/(?:cms-banners|product-images)/[^\s"''<>]+$'
      AND v_img_url !~* '^https://images\.unsplash\.com/[^\s"''<>]+$'
    ) THEN
      RAISE EXCEPTION 'URL foto showcase login tidak valid.';
    END IF;
    UPDATE public.marketplace_config
    SET login_showcase_image = v_img_url, updated_at = now()
    WHERE id = 1;
    PERFORM public.internal_log_admin_action(v_uid, 'update_login_image', 'marketplace_config', '1', jsonb_build_object('login_showcase_image', v_img_url));
    RETURN jsonb_build_object(
      'success', true,
      'message', 'Foto showcase halaman login berhasil diperbarui.',
      'login_showcase_image', v_img_url
    );
  END IF;

  IF p_action = 'backup_export' THEN
    PERFORM public.internal_log_admin_action(v_uid, 'backup_export', 'system', 'json_snapshot', '{}'::jsonb);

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
        'reviews', COALESCE((SELECT jsonb_agg(to_jsonb(t) ORDER BY t.id) FROM public.reviews t), '[]'::jsonb),
        'banners', COALESCE((SELECT jsonb_agg(to_jsonb(t) ORDER BY t.id) FROM public.banners t), '[]'::jsonb),
        'vendor_withdrawals', COALESCE((SELECT jsonb_agg(to_jsonb(t) ORDER BY t.id) FROM public.vendor_withdrawals t), '[]'::jsonb),
        'platform_accounts', COALESCE((SELECT jsonb_agg(to_jsonb(t) ORDER BY t.id) FROM public.platform_accounts t), '[]'::jsonb),
        'platform_journal_entries', COALESCE((SELECT jsonb_agg(to_jsonb(t) ORDER BY t.id) FROM public.platform_journal_entries t), '[]'::jsonb),
        'platform_journal_lines', COALESCE((SELECT jsonb_agg(to_jsonb(t) ORDER BY t.id) FROM public.platform_journal_lines t), '[]'::jsonb),
        'favorites', COALESCE((SELECT jsonb_agg(to_jsonb(t) ORDER BY t.id) FROM public.favorites t), '[]'::jsonb),
        'notifications', COALESCE((SELECT jsonb_agg(to_jsonb(t) ORDER BY t.id) FROM public.notifications t), '[]'::jsonb),
        'email_outbox', COALESCE((SELECT jsonb_agg(to_jsonb(t) ORDER BY t.id DESC) FROM (SELECT * FROM public.email_outbox ORDER BY id DESC LIMIT 500) t), '[]'::jsonb),
        'admin_audit_logs', COALESCE((SELECT jsonb_agg(to_jsonb(t) ORDER BY t.id DESC) FROM (SELECT * FROM public.admin_audit_logs ORDER BY id DESC LIMIT 500) t), '[]'::jsonb)
      ),
      'dr_note', 'Snapshot operasional & audit (tanpa pembukuan privat UMKM dan kredensial). Untuk DR penuh gunakan backup terenkripsi pg_dump.'
    );
  END IF;

  RAISE EXCEPTION 'Aksi admin tidak dikenal: %', p_action;
END;
$function$;

REVOKE ALL ON FUNCTION public.rpc_admin_action(p_action text, p_token text, p_payload jsonb) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.rpc_admin_action(p_action text, p_token text, p_payload jsonb) TO anon, authenticated, service_role;

-- Function: public.rpc_vendor_inventory_action(p_action text, p_token text, p_params jsonb, p_payload jsonb)
CREATE OR REPLACE FUNCTION public.rpc_vendor_inventory_action(p_action text, p_token text DEFAULT NULL::text, p_params jsonb DEFAULT '{}'::jsonb, p_payload jsonb DEFAULT '{}'::jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public', 'extensions'
AS $function$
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
  v_new_variants JSONB;
  v_var_name TEXT;
  v_var_elem JSONB;
  v_var_cur INT;
  v_var_cost NUMERIC(14,2);
  v_funding TEXT;
  v_auto_jrn BOOLEAN;
  v_wa TEXT;
  v_wa_norm TEXT;
  v_qr_path TEXT;
  v_cover_url TEXT;
  v_limit INT;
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

    v_cover_url := btrim(COALESCE(p_payload->>'cover_image_url', ''));
    IF p_payload ? 'cover_image_url' AND v_cover_url <> '' AND (
      v_cover_url ~ '[''"<>]' OR (
        v_cover_url !~ '^assets/images/[A-Za-z0-9._/\-]+$'
        AND v_cover_url !~* '^https://[a-z0-9-]+\.supabase\.co/storage/v1/object/public/(?:cms-banners|product-images)/[^\s"''<>]+$'
        AND v_cover_url !~* '^https://images\.unsplash\.com/[^\s"''<>]+$'
      )
    ) THEN
      RAISE EXCEPTION 'URL foto sampul toko tidak valid.';
    END IF;

    v_wa := btrim(COALESCE(p_payload->>'whatsapp_number', ''));
    IF p_payload ? 'whatsapp_number' AND v_wa <> '' THEN
      v_wa_norm := public.normalize_phone_id(v_wa);
      IF length(v_wa_norm) < 9 OR length(v_wa_norm) > 15 THEN
        RAISE EXCEPTION 'Nomor WhatsApp toko harus terdiri dari 9 sampai 15 digit yang valid.';
      END IF;
      IF EXISTS (SELECT 1 FROM public.vendors WHERE id <> v_vid AND public.normalize_phone_id(whatsapp_number) = v_wa_norm)
         OR EXISTS (SELECT 1 FROM public.users WHERE deleted_at IS NULL AND id <> v_uid AND public.normalize_phone_id(phone) = v_wa_norm) THEN
        RAISE EXCEPTION 'Nomor WhatsApp toko sudah digunakan oleh akun lain.';
      END IF;
    END IF;

    UPDATE public.vendors
    SET
      store_name = COALESCE(NULLIF(btrim(p_payload->>'store_name'), ''), store_name),
      description = COALESCE(p_payload->>'description', description),
      whatsapp_number = COALESCE(NULLIF(v_wa, ''), whatsapp_number),
      cover_image_url = CASE
        WHEN p_payload ? 'cover_image_url' THEN v_cover_url
        ELSE cover_image_url
      END,
      status = v_status::public.vendor_status,
      updated_at = now()
    WHERE id = v_vid;

    RETURN jsonb_build_object('success', true, 'message', 'Profil & banner toko berhasil diperbarui.');
  END IF;

  IF p_action = 'vendor:save_payment_method' THEN
    SELECT * INTO v_vendor FROM public.vendors WHERE id = v_vid FOR UPDATE;
    IF NOT FOUND OR v_vendor.status = 'ditangguhkan' THEN
      RAISE EXCEPTION 'Toko Anda sedang ditangguhkan sehingga tidak dapat mengubah metode pembayaran.';
    END IF;
    v_qr_path := NULLIF(btrim(COALESCE(p_payload->>'qr_image_path', '')), '');
    IF v_qr_path IS NOT NULL
       AND v_qr_path !~ '^assets/[A-Za-z0-9._/\-]+$'
       AND v_qr_path !~* ('^https://[a-z0-9-]+\.supabase\.co/storage/v1/object/authenticated/vendor-qris/v_' || v_vid::text || '/[a-z0-9_-]+/[0-9]+_[a-f0-9]+\.(jpg|jpeg|png|webp|gif)$') THEN
      RAISE EXCEPTION 'Gambar QRIS wajib diunggah melalui layanan resmi Prelovedia milik toko Anda.';
    END IF;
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
      v_qr_path,
      true
    );
    RETURN jsonb_build_object('success', true, 'message', 'Metode pembayaran berhasil ditambahkan.');
  END IF;

  IF p_action = 'vendor:delete_payment_method' THEN
    SELECT * INTO v_vendor FROM public.vendors WHERE id = v_vid FOR UPDATE;
    IF NOT FOUND OR v_vendor.status = 'ditangguhkan' THEN
      RAISE EXCEPTION 'Toko Anda sedang ditangguhkan.';
    END IF;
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
      'has_variants', COALESCE(p.has_variants, false),
      'variant_name', COALESCE(p.variant_name, ''),
      'variants', COALESCE(p.variants, '[]'::jsonb),
      'low_stock_alert', COALESCE(p.low_stock_alert, false),
      'status', p.status::text,
      'image_path', COALESCE((
        SELECT pi.image_path FROM public.product_images pi
        WHERE pi.product_id = p.id AND pi.is_active = true
        ORDER BY pi.is_primary DESC, pi.sort_order ASC LIMIT 1
      ), 'assets/images/denim-jacket.svg'),
      'total_sold', COALESCE((
        SELECT SUM(oi.quantity)::int FROM public.order_items oi
        JOIN public.orders o ON o.id = oi.order_id
        WHERE oi.product_id = p.id AND o.order_status = 'selesai'
      ), 0)
    ) ORDER BY p.id ASC), '[]'::jsonb)
    INTO v_stocks
    FROM public.products p
    WHERE p.vendor_id = v_vid AND p.is_active = true;

    RETURN jsonb_build_object('success', true, 'stocks', v_stocks);
  END IF;

  IF p_action = 'inventory:movements' THEN
    v_limit := LEAST(500, GREATEST(1, COALESCE(NULLIF(p_params->>'limit', '')::int, 200)));
    SELECT COALESCE(jsonb_agg(jsonb_build_object(
      'id', sub.id,
      'vendor_id', sub.vendor_id,
      'product_id', sub.product_id,
      'product_name', sub.product_name,
      'movement_type', sub.movement_type,
      'quantity', sub.quantity,
      'reference_type', sub.reference_type,
      'reference_id', sub.reference_id,
      'reason', sub.reason,
      'created_by', sub.created_by,
      'created_at', sub.created_at
    ) ORDER BY sub.id DESC), '[]'::jsonb)
    INTO v_moves
    FROM (
      SELECT sm.id, sm.vendor_id, sm.product_id, COALESCE(p.name, 'Produk') AS product_name,
             sm.movement_type::text AS movement_type, sm.quantity, sm.reference_type, sm.reference_id,
             sm.reason, sm.created_by, sm.created_at
      FROM public.stock_movements sm
      LEFT JOIN public.products p ON p.id = sm.product_id
      WHERE sm.vendor_id = v_vid
      ORDER BY sm.id DESC
      LIMIT v_limit
    ) sub;

    RETURN jsonb_build_object('success', true, 'movements', v_moves);
  END IF;

  IF p_action = 'inventory:adjust_stock' THEN
    SELECT * INTO v_vendor FROM public.vendors WHERE id = v_vid FOR UPDATE;
    IF NOT FOUND OR v_vendor.status = 'ditangguhkan' THEN
      RAISE EXCEPTION 'Toko Anda sedang ditangguhkan sehingga tidak dapat menyesuaikan stok.';
    END IF;

    v_pid := COALESCE(NULLIF(p_payload->>'product_id', '')::bigint, 0);
    v_qty := COALESCE(NULLIF(p_payload->>'quantity', '')::int, 0);
    v_var_name := btrim(COALESCE(p_payload->>'variant_name', ''));
    v_funding := COALESCE(NULLIF(lower(btrim(p_payload->>'funding_source')), ''), 'kas');
    v_auto_jrn := COALESCE((p_payload->>'auto_journal')::boolean, true);

    SELECT * INTO v_prod FROM public.products
    WHERE id = v_pid AND vendor_id = v_vid AND is_active = true
    FOR UPDATE;
    IF NOT FOUND THEN
      RAISE EXCEPTION 'Produk tidak ditemukan.';
    END IF;

    v_new_variants := COALESCE(v_prod.variants, '[]'::jsonb);
    v_var_cost := COALESCE(v_prod.cost_price, 0);

    IF v_prod.has_variants = true AND jsonb_typeof(v_prod.variants) = 'array' AND jsonb_array_length(v_prod.variants) > 0 THEN
      IF v_var_name = '' THEN
        RAISE EXCEPTION 'Produk ini memiliki varian. Pilih varian yang ingin disesuaikan stoknya.';
      END IF;

      SELECT elem INTO v_var_elem
      FROM jsonb_array_elements(v_prod.variants) AS elem
      WHERE btrim(COALESCE(elem->>'name', '')) = v_var_name
      LIMIT 1;
      IF NOT FOUND OR v_var_elem IS NULL THEN
        RAISE EXCEPTION 'Varian "%" tidak ditemukan pada produk "%".', v_var_name, v_prod.name;
      END IF;

      v_var_cur := COALESCE(NULLIF(v_var_elem->>'stock', '')::int, 0);
      IF (v_var_cur + v_qty) < 0 THEN
        RAISE EXCEPTION 'Penyesuaian ditolak: stok varian "%" saat ini % unit.', v_var_name, v_var_cur;
      END IF;
      IF COALESCE(NULLIF(v_var_elem->>'cost_price', '')::numeric, 0) > 0 THEN
        v_var_cost := (v_var_elem->>'cost_price')::numeric;
      END IF;

      SELECT COALESCE(jsonb_agg(
        CASE
          WHEN btrim(COALESCE(elem->>'name', '')) = v_var_name
          THEN jsonb_set(elem, '{stock}', to_jsonb(v_var_cur + v_qty))
          ELSE elem
        END
      ), '[]'::jsonb)
      INTO v_new_variants
      FROM jsonb_array_elements(v_prod.variants) AS elem;

      SELECT COALESCE(SUM(GREATEST(0, COALESCE((ve->>'stock')::int, 0))), 0)::int
      INTO v_new_stock
      FROM jsonb_array_elements(v_new_variants) AS ve;
    ELSE
      IF (v_prod.stock_quantity + v_qty) < 0 THEN
        RAISE EXCEPTION 'Penyesuaian ditolak: stok saat ini % unit, pengurangan % unit akan menghasilkan stok negatif.', v_prod.stock_quantity, ABS(v_qty);
      END IF;
      v_new_stock := v_prod.stock_quantity + v_qty;
    END IF;

    UPDATE public.products
    SET stock_quantity = v_new_stock, variants = v_new_variants, updated_at = now()
    WHERE id = v_pid;

    INSERT INTO public.stock_movements (
      vendor_id, product_id, movement_type, quantity,
      reference_type, reference_id, reason, created_by
    )
    VALUES (
      v_vid, v_pid, 'penyesuaian', v_qty,
      'manual_adjustment', NULL,
      COALESCE(NULLIF(p_payload->>'reason', ''), 'Penyesuaian stok manual') || CASE WHEN v_var_name <> '' THEN ' (' || v_var_name || ')' ELSE '' END,
      v_uid
    );

    IF v_auto_jrn AND COALESCE(v_var_cost, 0) > 0 AND v_qty <> 0 THEN
      PERFORM public.auto_post_inventory_journal(
        v_vid, v_uid, v_prod.name, v_qty, v_var_cost,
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
$function$;

REVOKE ALL ON FUNCTION public.rpc_vendor_inventory_action(p_action text, p_token text, p_params jsonb, p_payload jsonb) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.rpc_vendor_inventory_action(p_action text, p_token text, p_params jsonb, p_payload jsonb) TO anon, authenticated, service_role;

NOTIFY pgrst, 'reload schema';
