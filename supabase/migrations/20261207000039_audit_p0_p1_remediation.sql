-- 039: P0 + P1 Audit Remediation (Security, Business Process, Privacy Gate & Performance Indexes)
-- 1. Fix password rate-limit rollback in rpc_profile_security_action & rpc_auth_action
-- 2. Fix vendor province profile lockout, sync vendors.province, and tighten avatar_url allowlist
-- 3. Fix GAS HTTP-200 error masking in reconcile_email_outbox
-- 4. Allow WA payment confirmation without file when notes are provided + fix return escalation
-- 5. Delegate legacy reviews:create to rpc_reviews_action & mask anonymous reviewers in products:detail
-- 6. Enforce Privacy Gate (strip vendor cost_price/unit_cost_snapshot from Admin catalog & backup_export)
-- 7. Add Admin audit logs on CMS site pages & review moderation, clear login lockout on password reset
-- 8. Harden vendor_list / vendor_reply on reviews, explicit REVOKE FROM PUBLIC, and clean duplicate/missing indexes

-- ============================================================================
-- BATCH A: rpc_profile_security_action, reconcile_email_outbox, Grants & Indexes
-- ============================================================================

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
          IF EXISTS (SELECT 1 FROM public.vendors WHERE owner_user_id <> v_uid AND public.normalize_phone_id(whatsapp_number) = v_wa_norm)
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

CREATE OR REPLACE FUNCTION public.reconcile_email_outbox(p_max_retries integer DEFAULT 3)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public', 'extensions', 'net'
AS $function$
DECLARE
  v_row RECORD;
  v_resp RECORD;
  v_webhook_url TEXT;
  v_webhook_secret TEXT;
  v_notif RECORD;
  v_user RECORD;
  v_badge_color TEXT;
  v_badge_label TEXT;
  v_html TEXT;
  v_new_req_id BIGINT;
  v_marked_sent INT := 0;
  v_retried INT := 0;
  v_marked_failed INT := 0;
  v_err TEXT;
  v_json_ok BOOLEAN;
  v_resp_json JSONB;
  v_json_err TEXT;
BEGIN
  SELECT btrim(COALESCE(value, '')) INTO v_webhook_url FROM public.private_system_secrets WHERE key = 'gas_otp_webhook_url';
  SELECT btrim(COALESCE(value, '')) INTO v_webhook_secret FROM public.private_system_secrets WHERE key = 'gas_otp_webhook_secret';

  FOR v_row IN
    SELECT *
    FROM public.email_outbox
    WHERE status IN ('queued', 'retrying')
      AND pg_net_request_id IS NOT NULL
    ORDER BY id ASC
    LIMIT 100
  LOOP
    SELECT id, status_code, error_msg, content
    INTO v_resp
    FROM net._http_response
    WHERE id = v_row.pg_net_request_id
    LIMIT 1;

    IF NOT FOUND THEN
      IF v_row.created_at < now() - interval '15 minutes' THEN
        UPDATE public.email_outbox
        SET status = 'failed',
            last_error = 'pg_net response timeout (>15m)',
            updated_at = now()
        WHERE id = v_row.id;
        v_marked_failed := v_marked_failed + 1;
      END IF;
      CONTINUE;
    END IF;

    v_json_ok := true;
    v_json_err := '';
    IF COALESCE(v_resp.content, '') ~ '^\s*\{' THEN
      BEGIN
        v_resp_json := v_resp.content::jsonb;
        IF (v_resp_json ? 'ok') AND lower(COALESCE(v_resp_json->>'ok', 'true')) = 'false' THEN
          v_json_ok := false;
          v_json_err := COALESCE(NULLIF(v_resp_json->>'error', ''), 'Webhook returned ok=false');
        END IF;
      EXCEPTION WHEN OTHERS THEN
        v_json_ok := true;
      END;
    END IF;

    IF COALESCE(v_resp.status_code, 0) BETWEEN 200 AND 299 AND COALESCE(v_resp.error_msg, '') = '' AND v_json_ok THEN
      UPDATE public.email_outbox
      SET status = 'sent',
          last_error = NULL,
          updated_at = now()
      WHERE id = v_row.id;
      v_marked_sent := v_marked_sent + 1;
    ELSE
      v_err := COALESCE(NULLIF(v_json_err, ''), NULLIF(v_resp.error_msg, ''), 'HTTP ' || COALESCE(v_resp.status_code::text, '0'));
      IF COALESCE(v_row.retry_count, 0) < p_max_retries
         AND COALESCE(v_webhook_url, '') <> ''
         AND v_row.notification_id IS NOT NULL THEN
        SELECT * INTO v_notif FROM public.notifications WHERE id = v_row.notification_id LIMIT 1;
        IF FOUND THEN
          SELECT COALESCE(name, 'Pengguna Prelovedia') AS name INTO v_user
          FROM public.users WHERE id = v_notif.user_id LIMIT 1;

          v_badge_color := '#2563EB';
          v_badge_label := 'INFO';
          IF v_notif.type ILIKE '%warn%' OR v_notif.type ILIKE '%low_stock%' OR v_notif.type ILIKE '%reject%' OR v_notif.type ILIKE '%refund%' OR v_notif.type ILIKE '%suspend%' THEN
            v_badge_color := '#D97706';
            v_badge_label := 'PERHATIAN';
          ELSIF v_notif.type ILIKE '%paid%' OR v_notif.type ILIKE '%release%' OR v_notif.type ILIKE '%approv%' OR v_notif.type ILIKE '%complet%' OR v_notif.type ILIKE '%welcome%' THEN
            v_badge_color := '#059669';
            v_badge_label := 'BERHASIL';
          END IF;

          v_html :=
            '<div style="font-family:Arial,Helvetica,sans-serif;max-width:560px;margin:0 auto;padding:24px;background:#F8FAFC;color:#0F172A;">'
            || '<div style="background:#FFFFFF;border:1px solid #E2E8F0;border-radius:16px;padding:24px;">'
            || '<div style="display:inline-block;background:' || v_badge_color || ';color:#FFFFFF;font-size:11px;font-weight:700;padding:4px 10px;border-radius:999px;letter-spacing:0.04em;margin-bottom:12px;">' || v_badge_label || '</div>'
            || '<h2 style="margin:0 0 8px;font-size:18px;color:#0F172A;">' || replace(replace(COALESCE(v_notif.title, 'Notifikasi Prelovedia'), '<', '&lt;'), '>', '&gt;') || '</h2>'
            || '<p style="margin:0 0 14px;font-size:13px;color:#64748B;">Halo <strong>' || replace(replace(COALESCE(v_user.name, 'Pengguna Prelovedia'), '<', '&lt;'), '>', '&gt;') || '</strong>,</p>'
            || '<div style="background:#F8FAFC;border:1px solid #E2E8F0;border-radius:12px;padding:14px 16px;font-size:14px;line-height:1.6;color:#1E293B;margin-bottom:16px;">'
            || replace(replace(COALESCE(v_notif.body, ''), '<', '&lt;'), '>', '&gt;')
            || '</div>'
            || '<p style="margin:0;font-size:12px;color:#64748B;">Email ini dikirim otomatis oleh sistem Prelovedia. Silakan buka dashboard Prelovedia untuk menindaklanjuti.</p>'
            || '</div></div>';

          SELECT net.http_post(
            url := v_webhook_url,
            body := jsonb_build_object(
              'secret', COALESCE(v_webhook_secret, ''),
              'to', v_row.recipient_email,
              'subject', v_row.subject,
              'html', v_html
            ),
            headers := '{"Content-Type": "application/json"}'::jsonb
          ) INTO v_new_req_id;

          UPDATE public.email_outbox
          SET pg_net_request_id = v_new_req_id,
              retry_count = COALESCE(retry_count, 0) + 1,
              status = 'retrying',
              last_error = v_err,
              updated_at = now()
          WHERE id = v_row.id;
          v_retried := v_retried + 1;
          CONTINUE;
        END IF;
      END IF;

      UPDATE public.email_outbox
      SET status = 'failed',
          last_error = v_err,
          updated_at = now()
      WHERE id = v_row.id;
      v_marked_failed := v_marked_failed + 1;
    END IF;
  END LOOP;

  RETURN jsonb_build_object(
    'success', true,
    'marked_sent', v_marked_sent,
    'retried', v_retried,
    'marked_failed', v_marked_failed
  );
END;
$function$;

-- Explicit REVOKE FROM PUBLIC on 035-038 functions
REVOKE ALL ON FUNCTION public.rpc_store_profile(bigint) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.rpc_store_profile(bigint) TO anon, authenticated, service_role;

REVOKE ALL ON FUNCTION public.rpc_cms_site_pages(text, text, jsonb) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.rpc_cms_site_pages(text, text, jsonb) TO anon, authenticated, service_role;

REVOKE ALL ON FUNCTION public.mask_reviewer_name(text, boolean) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.mask_reviewer_name(text, boolean) TO anon, authenticated, service_role;

REVOKE ALL ON FUNCTION public.rpc_reviews_action(text, text, jsonb) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.rpc_reviews_action(text, text, jsonb) TO anon, authenticated, service_role;

REVOKE ALL ON FUNCTION public.rpc_admin_list_users(text) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.rpc_admin_list_users(text) TO anon, authenticated, service_role;

-- Performance & FK index cleanup
DROP INDEX IF EXISTS public.idx_platform_jrn_lines_entry;
DROP INDEX IF EXISTS public.idx_vw_status;
DROP INDEX IF EXISTS public.idx_vw_vendor;
CREATE INDEX IF NOT EXISTS idx_reviews_moderated_by ON public.reviews (moderated_by);

-- ============================================================================
-- BATCH B: Asserted Patches on rpc_reviews_action & rpc_cms_site_pages
-- ============================================================================
DO $$
DECLARE
  v_def TEXT;
  v_new TEXT;
BEGIN
  SELECT pg_get_functiondef(oid) INTO v_def
  FROM pg_proc WHERE pronamespace = 'public'::regnamespace AND proname = 'rpc_reviews_action';

  v_new := replace(
    v_def,
    $old$'total', COUNT(*)::int,
      'avg_rating', COALESCE(ROUND(AVG(r.rating), 2)::float8, 0),$old$,
    $new$'total', COUNT(*) FILTER (WHERE r.moderation_status = 'disetujui')::int,
      'avg_rating', COALESCE(ROUND(AVG(r.rating) FILTER (WHERE r.moderation_status = 'disetujui'), 2)::float8, 0),$new$
  );
  IF v_new = v_def THEN RAISE EXCEPTION 'Patch failed: rpc_reviews_action vendor_list summary'; END IF;
  v_def := v_new;

  v_new := replace(
    v_def,
    $old$SELECT r.*, p.vendor_id, p.name AS product_name, v.store_name
    INTO v_rev
    FROM public.reviews r
    JOIN public.products p ON p.id = r.product_id
    JOIN public.vendors v ON v.id = p.vendor_id
    WHERE r.id = v_rid;

    IF NOT FOUND OR v_rev.vendor_id <> v_vid THEN
      RAISE EXCEPTION 'Ulasan tidak ditemukan untuk toko Anda.';
    END IF;$old$,
    $new$SELECT r.*, p.vendor_id, p.name AS product_name, v.store_name, v.status::text AS vendor_status
    INTO v_rev
    FROM public.reviews r
    JOIN public.products p ON p.id = r.product_id
    JOIN public.vendors v ON v.id = p.vendor_id
    WHERE r.id = v_rid;

    IF NOT FOUND OR v_rev.vendor_id <> v_vid THEN
      RAISE EXCEPTION 'Ulasan tidak ditemukan untuk toko Anda.';
    END IF;
    IF v_rev.vendor_status = 'ditangguhkan' THEN
      RAISE EXCEPTION 'Toko sedang ditangguhkan sehingga tidak dapat membalas ulasan.';
    END IF;
    IF v_rev.moderation_status::text <> 'disetujui' THEN
      RAISE EXCEPTION 'Ulasan yang disembunyikan tidak dapat dibalas.';
    END IF;$new$
  );
  IF v_new = v_def THEN RAISE EXCEPTION 'Patch failed: rpc_reviews_action vendor_reply guard'; END IF;
  v_def := v_new;

  v_new := replace(
    v_def,
    $old$    IF NOT FOUND THEN
      RAISE EXCEPTION 'Ulasan tidak ditemukan.';
    END IF;

    RETURN jsonb_build_object(
      'success', true,
      'message', CASE WHEN v_mod_status = 'disetujui' THEN 'Ulasan ditampilkan ke publik.' ELSE 'Ulasan disembunyikan dari publik.' END
    );$old$,
    $new$    IF NOT FOUND THEN
      RAISE EXCEPTION 'Ulasan tidak ditemukan.';
    END IF;

    PERFORM public.internal_log_admin_action(
      v_uid,
      'moderate_review',
      'review',
      v_rid::text,
      jsonb_build_object('status', v_mod_status, 'note', v_mod_note)
    );

    RETURN jsonb_build_object(
      'success', true,
      'message', CASE WHEN v_mod_status = 'disetujui' THEN 'Ulasan ditampilkan ke publik.' ELSE 'Ulasan disembunyikan dari publik.' END
    );$new$
  );
  IF v_new = v_def THEN RAISE EXCEPTION 'Patch failed: rpc_reviews_action admin_moderate audit log'; END IF;
  EXECUTE v_new;
END $$;

DO $$
DECLARE
  v_def TEXT;
  v_new TEXT;
BEGIN
  SELECT pg_get_functiondef(oid) INTO v_def
  FROM pg_proc WHERE pronamespace = 'public'::regnamespace AND proname = 'rpc_cms_site_pages';

  v_new := replace(
    v_def,
    $old$    UPDATE public.marketplace_config
    SET site_pages = v_clean,
        updated_at = now()
    WHERE id = 1;

    RETURN jsonb_build_object(
      'success', true,
      'pages', v_clean
    );$old$,
    $new$    UPDATE public.marketplace_config
    SET site_pages = v_clean,
        updated_at = now()
    WHERE id = 1;

    PERFORM public.internal_log_admin_action(
      v_uid,
      'save_site_pages',
      'marketplace_config',
      '1',
      jsonb_build_object('updated_at', now())
    );

    RETURN jsonb_build_object(
      'success', true,
      'pages', v_clean
    );$new$
  );
  IF v_new = v_def THEN RAISE EXCEPTION 'Patch failed: rpc_cms_site_pages audit log'; END IF;
  EXECUTE v_new;
END $$;

-- ============================================================================
-- BATCH C: Asserted Patches on rpc_auth_action, rpc_orders_action, rpc_catalog_action, rpc_admin_action
-- ============================================================================
DO $$
DECLARE
  v_def TEXT;
  v_new TEXT;
BEGIN
  SELECT pg_get_functiondef(oid) INTO v_def
  FROM pg_proc WHERE pronamespace = 'public'::regnamespace AND proname = 'rpc_auth_action';

  v_new := replace(
    v_def,
    $old$RAISE EXCEPTION 'Kata sandi konfirmasi tidak sesuai.';$old$,
    $new$RETURN jsonb_build_object('success', false, 'message', 'Kata sandi konfirmasi tidak sesuai.');$new$
  );
  IF v_new = v_def THEN RAISE EXCEPTION 'Patch failed: rpc_auth_action password_check rate limit'; END IF;
  EXECUTE v_new;
END $$;

DO $$
DECLARE
  v_def TEXT;
  v_new TEXT;
BEGIN
  SELECT pg_get_functiondef(oid) INTO v_def
  FROM pg_proc WHERE pronamespace = 'public'::regnamespace AND proname = 'rpc_orders_action';

  -- C-1: Allow WhatsApp confirmation without proof image when method_snapshot matches and notes provided
  v_new := replace(
    v_def,
    $old$    v_proof_val := NULLIF(btrim(COALESCE(p_payload->>'proof_path', '')), '');
    IF v_proof_val IS NULL THEN
      RAISE EXCEPTION 'Silakan unggah foto bukti transfer terlebih dahulu.';
    END IF;
    IF v_proof_val !~ '^assets/[A-Za-z0-9._/\-]+$'
       AND v_proof_val !~* ('^https://[a-z0-9-]+\.supabase\.co/storage/v1/object/authenticated/payment-proofs/u_' || v_uid::text || '/[a-z0-9_-]+/[0-9]+_[a-f0-9]+\.(jpg|jpeg|png|webp|gif)$') THEN
      RAISE EXCEPTION 'Bukti pembayaran wajib diunggah melalui layanan resmi Prelovedia (JPG, PNG, WEBP, atau GIF maks. 5 MB).';
    END IF;$old$,
    $new$    v_proof_val := NULLIF(btrim(COALESCE(p_payload->>'proof_path', '')), '');
    IF v_proof_val IS NULL THEN
      IF COALESCE(btrim(p_payload->>'method_snapshot'), '') <> 'Konfirmasi via WhatsApp Admin'
         OR COALESCE(btrim(p_payload->>'notes'), '') = '' THEN
        RAISE EXCEPTION 'Silakan unggah foto bukti transfer atau isi catatan konfirmasi WhatsApp Admin.';
      END IF;
    ELSIF v_proof_val !~ '^assets/[A-Za-z0-9._/\-]+$'
       AND v_proof_val !~* ('^https://[a-z0-9-]+\.supabase\.co/storage/v1/object/authenticated/payment-proofs/u_' || v_uid::text || '/[a-z0-9_-]+/[0-9]+_[a-f0-9]+\.(jpg|jpeg|png|webp|gif)$') THEN
      RAISE EXCEPTION 'Bukti pembayaran wajib diunggah melalui layanan resmi Prelovedia (JPG, PNG, WEBP, atau GIF maks. 5 MB).';
    END IF;$new$
  );
  IF v_new = v_def THEN RAISE EXCEPTION 'Patch failed: rpc_orders_action payments:submit_proof'; END IF;
  v_def := v_new;

  -- H-1: Allow orders:escalate_return from mengajukan_retur (menunggu_persetujuan) and preserve previous_status
  v_new := replace(
    v_def,
    $old$    IF v_order.order_status <> 'dikirim' THEN
      RAISE EXCEPTION 'Pengajuan retur hanya dapat dilakukan saat barang berstatus dikirim (sebelum pesanan dikonfirmasi selesai dan dana Escrow dilepas).';
    END IF;

    v_prev_ret_status := COALESCE(v_order.return_request->>'status', '');
    v_escalate := (p_action = 'orders:escalate_return') OR COALESCE((p_payload->>'escalate')::boolean, false);$old$,
    $new$    v_prev_ret_status := COALESCE(v_order.return_request->>'status', '');
    v_escalate := (p_action = 'orders:escalate_return') OR COALESCE((p_payload->>'escalate')::boolean, false);

    IF NOT (
      v_order.order_status = 'dikirim'
      OR (v_order.order_status = 'mengajukan_retur' AND v_escalate AND v_prev_ret_status = 'menunggu_persetujuan')
    ) THEN
      RAISE EXCEPTION 'Pengajuan retur hanya dapat dilakukan saat barang berstatus dikirim (sebelum pesanan dikonfirmasi selesai dan dana Escrow dilepas).';
    END IF;$new$
  );
  IF v_new = v_def THEN RAISE EXCEPTION 'Patch failed: rpc_orders_action escalate_return status guard'; END IF;
  v_def := v_new;

  v_new := replace(
    v_def,
    $old$    IF v_escalate AND v_prev_ret_status = 'ditolak' THEN$old$,
    $new$    IF v_escalate AND v_prev_ret_status IN ('ditolak', 'menunggu_persetujuan') THEN$new$
  );
  IF v_new = v_def THEN RAISE EXCEPTION 'Patch failed: rpc_orders_action escalate_return prev status condition'; END IF;
  v_def := v_new;

  v_new := replace(
    v_def,
    $old$    UPDATE public.orders
    SET
      previous_status = v_order.order_status,
      order_status = 'mengajukan_retur',$old$,
    $new$    UPDATE public.orders
    SET
      previous_status = CASE WHEN v_order.order_status = 'mengajukan_retur' THEN COALESCE(v_order.previous_status, 'dikirim') ELSE v_order.order_status END,
      order_status = 'mengajukan_retur',$new$
  );
  IF v_new = v_def THEN RAISE EXCEPTION 'Patch failed: rpc_orders_action preserve previous_status'; END IF;
  v_def := v_new;

  -- H-3: Delegate legacy reviews:create to hardened rpc_reviews_action
  v_new := replace(
    v_def,
    $old$  IF p_action = 'reviews:create' THEN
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
  END IF;$old$,
    $new$  IF p_action = 'reviews:create' THEN
    RETURN public.rpc_reviews_action('create', p_token, p_payload);
  END IF;$new$
  );
  IF v_new = v_def THEN RAISE EXCEPTION 'Patch failed: rpc_orders_action delegate reviews:create'; END IF;

  EXECUTE v_new;
END $$;

DO $$
DECLARE
  v_def TEXT;
  v_new TEXT;
BEGIN
  SELECT pg_get_functiondef(oid) INTO v_def
  FROM pg_proc WHERE pronamespace = 'public'::regnamespace AND proname = 'rpc_catalog_action';

  -- H-2: Mask anonymous reviewers in products:detail
  v_new := replace(
    v_def,
    $old$'buyer_name', COALESCE(u.name, 'Pembeli')$old$,
    $new$'buyer_name', public.mask_reviewer_name(u.name, r.is_anonymous), 'is_anonymous', COALESCE(r.is_anonymous, false), 'vendor_reply', COALESCE(r.vendor_reply, ''), 'vendor_replied_at', r.vendor_replied_at$new$
  );
  IF v_new = v_def THEN RAISE EXCEPTION 'Patch failed: rpc_catalog_action mask anonymous reviewer'; END IF;
  v_def := v_new;

  -- H-5: Enforce Privacy Gate (Admin must not see vendor cost_price / HPP)
  v_new := replace(
    v_def,
    $old$WHEN v_role = 'admin' OR (v_role = 'vendor' AND v_vid = pb.vendor_id) THEN pb.variants$old$,
    $new$WHEN v_role = 'vendor' AND v_vid = pb.vendor_id THEN pb.variants$new$
  );
  IF v_new = v_def THEN RAISE EXCEPTION 'Patch failed: rpc_catalog_action products:list variants cost_price'; END IF;
  v_def := v_new;

  v_new := replace(
    v_def,
    $old$'cost_price', CASE WHEN v_role = 'admin' OR (v_role = 'vendor' AND v_vid = p.vendor_id) THEN COALESCE(p.cost_price, 0)::float8 ELSE NULL END,$old$,
    $new$'cost_price', CASE WHEN v_role = 'vendor' AND v_vid = p.vendor_id THEN COALESCE(p.cost_price, 0)::float8 ELSE NULL END,$new$
  );
  IF v_new = v_def THEN RAISE EXCEPTION 'Patch failed: rpc_catalog_action products:detail cost_price'; END IF;
  v_def := v_new;

  v_new := replace(
    v_def,
    $old$WHEN v_role = 'admin' OR (v_role = 'vendor' AND v_vid = p.vendor_id) THEN p.variants$old$,
    $new$WHEN v_role = 'vendor' AND v_vid = p.vendor_id THEN p.variants$new$
  );
  IF v_new = v_def THEN RAISE EXCEPTION 'Patch failed: rpc_catalog_action products:detail variants cost_price'; END IF;

  EXECUTE v_new;
END $$;

DO $$
DECLARE
  v_def TEXT;
  v_new TEXT;
BEGIN
  SELECT pg_get_functiondef(oid) INTO v_def
  FROM pg_proc WHERE pronamespace = 'public'::regnamespace AND proname = 'rpc_admin_action';

  -- H-4: 8-char password minimum & clear auth_rate_limits on reset_user_password
  v_new := replace(
    v_def,
    $old$    IF length(v_new_pwd) < 6 THEN
      RAISE EXCEPTION 'Kata sandi baru minimal 6 karakter.';
    END IF;

    UPDATE public.users
    SET
      password_hash = extensions.crypt(v_new_pwd, extensions.gen_salt('bf')),
      updated_at = now()
    WHERE id = v_target_uid;

    UPDATE public.user_sessions
    SET expires_at = now() - interval '1 second'
    WHERE user_id = v_target_uid;$old$,
    $new$    IF length(v_new_pwd) < 8 THEN
      RAISE EXCEPTION 'Kata sandi baru minimal 8 karakter.';
    END IF;

    UPDATE public.users
    SET
      password_hash = extensions.crypt(v_new_pwd, extensions.gen_salt('bf')),
      updated_at = now()
    WHERE id = v_target_uid;

    UPDATE public.user_sessions
    SET expires_at = now() - interval '1 second'
    WHERE user_id = v_target_uid;

    UPDATE public.auth_rate_limits
    SET attempt_count = 0, locked_until = NULL, updated_at = now()
    WHERE identifier IN (
      lower(v_target_user.email),
      public.normalize_phone_id(COALESCE(v_target_user.phone, '')),
      'uid:' || v_target_uid::text
    )
    AND action_type = 'login';$new$
  );
  IF v_new = v_def THEN RAISE EXCEPTION 'Patch failed: rpc_admin_action reset_user_password'; END IF;
  v_def := v_new;

  -- H-5: Strip cost_price & unit_cost_snapshot from Admin backup_export
  v_new := replace(
    v_def,
    $old$        'products', COALESCE((SELECT jsonb_agg(to_jsonb(t) ORDER BY t.id) FROM public.products t), '[]'::jsonb),
        'product_images', COALESCE((SELECT jsonb_agg(to_jsonb(t) ORDER BY t.id) FROM public.product_images t), '[]'::jsonb),
        'orders', COALESCE((SELECT jsonb_agg(to_jsonb(t) ORDER BY t.id) FROM public.orders t), '[]'::jsonb),
        'order_items', COALESCE((SELECT jsonb_agg(to_jsonb(t) ORDER BY t.id) FROM public.order_items t), '[]'::jsonb),$old$,
    $new$        'products', COALESCE((SELECT jsonb_agg(((to_jsonb(t) - 'cost_price') || jsonb_build_object('variants', CASE WHEN jsonb_typeof(t.variants) = 'array' THEN COALESCE((SELECT jsonb_agg(ve - 'cost_price') FROM jsonb_array_elements(t.variants) AS ve), '[]'::jsonb) ELSE t.variants END)) ORDER BY t.id) FROM public.products t), '[]'::jsonb),
        'product_images', COALESCE((SELECT jsonb_agg(to_jsonb(t) ORDER BY t.id) FROM public.product_images t), '[]'::jsonb),
        'orders', COALESCE((SELECT jsonb_agg(to_jsonb(t) ORDER BY t.id) FROM public.orders t), '[]'::jsonb),
        'order_items', COALESCE((SELECT jsonb_agg((to_jsonb(t) - 'unit_cost_snapshot') ORDER BY t.id) FROM public.order_items t), '[]'::jsonb),$new$
  );
  IF v_new = v_def THEN RAISE EXCEPTION 'Patch failed: rpc_admin_action backup_export privacy gate'; END IF;

  EXECUTE v_new;
END $$;
