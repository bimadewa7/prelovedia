-- Comprehensive Business Logic, Accounting, Privacy, and Security Audit Fixes
-- Findings #1-#12 from 2026-12-14 full system audit

-- 1. Scrub legacy plaintext OTP subjects & HTML bodies from email_outbox
UPDATE public.email_outbox
SET subject = '[Prelovedia] Kode Verifikasi Pendaftaran',
    html_body = NULL,
    updated_at = now()
WHERE email_type = 'register_otp'
  AND (html_body IS NOT NULL OR subject ~ '\([0-9]{6}\)');

-- 2. Reconcile legacy seed journals so 1102 Piutang Usaha & 2102 Utang Komisi match Escrow wallet rules
DO $$
DECLARE
  v_j3_id BIGINT; v_j6_id BIGINT; v_j9_id BIGINT;
  v_1102 BIGINT; v_6101 BIGINT; v_4101 BIGINT;
BEGIN
  -- Vendor 1: JRN-202610-003 (ORD-20261001-001: total 185000, comm 9250, net 175750)
  SELECT je.id INTO v_j3_id FROM public.journal_entries je WHERE je.vendor_id = 1 AND je.entry_number = 'JRN-202610-003' LIMIT 1;
  IF v_j3_id IS NOT NULL AND EXISTS (
    SELECT 1 FROM public.journal_lines jl JOIN public.accounts a ON a.id = jl.account_id
    WHERE jl.journal_entry_id = v_j3_id AND a.code = '2102'
  ) THEN
    SELECT id INTO v_1102 FROM public.accounts WHERE vendor_id = 1 AND code = '1102' LIMIT 1;
    SELECT id INTO v_6101 FROM public.accounts WHERE vendor_id = 1 AND code = '6101' LIMIT 1;
    SELECT id INTO v_4101 FROM public.accounts WHERE vendor_id = 1 AND code = '4101' LIMIT 1;
    IF v_1102 IS NOT NULL AND v_6101 IS NOT NULL AND v_4101 IS NOT NULL THEN
      DELETE FROM public.journal_lines WHERE journal_entry_id = v_j3_id;
      INSERT INTO public.journal_lines (journal_entry_id, account_id, debit, credit) VALUES
        (v_j3_id, v_1102, 175750.00, 0),
        (v_j3_id, v_6101, 9250.00, 0),
        (v_j3_id, v_4101, 0, 185000.00);
    END IF;
  END IF;

  -- Vendor 1: JRN-202610-006 (ORD-20261006-003: total 95000, comm 4750, net 90250)
  SELECT je.id INTO v_j6_id FROM public.journal_entries je WHERE je.vendor_id = 1 AND je.entry_number = 'JRN-202610-006' LIMIT 1;
  IF v_j6_id IS NOT NULL AND EXISTS (
    SELECT 1 FROM public.journal_lines jl JOIN public.accounts a ON a.id = jl.account_id
    WHERE jl.journal_entry_id = v_j6_id AND a.code = '2102'
  ) THEN
    SELECT id INTO v_1102 FROM public.accounts WHERE vendor_id = 1 AND code = '1102' LIMIT 1;
    SELECT id INTO v_6101 FROM public.accounts WHERE vendor_id = 1 AND code = '6101' LIMIT 1;
    SELECT id INTO v_4101 FROM public.accounts WHERE vendor_id = 1 AND code = '4101' LIMIT 1;
    IF v_1102 IS NOT NULL AND v_6101 IS NOT NULL AND v_4101 IS NOT NULL THEN
      DELETE FROM public.journal_lines WHERE journal_entry_id = v_j6_id;
      INSERT INTO public.journal_lines (journal_entry_id, account_id, debit, credit) VALUES
        (v_j6_id, v_1102, 90250.00, 0),
        (v_j6_id, v_6101, 4750.00, 0),
        (v_j6_id, v_4101, 0, 95000.00);
    END IF;
  END IF;

  -- Vendor 2: JRN-202610-009 (ORD-20261007-004: total 420000, comm 21000, net 399000)
  SELECT je.id INTO v_j9_id FROM public.journal_entries je WHERE je.vendor_id = 2 AND je.entry_number = 'JRN-202610-009' LIMIT 1;
  IF v_j9_id IS NOT NULL AND EXISTS (
    SELECT 1 FROM public.journal_lines jl JOIN public.accounts a ON a.id = jl.account_id
    WHERE jl.journal_entry_id = v_j9_id AND a.code = '2102'
  ) THEN
    SELECT id INTO v_1102 FROM public.accounts WHERE vendor_id = 2 AND code = '1102' LIMIT 1;
    SELECT id INTO v_6101 FROM public.accounts WHERE vendor_id = 2 AND code = '6101' LIMIT 1;
    SELECT id INTO v_4101 FROM public.accounts WHERE vendor_id = 2 AND code = '4101' LIMIT 1;
    IF v_1102 IS NOT NULL AND v_6101 IS NOT NULL AND v_4101 IS NOT NULL THEN
      DELETE FROM public.journal_lines WHERE journal_entry_id = v_j9_id;
      INSERT INTO public.journal_lines (journal_entry_id, account_id, debit, credit) VALUES
        (v_j9_id, v_1102, 399000.00, 0),
        (v_j9_id, v_6101, 21000.00, 0),
        (v_j9_id, v_4101, 0, 420000.00);
    END IF;
  END IF;

  UPDATE public.journal_entries
  SET source_type = 'order_ref'
  WHERE entry_number IN ('JRN-202610-004', 'JRN-202610-007')
    AND source_type = 'manual';
END $$;

-- 3. Drop confirmed unused legacy functions
DROP FUNCTION IF EXISTS public.internal_release_order_escrow(bigint, bigint);
DROP FUNCTION IF EXISTS public.rpc_profile_action(text, text, jsonb);
DROP FUNCTION IF EXISTS public.trg_fn_orders_escrow_sync();
DROP FUNCTION IF EXISTS public.trg_fn_orders_tiered_commission();
DROP FUNCTION IF EXISTS public.internal_post_platform_journal(text, text, text, jsonb, bigint, date);

-- 4. Lock down internal & trigger SECURITY DEFINER functions from public/anon/authenticated execution
REVOKE ALL ON FUNCTION public.internal_build_invoice_email_html(bigint, text) FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION public.internal_send_order_receipt_email(bigint, text) FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION public.trg_orders_send_email_receipt() FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION public.trg_users_require_register_otp() FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION public.trg_validate_product_category() FROM PUBLIC, anon, authenticated;
