-- Migration: 20261205000022_escrow_wa_qris_and_withdraw_proof.sql
-- Adds Escrow Admin WhatsApp number, Vendor Bank/E-Wallet/QRIS payout fields,
-- and Admin withdraw transfer proof URL support.

ALTER TABLE public.marketplace_config
  ADD COLUMN IF NOT EXISTS escrow_admin_whatsapp VARCHAR(30) DEFAULT '6281234567890';

UPDATE public.marketplace_config
SET escrow_admin_whatsapp = COALESCE(NULLIF(btrim(escrow_admin_whatsapp), ''), '6281234567890')
WHERE id = 1;

ALTER TABLE public.vendors
  ADD COLUMN IF NOT EXISTS payout_method_type VARCHAR(20) NOT NULL DEFAULT 'bank',
  ADD COLUMN IF NOT EXISTS payout_qris_url TEXT;

ALTER TABLE public.vendor_withdrawals
  ADD COLUMN IF NOT EXISTS payout_method_type VARCHAR(20) NOT NULL DEFAULT 'bank',
  ADD COLUMN IF NOT EXISTS qris_image_url TEXT,
  ADD COLUMN IF NOT EXISTS transfer_proof_url TEXT;

DO $$
DECLARE
  v_def TEXT;
BEGIN
  SELECT pg_get_functiondef('public.rpc_escrow_action(text,text,jsonb)'::regprocedure) INTO v_def;

  -- 1. get_platform_settings: add escrow_admin_whatsapp
  v_def := replace(
    v_def,
    '''escrow_instructions'', COALESCE(v_cfg.escrow_instructions, '''')',
    '''escrow_instructions'', COALESCE(v_cfg.escrow_instructions, ''''),
        ''escrow_admin_whatsapp'', COALESCE(v_cfg.escrow_admin_whatsapp, ''6281234567890'')'
  );

  -- 2. admin_update_platform_settings: save escrow_admin_whatsapp
  v_def := replace(
    v_def,
    'escrow_instructions = COALESCE(NULLIF(btrim(p_payload->>''escrow_instructions''), ''''), escrow_instructions),',
    'escrow_instructions = COALESCE(NULLIF(btrim(p_payload->>''escrow_instructions''), ''''), escrow_instructions),
        escrow_admin_whatsapp = COALESCE(NULLIF(btrim(p_payload->>''escrow_admin_whatsapp''), ''''), escrow_admin_whatsapp),'
  );

  -- 3. vendor_get_wallet: add payout_method_type & payout_qris_url to wallet + withdrawals
  v_def := replace(
    v_def,
    '''payout_account_holder'', COALESCE(v_vendor.payout_account_holder, '''')',
    '''payout_method_type'', COALESCE(v_vendor.payout_method_type, ''bank''),
        ''payout_qris_url'', COALESCE(v_vendor.payout_qris_url, ''''),
        ''payout_account_holder'', COALESCE(v_vendor.payout_account_holder, '''')'
  );

  v_def := replace(
    v_def,
    '''transfer_ref'', COALESCE(w.transfer_ref, ''''),',
    '''payout_method_type'', COALESCE(w.payout_method_type, ''bank''),
          ''qris_image_url'', COALESCE(w.qris_image_url, ''''),
          ''transfer_proof_url'', COALESCE(w.transfer_proof_url, ''''),
          ''transfer_ref'', COALESCE(w.transfer_ref, ''''),'
  );

  -- 4. vendor_save_payout_account: support bank / ewallet / qris
  v_def := replace(
    v_def,
    'UPDATE public.vendors
    SET payout_bank_name = btrim(COALESCE(p_payload->>''bank_name'', '''')),
        payout_account_number = btrim(COALESCE(p_payload->>''account_number'', '''')),
        payout_account_holder = btrim(COALESCE(p_payload->>''account_holder'', '''')),
        updated_at = now()
    WHERE id = v_vendor_id;',
    'UPDATE public.vendors
    SET payout_method_type = COALESCE(NULLIF(lower(btrim(p_payload->>''payout_method_type'')), ''''), ''bank''),
        payout_bank_name = btrim(COALESCE(p_payload->>''bank_name'', '''')),
        payout_account_number = btrim(COALESCE(p_payload->>''account_number'', '''')),
        payout_account_holder = btrim(COALESCE(p_payload->>''account_holder'', '''')),
        payout_qris_url = CASE
          WHEN p_payload ? ''qris_image_url'' THEN NULLIF(btrim(COALESCE(p_payload->>''qris_image_url'', '''')), '''')
          ELSE payout_qris_url
        END,
        updated_at = now()
    WHERE id = v_vendor_id;'
  );

  -- 5. vendor_request_withdraw: validate mandatory Bank/E-Wallet OR QRIS & store snapshot
  v_def := replace(
    v_def,
    'IF btrim(COALESCE(v_vendor.payout_bank_name, '''')) = '''' OR btrim(COALESCE(v_vendor.payout_account_number, '''')) = '''' THEN
      RETURN jsonb_build_object(''success'', false, ''message'', ''Lengkapi rekening bank pencairan terlebih dahulu.'');
    END IF;

    UPDATE public.vendors SET wallet_balance = wallet_balance - v_amt, updated_at = now() WHERE id = v_vendor_id;
    INSERT INTO public.vendor_withdrawals (vendor_id, amount, bank_name, account_number, account_holder, status)
    VALUES (v_vendor_id, v_amt, v_vendor.payout_bank_name, v_vendor.payout_account_number, v_vendor.payout_account_holder, ''pending'')',
    'IF COALESCE(v_vendor.payout_method_type, ''bank'') = ''qris'' THEN
      IF btrim(COALESCE(v_vendor.payout_qris_url, '''')) = '''' OR btrim(COALESCE(v_vendor.payout_account_holder, '''')) = '''' THEN
        RETURN jsonb_build_object(''success'', false, ''message'', ''Lengkapi gambar QRIS dan nama pemilik terlebih dahulu.'');
      END IF;
    ELSE
      IF btrim(COALESCE(v_vendor.payout_bank_name, '''')) = '''' OR btrim(COALESCE(v_vendor.payout_account_number, '''')) = '''' OR btrim(COALESCE(v_vendor.payout_account_holder, '''')) = '''' THEN
        RETURN jsonb_build_object(''success'', false, ''message'', ''Lengkapi rekening bank / e-wallet pencairan terlebih dahulu.'');
      END IF;
    END IF;

    UPDATE public.vendors SET wallet_balance = wallet_balance - v_amt, updated_at = now() WHERE id = v_vendor_id;
    INSERT INTO public.vendor_withdrawals (
      vendor_id, amount, payout_method_type, bank_name, account_number, account_holder, qris_image_url, status
    )
    VALUES (
      v_vendor_id,
      v_amt,
      COALESCE(v_vendor.payout_method_type, ''bank''),
      CASE WHEN COALESCE(v_vendor.payout_method_type, ''bank'') = ''qris'' THEN COALESCE(NULLIF(btrim(v_vendor.payout_bank_name), ''''), ''QRIS'') ELSE v_vendor.payout_bank_name END,
      CASE WHEN COALESCE(v_vendor.payout_method_type, ''bank'') = ''qris'' THEN COALESCE(NULLIF(btrim(v_vendor.payout_account_number), ''''), ''-'') ELSE v_vendor.payout_account_number END,
      v_vendor.payout_account_holder,
      v_vendor.payout_qris_url,
      ''pending''
    )'
  );

  -- 6. admin_list_withdrawals: add vendor_whatsapp, payout_method_type, qris_image_url, transfer_proof_url
  v_def := replace(
    v_def,
    '''owner_name'', u.name,',
    '''owner_name'', u.name, ''vendor_whatsapp'', COALESCE(v.whatsapp_number, ''''),
          ''payout_method_type'', COALESCE(w.payout_method_type, ''bank''),
          ''qris_image_url'', COALESCE(w.qris_image_url, ''''),
          ''transfer_proof_url'', COALESCE(w.transfer_proof_url, ''''),'
  );

  -- 7. admin_process_withdraw: save transfer_proof_url
  v_def := replace(
    v_def,
    'SET status = ''paid'', transfer_ref = btrim(COALESCE(p_payload->>''transfer_ref'', '''')),',
    'SET status = ''paid'', transfer_ref = btrim(COALESCE(p_payload->>''transfer_ref'', '''')),
          transfer_proof_url = NULLIF(btrim(COALESCE(p_payload->>''transfer_proof_url'', '''')), ''''),'
  );

  EXECUTE v_def;
END $$;
