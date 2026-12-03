-- =====================================================================
-- Prelovedia PostgreSQL Migration 005:
-- Security Hardening & Foreign Key Covering Indexes
-- =====================================================================

-- 1. Restrict internal helper functions from direct REST RPC execution
REVOKE ALL ON FUNCTION public.get_session_user(TEXT) FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION public.seed_vendor_standard_accounts(BIGINT) FROM PUBLIC, anon, authenticated;

-- 2. Add covering indexes for foreign keys flagged by Supabase Advisor
CREATE INDEX IF NOT EXISTS idx_accounts_parent_account_id ON public.accounts(parent_account_id);
CREATE INDEX IF NOT EXISTS idx_favorites_product_id ON public.favorites(product_id);
CREATE INDEX IF NOT EXISTS idx_journal_entries_created_by ON public.journal_entries(created_by);
CREATE INDEX IF NOT EXISTS idx_order_items_product_id ON public.order_items(product_id);
CREATE INDEX IF NOT EXISTS idx_payment_submissions_reviewed_by ON public.payment_submissions(reviewed_by);
CREATE INDEX IF NOT EXISTS idx_reviews_buyer_user_id ON public.reviews(buyer_user_id);
CREATE INDEX IF NOT EXISTS idx_reviews_product_id ON public.reviews(product_id);
CREATE INDEX IF NOT EXISTS idx_stock_movements_created_by ON public.stock_movements(created_by);
CREATE INDEX IF NOT EXISTS idx_stock_movements_product_id ON public.stock_movements(product_id);
