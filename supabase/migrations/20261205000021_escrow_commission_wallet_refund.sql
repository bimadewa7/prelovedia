-- Migration: 20261205000021_escrow_commission_wallet_refund.sql
-- Implements full Escrow (Rekening Bersama) lifecycle:
-- 1. Tiered commission snapshot on orders (< 100k flat 3k; >= 100k 5% cap 50k)
-- 2. Admin-only payment verification (holds funds in 1101/2103)
-- 3. Automatic wallet release + platform commission journal (2103/4102) on order completion
-- 4. Admin-confirmed refund (2103/1101) for cancelled/returned paid orders
-- 5. Vendor wallet & withdrawal processing (2103/1101)

ALTER TABLE public.orders
  ADD COLUMN IF NOT EXISTS commission_type VARCHAR(20) NOT NULL DEFAULT 'percent',
  ADD COLUMN IF NOT EXISTS refunded_at TIMESTAMPTZ,
  ADD COLUMN IF NOT EXISTS refund_reference TEXT,
  ADD COLUMN IF NOT EXISTS refund_note TEXT;

UPDATE public.marketplace_config
SET
  commission_threshold = COALESCE(commission_threshold, 100000),
  commission_flat_fee = COALESCE(commission_flat_fee, 3000),
  commission_value = COALESCE(commission_value, 5.0),
  commission_cap = COALESCE(commission_cap, 50000),
  min_withdraw_amount = COALESCE(min_withdraw_amount, 20000),
  escrow_bank_name = COALESCE(NULLIF(btrim(escrow_bank_name), ''), 'Bank BCA (Escrow Prelovedia)'),
  escrow_account_number = COALESCE(NULLIF(btrim(escrow_account_number), ''), '1234567890'),
  escrow_account_holder = COALESCE(NULLIF(btrim(escrow_account_holder), ''), 'PT Prelovedia Escrow Indonesia'),
  escrow_instructions = COALESCE(NULLIF(btrim(escrow_instructions), ''), 'Transfer sesuai nominal total ke Rekening Escrow Resmi Prelovedia, lalu unggah bukti transfer. Dana aman ditahan sampai pesanan selesai.')
WHERE id = 1;

-- Trigger 1: Compute tiered commission & vendor_net_amount snapshot on order insert
CREATE OR REPLACE FUNCTION public.fn_orders_compute_escrow_commission()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public'
AS $function$
DECLARE
  v_threshold NUMERIC(14,2) := 100000;
  v_flat_fee NUMERIC(14,2) := 3000;
  v_rate NUMERIC(6,2) := 5.0;
  v_cap NUMERIC(14,2) := 50000;
  v_sub NUMERIC(14,2);
  v_tot NUMERIC(14,2);
  v_comm NUMERIC(14,2);
BEGIN
  SELECT
    COALESCE(commission_threshold, 100000),
    COALESCE(commission_flat_fee, 3000),
    COALESCE(commission_value, 5.0),
    COALESCE(commission_cap, 50000)
  INTO v_threshold, v_flat_fee, v_rate, v_cap
  FROM public.marketplace_config
  WHERE id = 1
  LIMIT 1;

  v_sub := GREATEST(0, COALESCE(NEW.subtotal, 0));
  v_tot := GREATEST(v_sub, COALESCE(NEW.total, v_sub));

  IF v_sub < v_threshold THEN
    NEW.commission_type := 'flat';
    v_comm := LEAST(v_flat_fee, v_sub);
  ELSE
    NEW.commission_type := 'percent';
    v_comm := LEAST(ROUND(v_sub * (v_rate / 100.0)), v_cap);
  END IF;

  NEW.commission_rate_snapshot := v_rate;
  NEW.commission_amount := v_comm;
  NEW.vendor_net_amount := GREATEST(0, v_tot - v_comm);
  NEW.escrow_status := COALESCE(NULLIF(btrim(NEW.escrow_status), ''), 'unpaid');
  RETURN NEW;
END;
$function$;

DROP TRIGGER IF EXISTS trg_orders_compute_escrow_commission ON public.orders;
CREATE TRIGGER trg_orders_compute_escrow_commission
  BEFORE INSERT ON public.orders
  FOR EACH ROW
  EXECUTE FUNCTION public.fn_orders_compute_escrow_commission();

-- Trigger 2: Release escrow to vendor wallet & post platform commission journal on order completion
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
      INSERT INTO public.notifications (user_id, title, message, type)
      VALUES (
        v_owner_uid,
        'Dana Pesanan Masuk Dompet',
        format('Pesanan #%s selesai. Dana bersih Rp %s telah masuk ke Saldo Dompet Toko dan siap dicairkan.', NEW.order_number, to_char(v_net, 'FM999G999G999')),
        'success'
      );
    END IF;
  END IF;
  RETURN NEW;
END;
$function$;

DROP TRIGGER IF EXISTS trg_orders_escrow_on_complete ON public.orders;
CREATE TRIGGER trg_orders_escrow_on_complete
  AFTER UPDATE OF order_status ON public.orders
  FOR EACH ROW
  EXECUTE FUNCTION public.fn_orders_escrow_on_complete();

-- Patch rpc_orders_action so only Admin can mark_paid (Escrow mode)
DO $$
DECLARE
  v_def TEXT;
BEGIN
  SELECT pg_get_functiondef('public.rpc_orders_action(text,text,jsonb,jsonb)'::regprocedure) INTO v_def;
  v_def := replace(
    v_def,
    'IF NOT (v_role = ''admin'' OR (v_role = ''vendor'' AND v_order.vendor_id = v_vid)) THEN',
    'IF v_role <> ''admin'' THEN'
  );
  EXECUTE v_def;
END $$;

-- Patch rpc_escrow_action: fix enum 'diterima', post escrow hold journal, add admin_confirm_refund
DO $$
DECLARE
  v_def TEXT;
BEGIN
  SELECT pg_get_functiondef('public.rpc_escrow_action(text,text,jsonb)'::regprocedure) INTO v_def;

  v_def := replace(
    v_def,
    'SET payment_status = ''terverifikasi'',
          order_status = CASE WHEN order_status::text IN (''menunggu_pembayaran'', ''menunggu_verifikasi'') THEN ''diproses''::public.order_status_type ELSE order_status END,',
    'SET payment_status = ''diterima''::public.payment_status_type,
          order_status = CASE WHEN order_status::text IN (''menunggu_pembayaran'', ''menunggu_konfirmasi'', ''menunggu_verifikasi'') THEN ''diproses''::public.order_status_type ELSE order_status END,'
  );

  v_def := replace(
    v_def,
    'SET status = ''terverifikasi'', reviewed_by = v_uid',
    'SET status = ''diterima''::public.payment_status_type, reviewed_by = v_uid'
  );

  v_def := replace(
    v_def,
    'PERFORM public.auto_post_order_sale_journal(v_order.id, v_uid);',
    'IF NOT EXISTS (SELECT 1 FROM public.platform_journal_entries WHERE source_type = ''escrow_hold'' AND reference_code = v_order.order_number) THEN
        PERFORM public.internal_post_platform_journal(
          ''ESC-'' || v_order.order_number,
          ''Penerimaan Dana Escrow Pesanan #'' || v_order.order_number,
          ''escrow_hold'',
          v_order.order_number,
          ''1101'',
          ''2103'',
          v_order.total,
          v_uid
        );
      END IF;'
  );

  IF position('admin_confirm_refund' IN v_def) = 0 THEN
    v_def := replace(
      v_def,
      'IF p_action = ''admin_list_withdrawals'' THEN',
      'IF p_action = ''admin_confirm_refund'' THEN
    IF v_role <> ''admin'' THEN
      RETURN jsonb_build_object(''success'', false, ''message'', ''Akses khusus Admin.'');
    END IF;
    SELECT * INTO v_order FROM public.orders WHERE id = (p_payload->>''order_id'')::bigint FOR UPDATE;
    IF NOT FOUND THEN
      RETURN jsonb_build_object(''success'', false, ''message'', ''Pesanan tidak ditemukan.'');
    END IF;
    IF COALESCE(v_order.escrow_status, '''') <> ''held'' THEN
      RETURN jsonb_build_object(''success'', false, ''message'', ''Pesanan ini tidak memiliki dana Escrow yang sedang ditahan.'');
    END IF;
    IF v_order.order_status::text NOT IN (''dibatalkan'', ''retur'') THEN
      RETURN jsonb_build_object(''success'', false, ''message'', ''Refund hanya dapat dikonfirmasi untuk pesanan berstatus dibatalkan atau retur.'');
    END IF;

    UPDATE public.orders
    SET
      escrow_status = ''refunded'',
      refunded_at = now(),
      refund_reference = btrim(COALESCE(p_payload->>''refund_reference'', '''')),
      refund_note = btrim(COALESCE(p_payload->>''refund_note'', ''Refund disetujui Admin Escrow'')),
      updated_at = now()
    WHERE id = v_order.id;

    IF NOT EXISTS (SELECT 1 FROM public.platform_journal_entries WHERE source_type = ''escrow_refund'' AND reference_code = v_order.order_number) THEN
      PERFORM public.internal_post_platform_journal(
        ''REF-'' || v_order.order_number,
        ''Pengembalian Dana (Refund) Pesanan #'' || v_order.order_number,
        ''escrow_refund'',
        v_order.order_number,
        ''2103'',
        ''1101'',
        v_order.total,
        v_uid
      );
    END IF;

    INSERT INTO public.notifications (user_id, title, message, type)
    VALUES (
      v_order.buyer_user_id,
      ''Refund Pesanan Diproses'',
      format(''Pengembalian dana untuk pesanan #%s sebesar Rp %s telah dikonfirmasi oleh Admin Prelovedia.'', v_order.order_number, to_char(v_order.total, ''FM999G999G999'')),
      ''info''
    );

    RETURN jsonb_build_object(''success'', true, ''message'', ''Refund pembeli berhasil dikonfirmasi dan dicatat di Mini ERP Admin.'');
  END IF;

  IF p_action = ''admin_list_withdrawals'' THEN'
    );
  END IF;

  EXECUTE v_def;
END $$;
