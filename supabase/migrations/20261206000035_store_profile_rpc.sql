-- Migration 035: Dedicated Storefront Profile & Reviews RPC (additive only)

CREATE OR REPLACE FUNCTION public.rpc_store_profile(p_vendor_id bigint)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE
  v_vendor record;
  v_reviews jsonb;
BEGIN
  IF p_vendor_id IS NULL OR p_vendor_id <= 0 THEN
    RETURN jsonb_build_object('success', false, 'error', 'ID toko tidak valid.');
  END IF;

  SELECT
    v.id,
    v.store_name,
    COALESCE(NULLIF(v.specialty, ''), 'Toko Kurasi') AS specialty,
    COALESCE(v.description, '') AS description,
    COALESCE(NULLIF(v.city, ''), 'Indonesia') AS city,
    COALESCE(v.whatsapp_number, '') AS whatsapp_number,
    COALESCE(v.cover_image_url, '') AS cover_image_url,
    v.created_at
  INTO v_vendor
  FROM public.vendors v
  WHERE v.id = p_vendor_id
    AND v.status = 'aktif'
  LIMIT 1;

  IF NOT FOUND THEN
    RETURN jsonb_build_object('success', false, 'error', 'Toko tidak ditemukan atau tidak aktif.');
  END IF;

  SELECT COALESCE(jsonb_agg(
    jsonb_build_object(
      'id', rev.id,
      'product_id', rev.product_id,
      'product_name', rev.product_name,
      'buyer_name', rev.buyer_name,
      'rating', rev.rating,
      'comment', rev.comment,
      'created_at', rev.created_at
    )
  ), '[]'::jsonb)
  INTO v_reviews
  FROM (
    SELECT
      r.id,
      r.product_id,
      pr.name AS product_name,
      COALESCE(NULLIF(u.name, ''), 'Pembeli Terverifikasi') AS buyer_name,
      r.rating,
      r.comment,
      r.created_at
    FROM public.reviews r
    JOIN public.products pr ON pr.id = r.product_id
    LEFT JOIN public.users u ON u.id = r.buyer_user_id
    WHERE pr.vendor_id = v_vendor.id
      AND r.moderation_status = 'disetujui'
    ORDER BY r.created_at DESC, r.id DESC
    LIMIT 12
  ) rev;

  RETURN jsonb_build_object(
    'success', true,
    'vendor', jsonb_build_object(
      'id', v_vendor.id,
      'store_name', v_vendor.store_name,
      'specialty', v_vendor.specialty,
      'description', v_vendor.description,
      'city', v_vendor.city,
      'whatsapp_number', v_vendor.whatsapp_number,
      'cover_image_url', v_vendor.cover_image_url,
      'created_at', v_vendor.created_at,
      'product_count', (
        SELECT COUNT(*)::int
        FROM public.products pr
        WHERE pr.vendor_id = v_vendor.id
          AND pr.is_active = true
          AND pr.status = 'aktif'
      ),
      'sold_count', COALESCE((
        SELECT SUM(oi.quantity)::int
        FROM public.order_items oi
        JOIN public.orders o ON o.id = oi.order_id
        JOIN public.products pr ON pr.id = oi.product_id
        WHERE pr.vendor_id = v_vendor.id
          AND o.order_status = 'selesai'
      ), 0),
      'avg_rating', COALESCE((
        SELECT ROUND(AVG(r.rating), 2)::float8
        FROM public.reviews r
        JOIN public.products pr ON pr.id = r.product_id
        WHERE pr.vendor_id = v_vendor.id
          AND r.moderation_status = 'disetujui'
      ), 0),
      'review_count', COALESCE((
        SELECT COUNT(*)::int
        FROM public.reviews r
        JOIN public.products pr ON pr.id = r.product_id
        WHERE pr.vendor_id = v_vendor.id
          AND r.moderation_status = 'disetujui'
      ), 0)
    ),
    'reviews', v_reviews
  );
END;
$$;

GRANT EXECUTE ON FUNCTION public.rpc_store_profile(bigint) TO anon, authenticated;
