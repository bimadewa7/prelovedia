-- ============================================================================
-- Migration 024: P0 Security, Escrow, Return & Mini-ERP Accounting Hardening
-- ============================================================================

-- 1. Remove direct anon/authenticated SELECT policies exposing sensitive columns
DROP POLICY IF EXISTS "Public read active vendors" ON public.vendors;
DROP POLICY IF EXISTS "Public read active products" ON public.products;

DROP FUNCTION IF EXISTS public.internal_consume_email_otp(text, text, text);
CREATE OR REPLACE FUNCTION public.internal_consume_email_otp(p_email text, p_purpose text, p_otp_code text)
 RETURNS jsonb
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
    RETURN jsonb_build_object('success', false, 'message', 'Masukkan kode OTP 6 digit yang valid.');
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
    RETURN jsonb_build_object('success', false, 'message', 'Kode OTP belum diminta atau sudah kedaluwarsa. Silakan kirim ulang kode OTP.');
  END IF;

  IF v_otp.expires_at <= now() THEN
    UPDATE public.email_otps SET consumed_at = now() WHERE id = v_otp.id;
    RETURN jsonb_build_object('success', false, 'message', 'Kode OTP sudah kedaluwarsa. Silakan minta kode OTP baru.');
  END IF;

  IF COALESCE(v_otp.attempt_count, 0) >= 5 THEN
    UPDATE public.email_otps SET consumed_at = now() WHERE id = v_otp.id;
    RETURN jsonb_build_object('success', false, 'message', 'Terlalu banyak percobaan kode OTP salah. Silakan minta kode OTP baru.');
  END IF;

  IF extensions.crypt(v_code, v_otp.otp_hash) <> v_otp.otp_hash THEN
    UPDATE public.email_otps
    SET attempt_count = COALESCE(attempt_count, 0) + 1
    WHERE id = v_otp.id;
    RETURN jsonb_build_object('success', false, 'message', 'Kode OTP tidak sesuai.');
  END IF;

  UPDATE public.email_otps
  SET consumed_at = now()
  WHERE id = v_otp.id;

  RETURN jsonb_build_object('success', true);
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
  v_store_name TEXT;
  v_specialty TEXT;
  v_desc TEXT;
  v_pay_type TEXT;
  v_pay_provider TEXT;
  v_pay_number TEXT;
  v_pay_holder TEXT;
  v_new_vid BIGINT;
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
    v_pay_type := COALESCE(NULLIF(btrim(p_payload->>'payment_type'), ''), 'bank');
    v_pay_provider := COALESCE(NULLIF(btrim(p_payload->>'payout_bank_name'), ''), 'BCA');
    v_pay_number := btrim(COALESCE(p_payload->>'payout_account_number', ''));
    v_pay_holder := COALESCE(NULLIF(btrim(p_payload->>'payout_account_holder'), ''), v_user_rec.name);

    UPDATE public.users
    SET
      role = 'vendor'::public.user_role_type,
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
      v_pay_provider, NULLIF(v_pay_number, ''), v_pay_holder
    )
    RETURNING id INTO v_new_vid;

    PERFORM public.seed_vendor_standard_accounts(v_new_vid);

    IF v_pay_number <> '' THEN
      INSERT INTO public.vendor_payment_methods (vendor_id, type, display_name, account_name, account_number, instructions, is_active)
      VALUES (
        v_new_vid,
        v_pay_type,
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

    IF v_new_pwd <> '' THEN
      UPDATE public.user_sessions
      SET expires_at = now() - interval '1 second'
      WHERE user_id = v_uid AND token <> p_token AND expires_at > now();
    END IF;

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
  v_digits TEXT;
  v_norm_phone TEXT;
  v_pwd TEXT;
  v_cur_pwd TEXT;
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
  v_address TEXT;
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
      UPDATE public.user_sessions SET expires_at = now() - interval '1 second' WHERE token = v_token;
    END IF;
    RETURN jsonb_build_object('success', true, 'message', 'Berhasil keluar.');
  END IF;

  IF p_action = 'request_email_otp' THEN
    v_email := lower(btrim(COALESCE(p_payload->>'email', '')));
    v_purpose := lower(btrim(COALESCE(p_payload->>'purpose', 'reset_password')));

    IF v_email !~ '^[a-z0-9][a-z0-9._%+-]*@gmail\.com$' THEN
      RETURN jsonb_build_object('success', false, 'message', 'Masukkan alamat email @gmail.com yang valid.');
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

    RETURN jsonb_build_object(
      'success', true,
      'delivery', 'email',
      'message', format('Kode OTP 6 digit telah dikirim ke %s. Berlaku selama 10 menit.', v_otp_res->>'email')
    );
  END IF;

  IF p_action = 'login' THEN
    v_raw_id := btrim(COALESCE(p_payload->>'identifier', p_payload->>'email', ''));
    v_id_lower := lower(v_raw_id);
    v_rl_key := COALESCE(NULLIF(v_id_lower, ''), 'empty');
    v_digits := regexp_replace(v_raw_id, '[^0-9]', '', 'g');
    v_norm_phone := CASE WHEN length(v_digits) >= 8 THEN public.normalize_phone_id(v_raw_id) ELSE '' END;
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
      LIMIT 1;
    END IF;

    IF NOT FOUND AND v_raw_id <> '' THEN
      SELECT u.* INTO v_user_rec
      FROM public.vendors v
      JOIN public.users u ON u.id = v.owner_user_id
      WHERE u.deleted_at IS NULL AND lower(v.store_name) = v_id_lower
      LIMIT 1;
    END IF;

    IF NOT FOUND OR v_user_rec.deleted_at IS NOT NULL
       OR v_user_rec.password_hash IS NULL
       OR extensions.crypt(v_pwd, v_user_rec.password_hash) <> v_user_rec.password_hash THEN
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
    WHERE identifier = v_rl_key AND action_type = 'login';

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
    IF v_email !~ '^[a-z0-9][a-z0-9._%+-]*@gmail\.com$' THEN
      RAISE EXCEPTION 'Pendaftaran wajib menggunakan alamat email @gmail.com yang valid.';
    END IF;
    IF EXISTS (SELECT 1 FROM public.users WHERE lower(email) = v_email) THEN
      RAISE EXCEPTION 'Email sudah terdaftar. Silakan masuk atau gunakan email lain.';
    END IF;
    IF length(v_pwd) < 6 THEN
      RAISE EXCEPTION 'Kata sandi minimal 6 karakter.';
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
      INSERT INTO public.user_sessions (token, user_id) VALUES (v_token, v_new_uid);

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
    INSERT INTO public.user_sessions (token, user_id) VALUES (v_token, v_new_uid);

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
    LIMIT 1;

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

    IF length(btrim(v_new_pwd)) < 6 THEN
      RAISE EXCEPTION 'Kata sandi baru minimal 6 karakter.';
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
    WHERE identifier = v_rl_key AND action_type IN ('login', 'reset_password');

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

    IF length(btrim(v_new_pwd)) < 6 THEN
      RAISE EXCEPTION 'Kata sandi baru minimal 6 karakter.';
    END IF;

    SELECT * INTO v_user_rec FROM public.users
    WHERE lower(email) = v_email AND deleted_at IS NULL AND role <> 'admin'
    LIMIT 1;
    IF NOT FOUND THEN
      RETURN jsonb_build_object('success', false, 'message', 'Akun aktif dengan email tersebut tidak ditemukan.');
    END IF;

    SELECT * INTO v_otp_rec
    FROM public.email_otps
    WHERE lower(email) = v_email
      AND purpose = 'reset_password'
      AND consumed_at IS NULL
      AND expires_at > now()
      AND attempt_count < 5
    ORDER BY id DESC
    LIMIT 1;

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
    UPDATE public.users
    SET
      password_hash = extensions.crypt(btrim(v_new_pwd), extensions.gen_salt('bf')),
      email_verified_at = COALESCE(email_verified_at, now()),
      updated_at = now()
    WHERE id = v_user_rec.id;

    UPDATE public.user_sessions SET expires_at = now() - interval '1 second' WHERE user_id = v_user_rec.id;
    UPDATE public.auth_rate_limits
    SET attempt_count = 0, locked_until = NULL, updated_at = now()
    WHERE identifier = v_rl_key AND action_type IN ('login', 'verify_otp');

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

    SELECT * INTO v_user_rec FROM public.users WHERE id = v_uid FOR UPDATE;
    v_pwd := COALESCE(p_payload->>'password', '');
    IF v_pwd = '' OR v_user_rec.password_hash IS NULL OR extensions.crypt(v_pwd, v_user_rec.password_hash) <> v_user_rec.password_hash THEN
      RAISE EXCEPTION 'Kata sandi konfirmasi tidak sesuai.';
    END IF;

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

    SELECT * INTO v_user_rec FROM public.users WHERE id = v_uid FOR UPDATE;
    v_pwd := COALESCE(p_payload->>'password', '');
    IF v_pwd = '' OR v_user_rec.password_hash IS NULL OR extensions.crypt(v_pwd, v_user_rec.password_hash) <> v_user_rec.password_hash THEN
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

CREATE OR REPLACE FUNCTION public.auto_post_order_return_journal(p_order_id bigint, p_user_id bigint DEFAULT NULL::bigint)
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public', 'extensions'
AS $function$
DECLARE
  v_order RECORD;
  v_orig_jrn_id BIGINT;
  v_hpp_acc BIGINT;
  v_inv_acc BIGINT;
  v_total_hpp NUMERIC(14, 2) := 0;
  v_jrn_id BIGINT;
  v_entry_num TEXT;
  v_actor BIGINT;
  v_line RECORD;
BEGIN
  SELECT * INTO v_order FROM public.orders WHERE id = p_order_id;
  IF NOT FOUND THEN RETURN; END IF;

  SELECT id INTO v_orig_jrn_id
  FROM public.journal_entries
  WHERE vendor_id = v_order.vendor_id
    AND order_reference_number = v_order.order_number
    AND source_type = 'order_ref'
    AND description NOT ILIKE 'Pembalikan Retur%'
    AND description NOT ILIKE 'Pengakuan HPP%'
  ORDER BY id ASC LIMIT 1;

  IF v_orig_jrn_id IS NULL THEN RETURN; END IF;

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
  SELECT id INTO v_hpp_acc FROM public.accounts WHERE vendor_id = v_order.vendor_id AND code = '5101' ORDER BY id ASC LIMIT 1;
  SELECT id INTO v_inv_acc FROM public.accounts WHERE vendor_id = v_order.vendor_id AND code = '1103' ORDER BY id ASC LIMIT 1;
  v_actor := COALESCE(p_user_id, v_order.buyer_user_id);

  v_entry_num := 'JRN-' || to_char(CURRENT_DATE, 'YYYYMMDD') || '-R' || upper(encode(extensions.gen_random_bytes(3), 'hex'));
  INSERT INTO public.journal_entries (
    vendor_id, entry_number, entry_date, description, source_type, order_reference_number, status, created_by
  )
  VALUES (
    v_order.vendor_id, v_entry_num, CURRENT_DATE,
    'Pembalikan Retur penjualan pesanan #' || v_order.order_number, 'order_ref', v_order.order_number, 'posted', v_actor
  )
  RETURNING id INTO v_jrn_id;

  FOR v_line IN SELECT account_id, debit, credit FROM public.journal_lines WHERE journal_entry_id = v_orig_jrn_id LOOP
    INSERT INTO public.journal_lines (journal_entry_id, account_id, debit, credit)
    VALUES (v_jrn_id, v_line.account_id, v_line.credit, v_line.debit);
  END LOOP;

  SELECT COALESCE(SUM(oi.quantity * COALESCE(NULLIF(oi.unit_cost_snapshot, 0), p.cost_price, 0)), 0)
  INTO v_total_hpp
  FROM public.order_items oi
  LEFT JOIN public.products p ON p.id = oi.product_id
  WHERE oi.order_id = p_order_id;

  IF v_total_hpp > 0 AND v_inv_acc IS NOT NULL AND v_hpp_acc IS NOT NULL
     AND EXISTS (
       SELECT 1 FROM public.journal_entries
       WHERE vendor_id = v_order.vendor_id
         AND order_reference_number = v_order.order_number
         AND source_type = 'order_ref'
         AND description ILIKE 'Pengakuan HPP%'
     ) THEN
    v_entry_num := 'JRN-' || to_char(CURRENT_DATE, 'YYYYMMDD') || '-RH' || upper(encode(extensions.gen_random_bytes(2), 'hex'));
    INSERT INTO public.journal_entries (
      vendor_id, entry_number, entry_date, description, source_type, order_reference_number, status, created_by
    )
    VALUES (
      v_order.vendor_id, v_entry_num, CURRENT_DATE,
      'Pembalikan Retur HPP & pemulihan persediaan #' || v_order.order_number, 'order_ref', v_order.order_number, 'posted', v_actor
    )
    RETURNING id INTO v_jrn_id;

    INSERT INTO public.journal_lines (journal_entry_id, account_id, debit, credit)
    VALUES (v_jrn_id, v_inv_acc, v_total_hpp, 0), (v_jrn_id, v_hpp_acc, 0, v_total_hpp);
  END IF;
END;
$function$;

CREATE OR REPLACE FUNCTION public.fn_orders_escrow_on_complete()
 RETURNS trigger
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public', 'extensions'
AS $function$
DECLARE
  v_net NUMERIC(14,2);
  v_comm NUMERIC(14,2);
  v_owner_uid BIGINT;
BEGIN
  IF NEW.order_status = 'selesai' AND OLD.order_status <> 'selesai' AND COALESCE(NEW.escrow_status, '') = 'held' THEN
    v_comm := GREATEST(0, COALESCE(NEW.commission_amount, 0));
    v_net := COALESCE(NEW.vendor_net_amount, GREATEST(0, COALESCE(NEW.total, 0) - v_comm));

    UPDATE public.orders
    SET escrow_status = 'released', updated_at = now()
    WHERE id = NEW.id;

    UPDATE public.vendors
    SET wallet_balance = COALESCE(wallet_balance, 0) + v_net, updated_at = now()
    WHERE id = NEW.vendor_id
    RETURNING owner_user_id INTO v_owner_uid;

    PERFORM public.auto_post_order_sale_journal(NEW.id, NULL);

    IF v_comm > 0 AND NOT EXISTS (
      SELECT 1 FROM public.platform_journal_entries
      WHERE source_type = 'order_commission' AND reference_code = NEW.order_number
    ) THEN
      PERFORM public.internal_post_platform_journal(
        'COM-' || NEW.order_number,
        'Pendapatan Komisi Platform #' || NEW.order_number,
        'order_commission',
        NEW.order_number,
        '2103',
        '4102',
        v_comm,
        NULL
      );
    END IF;

    IF v_owner_uid IS NOT NULL THEN
      INSERT INTO public.notifications (user_id, type, title, body, target_type, target_id)
      VALUES (
        v_owner_uid,
        'escrow_released',
        'Dana Pesanan Masuk Dompet',
        format('Pesanan #%s selesai. Dana bersih Rp %s telah masuk ke Saldo Dompet Toko dan siap dicairkan.', NEW.order_number, to_char(v_net, 'FM999G999G999')),
        'order',
        NEW.id
      );
    END IF;

    IF NEW.buyer_user_id IS NOT NULL THEN
      INSERT INTO public.notifications (user_id, type, title, body, target_type, target_id)
      VALUES (
        NEW.buyer_user_id,
        'order_completed',
        'Pesanan Selesai',
        format('Terima kasih! Pesanan #%s telah selesai dan dana diteruskan ke penjual.', NEW.order_number),
        'order',
        NEW.id
      );
    END IF;
  END IF;
  RETURN NEW;
END;
$function$;

CREATE OR REPLACE FUNCTION public.rpc_orders_action(p_action text, p_token text DEFAULT NULL::text, p_params jsonb DEFAULT '{}'::jsonb, p_payload jsonb DEFAULT '{}'::jsonb)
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
  v_unit_cost NUMERIC(14,2);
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
  v_pid BIGINT;
  v_rating INT;
  v_exists BOOLEAN;
  v_note_text TEXT;
  v_proof_val TEXT;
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
    IF v_uid IS NULL THEN
      RAISE EXCEPTION 'Harap login terlebih dahulu untuk membuat pesanan.';
    END IF;
    IF v_role = 'admin' THEN
      RAISE EXCEPTION 'Akun Administrator tidak dapat melakukan pemesanan.';
    END IF;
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
        SUM(GREATEST(1, COALESCE(NULLIF(elem->>'quantity', '')::int, 1)))::int AS quantity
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

      IF v_vid IS NOT NULL AND v_prod.vendor_id = v_vid THEN
        RAISE EXCEPTION 'Anda tidak dapat membeli produk dari toko Anda sendiri.';
      END IF;
      IF v_vendor_id IS NULL THEN
        v_vendor_id := v_prod.vendor_id;
      ELSIF v_vendor_id <> v_prod.vendor_id THEN
        RAISE EXCEPTION 'Pesanan hanya boleh dari satu toko yang sama.';
      END IF;

      v_unit_price := v_prod.price;
      v_unit_cost := COALESCE(v_prod.cost_price, 0);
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
          IF COALESCE(NULLIF(v_var_elem->>'cost_price', '')::numeric, 0) > 0 THEN
            v_unit_cost := (v_var_elem->>'cost_price')::numeric;
          END IF;
          v_var_stock := COALESCE(NULLIF(v_var_elem->>'stock', '')::int, v_prod.stock_quantity);
          IF v_var_stock < v_item.quantity THEN
            RAISE EXCEPTION 'Stok varian "%" tersisa %.', v_item.selected_variant, v_var_stock;
          END IF;
        END IF;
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
        'unit_cost', v_unit_cost,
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
        'return_window_days', v_ret_days,
        'paid_at', o.paid_at,
        'shipped_at', o.shipped_at,
        'completed_at', o.completed_at,
        'created_at', o.created_at,
        'store_name', COALESCE(v.store_name, 'Toko'),
        'buyer_name', COALESCE(u.name, 'Pembeli'),
        'has_sale_journal', EXISTS (
          SELECT 1 FROM public.journal_entries j
          WHERE j.vendor_id = o.vendor_id
            AND upper(btrim(j.order_reference_number)) = upper(btrim(o.order_number))
            AND j.status = 'posted'
            AND COALESCE(j.description, '') NOT ILIKE 'Pembalikan%'
            AND COALESCE(j.description, '') NOT ILIKE 'Pengakuan HPP%'
        ),
        'linked_journals', COALESCE((
          SELECT jsonb_agg(jsonb_build_object(
            'id', j.id,
            'entry_number', j.entry_number,
            'entry_date', to_char(j.entry_date, 'YYYY-MM-DD'),
            'description', j.description,
            'source_type', j.source_type::text
          ) ORDER BY j.id DESC)
          FROM public.journal_entries j
          WHERE j.vendor_id = o.vendor_id
            AND upper(btrim(j.order_reference_number)) = upper(btrim(o.order_number))
            AND j.status = 'posted'
        ), '[]'::jsonb),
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
    WHERE (
         COALESCE(p_params->>'scope', '') = 'buyer'
         AND o.buyer_user_id = v_uid
       ) OR (
         COALESCE(p_params->>'scope', '') <> 'buyer'
         AND (
           (v_role = 'admin')
           OR (v_role = 'buyer' AND o.buyer_user_id = v_uid)
           OR (v_role = 'vendor' AND o.vendor_id = v_vid)
         )
       );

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
    ELSIF v_role = 'vendor' AND v_order.vendor_id <> v_vid AND v_order.buyer_user_id <> v_uid THEN
      RAISE EXCEPTION 'Pesanan ini bukan milik toko Anda.';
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
      'return_window_days', v_ret_days,
      'paid_at', o.paid_at,
      'shipped_at', o.shipped_at,
      'completed_at', o.completed_at,
      'created_at', o.created_at,
      'store_name', COALESCE(v.store_name, 'Toko'),
      'whatsapp_number', COALESCE(v.whatsapp_number, ''),
      'buyer_name', COALESCE(u.name, 'Pembeli'),
      'buyer_email', COALESCE(u.email, ''),
      'net_vendor_amount', (o.subtotal - o.commission_amount)::float8,
      'has_sale_journal', EXISTS (
        SELECT 1 FROM public.journal_entries j
        WHERE j.vendor_id = o.vendor_id
          AND upper(btrim(j.order_reference_number)) = upper(btrim(o.order_number))
          AND j.status = 'posted'
          AND COALESCE(j.description, '') NOT ILIKE 'Pembalikan%'
          AND COALESCE(j.description, '') NOT ILIKE 'Pengakuan HPP%'
      ),
      'linked_journals', COALESCE((
        SELECT jsonb_agg(jsonb_build_object(
          'id', j.id,
          'entry_number', j.entry_number,
          'entry_date', to_char(j.entry_date, 'YYYY-MM-DD'),
          'description', j.description,
          'source_type', j.source_type::text
        ) ORDER BY j.id DESC)
        FROM public.journal_entries j
        WHERE j.vendor_id = o.vendor_id
          AND upper(btrim(j.order_reference_number)) = upper(btrim(o.order_number))
          AND j.status = 'posted'
      ), '[]'::jsonb),
      'reviewed_product_ids', COALESCE((
        SELECT jsonb_agg(r.product_id)
        FROM public.reviews r
        WHERE r.order_id = o.id AND r.buyer_user_id = o.buyer_user_id
      ), '[]'::jsonb),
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
    IF v_role <> 'admin' THEN
      RAISE EXCEPTION 'Hanya Admin Escrow yang dapat memverifikasi pembayaran pesanan.';
    END IF;
    RETURN public.rpc_escrow_action(
      'admin_approve_payment',
      p_token,
      jsonb_build_object(
        'order_id', v_oid,
        'decision', 'approve',
        'note', COALESCE(NULLIF(btrim(p_payload->>'note'), ''), 'Disetujui Admin Escrow')
      )
    );
  END IF;

  IF p_action = 'orders:request_return' THEN
    IF v_role NOT IN ('buyer', 'vendor') THEN
      RAISE EXCEPTION 'Hanya pembeli yang dapat mengajukan retur.';
    END IF;
    v_oid := COALESCE(NULLIF(p_payload->>'id', '')::bigint, NULLIF(p_payload->>'order_id', '')::bigint, 0);
    SELECT * INTO v_order FROM public.orders WHERE id = v_oid FOR UPDATE;
    IF NOT FOUND THEN RAISE EXCEPTION 'Pesanan tidak ditemukan.'; END IF;
    IF v_order.buyer_user_id <> v_uid THEN
      RAISE EXCEPTION 'Anda tidak memiliki akses ke pesanan ini.';
    END IF;

    IF v_order.order_status <> 'dikirim' THEN
      RAISE EXCEPTION 'Pengajuan retur hanya dapat dilakukan saat barang berstatus dikirim (sebelum pesanan dikonfirmasi selesai dan dana Escrow dilepas).';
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
        SELECT * INTO v_prod FROM public.products WHERE id = v_oi.product_id FOR UPDATE;
        IF FOUND THEN
          v_new_variants := v_prod.variants;
          IF COALESCE(v_oi.variant_name_snapshot, '') <> '' AND v_prod.has_variants = true AND jsonb_typeof(v_prod.variants) = 'array' THEN
            SELECT COALESCE(jsonb_agg(
              CASE
                WHEN (elem->>'name') = v_oi.variant_name_snapshot
                THEN jsonb_set(elem, '{stock}', to_jsonb(COALESCE((elem->>'stock')::int, 0) + v_oi.quantity))
                ELSE elem
              END
            ), '[]'::jsonb)
            INTO v_new_variants
            FROM jsonb_array_elements(v_prod.variants) AS elem;
          END IF;

          UPDATE public.products
          SET
            stock_quantity = stock_quantity + v_oi.quantity,
            variants = v_new_variants,
            updated_at = now()
          WHERE id = v_oi.product_id;
        END IF;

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

    IF v_role = 'buyer' OR (v_role = 'vendor' AND v_order.buyer_user_id = v_uid AND v_order.vendor_id <> v_vid) THEN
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
      IF v_new_status = 'dikirim' THEN
        IF v_order.order_status <> 'diproses' THEN
          RAISE EXCEPTION 'Pesanan hanya dapat dikirim setelah pembayaran lunas (status diproses).';
        END IF;
        IF COALESCE(btrim(p_payload->>'courier_name'), '') = '' OR COALESCE(btrim(p_payload->>'tracking_number'), '') = '' THEN
          RAISE EXCEPTION 'Nama ekspedisi dan nomor resi wajib diisi saat mengirim barang.';
        END IF;
      ELSIF v_new_status = 'dibatalkan' AND v_order.order_status IN ('dikirim', 'selesai', 'retur', 'dibatalkan', 'mengajukan_retur') THEN
        RAISE EXCEPTION 'Pesanan yang sudah dikirim atau selesai tidak dapat dibatalkan.';
      END IF;
    ELSIF v_role = 'admin' THEN
      IF v_new_status = 'selesai' AND v_order.order_status <> 'dikirim' THEN
        RAISE EXCEPTION 'Admin hanya dapat menyelesaikan pesanan yang sedang berstatus dikirim.';
      END IF;
      IF v_new_status = 'dibatalkan' AND v_order.order_status IN ('dibatalkan', 'retur', 'selesai') THEN
        RAISE EXCEPTION 'Pesanan dengan status saat ini tidak dapat dibatalkan ulang.';
      END IF;
    ELSE
      RAISE EXCEPTION 'Akses ditolak.';
    END IF;

    UPDATE public.orders
    SET
      order_status = v_new_status::public.order_status_type,
      courier_name = COALESCE(NULLIF(p_payload->>'courier_name', ''), courier_name),
      tracking_number = COALESCE(NULLIF(p_payload->>'tracking_number', ''), tracking_number),
      shipped_at = CASE WHEN v_new_status = 'dikirim' THEN COALESCE(shipped_at, now()) ELSE shipped_at END,
      completed_at = CASE WHEN v_new_status = 'selesai' THEN COALESCE(completed_at, now()) ELSE completed_at END,
      auto_completed = CASE WHEN v_new_status = 'selesai' THEN false ELSE auto_completed END,
      payment_status = CASE WHEN v_new_status = 'dibatalkan' THEN 'dibatalkan'::public.payment_status_type ELSE payment_status END,
      cancellation_reason = CASE
        WHEN v_new_status = 'dibatalkan'
        THEN COALESCE(NULLIF(p_payload->>'reason', ''), 'Dibatalkan oleh ' || CASE WHEN v_role = 'buyer' THEN 'Pembeli' ELSE 'Penjual' END)
        ELSE cancellation_reason
      END,
      updated_at = now()
    WHERE id = v_oid;

    IF v_role = 'admin' AND v_new_status = 'selesai' THEN
      INSERT INTO public.notifications (user_id, type, title, body, target_type, target_id)
      VALUES (
        v_order.buyer_user_id,
        'order_completed',
        'Pesanan Diselesaikan Admin',
        'Pesanan #' || v_order.order_number || ' telah ditandai Selesai oleh Admin setelah verifikasi pengiriman.',
        'order',
        v_oid
      );
    END IF;

    IF v_new_status = 'dibatalkan' AND v_order.order_status <> 'dibatalkan' THEN
      FOR v_oi IN SELECT * FROM public.order_items WHERE order_id = v_oid
      LOOP
        SELECT * INTO v_prod FROM public.products WHERE id = v_oi.product_id FOR UPDATE;
        IF FOUND THEN
          v_new_variants := v_prod.variants;
          IF COALESCE(v_oi.variant_name_snapshot, '') <> '' AND v_prod.has_variants = true AND jsonb_typeof(v_prod.variants) = 'array' THEN
            SELECT COALESCE(jsonb_agg(
              CASE
                WHEN (elem->>'name') = v_oi.variant_name_snapshot
                THEN jsonb_set(elem, '{stock}', to_jsonb(COALESCE((elem->>'stock')::int, 0) + v_oi.quantity))
                ELSE elem
              END
            ), '[]'::jsonb)
            INTO v_new_variants
            FROM jsonb_array_elements(v_prod.variants) AS elem;
          END IF;

          UPDATE public.products
          SET
            stock_quantity = stock_quantity + v_oi.quantity,
            variants = v_new_variants,
            updated_at = now()
          WHERE id = v_oi.product_id;
        END IF;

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

      PERFORM public.auto_post_order_return_journal(v_oid, v_uid);
    END IF;

    RETURN jsonb_build_object(
      'success', true,
      'message', CASE
        WHEN v_role = 'admin' AND v_new_status = 'selesai' THEN 'Pesanan #' || v_order.order_number || ' berhasil diselesaikan oleh Admin.'
        ELSE 'Status pesanan berhasil diubah menjadi ' || v_new_status || '.'
      END
    );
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
      NULLIF(btrim(COALESCE(p_payload->>'proof_path', '')), ''),
      COALESCE(p_payload->>'notes', ''),
      'menunggu_verifikasi'
    );

    UPDATE public.orders
    SET order_status = 'menunggu_konfirmasi', payment_status = 'menunggu_verifikasi', updated_at = now()
    WHERE id = v_oid;

    SELECT owner_user_id INTO v_owner_uid FROM public.vendors WHERE id = v_order.vendor_id;
    IF v_owner_uid IS NOT NULL THEN
      INSERT INTO public.notifications (user_id, type, title, body, target_type, target_id)
      VALUES (
        v_owner_uid,
        'payment_proof',
        'Bukti Pembayaran Diunggah',
        'Pembeli mengunggah bukti transfer untuk pesanan #' || v_order.order_number || '. Silakan verifikasi pembayaran.',
        'order',
        v_oid
      );
    END IF;

    RETURN jsonb_build_object('success', true, 'message', 'Bukti pembayaran berhasil diunggah. Menunggu verifikasi toko.');
  END IF;

  IF p_action = 'payments:review_payment' THEN
    RAISE EXCEPTION 'Verifikasi pembayaran kini dikelola terpusat oleh Admin Escrow Prelovedia.';
  END IF;

  IF p_action = 'reviews:create' THEN
    v_oid := COALESCE(NULLIF(p_payload->>'order_id', '')::bigint, 0);
    v_pid := COALESCE(NULLIF(p_payload->>'product_id', '')::bigint, 0);
    v_rating := LEAST(5, GREATEST(1, COALESCE(NULLIF(p_payload->>'rating', '')::int, 5)));

    SELECT * INTO v_order FROM public.orders WHERE id = v_oid;
    IF NOT FOUND THEN RAISE EXCEPTION 'Pesanan tidak ditemukan.'; END IF;
    IF v_order.buyer_user_id <> v_uid THEN RAISE EXCEPTION 'Anda tidak dapat mengulas pesanan ini.'; END IF;
    IF v_order.order_status <> 'selesai' THEN RAISE EXCEPTION 'Ulasan hanya dapat diberikan setelah pesanan selesai.'; END IF;

    IF NOT EXISTS (SELECT 1 FROM public.order_items WHERE order_id = v_oid AND product_id = v_pid) THEN
      RAISE EXCEPTION 'Produk ini tidak terdapat dalam pesanan tersebut.';
    END IF;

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
$function$;

CREATE OR REPLACE FUNCTION public.rpc_escrow_action(p_action text, p_token text DEFAULT NULL::text, p_payload jsonb DEFAULT '{}'::jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public', 'extensions'
AS $function$
DECLARE
  v_session JSONB;
  v_uid BIGINT;
  v_role TEXT;
  v_vendor_id BIGINT;
  v_cfg RECORD;
  v_order RECORD;
  v_vendor RECORD;
  v_wd RECORD;
  v_amt NUMERIC(14, 2);
  v_start_date DATE;
  v_qris_url TEXT;
  v_proof_url TEXT;
  v_v_kas_acc BIGINT;
  v_v_piutang_acc BIGINT;
  v_v_jrn_id BIGINT;
BEGIN
  IF p_action = 'get_platform_settings' THEN
    SELECT * INTO v_cfg FROM public.marketplace_config WHERE id = 1 LIMIT 1;
    RETURN jsonb_build_object(
      'success', true,
      'settings', jsonb_build_object(
        'commission_threshold', COALESCE(v_cfg.commission_threshold, 100000)::float8,
        'commission_flat_fee', COALESCE(v_cfg.commission_flat_fee, 3000)::float8,
        'commission_rate', COALESCE(v_cfg.commission_value, 5.0)::float8,
        'commission_cap', COALESCE(v_cfg.commission_cap, 50000)::float8,
        'min_withdraw_amount', COALESCE(v_cfg.min_withdraw_amount, 20000)::float8,
        'escrow_bank_name', COALESCE(v_cfg.escrow_bank_name, ''),
        'escrow_account_number', COALESCE(v_cfg.escrow_account_number, ''),
        'escrow_account_holder', COALESCE(v_cfg.escrow_account_holder, ''),
        'escrow_instructions', COALESCE(v_cfg.escrow_instructions, ''),
        'escrow_admin_whatsapp', COALESCE(v_cfg.escrow_admin_whatsapp, '6281234567890')
      )
    );
  END IF;

  v_session := public.get_session_user(p_token);
  IF v_session IS NULL THEN
    RETURN jsonb_build_object('success', false, 'message', 'Sesi tidak valid. Silakan masuk kembali.');
  END IF;
  v_uid := (v_session->>'id')::bigint;
  v_role := v_session->>'role';
  v_vendor_id := NULLIF(v_session->>'vendor_id', '')::bigint;

  IF p_action = 'vendor_get_wallet' THEN
    IF v_vendor_id IS NULL THEN
      RETURN jsonb_build_object('success', false, 'message', 'Akses khusus penjual (Vendor).');
    END IF;
    SELECT * INTO v_vendor FROM public.vendors WHERE id = v_vendor_id;
    SELECT * INTO v_cfg FROM public.marketplace_config WHERE id = 1;

    RETURN jsonb_build_object(
      'success', true,
      'wallet', jsonb_build_object(
        'wallet_balance', COALESCE(v_vendor.wallet_balance, 0)::float8,
        'escrow_held_total', COALESCE((SELECT SUM(vendor_net_amount) FROM public.orders WHERE vendor_id = v_vendor_id AND escrow_status = 'held'), 0)::float8,
        'total_commission_paid', COALESCE((SELECT SUM(commission_amount) FROM public.orders WHERE vendor_id = v_vendor_id AND order_status::text = 'selesai'), 0)::float8,
        'total_withdrawn', COALESCE((SELECT SUM(amount) FROM public.vendor_withdrawals WHERE vendor_id = v_vendor_id AND status = 'paid'), 0)::float8,
        'pending_withdraw', COALESCE((SELECT SUM(amount) FROM public.vendor_withdrawals WHERE vendor_id = v_vendor_id AND status = 'pending'), 0)::float8,
        'min_withdraw_amount', COALESCE(v_cfg.min_withdraw_amount, 20000)::float8,
        'payout_bank_name', COALESCE(v_vendor.payout_bank_name, ''),
        'payout_account_number', COALESCE(v_vendor.payout_account_number, ''),
        'payout_method_type', COALESCE(v_vendor.payout_method_type, 'bank'),
        'payout_qris_url', COALESCE(v_vendor.payout_qris_url, ''),
        'payout_account_holder', COALESCE(v_vendor.payout_account_holder, '')
      ),
      'withdrawals', COALESCE((
        SELECT jsonb_agg(jsonb_build_object(
          'id', w.id, 'amount', w.amount::float8, 'bank_name', w.bank_name,
          'account_number', w.account_number, 'account_holder', w.account_holder,
          'status', w.status, 'payout_method_type', COALESCE(w.payout_method_type, 'bank'),
          'qris_image_url', COALESCE(w.qris_image_url, ''),
          'transfer_proof_url', COALESCE(w.transfer_proof_url, ''),
          'transfer_ref', COALESCE(w.transfer_ref, ''),
          'admin_note', COALESCE(w.admin_note, ''), 'requested_at', w.requested_at, 'processed_at', w.processed_at
        ) ORDER BY w.id DESC)
        FROM public.vendor_withdrawals w WHERE w.vendor_id = v_vendor_id
      ), '[]'::jsonb)
    );
  END IF;

  IF p_action = 'vendor_save_payout_account' THEN
    IF v_vendor_id IS NULL THEN RETURN jsonb_build_object('success', false, 'message', 'Akses khusus penjual (Vendor).'); END IF;
    v_qris_url := btrim(COALESCE(p_payload->>'qris_image_url', ''));
    IF v_qris_url <> '' AND v_qris_url !~* '^(https?://|assets/|data:image/)' THEN
      RETURN jsonb_build_object('success', false, 'message', 'URL gambar QRIS tidak valid.');
    END IF;
    UPDATE public.vendors
    SET payout_method_type = COALESCE(NULLIF(lower(btrim(p_payload->>'payout_method_type')), ''), 'bank'),
        payout_bank_name = btrim(COALESCE(p_payload->>'bank_name', '')),
        payout_account_number = btrim(COALESCE(p_payload->>'account_number', '')),
        payout_account_holder = btrim(COALESCE(p_payload->>'account_holder', '')),
        payout_qris_url = CASE
          WHEN p_payload ? 'qris_image_url' THEN NULLIF(btrim(COALESCE(p_payload->>'qris_image_url', '')), '')
          ELSE payout_qris_url
        END,
        updated_at = now()
    WHERE id = v_vendor_id;
    RETURN jsonb_build_object('success', true, 'message', 'Rekening tujuan pencairan berhasil disimpan.');
  END IF;

  IF p_action = 'vendor_request_withdraw' THEN
    IF v_vendor_id IS NULL THEN RETURN jsonb_build_object('success', false, 'message', 'Akses khusus penjual (Vendor).'); END IF;
    SELECT * INTO v_cfg FROM public.marketplace_config WHERE id = 1;
    SELECT * INTO v_vendor FROM public.vendors WHERE id = v_vendor_id FOR UPDATE;
    v_amt := COALESCE(NULLIF(p_payload->>'amount', '')::numeric, 0);
    IF v_amt < COALESCE(v_cfg.min_withdraw_amount, 20000) THEN
      RETURN jsonb_build_object('success', false, 'message', 'Nominal penarikan minimal Rp ' || COALESCE(v_cfg.min_withdraw_amount, 20000)::bigint || '.');
    END IF;
    IF v_amt > COALESCE(v_vendor.wallet_balance, 0) THEN
      RETURN jsonb_build_object('success', false, 'message', 'Saldo siap tarik tidak mencukupi.');
    END IF;
    IF COALESCE(v_vendor.payout_method_type, 'bank') = 'qris' THEN
      IF btrim(COALESCE(v_vendor.payout_qris_url, '')) = '' OR btrim(COALESCE(v_vendor.payout_account_holder, '')) = '' THEN
        RETURN jsonb_build_object('success', false, 'message', 'Lengkapi gambar QRIS dan nama pemilik terlebih dahulu.');
      END IF;
    ELSE
      IF btrim(COALESCE(v_vendor.payout_bank_name, '')) = '' OR btrim(COALESCE(v_vendor.payout_account_number, '')) = '' OR btrim(COALESCE(v_vendor.payout_account_holder, '')) = '' THEN
        RETURN jsonb_build_object('success', false, 'message', 'Lengkapi rekening bank / e-wallet pencairan terlebih dahulu.');
      END IF;
    END IF;

    UPDATE public.vendors SET wallet_balance = wallet_balance - v_amt, updated_at = now() WHERE id = v_vendor_id;
    INSERT INTO public.vendor_withdrawals (
      vendor_id, amount, payout_method_type, bank_name, account_number, account_holder, qris_image_url, status
    )
    VALUES (
      v_vendor_id,
      v_amt,
      COALESCE(v_vendor.payout_method_type, 'bank'),
      CASE WHEN COALESCE(v_vendor.payout_method_type, 'bank') = 'qris' THEN COALESCE(NULLIF(btrim(v_vendor.payout_bank_name), ''), 'QRIS') ELSE v_vendor.payout_bank_name END,
      CASE WHEN COALESCE(v_vendor.payout_method_type, 'bank') = 'qris' THEN COALESCE(NULLIF(btrim(v_vendor.payout_account_number), ''), '-') ELSE v_vendor.payout_account_number END,
      v_vendor.payout_account_holder,
      v_vendor.payout_qris_url,
      'pending'
    );
    RETURN jsonb_build_object('success', true, 'message', 'Permintaan withdraw berhasil diajukan dan menunggu transfer Admin.');
  END IF;

  IF v_role <> 'admin' THEN
    RETURN jsonb_build_object('success', false, 'message', 'Akses khusus Administrator.');
  END IF;

  IF p_action = 'admin_update_platform_settings' THEN
    UPDATE public.marketplace_config
    SET commission_threshold = COALESCE(NULLIF(p_payload->>'commission_threshold', '')::numeric, commission_threshold),
        commission_flat_fee = COALESCE(NULLIF(p_payload->>'commission_flat_fee', '')::numeric, commission_flat_fee),
        commission_value = COALESCE(NULLIF(p_payload->>'commission_rate', '')::numeric, commission_value),
        commission_cap = COALESCE(NULLIF(p_payload->>'commission_cap', '')::numeric, commission_cap),
        min_withdraw_amount = COALESCE(NULLIF(p_payload->>'min_withdraw_amount', '')::numeric, min_withdraw_amount),
        escrow_bank_name = COALESCE(NULLIF(btrim(p_payload->>'escrow_bank_name'), ''), escrow_bank_name),
        escrow_account_number = COALESCE(NULLIF(btrim(p_payload->>'escrow_account_number'), ''), escrow_account_number),
        escrow_account_holder = COALESCE(NULLIF(btrim(p_payload->>'escrow_account_holder'), ''), escrow_account_holder),
        escrow_instructions = COALESCE(NULLIF(btrim(p_payload->>'escrow_instructions'), ''), escrow_instructions),
        escrow_admin_whatsapp = COALESCE(NULLIF(btrim(p_payload->>'escrow_admin_whatsapp'), ''), escrow_admin_whatsapp),
        updated_at = now()
    WHERE id = 1;
    RETURN jsonb_build_object('success', true, 'message', 'Pengaturan komisi & rekening Escrow berhasil diperbarui.');
  END IF;

  IF p_action = 'admin_list_orders' THEN
    RETURN jsonb_build_object(
      'success', true,
      'counts', jsonb_build_object(
        'all', (SELECT COUNT(*) FROM public.orders),
        'waiting_approval', (SELECT COUNT(*) FROM public.orders WHERE payment_status::text = 'menunggu_verifikasi'),
        'ongoing', (SELECT COUNT(*) FROM public.orders WHERE order_status::text IN ('diproses', 'dikirim', 'menunggu_pembayaran', 'menunggu_verifikasi')),
        'completed', (SELECT COUNT(*) FROM public.orders WHERE order_status::text = 'selesai'),
        'cancelled', (SELECT COUNT(*) FROM public.orders WHERE order_status::text IN ('dibatalkan', 'dikembalikan'))
      ),
      'orders', COALESCE((
        SELECT jsonb_agg(jsonb_build_object(
          'id', o.id, 'order_number', o.order_number,
          'buyer_name', u.name, 'buyer_email', u.email,
          'recipient_name', o.recipient_name, 'recipient_phone', o.recipient_phone,
          'shipping_address', o.shipping_address, 'store_name', v.store_name, 'vendor_id', o.vendor_id,
          'subtotal', o.subtotal::float8, 'total', o.total::float8,
          'commission_type', o.commission_type_snapshot, 'commission_rate', o.commission_rate_snapshot::float8,
          'commission_amount', o.commission_amount::float8,
          'vendor_net_amount', COALESCE(o.vendor_net_amount, GREATEST(0, o.total - o.commission_amount))::float8,
          'order_status', o.order_status::text, 'payment_status', o.payment_status::text,
          'escrow_status', o.escrow_status,
          'courier_name', COALESCE(o.courier_name, ''), 'tracking_number', COALESCE(o.tracking_number, ''),
          'payment_reject_reason', COALESCE(o.payment_reject_reason, ''),
          'created_at', o.created_at, 'paid_at', o.paid_at, 'shipped_at', o.shipped_at, 'completed_at', o.completed_at,
          'payment_proof', (
            SELECT jsonb_build_object('id', ps.id, 'method_snapshot', ps.method_snapshot, 'proof_path', ps.proof_path, 'notes', ps.notes, 'status', ps.status::text, 'created_at', ps.created_at)
            FROM public.payment_submissions ps WHERE ps.order_id = o.id ORDER BY ps.id DESC LIMIT 1
          ),
          'items', COALESCE((
            SELECT jsonb_agg(jsonb_build_object('product_name', oi.product_name_snapshot, 'variant', COALESCE(oi.variant_name_snapshot, ''), 'quantity', oi.quantity, 'unit_price', oi.unit_price_snapshot::float8, 'line_total', oi.line_total::float8))
            FROM public.order_items oi WHERE oi.order_id = o.id
          ), '[]'::jsonb)
        ) ORDER BY o.id DESC)
        FROM public.orders o
        JOIN public.users u ON u.id = o.buyer_user_id
        JOIN public.vendors v ON v.id = o.vendor_id
      ), '[]'::jsonb)
    );
  END IF;

  IF p_action = 'admin_approve_payment' THEN
    SELECT * INTO v_order FROM public.orders WHERE id = (p_payload->>'order_id')::bigint FOR UPDATE;
    IF NOT FOUND THEN RETURN jsonb_build_object('success', false, 'message', 'Pesanan tidak ditemukan.'); END IF;
    IF v_order.order_status::text NOT IN ('menunggu_pembayaran', 'menunggu_konfirmasi')
       OR COALESCE(v_order.escrow_status, 'unpaid') NOT IN ('unpaid', 'waiting_approval') THEN
      RETURN jsonb_build_object('success', false, 'message', 'Status pesanan/Escrow saat ini tidak dapat diverifikasi ulang.');
    END IF;

    IF (p_payload->>'decision') = 'approve' THEN
      UPDATE public.orders
      SET payment_status = 'diterima'::public.payment_status_type,
          order_status = CASE WHEN order_status::text IN ('menunggu_pembayaran', 'menunggu_konfirmasi', 'menunggu_verifikasi') THEN 'diproses'::public.order_status_type ELSE order_status END,
          escrow_status = 'held',
          paid_at = COALESCE(paid_at, now()),
          payment_approved_at = now(),
          payment_approved_by = v_uid,
          payment_reject_reason = NULL,
          updated_at = now()
      WHERE id = v_order.id;

      UPDATE public.payment_submissions
      SET status = 'diterima'::public.payment_status_type, reviewed_by = v_uid, reviewed_at = now(), review_note = COALESCE(p_payload->>'note', 'Disetujui Admin Escrow')
      WHERE order_id = v_order.id AND status::text = 'menunggu_verifikasi';

      IF NOT EXISTS (SELECT 1 FROM public.platform_journal_entries WHERE source_type = 'escrow_hold' AND reference_code = v_order.order_number) THEN
        PERFORM public.internal_post_platform_journal(
          'ESC-' || v_order.order_number,
          'Penerimaan Dana Escrow Pesanan #' || v_order.order_number,
          'escrow_hold',
          v_order.order_number,
          '1101',
          '2103',
          v_order.total,
          v_uid
        );
      END IF;
      RETURN jsonb_build_object('success', true, 'message', 'Pembayaran buyer disetujui. Dana masuk Escrow dan penjual dapat memproses pengiriman.');
    ELSIF (p_payload->>'decision') = 'reject' THEN
      UPDATE public.orders
      SET payment_status = 'ditolak',
          order_status = 'menunggu_pembayaran',
          escrow_status = 'unpaid',
          payment_reject_reason = COALESCE(NULLIF(btrim(p_payload->>'reason'), ''), 'Bukti transfer tidak sesuai'),
          updated_at = now()
      WHERE id = v_order.id;

      UPDATE public.payment_submissions
      SET status = 'ditolak', reviewed_by = v_uid, reviewed_at = now(), review_note = COALESCE(p_payload->>'reason', 'Bukti transfer ditolak Admin')
      WHERE order_id = v_order.id AND status::text = 'menunggu_verifikasi';

      RETURN jsonb_build_object('success', true, 'message', 'Pembayaran ditolak. Pembeli dapat mengunggah ulang bukti transfer.');
    END IF;
    RETURN jsonb_build_object('success', false, 'message', 'Keputusan tidak valid.');
  END IF;

  IF p_action = 'admin_confirm_refund' THEN
    IF v_role <> 'admin' THEN
      RETURN jsonb_build_object('success', false, 'message', 'Akses khusus Admin.');
    END IF;
    SELECT * INTO v_order FROM public.orders WHERE id = (p_payload->>'order_id')::bigint FOR UPDATE;
    IF NOT FOUND THEN
      RETURN jsonb_build_object('success', false, 'message', 'Pesanan tidak ditemukan.');
    END IF;
    IF COALESCE(v_order.escrow_status, '') <> 'held' THEN
      RETURN jsonb_build_object('success', false, 'message', 'Pesanan ini tidak memiliki dana Escrow yang sedang ditahan.');
    END IF;
    IF v_order.order_status::text NOT IN ('dibatalkan', 'retur') THEN
      RETURN jsonb_build_object('success', false, 'message', 'Refund hanya dapat dikonfirmasi untuk pesanan berstatus dibatalkan atau retur.');
    END IF;

    UPDATE public.orders
    SET
      escrow_status = 'refunded',
      refunded_at = now(),
      refund_reference = btrim(COALESCE(p_payload->>'refund_reference', '')),
      refund_note = btrim(COALESCE(p_payload->>'refund_note', 'Refund disetujui Admin Escrow')),
      updated_at = now()
    WHERE id = v_order.id;

    IF NOT EXISTS (SELECT 1 FROM public.platform_journal_entries WHERE source_type = 'escrow_refund' AND reference_code = v_order.order_number) THEN
      PERFORM public.internal_post_platform_journal(
        'REF-' || v_order.order_number,
        'Pengembalian Dana (Refund) Pesanan #' || v_order.order_number,
        'escrow_refund',
        v_order.order_number,
        '2103',
        '1101',
        v_order.total,
        v_uid
      );
    END IF;

    INSERT INTO public.notifications (user_id, type, title, body, target_type, target_id)
    VALUES (
      v_order.buyer_user_id,
      'refund_processed',
      'Refund Pesanan Diproses',
      format('Pengembalian dana untuk pesanan #%s sebesar Rp %s telah dikonfirmasi oleh Admin Prelovedia.', v_order.order_number, to_char(v_order.total, 'FM999G999G999')),
      'order',
      v_order.id
    );

    RETURN jsonb_build_object('success', true, 'message', 'Refund pembeli berhasil dikonfirmasi dan dicatat di Mini ERP Admin.');
  END IF;

  IF p_action = 'admin_list_withdrawals' THEN
    RETURN jsonb_build_object(
      'success', true,
      'withdrawals', COALESCE((
        SELECT jsonb_agg(jsonb_build_object(
          'id', w.id, 'vendor_id', w.vendor_id, 'store_name', v.store_name, 'owner_name', u.name, 'vendor_whatsapp', COALESCE(v.whatsapp_number, ''),
          'payout_method_type', COALESCE(w.payout_method_type, 'bank'),
          'qris_image_url', COALESCE(w.qris_image_url, ''),
          'transfer_proof_url', COALESCE(w.transfer_proof_url, ''),
          'amount', w.amount::float8, 'bank_name', w.bank_name, 'account_number', w.account_number,
          'account_holder', w.account_holder, 'status', w.status,
          'transfer_ref', COALESCE(w.transfer_ref, ''), 'admin_note', COALESCE(w.admin_note, ''),
          'requested_at', w.requested_at, 'processed_at', w.processed_at
        ) ORDER BY CASE WHEN w.status = 'pending' THEN 0 ELSE 1 END, w.id DESC)
        FROM public.vendor_withdrawals w
        JOIN public.vendors v ON v.id = w.vendor_id
        JOIN public.users u ON u.id = v.owner_user_id
      ), '[]'::jsonb)
    );
  END IF;

  IF p_action = 'admin_process_withdraw' THEN
    SELECT * INTO v_wd FROM public.vendor_withdrawals WHERE id = (p_payload->>'withdrawal_id')::bigint FOR UPDATE;
    IF NOT FOUND OR v_wd.status <> 'pending' THEN
      RETURN jsonb_build_object('success', false, 'message', 'Permintaan withdraw tidak ditemukan atau sudah diproses.');
    END IF;

    IF (p_payload->>'decision') = 'paid' THEN
      v_proof_url := btrim(COALESCE(p_payload->>'transfer_proof_url', ''));
      IF v_proof_url <> '' AND v_proof_url !~* '^(https?://|assets/|data:image/)' THEN
        RETURN jsonb_build_object('success', false, 'message', 'URL bukti transfer tidak valid.');
      END IF;

      UPDATE public.vendor_withdrawals
      SET status = 'paid', transfer_ref = btrim(COALESCE(p_payload->>'transfer_ref', '')),
          transfer_proof_url = NULLIF(v_proof_url, ''),
          admin_note = btrim(COALESCE(p_payload->>'admin_note', '')), processed_at = now(), processed_by = v_uid
      WHERE id = v_wd.id;

      PERFORM public.internal_post_platform_journal(
        'WD-' || v_wd.id::text,
        'Pencairan Withdraw Vendor #' || v_wd.vendor_id::text || ' (' || v_wd.bank_name || ')',
        'withdraw_paid', 'WD-' || v_wd.id::text, '2103', '1101', v_wd.amount, v_uid
      );

      IF v_wd.amount > 0 AND NOT EXISTS (
        SELECT 1 FROM public.journal_entries
        WHERE vendor_id = v_wd.vendor_id
          AND order_reference_number = 'WD-' || v_wd.id::text
          AND source_type = 'order_ref'
      ) THEN
        PERFORM public.seed_vendor_standard_accounts(v_wd.vendor_id);
        SELECT id INTO v_v_kas_acc FROM public.accounts WHERE vendor_id = v_wd.vendor_id AND code = '1101' ORDER BY id ASC LIMIT 1;
        SELECT id INTO v_v_piutang_acc FROM public.accounts WHERE vendor_id = v_wd.vendor_id AND code = '1102' ORDER BY id ASC LIMIT 1;
        IF v_v_kas_acc IS NOT NULL AND v_v_piutang_acc IS NOT NULL THEN
          INSERT INTO public.journal_entries (
            vendor_id, entry_number, entry_date, description, source_type, order_reference_number, status, created_by
          )
          VALUES (
            v_wd.vendor_id,
            'JRN-WD-' || v_wd.id::text,
            CURRENT_DATE,
            'Pencairan Dana Escrow (Withdraw #' || v_wd.id::text || ')',
            'order_ref',
            'WD-' || v_wd.id::text,
            'posted',
            v_uid
          )
          RETURNING id INTO v_v_jrn_id;

          INSERT INTO public.journal_lines (journal_entry_id, account_id, debit, credit)
          VALUES (v_v_jrn_id, v_v_kas_acc, v_wd.amount, 0), (v_v_jrn_id, v_v_piutang_acc, 0, v_wd.amount);
        END IF;
      END IF;

      RETURN jsonb_build_object('success', true, 'message', 'Withdraw ditandai sudah ditransfer dan dicatat otomatis di Mini ERP Admin & Vendor.');
    ELSIF (p_payload->>'decision') = 'reject' THEN
      UPDATE public.vendor_withdrawals
      SET status = 'rejected', admin_note = btrim(COALESCE(p_payload->>'admin_note', 'Ditolak Admin')),
          processed_at = now(), processed_by = v_uid
      WHERE id = v_wd.id;

      UPDATE public.vendors SET wallet_balance = wallet_balance + v_wd.amount, updated_at = now() WHERE id = v_wd.vendor_id;
      RETURN jsonb_build_object('success', true, 'message', 'Withdraw ditolak dan saldo dikembalikan ke dompet vendor.');
    END IF;
    RETURN jsonb_build_object('success', false, 'message', 'Keputusan tidak valid.');
  END IF;

  IF p_action = 'admin_get_erp' THEN
    v_start_date := CASE COALESCE(p_payload->>'period', 'all')
      WHEN 'month' THEN date_trunc('month', CURRENT_DATE)::date
      WHEN 'quarter' THEN date_trunc('quarter', CURRENT_DATE)::date
      WHEN 'year' THEN date_trunc('year', CURRENT_DATE)::date
      ELSE DATE '2000-01-01'
    END;

    RETURN jsonb_build_object(
      'success', true,
      'period', COALESCE(p_payload->>'period', 'all'),
      'kpi', jsonb_build_object(
        'kas_escrow', COALESCE((SELECT SUM(l.debit - l.credit) FROM public.platform_journal_lines l JOIN public.platform_journal_entries e ON e.id = l.journal_entry_id JOIN public.platform_accounts a ON a.id = l.account_id WHERE a.code = '1101'), 0)::float8,
        'utang_titipan_vendor', COALESCE((SELECT SUM(l.credit - l.debit) FROM public.platform_journal_lines l JOIN public.platform_journal_entries e ON e.id = l.journal_entry_id JOIN public.platform_accounts a ON a.id = l.account_id WHERE a.code = '2103'), 0)::float8,
        'pendapatan_komisi', COALESCE((SELECT SUM(l.credit - l.debit) FROM public.platform_journal_lines l JOIN public.platform_journal_entries e ON e.id = l.journal_entry_id JOIN public.platform_accounts a ON a.id = l.account_id WHERE a.code = '4102' AND e.entry_date >= v_start_date), 0)::float8,
        'total_withdraw_paid', COALESCE((SELECT SUM(amount) FROM public.vendor_withdrawals WHERE status = 'paid' AND processed_at::date >= v_start_date), 0)::float8,
        'pending_withdraw_total', COALESCE((SELECT SUM(amount) FROM public.vendor_withdrawals WHERE status = 'pending'), 0)::float8,
        'total_debit', COALESCE((SELECT SUM(l.debit) FROM public.platform_journal_lines l JOIN public.platform_journal_entries e ON e.id = l.journal_entry_id WHERE e.entry_date >= v_start_date), 0)::float8,
        'total_credit', COALESCE((SELECT SUM(l.credit) FROM public.platform_journal_lines l JOIN public.platform_journal_entries e ON e.id = l.journal_entry_id WHERE e.entry_date >= v_start_date), 0)::float8
      ),
      'trial_balance', COALESCE((
        SELECT jsonb_agg(jsonb_build_object('code', a.code, 'name', a.name, 'account_type', a.account_type, 'debit', COALESCE(SUM(l.debit) FILTER (WHERE e.id IS NOT NULL), 0)::float8, 'credit', COALESCE(SUM(l.credit) FILTER (WHERE e.id IS NOT NULL), 0)::float8) ORDER BY a.code)
        FROM public.platform_accounts a
        LEFT JOIN public.platform_journal_lines l ON l.account_id = a.id
        LEFT JOIN public.platform_journal_entries e ON e.id = l.journal_entry_id
        GROUP BY a.id, a.code, a.name, a.account_type
      ), '[]'::jsonb),
      'journals', COALESCE((
        SELECT jsonb_agg(jsonb_build_object(
          'id', e.id, 'entry_number', e.entry_number, 'entry_date', e.entry_date, 'description', e.description, 'source_type', e.source_type,
          'lines', (SELECT jsonb_agg(jsonb_build_object('account_code', a.code, 'account_name', a.name, 'debit', l.debit::float8, 'credit', l.credit::float8) ORDER BY l.debit DESC, a.code) FROM public.platform_journal_lines l JOIN public.platform_accounts a ON a.id = l.account_id WHERE l.journal_entry_id = e.id)
        ) ORDER BY e.entry_date DESC, e.id DESC)
        FROM public.platform_journal_entries e WHERE e.entry_date >= v_start_date
      ), '[]'::jsonb)
    );
  END IF;

  RETURN jsonb_build_object('success', false, 'message', 'Aksi escrow/admin tidak dikenal.');
END;
$function$;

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

    RETURN jsonb_build_object('success', true, 'message', 'Akun platform "' || btrim(COALESCE(p_payload->>'name', '')) || '" berhasil ditambahkan.');
  END IF;

  IF p_action = 'toggle_account_status' THEN
    v_aid := COALESCE(NULLIF(p_payload->>'id', '')::bigint, 0);
    UPDATE public.platform_accounts SET is_active = NOT is_active WHERE id = v_aid;
    RETURN jsonb_build_object('success', true, 'message', 'Status akun berhasil diperbarui.');
  END IF;

  IF p_action = 'journal_entries' THEN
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
    FROM public.platform_journal_entries j
    WHERE (v_start_date = '' OR to_char(j.entry_date, 'YYYY-MM-DD') >= v_start_date)
      AND (v_end_date = '' OR to_char(j.entry_date, 'YYYY-MM-DD') <= v_end_date);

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

      SELECT EXISTS (
        SELECT 1 FROM public.platform_accounts
        WHERE id = COALESCE(NULLIF(v_line->>'account_id', '')::bigint, 0)
      ) INTO v_line_acc_ok;
      IF NOT v_line_acc_ok THEN
        RAISE EXCEPTION 'Akun pada baris jurnal tidak ditemukan.';
      END IF;
    END LOOP;

    IF ABS(v_tot_deb - v_tot_crd) > 0.01 OR v_tot_deb <= 0 THEN
      RAISE EXCEPTION 'Debit dan kredit harus seimbang sebelum transaksi diposting. (Debit: Rp % | Kredit: Rp %)', v_tot_deb, v_tot_crd;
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
        COUNT(jl.id) FILTER (WHERE je.id IS NOT NULL)::int AS mut_count,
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
          'total_debit', COALESCE(SUM(jl.debit) FILTER (WHERE je.id IS NOT NULL), 0)::float8,
          'total_credit', COALESCE(SUM(jl.credit) FILTER (WHERE je.id IS NOT NULL), 0)::float8,
          'mutation_count', COUNT(jl.id) FILTER (WHERE je.id IS NOT NULL)::int,
          'ending_balance', CASE
            WHEN a.account_type IN ('asset', 'expense')
            THEN (COALESCE(SUM(jl.debit) FILTER (WHERE je.id IS NOT NULL), 0) - COALESCE(SUM(jl.credit) FILTER (WHERE je.id IS NOT NULL), 0))::float8
            ELSE (COALESCE(SUM(jl.credit) FILTER (WHERE je.id IS NOT NULL), 0) - COALESCE(SUM(jl.debit) FILTER (WHERE je.id IS NOT NULL), 0))::float8
          END
        ) AS obj
      FROM public.platform_accounts a
      LEFT JOIN public.platform_journal_lines jl ON jl.account_id = a.id
      LEFT JOIN public.platform_journal_entries je ON je.id = jl.journal_entry_id
        AND (v_start_date = '' OR to_char(je.entry_date, 'YYYY-MM-DD') >= v_start_date)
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
      'is_balanced', ABS(v_grand_deb - v_grand_crd) < 0.01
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
      'is_balanced', ABS(v_tot_assets - (v_tot_liab + v_tot_equity)) < 0.01
    );
  END IF;

  RAISE EXCEPTION 'Aksi akuntansi admin tidak dikenal: %', p_action;
END;
$function$;

-- Lock down internal and trigger functions from PUBLIC, anon, authenticated
REVOKE ALL ON FUNCTION public.internal_post_platform_journal(text, text, text, text, text, text, numeric, bigint) FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION public.internal_post_platform_journal(text, text, text, jsonb, bigint, date) FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION public.internal_consume_email_otp(text, text, text) FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION public.get_session_user(text) FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION public.fn_dispatch_notification_email() FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION public.fn_orders_compute_escrow_commission() FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION public.fn_orders_escrow_on_complete() FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION public.fn_orders_lifecycle_notifications() FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION public.fn_products_low_stock_notifications() FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION public.fn_users_status_notifications() FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION public.fn_withdrawals_lifecycle_notifications() FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION public.trg_fn_journal_prevent_duplicate_order() FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION public.trg_fn_orders_escrow_sync() FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION public.trg_fn_orders_tiered_commission() FROM PUBLIC, anon, authenticated;

-- Ensure public-facing RPC entrypoints are executable by anon/authenticated
GRANT EXECUTE ON FUNCTION public.rpc_escrow_action(text, text, jsonb) TO anon, authenticated;
GRANT EXECUTE ON FUNCTION public.rpc_admin_accounting_action(text, text, jsonb, jsonb) TO anon, authenticated;
GRANT EXECUTE ON FUNCTION public.rpc_auth_action(text, text, jsonb) TO anon, authenticated;
GRANT EXECUTE ON FUNCTION public.rpc_profile_security_action(text, text, jsonb) TO anon, authenticated;
GRANT EXECUTE ON FUNCTION public.rpc_orders_action(text, text, jsonb, jsonb) TO anon, authenticated;
