-- Migration: 20261205000020_product_low_stock_alert_toggle.sql
-- Adds per-product low_stock_alert (ON/OFF) toggle defaulting to false (preloved-friendly).

ALTER TABLE public.products
  ADD COLUMN IF NOT EXISTS low_stock_alert BOOLEAN NOT NULL DEFAULT false;

DO $$
DECLARE
  v_def TEXT;
BEGIN
  -- 1. Patch rpc_catalog_action (products:save UPDATE/INSERT + products:detail)
  SELECT pg_get_functiondef('public.rpc_catalog_action(text,text,jsonb,jsonb)'::regprocedure) INTO v_def;

  v_def := replace(
    v_def,
    'has_variants = COALESCE((p_payload->>''has_variants'')::boolean, false),',
    'has_variants = COALESCE((p_payload->>''has_variants'')::boolean, false),
        low_stock_alert = CASE WHEN p_payload ? ''low_stock_alert'' THEN COALESCE((p_payload->>''low_stock_alert'')::boolean, false) ELSE low_stock_alert END,'
  );

  v_def := replace(
    v_def,
    'INSERT INTO public.products (vendor_id, name, category, condition_desc, price, cost_price, stock_quantity, status, description, has_variants, variant_name, variants)',
    'INSERT INTO public.products (vendor_id, name, category, condition_desc, price, cost_price, stock_quantity, status, description, has_variants, variant_name, variants, low_stock_alert)'
  );

  v_def := replace(
    v_def,
    'COALESCE((p_payload->>''has_variants'')::boolean, false),
        COALESCE(p_payload->>''variant_name'', ''''),
        COALESCE(p_payload->''variants'', ''[]''::jsonb)',
    'COALESCE((p_payload->>''has_variants'')::boolean, false),
        COALESCE(p_payload->>''variant_name'', ''''),
        COALESCE(p_payload->''variants'', ''[]''::jsonb),
        COALESCE((p_payload->>''low_stock_alert'')::boolean, false)'
  );

  v_def := replace(
    v_def,
    '''has_variants'', p.has_variants,',
    '''has_variants'', p.has_variants,
        ''low_stock_alert'', COALESCE(p.low_stock_alert, false),'
  );

  EXECUTE v_def;

  -- 2. Patch rpc_vendor_inventory_action (include low_stock_alert in stocks payload)
  SELECT pg_get_functiondef('public.rpc_vendor_inventory_action(text,text,jsonb,jsonb)'::regprocedure) INTO v_def;

  v_def := replace(
    v_def,
    '''stock_quantity'', p.stock_quantity,',
    '''stock_quantity'', p.stock_quantity,
      ''low_stock_alert'', COALESCE(p.low_stock_alert, false),'
  );

  EXECUTE v_def;
END $$;
