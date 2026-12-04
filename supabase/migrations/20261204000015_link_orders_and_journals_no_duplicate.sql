-- Migration 015: Link Orders & Journal Entries + Prevent Duplicate Sale Journals per Order
CREATE UNIQUE INDEX IF NOT EXISTS uq_journal_order_sale_ref
ON public.journal_entries (vendor_id, upper(btrim(order_reference_number)))
WHERE order_reference_number IS NOT NULL
  AND status = 'posted'
  AND description NOT ILIKE 'Pembalikan%'
  AND description NOT ILIKE 'Pengakuan HPP%';

CREATE OR REPLACE FUNCTION public.trg_fn_journal_prevent_duplicate_order()
RETURNS TRIGGER
LANGUAGE plpgsql
SET search_path = public, extensions
AS $$
DECLARE
  v_norm_ref TEXT;
  v_existing_entry TEXT;
BEGIN
  IF NEW.order_reference_number IS NOT NULL AND btrim(NEW.order_reference_number) <> '' THEN
    v_norm_ref := upper(btrim(regexp_replace(NEW.order_reference_number, '^#+', '')));
    NEW.order_reference_number := v_norm_ref;

    IF NOT EXISTS (
      SELECT 1 FROM public.orders o
      WHERE o.vendor_id = NEW.vendor_id
        AND upper(btrim(o.order_number)) = v_norm_ref
    ) THEN
      RAISE EXCEPTION 'Referensi pesanan #% tidak ditemukan pada toko Anda.', v_norm_ref;
    END IF;

    IF COALESCE(NEW.status::text, 'posted') = 'posted'
       AND COALESCE(NEW.description, '') NOT ILIKE 'Pembalikan%'
       AND COALESCE(NEW.description, '') NOT ILIKE 'Pengakuan HPP%' THEN
      SELECT j.entry_number INTO v_existing_entry
      FROM public.journal_entries j
      WHERE j.vendor_id = NEW.vendor_id
        AND upper(btrim(j.order_reference_number)) = v_norm_ref
        AND j.status = 'posted'
        AND COALESCE(j.description, '') NOT ILIKE 'Pembalikan%'
        AND COALESCE(j.description, '') NOT ILIKE 'Pengakuan HPP%'
      LIMIT 1;

      IF FOUND THEN
        RAISE EXCEPTION 'Pesanan #% sudah tercatat pada jurnal #%. Pencatatan ganda tidak diperbolehkan.', v_norm_ref, v_existing_entry;
      END IF;
    END IF;
  ELSE
    NEW.order_reference_number := NULL;
  END IF;

  RETURN NEW;
END;
$$;

CREATE OR REPLACE TRIGGER trg_journal_entries_prevent_duplicate_order
BEFORE INSERT ON public.journal_entries
FOR EACH ROW
EXECUTE FUNCTION public.trg_fn_journal_prevent_duplicate_order();
