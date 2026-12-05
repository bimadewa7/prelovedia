-- ============================================================================
-- Migration 025: P1 Email Outbox Observability & Complete Backup Export
-- ============================================================================

CREATE TABLE IF NOT EXISTS public.email_outbox (
  id BIGSERIAL PRIMARY KEY,
  notification_id BIGINT,
  recipient_email TEXT NOT NULL,
  subject TEXT NOT NULL,
  email_type TEXT NOT NULL DEFAULT 'notification',
  status TEXT NOT NULL DEFAULT 'queued',
  pg_net_request_id BIGINT,
  last_error TEXT,
  created_at TIMESTAMPTZ NOT NULL DEFAULT now()
);

ALTER TABLE public.email_outbox ENABLE ROW LEVEL SECURITY;

CREATE OR REPLACE FUNCTION public.fn_dispatch_notification_email()
 RETURNS trigger
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public', 'extensions', 'net'
AS $function$
DECLARE
  v_webhook_url TEXT;
  v_webhook_secret TEXT;
  v_email TEXT;
  v_name TEXT;
  v_role TEXT;
  v_badge_color TEXT := '#2563EB';
  v_badge_label TEXT := 'INFO';
  v_html TEXT;
  v_subject TEXT;
  v_req_id BIGINT;
BEGIN
  SELECT btrim(COALESCE(value, '')) INTO v_webhook_url FROM public.private_system_secrets WHERE key = 'gas_otp_webhook_url';
  SELECT btrim(COALESCE(value, '')) INTO v_webhook_secret FROM public.private_system_secrets WHERE key = 'gas_otp_webhook_secret';

  IF COALESCE(v_webhook_url, '') = '' THEN
    RETURN NEW;
  END IF;

  SELECT lower(btrim(COALESCE(email, ''))), COALESCE(name, 'Pengguna Prelovedia'), COALESCE(role::text, 'buyer')
  INTO v_email, v_name, v_role
  FROM public.users
  WHERE id = NEW.user_id AND deleted_at IS NULL
  LIMIT 1;

  IF COALESCE(v_email, '') = '' OR v_email NOT LIKE '%@%'
     OR v_email LIKE '%.test' OR v_email LIKE '%@example.%' OR v_email LIKE '%@localhost' THEN
    RETURN NEW;
  END IF;

  IF NEW.type ILIKE '%warn%' OR NEW.type ILIKE '%low_stock%' OR NEW.type ILIKE '%reject%' OR NEW.type ILIKE '%refund%' OR NEW.type ILIKE '%suspend%' THEN
    v_badge_color := '#D97706';
    v_badge_label := 'PERHATIAN';
  ELSIF NEW.type ILIKE '%paid%' OR NEW.type ILIKE '%release%' OR NEW.type ILIKE '%approv%' OR NEW.type ILIKE '%complet%' OR NEW.type ILIKE '%welcome%' THEN
    v_badge_color := '#059669';
    v_badge_label := 'BERHASIL';
  END IF;

  v_subject := '[Prelovedia] ' || COALESCE(NEW.title, 'Notifikasi');
  v_html :=
    '<div style="font-family:Arial,Helvetica,sans-serif;max-width:560px;margin:0 auto;padding:24px;background:#F8FAFC;color:#0F172A;">'
    || '<div style="background:#FFFFFF;border:1px solid #E2E8F0;border-radius:16px;padding:24px;">'
    || '<div style="display:inline-block;background:' || v_badge_color || ';color:#FFFFFF;font-size:11px;font-weight:700;padding:4px 10px;border-radius:999px;letter-spacing:0.04em;margin-bottom:12px;">' || v_badge_label || '</div>'
    || '<h2 style="margin:0 0 8px;font-size:18px;color:#0F172A;">' || replace(replace(COALESCE(NEW.title, 'Notifikasi Prelovedia'), '<', '&lt;'), '>', '&gt;') || '</h2>'
    || '<p style="margin:0 0 14px;font-size:13px;color:#64748B;">Halo <strong>' || replace(replace(v_name, '<', '&lt;'), '>', '&gt;') || '</strong>,</p>'
    || '<div style="background:#F8FAFC;border:1px solid #E2E8F0;border-radius:12px;padding:14px 16px;font-size:14px;line-height:1.6;color:#1E293B;margin-bottom:16px;">'
    || replace(replace(COALESCE(NEW.body, ''), '<', '&lt;'), '>', '&gt;')
    || '</div>'
    || '<p style="margin:0;font-size:12px;color:#64748B;">Email ini dikirim otomatis oleh sistem Prelovedia. Silakan buka dashboard Prelovedia untuk menindaklanjuti.</p>'
    || '</div></div>';

  BEGIN
    SELECT net.http_post(
      url := v_webhook_url,
      body := jsonb_build_object(
        'secret', COALESCE(v_webhook_secret, ''),
        'to', v_email,
        'subject', v_subject,
        'html', v_html
      ),
      headers := '{"Content-Type": "application/json"}'::jsonb
    ) INTO v_req_id;

    INSERT INTO public.email_outbox (notification_id, recipient_email, subject, email_type, status, pg_net_request_id)
    VALUES (NEW.id, v_email, v_subject, COALESCE(NEW.type, 'notification'), 'queued', v_req_id);
  EXCEPTION WHEN OTHERS THEN
    INSERT INTO public.email_outbox (notification_id, recipient_email, subject, email_type, status, last_error)
    VALUES (NEW.id, v_email, v_subject, COALESCE(NEW.type, 'notification'), 'failed', SQLERRM);
  END;

  RETURN NEW;
END;
$function$;

REVOKE ALL ON FUNCTION public.fn_dispatch_notification_email() FROM PUBLIC, anon, authenticated;

CREATE OR REPLACE FUNCTION public.rpc_admin_action(p_action text, p_token text DEFAULT NULL::text, p_payload jsonb DEFAULT '{}'::jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public', 'extensions'
AS $function$
DECLARE
  v_session JSONB;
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
  v_vid BIGINT;
  v_target_uid BIGINT;
  v_target_user RECORD;
  v_status TEXT;
  v_reason TEXT;
  v_new_pwd TEXT;
  v_auto_days INT;
  v_ret_days INT;
  v_img_url TEXT;
  v_wurl TEXT;
  v_wsec TEXT;
  v_tmode TEXT;
  v_tlimit INT;
BEGIN
  v_session := public.get_session_user(p_token);
  v_role := v_session->>'role';

  IF v_session IS NULL OR v_role <> 'admin' THEN
    RAISE EXCEPTION 'Akses ditolak.';
  END IF;

  IF p_action = 'overview' THEN
    SELECT COUNT(*)::int INTO v_buyers FROM public.users WHERE role = 'buyer' AND deleted_at IS NULL;
    SELECT COUNT(*)::int INTO v_vendors FROM public.vendors v JOIN public.users u ON u.id = v.owner_user_id WHERE u.deleted_at IS NULL;
    SELECT COUNT(*)::int INTO v_prods FROM public.products WHERE status = 'aktif' AND is_active = true;
    SELECT COUNT(*)::int INTO v_orders FROM public.orders;
    SELECT COALESCE(SUM(subtotal), 0), COALESCE(SUM(commission_amount), 0)
    INTO v_gmv, v_comm
    FROM public.orders WHERE payment_status = 'diterima' AND order_status <> 'dibatalkan';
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

    UPDATE public.vendors
    SET
      is_featured = CASE WHEN p_payload ? 'is_featured' THEN COALESCE((p_payload->>'is_featured')::boolean, is_featured) ELSE is_featured END,
      featured_order = CASE WHEN p_payload ? 'featured_order' THEN GREATEST(0, COALESCE(NULLIF(p_payload->>'featured_order', '')::int, featured_order)) ELSE featured_order END,
      cover_image_url = CASE WHEN p_payload ? 'cover_image_url' THEN COALESCE(btrim(p_payload->>'cover_image_url'), '') ELSE cover_image_url END,
      updated_at = now()
    WHERE id = v_vid;

    IF NOT FOUND THEN
      RAISE EXCEPTION 'Toko tidak ditemukan.';
    END IF;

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

    UPDATE public.auth_rate_limits
    SET attempt_count = 0, locked_until = NULL, updated_at = now()
    WHERE identifier = lower(v_target_user.email);

    RETURN jsonb_build_object(
      'success', true,
      'message', format('Kata sandi akun "%s" berhasil diatur ulang dan seluruh sesi lama telah diputus.', v_target_user.name)
    );
  END IF;

  IF p_action = 'update_vendor_status' THEN
    v_vid := COALESCE(NULLIF(p_payload->>'vendor_id', '')::bigint, 0);
    v_status := lower(btrim(COALESCE(p_payload->>'status', 'aktif')));
    UPDATE public.vendors
    SET status = v_status::public.vendor_status, updated_at = now()
    WHERE id = v_vid;
    RETURN jsonb_build_object('success', true, 'message', 'Status toko diubah menjadi ' || v_status || '.');
  END IF;

  IF p_action = 'update_commission' THEN
    UPDATE public.marketplace_config
    SET commission_value = COALESCE(NULLIF(p_payload->>'commission_value', '')::numeric, 5.0), updated_at = now()
    WHERE id = 1;
    RETURN jsonb_build_object('success', true, 'message', 'Tarif komisi diubah menjadi ' || (p_payload->>'commission_value') || '%.');
  END IF;

  IF p_action = 'update_order_rules' THEN
    v_auto_days := GREATEST(1, COALESCE(NULLIF(p_payload->>'auto_complete_days', '')::int, 2));
    v_ret_days := GREATEST(1, COALESCE(NULLIF(p_payload->>'return_window_days', '')::int, 2));
    UPDATE public.marketplace_config
    SET auto_complete_days = v_auto_days, return_window_days = v_ret_days, updated_at = now()
    WHERE id = 1;

    RETURN jsonb_build_object(
      'success', true,
      'message', 'Kebijakan pesanan berhasil disimpan: Otomatis selesai dalam ' || v_auto_days || ' hari, masa garansi retur ' || v_ret_days || ' hari.',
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
    UPDATE public.marketplace_config
    SET login_showcase_image = v_img_url, updated_at = now()
    WHERE id = 1;
    RETURN jsonb_build_object(
      'success', true,
      'message', 'Foto showcase halaman login berhasil diperbarui.',
      'login_showcase_image', v_img_url
    );
  END IF;

  IF p_action = 'backup_export' THEN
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
        'accounts', COALESCE((SELECT jsonb_agg(to_jsonb(t) ORDER BY t.id) FROM public.accounts t), '[]'::jsonb),
        'journal_entries', COALESCE((SELECT jsonb_agg(to_jsonb(t) ORDER BY t.id) FROM public.journal_entries t), '[]'::jsonb),
        'journal_lines', COALESCE((SELECT jsonb_agg(to_jsonb(t) ORDER BY t.id) FROM public.journal_lines t), '[]'::jsonb),
        'reviews', COALESCE((SELECT jsonb_agg(to_jsonb(t) ORDER BY t.id) FROM public.reviews t), '[]'::jsonb),
        'banners', COALESCE((SELECT jsonb_agg(to_jsonb(t) ORDER BY t.id) FROM public.banners t), '[]'::jsonb),
        'vendor_withdrawals', COALESCE((SELECT jsonb_agg(to_jsonb(t) ORDER BY t.id) FROM public.vendor_withdrawals t), '[]'::jsonb),
        'platform_accounts', COALESCE((SELECT jsonb_agg(to_jsonb(t) ORDER BY t.id) FROM public.platform_accounts t), '[]'::jsonb),
        'platform_journal_entries', COALESCE((SELECT jsonb_agg(to_jsonb(t) ORDER BY t.id) FROM public.platform_journal_entries t), '[]'::jsonb),
        'platform_journal_lines', COALESCE((SELECT jsonb_agg(to_jsonb(t) ORDER BY t.id) FROM public.platform_journal_lines t), '[]'::jsonb),
        'favorites', COALESCE((SELECT jsonb_agg(to_jsonb(t) ORDER BY t.id) FROM public.favorites t), '[]'::jsonb),
        'notifications', COALESCE((SELECT jsonb_agg(to_jsonb(t) ORDER BY t.id) FROM public.notifications t), '[]'::jsonb)
      )
    );
  END IF;

  RAISE EXCEPTION 'Aksi admin tidak dikenal: %', p_action;
END;
$function$;

GRANT EXECUTE ON FUNCTION public.rpc_admin_action(TEXT, TEXT, JSONB) TO anon, authenticated;