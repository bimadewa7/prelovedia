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
      SELECT 1 FROM public.vendors v
      JOIN public.users u ON u.id = v.owner_user_id
      WHERE u.deleted_at IS NULL AND v.owner_user_id <> v_uid AND public.normalize_phone_id(v.whatsapp_number) = v_norm_phone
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
        RETURN jsonb_build_object('success', false, 'message', 'Terlalu banyak percobaan kata sandi saat ini yang salah. Silakan tunggu 10 menit.');
      END IF;
      IF v_cur_pwd = '' OR v_user_rec.password_hash IS NULL OR extensions.crypt(v_cur_pwd, v_user_rec.password_hash) <> v_user_rec.password_hash THEN
        INSERT INTO public.auth_rate_limits (identifier, action_type, attempt_count, window_started_at, locked_until, updated_at)
        VALUES ('uid:' || v_uid::text, 'password_check', 1, now(), NULL, now())
        ON CONFLICT (identifier, action_type) DO UPDATE SET
          attempt_count = CASE WHEN public.auth_rate_limits.window_started_at < now() - interval '10 minutes' THEN 1 ELSE public.auth_rate_limits.attempt_count + 1 END,
          window_started_at = CASE WHEN public.auth_rate_limits.window_started_at < now() - interval '10 minutes' THEN now() ELSE public.auth_rate_limits.window_started_at END,
          locked_until = CASE WHEN public.auth_rate_limits.window_started_at >= now() - interval '10 minutes' AND (public.auth_rate_limits.attempt_count + 1) >= 5 THEN now() + interval '10 minutes' ELSE NULL END,
          updated_at = now();
        RETURN jsonb_build_object('success', false, 'message', 'Masukkan kata sandi saat ini yang benar untuk mengubah email atau kata sandi.');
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
        IF length(v_avatar_url) > 1000
           OR v_avatar_url !~* ('^https://[a-z0-9-]+\.supabase\.co/storage/v1/object/public/product-images/u_' || v_uid::text || '/avatar/[^\s"''<>]+$') THEN
          RAISE EXCEPTION 'URL foto profil tidak valid.';
        END IF;
      END IF;
    ELSE
      v_avatar_url := COALESCE(v_user_rec.avatar_url, '');
    END IF;

    IF v_user_rec.role = 'vendor' THEN
      IF v_city = '' THEN
        RAISE EXCEPTION 'Penjual wajib melengkapi Kota/Kabupaten lokasi toko.';
      END IF;
      IF p_payload ? 'province' AND v_province = '' THEN
        RAISE EXCEPTION 'Provinsi lokasi toko wajib diisi.';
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
          IF EXISTS (SELECT 1 FROM public.vendors v JOIN public.users u ON u.id = v.owner_user_id WHERE u.deleted_at IS NULL AND v.owner_user_id <> v_uid AND public.normalize_phone_id(v.whatsapp_number) = v_wa_norm)
             OR EXISTS (SELECT 1 FROM public.users WHERE deleted_at IS NULL AND id <> v_uid AND public.normalize_phone_id(phone) = v_wa_norm) THEN
            RAISE EXCEPTION 'Nomor WhatsApp toko sudah digunakan oleh akun lain.';
          END IF;
        END IF;
        UPDATE public.vendors
        SET
          store_name = COALESCE(NULLIF(btrim(p_payload->>'store_name'), ''), store_name),
          whatsapp_number = CASE WHEN p_payload ? 'whatsapp_number' THEN COALESCE(NULLIF(v_wa, ''), whatsapp_number) ELSE whatsapp_number END,
          province = CASE WHEN v_province <> '' THEN v_province ELSE province END,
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
      IF EXISTS (SELECT 1 FROM public.vendors v JOIN public.users u ON u.id = v.owner_user_id WHERE u.deleted_at IS NULL AND v.id <> v_vid AND public.normalize_phone_id(v.whatsapp_number) = v_wa_norm)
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

    IF v_wa <> '' THEN
      UPDATE public.users
      SET phone = v_wa, updated_at = now()
      WHERE id = v_uid
        AND (COALESCE(btrim(phone), '') = '' OR public.normalize_phone_id(phone) = public.normalize_phone_id(COALESCE(v_vendor.whatsapp_number, '')));
    END IF;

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
    WHERE p.vendor_id = v_vid AND p.is_active = true AND p.status <> 'diarsipkan';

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
