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

      v_otp_input := btrim(COALESCE(p_payload->>'otp_code', ''));
      IF v_otp_input <> '' AND NOT EXISTS (
        SELECT 1 FROM public.email_otps
        WHERE lower(email) = v_email
          AND purpose = 'register_verified_grant'
          AND consumed_at IS NULL
          AND expires_at > now()
      ) THEN
        v_otp_res := public.rpc_register_otp_action('verify_and_consume', NULL, jsonb_build_object('email', v_email, 'otp_code', v_otp_input));
        IF NOT COALESCE((v_otp_res->>'success')::boolean, false) THEN
          RETURN v_otp_res;
        END IF;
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

    v_otp_input := btrim(COALESCE(p_payload->>'otp_code', ''));
    IF v_otp_input <> '' AND NOT EXISTS (
      SELECT 1 FROM public.email_otps
      WHERE lower(email) = v_email
        AND purpose = 'register_verified_grant'
        AND consumed_at IS NULL
        AND expires_at > now()
    ) THEN
      v_otp_res := public.rpc_register_otp_action('verify_and_consume', NULL, jsonb_build_object('email', v_email, 'otp_code', v_otp_input));
      IF NOT COALESCE((v_otp_res->>'success')::boolean, false) THEN
        RETURN v_otp_res;
      END IF;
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
      RETURN jsonb_build_object('success', false, 'message', 'Terlalu banyak percobaan kata sandi salah. Silakan tunggu 10 menit.');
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
      RETURN jsonb_build_object('success', false, 'message', 'Kata sandi konfirmasi tidak sesuai.');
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
      RETURN jsonb_build_object('success', false, 'message', 'Terlalu banyak percobaan kata sandi salah. Silakan tunggu 10 menit.');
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
      RETURN jsonb_build_object('success', false, 'message', 'Kata sandi konfirmasi tidak sesuai.');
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
        whatsapp_number = '',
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
