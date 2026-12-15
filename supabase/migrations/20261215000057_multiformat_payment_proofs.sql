-- Allow multi-format payment/return/withdraw proofs (JPG, PNG, WEBP, GIF, BMP, AVIF, PDF)
-- and align rpc_orders_action / rpc_escrow_action URL regex validation with private-media.

UPDATE storage.buckets
SET allowed_mime_types = ARRAY[
  'image/jpeg',
  'image/png',
  'image/webp',
  'image/gif',
  'image/bmp',
  'image/avif',
  'application/pdf'
]
WHERE id = 'payment-proofs';

DO $$
DECLARE
  v_def TEXT;
BEGIN
  v_def := pg_get_functiondef('public.rpc_orders_action(text,text,jsonb,jsonb)'::regprocedure);
  IF position('\.(jpg|jpeg|png|webp|gif|bmp|avif|pdf)$' IN v_def) = 0 THEN
    ASSERT position('\.(jpg|jpeg|png|webp|gif)$' IN v_def) > 0, 'Target image regex missing in rpc_orders_action';
    v_def := replace(v_def, '\.(jpg|jpeg|png|webp|gif)$', '\.(jpg|jpeg|png|webp|gif|bmp|avif|pdf)$');
    v_def := replace(
      v_def,
      'Foto bukti retur wajib diunggah melalui layanan resmi Prelovedia (JPG, PNG, WEBP, atau GIF maks. 5 MB).',
      'Bukti retur wajib diunggah melalui layanan resmi Prelovedia (JPG, PNG, WEBP, GIF, BMP, AVIF, atau PDF maks. 5 MB).'
    );
    v_def := replace(
      v_def,
      'Bukti pembayaran wajib diunggah melalui layanan resmi Prelovedia (JPG, PNG, WEBP, atau GIF maks. 5 MB).',
      'Bukti pembayaran wajib diunggah melalui layanan resmi Prelovedia (JPG, PNG, WEBP, GIF, BMP, AVIF, atau PDF maks. 5 MB).'
    );
    EXECUTE v_def;
  END IF;

  v_def := pg_get_functiondef('public.rpc_escrow_action(text,text,jsonb)'::regprocedure);
  IF position('\.(jpg|jpeg|png|webp|gif|bmp|avif|pdf)$' IN v_def) = 0 THEN
    ASSERT position('\.(jpg|jpeg|png|webp|gif)$' IN v_def) > 0, 'Target image regex missing in rpc_escrow_action';
    v_def := replace(v_def, '\.(jpg|jpeg|png|webp|gif)$', '\.(jpg|jpeg|png|webp|gif|bmp|avif|pdf)$');
    EXECUTE v_def;
  END IF;
END $$;
