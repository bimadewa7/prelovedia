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
    IF length(v_new_pwd) < 8 THEN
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
    AND action_type = 'login';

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
    v_ret_days := LEAST(14, GREATEST(1, COALESCE(NULLIF(p_payload->>'return_window_days', '')::int, 2)));
    v_auto_days := LEAST(30, GREATEST(v_ret_days, COALESCE(NULLIF(p_payload->>'auto_complete_days', '')::int, v_ret_days)));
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
        'products', COALESCE((SELECT jsonb_agg(((to_jsonb(t) - 'cost_price') || jsonb_build_object('variants', CASE WHEN jsonb_typeof(t.variants) = 'array' THEN COALESCE((SELECT jsonb_agg(ve - 'cost_price') FROM jsonb_array_elements(t.variants) AS ve), '[]'::jsonb) ELSE t.variants END)) ORDER BY t.id) FROM public.products t), '[]'::jsonb),
        'product_images', COALESCE((SELECT jsonb_agg(to_jsonb(t) ORDER BY t.id) FROM public.product_images t), '[]'::jsonb),
        'orders', COALESCE((SELECT jsonb_agg(to_jsonb(t) ORDER BY t.id) FROM public.orders t), '[]'::jsonb),
        'order_items', COALESCE((SELECT jsonb_agg((to_jsonb(t) - 'unit_cost_snapshot') ORDER BY t.id) FROM public.order_items t), '[]'::jsonb),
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
        'email_outbox', COALESCE((SELECT jsonb_agg((to_jsonb(t) - 'html_body') ORDER BY t.id DESC) FROM (SELECT * FROM public.email_outbox ORDER BY id DESC LIMIT 500) t), '[]'::jsonb),
        'admin_audit_logs', COALESCE((SELECT jsonb_agg(to_jsonb(t) ORDER BY t.id DESC) FROM (SELECT * FROM public.admin_audit_logs ORDER BY id DESC LIMIT 500) t), '[]'::jsonb)
      ),
      'dr_note', 'Snapshot operasional & audit (tanpa pembukuan privat UMKM dan kredensial). Untuk DR penuh gunakan backup terenkripsi pg_dump.'
    );
  END IF;

  RAISE EXCEPTION 'Aksi admin tidak dikenal: %', p_action;
END;
$function$;
