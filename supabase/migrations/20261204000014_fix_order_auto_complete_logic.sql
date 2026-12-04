-- Migration 014: Fix auto-complete order logic when shipped_at is NULL & include auto_complete_days in orders:list
UPDATE public.orders
SET shipped_at = COALESCE(updated_at, created_at, now())
WHERE order_status = 'dikirim' AND shipped_at IS NULL;

WITH cfg AS (
  SELECT COALESCE(auto_complete_days, 2) AS days FROM public.marketplace_config WHERE id = 1
)
UPDATE public.orders o
SET
  order_status = 'selesai',
  completed_at = COALESCE(o.completed_at, now()),
  auto_completed = true,
  updated_at = now()
FROM cfg
WHERE o.order_status = 'dikirim'
  AND (now() - COALESCE(o.shipped_at, o.updated_at, o.created_at)) >= make_interval(days => cfg.days);
