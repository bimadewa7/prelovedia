-- =============================================================================
-- Prelovedia Baseline Schema DDL Snapshot
-- Project Ref: hwlbmjmuaoeygqaliros
-- Generated: 2026-12-05T17:43:09.647Z
-- =============================================================================

CREATE SCHEMA IF NOT EXISTS extensions;
CREATE EXTENSION IF NOT EXISTS pgcrypto WITH SCHEMA extensions;

-- -----------------------------------------------------------------------------
-- 1. Custom Enum Types
-- -----------------------------------------------------------------------------
DO $$ BEGIN
  CREATE TYPE public.coa_type AS ENUM ('aset', 'liabilitas', 'ekuitas', 'pendapatan', 'hpp', 'beban');
EXCEPTION WHEN duplicate_object THEN NULL; END $$;
DO $$ BEGIN
  CREATE TYPE public.journal_source_type AS ENUM ('manual', 'order_ref');
EXCEPTION WHEN duplicate_object THEN NULL; END $$;
DO $$ BEGIN
  CREATE TYPE public.journal_status_type AS ENUM ('posted', 'draft');
EXCEPTION WHEN duplicate_object THEN NULL; END $$;
DO $$ BEGIN
  CREATE TYPE public.order_status_type AS ENUM ('menunggu_pembayaran', 'menunggu_konfirmasi', 'diproses', 'dikirim', 'mengajukan_retur', 'retur', 'selesai', 'dibatalkan');
EXCEPTION WHEN duplicate_object THEN NULL; END $$;
DO $$ BEGIN
  CREATE TYPE public.payment_method_type AS ENUM ('bank_transfer', 'ewallet', 'qris');
EXCEPTION WHEN duplicate_object THEN NULL; END $$;
DO $$ BEGIN
  CREATE TYPE public.payment_status_type AS ENUM ('belum_dibayar', 'menunggu_verifikasi', 'diterima', 'ditolak', 'dibatalkan', 'kadaluarsa');
EXCEPTION WHEN duplicate_object THEN NULL; END $$;
DO $$ BEGIN
  CREATE TYPE public.product_status AS ENUM ('aktif', 'draft', 'diarsipkan');
EXCEPTION WHEN duplicate_object THEN NULL; END $$;
DO $$ BEGIN
  CREATE TYPE public.review_mod_status AS ENUM ('disetujui', 'menunggu', 'ditolak');
EXCEPTION WHEN duplicate_object THEN NULL; END $$;
DO $$ BEGIN
  CREATE TYPE public.stock_movement_type AS ENUM ('stok_awal', 'penjualan', 'pembatalan', 'penyesuaian', 'retur');
EXCEPTION WHEN duplicate_object THEN NULL; END $$;
DO $$ BEGIN
  CREATE TYPE public.user_role AS ENUM ('buyer', 'vendor', 'admin');
EXCEPTION WHEN duplicate_object THEN NULL; END $$;
DO $$ BEGIN
  CREATE TYPE public.user_status AS ENUM ('active', 'suspended');
EXCEPTION WHEN duplicate_object THEN NULL; END $$;
DO $$ BEGIN
  CREATE TYPE public.vendor_status AS ENUM ('aktif', 'cuti', 'tutup', 'ditangguhkan');
EXCEPTION WHEN duplicate_object THEN NULL; END $$;

-- -----------------------------------------------------------------------------
-- 2. Tables, Columns, Primary Keys, Unique & Check Constraints
-- -----------------------------------------------------------------------------
CREATE TABLE IF NOT EXISTS public.accounts (
  id bigint NOT NULL,
  vendor_id bigint NOT NULL,
  code character varying NOT NULL,
  name character varying NOT NULL,
  account_type public.coa_type NOT NULL,
  parent_account_id bigint,
  is_active boolean DEFAULT true NOT NULL,
  created_at timestamp with time zone DEFAULT now() NOT NULL,
  CONSTRAINT accounts_pkey PRIMARY KEY (id),
  CONSTRAINT accounts_vendor_id_code_key UNIQUE (vendor_id, code)
);
ALTER TABLE public.accounts ENABLE ROW LEVEL SECURITY;

CREATE TABLE IF NOT EXISTS public.auth_rate_limits (
  identifier text NOT NULL,
  action_type text NOT NULL,
  attempt_count integer DEFAULT 0 NOT NULL,
  window_started_at timestamp with time zone DEFAULT now() NOT NULL,
  locked_until timestamp with time zone,
  updated_at timestamp with time zone DEFAULT now() NOT NULL,
  CONSTRAINT auth_rate_limits_pkey PRIMARY KEY (identifier, action_type)
);
ALTER TABLE public.auth_rate_limits ENABLE ROW LEVEL SECURITY;

CREATE TABLE IF NOT EXISTS public.banners (
  id bigint NOT NULL,
  title character varying NOT NULL,
  subtitle text DEFAULT ''::text,
  image_url text NOT NULL,
  cta_text character varying DEFAULT 'Belanja Sekarang'::character varying NOT NULL,
  target_action character varying DEFAULT 'category:Pakaian'::character varying NOT NULL,
  placement character varying DEFAULT 'home'::character varying NOT NULL,
  is_active boolean DEFAULT true NOT NULL,
  created_at timestamp with time zone DEFAULT now() NOT NULL,
  is_deleted boolean DEFAULT false NOT NULL,
  CONSTRAINT banners_placement_check CHECK (((placement)::text = ANY ((ARRAY['home'::character varying, 'deals'::character varying])::text[]))),
  CONSTRAINT banners_pkey PRIMARY KEY (id)
);
ALTER TABLE public.banners ENABLE ROW LEVEL SECURITY;

CREATE TABLE IF NOT EXISTS public.email_otps (
  id bigint DEFAULT nextval('email_otps_id_seq'::regclass) NOT NULL,
  email text NOT NULL,
  purpose text NOT NULL,
  otp_hash text NOT NULL,
  attempt_count integer DEFAULT 0 NOT NULL,
  expires_at timestamp with time zone NOT NULL,
  consumed_at timestamp with time zone,
  created_at timestamp with time zone DEFAULT now() NOT NULL,
  CONSTRAINT email_otps_purpose_check CHECK ((purpose = ANY (ARRAY['register'::text, 'reset_password'::text, 'change_email'::text, 'change_password'::text]))),
  CONSTRAINT email_otps_pkey PRIMARY KEY (id)
);
ALTER TABLE public.email_otps ENABLE ROW LEVEL SECURITY;

CREATE TABLE IF NOT EXISTS public.email_outbox (
  id bigint DEFAULT nextval('email_outbox_id_seq'::regclass) NOT NULL,
  notification_id bigint,
  recipient_email text NOT NULL,
  subject text NOT NULL,
  email_type text DEFAULT 'notification'::text NOT NULL,
  status text DEFAULT 'queued'::text NOT NULL,
  pg_net_request_id bigint,
  last_error text,
  created_at timestamp with time zone DEFAULT now() NOT NULL,
  retry_count integer DEFAULT 0 NOT NULL,
  updated_at timestamp with time zone DEFAULT now() NOT NULL,
  CONSTRAINT email_outbox_pkey PRIMARY KEY (id)
);
ALTER TABLE public.email_outbox ENABLE ROW LEVEL SECURITY;

CREATE TABLE IF NOT EXISTS public.favorites (
  id bigint NOT NULL,
  buyer_user_id bigint NOT NULL,
  product_id bigint NOT NULL,
  created_at timestamp with time zone DEFAULT now() NOT NULL,
  is_active boolean DEFAULT true NOT NULL,
  CONSTRAINT favorites_pkey PRIMARY KEY (id),
  CONSTRAINT favorites_buyer_user_id_product_id_key UNIQUE (buyer_user_id, product_id)
);
ALTER TABLE public.favorites ENABLE ROW LEVEL SECURITY;

CREATE TABLE IF NOT EXISTS public.journal_entries (
  id bigint NOT NULL,
  vendor_id bigint NOT NULL,
  entry_number character varying NOT NULL,
  entry_date date NOT NULL,
  description character varying NOT NULL,
  source_type public.journal_source_type DEFAULT 'manual'::journal_source_type NOT NULL,
  order_reference_number character varying,
  status public.journal_status_type DEFAULT 'posted'::journal_status_type NOT NULL,
  posted_at timestamp with time zone DEFAULT now(),
  created_by bigint NOT NULL,
  created_at timestamp with time zone DEFAULT now() NOT NULL,
  CONSTRAINT journal_entries_pkey PRIMARY KEY (id),
  CONSTRAINT journal_entries_vendor_id_entry_number_key UNIQUE (vendor_id, entry_number)
);
ALTER TABLE public.journal_entries ENABLE ROW LEVEL SECURITY;

CREATE TABLE IF NOT EXISTS public.journal_lines (
  id bigint NOT NULL,
  journal_entry_id bigint NOT NULL,
  account_id bigint NOT NULL,
  debit numeric DEFAULT 0 NOT NULL,
  credit numeric DEFAULT 0 NOT NULL,
  CONSTRAINT journal_lines_check CHECK ((((debit > (0)::numeric) AND (credit = (0)::numeric)) OR ((credit > (0)::numeric) AND (debit = (0)::numeric)))),
  CONSTRAINT journal_lines_credit_check CHECK ((credit >= (0)::numeric)),
  CONSTRAINT journal_lines_debit_check CHECK ((debit >= (0)::numeric)),
  CONSTRAINT journal_lines_pkey PRIMARY KEY (id)
);
ALTER TABLE public.journal_lines ENABLE ROW LEVEL SECURITY;

CREATE TABLE IF NOT EXISTS public.marketplace_config (
  id integer DEFAULT 1 NOT NULL,
  commission_type character varying DEFAULT 'percentage'::character varying NOT NULL,
  commission_value numeric DEFAULT 5.00 NOT NULL,
  auto_complete_days integer DEFAULT 2 NOT NULL,
  return_window_days integer DEFAULT 2 NOT NULL,
  login_showcase_image text DEFAULT 'mascot:rotate'::text NOT NULL,
  updated_at timestamp with time zone DEFAULT now() NOT NULL,
  commission_threshold numeric DEFAULT 100000 NOT NULL,
  commission_flat_fee numeric DEFAULT 3000 NOT NULL,
  commission_cap numeric DEFAULT 50000 NOT NULL,
  min_withdraw_amount numeric DEFAULT 20000 NOT NULL,
  escrow_bank_name character varying DEFAULT 'BCA (Rekening Bersama Prelovedia)'::character varying NOT NULL,
  escrow_account_number character varying DEFAULT '8820194500'::character varying NOT NULL,
  escrow_account_holder character varying DEFAULT 'PT Prelovedia Escrow Nusantara'::character varying NOT NULL,
  escrow_instructions text DEFAULT 'Transfer sesuai nominal total pesanan ke rekening resmi Prelovedia. Dana aman ditahan sampai barang Anda terima.'::text NOT NULL,
  escrow_qris_url text DEFAULT ''::text NOT NULL,
  trending_stores_mode character varying DEFAULT 'random'::character varying,
  trending_stores_limit integer DEFAULT 4,
  escrow_admin_whatsapp character varying DEFAULT '6281234567890'::character varying,
  CONSTRAINT marketplace_config_auto_complete_days_check CHECK (((auto_complete_days >= 1) AND (auto_complete_days <= 30))),
  CONSTRAINT marketplace_config_id_check CHECK ((id = 1)),
  CONSTRAINT marketplace_config_return_window_days_check CHECK (((return_window_days >= 1) AND (return_window_days <= 14))),
  CONSTRAINT marketplace_config_pkey PRIMARY KEY (id)
);
ALTER TABLE public.marketplace_config ENABLE ROW LEVEL SECURITY;

CREATE TABLE IF NOT EXISTS public.notifications (
  id bigint NOT NULL,
  user_id bigint NOT NULL,
  type character varying NOT NULL,
  title character varying NOT NULL,
  body text NOT NULL,
  target_type character varying,
  target_id bigint,
  is_read boolean DEFAULT false NOT NULL,
  created_at timestamp with time zone DEFAULT now() NOT NULL,
  CONSTRAINT notifications_pkey PRIMARY KEY (id)
);
ALTER TABLE public.notifications ENABLE ROW LEVEL SECURITY;

CREATE TABLE IF NOT EXISTS public.order_items (
  id bigint NOT NULL,
  order_id bigint NOT NULL,
  product_id bigint NOT NULL,
  product_name_snapshot character varying NOT NULL,
  unit_price_snapshot numeric NOT NULL,
  variant_name_snapshot character varying,
  quantity integer NOT NULL,
  line_total numeric NOT NULL,
  unit_cost_snapshot numeric DEFAULT 0 NOT NULL,
  CONSTRAINT order_items_quantity_check CHECK ((quantity > 0)),
  CONSTRAINT order_items_pkey PRIMARY KEY (id)
);
ALTER TABLE public.order_items ENABLE ROW LEVEL SECURITY;

CREATE TABLE IF NOT EXISTS public.orders (
  id bigint NOT NULL,
  order_number character varying NOT NULL,
  buyer_user_id bigint NOT NULL,
  vendor_id bigint NOT NULL,
  recipient_name character varying NOT NULL,
  recipient_phone character varying NOT NULL,
  shipping_address text NOT NULL,
  shipping_notes text DEFAULT ''::text,
  subtotal numeric DEFAULT 0 NOT NULL,
  commission_rate_snapshot numeric DEFAULT 5.00 NOT NULL,
  commission_amount numeric DEFAULT 0 NOT NULL,
  total numeric DEFAULT 0 NOT NULL,
  order_status public.order_status_type DEFAULT 'menunggu_pembayaran'::order_status_type NOT NULL,
  payment_status public.payment_status_type DEFAULT 'belum_dibayar'::payment_status_type NOT NULL,
  previous_status public.order_status_type,
  courier_name character varying,
  tracking_number character varying,
  cancellation_reason text,
  rejection_reason text,
  return_request jsonb,
  auto_completed boolean DEFAULT false NOT NULL,
  paid_at timestamp with time zone,
  shipped_at timestamp with time zone,
  completed_at timestamp with time zone,
  created_at timestamp with time zone DEFAULT now() NOT NULL,
  updated_at timestamp with time zone DEFAULT now() NOT NULL,
  commission_type_snapshot character varying DEFAULT 'percentage'::character varying NOT NULL,
  commission_cap_snapshot numeric DEFAULT 50000 NOT NULL,
  vendor_net_amount numeric DEFAULT 0 NOT NULL,
  escrow_status character varying DEFAULT 'unpaid'::character varying NOT NULL,
  payment_approved_at timestamp with time zone,
  payment_approved_by bigint,
  payment_reject_reason text,
  commission_type character varying DEFAULT 'percent'::character varying NOT NULL,
  refunded_at timestamp with time zone,
  refund_reference text,
  refund_note text,
  CONSTRAINT orders_pkey PRIMARY KEY (id),
  CONSTRAINT orders_order_number_key UNIQUE (order_number)
);
ALTER TABLE public.orders ENABLE ROW LEVEL SECURITY;

CREATE TABLE IF NOT EXISTS public.payment_submissions (
  id bigint NOT NULL,
  order_id bigint NOT NULL,
  method_snapshot character varying NOT NULL,
  proof_path text,
  notes text DEFAULT ''::text,
  status public.payment_status_type DEFAULT 'menunggu_verifikasi'::payment_status_type NOT NULL,
  reviewed_by bigint,
  reviewed_at timestamp with time zone,
  review_note text,
  created_at timestamp with time zone DEFAULT now() NOT NULL,
  CONSTRAINT payment_submissions_pkey PRIMARY KEY (id)
);
ALTER TABLE public.payment_submissions ENABLE ROW LEVEL SECURITY;

CREATE TABLE IF NOT EXISTS public.platform_accounts (
  id bigint NOT NULL,
  code character varying NOT NULL,
  name character varying NOT NULL,
  account_type character varying NOT NULL,
  is_active boolean DEFAULT true NOT NULL,
  created_at timestamp with time zone DEFAULT now() NOT NULL,
  CONSTRAINT platform_accounts_account_type_check CHECK (((account_type)::text = ANY ((ARRAY['asset'::character varying, 'liability'::character varying, 'equity'::character varying, 'revenue'::character varying, 'expense'::character varying])::text[]))),
  CONSTRAINT platform_accounts_pkey PRIMARY KEY (id),
  CONSTRAINT platform_accounts_code_key UNIQUE (code)
);
ALTER TABLE public.platform_accounts ENABLE ROW LEVEL SECURITY;

CREATE TABLE IF NOT EXISTS public.platform_journal_entries (
  id bigint NOT NULL,
  entry_number character varying NOT NULL,
  entry_date date DEFAULT CURRENT_DATE NOT NULL,
  description character varying NOT NULL,
  source_type character varying DEFAULT 'escrow'::character varying NOT NULL,
  reference_code character varying,
  created_by bigint,
  created_at timestamp with time zone DEFAULT now() NOT NULL,
  CONSTRAINT platform_journal_entries_pkey PRIMARY KEY (id),
  CONSTRAINT platform_journal_entries_entry_number_key UNIQUE (entry_number)
);
ALTER TABLE public.platform_journal_entries ENABLE ROW LEVEL SECURITY;

CREATE TABLE IF NOT EXISTS public.platform_journal_lines (
  id bigint NOT NULL,
  journal_entry_id bigint NOT NULL,
  account_id bigint NOT NULL,
  debit numeric DEFAULT 0 NOT NULL,
  credit numeric DEFAULT 0 NOT NULL,
  CONSTRAINT platform_journal_lines_check CHECK ((((debit > (0)::numeric) AND (credit = (0)::numeric)) OR ((credit > (0)::numeric) AND (debit = (0)::numeric)))),
  CONSTRAINT platform_journal_lines_credit_check CHECK ((credit >= (0)::numeric)),
  CONSTRAINT platform_journal_lines_debit_check CHECK ((debit >= (0)::numeric)),
  CONSTRAINT platform_journal_lines_pkey PRIMARY KEY (id)
);
ALTER TABLE public.platform_journal_lines ENABLE ROW LEVEL SECURITY;

CREATE TABLE IF NOT EXISTS public.private_system_secrets (
  key text NOT NULL,
  value text NOT NULL,
  updated_at timestamp with time zone DEFAULT now() NOT NULL,
  CONSTRAINT private_system_secrets_pkey PRIMARY KEY (key)
);
ALTER TABLE public.private_system_secrets ENABLE ROW LEVEL SECURITY;

CREATE TABLE IF NOT EXISTS public.product_images (
  id bigint NOT NULL,
  product_id bigint NOT NULL,
  image_path text NOT NULL,
  sort_order integer DEFAULT 0 NOT NULL,
  is_primary boolean DEFAULT false NOT NULL,
  created_at timestamp with time zone DEFAULT now() NOT NULL,
  is_active boolean DEFAULT true NOT NULL,
  CONSTRAINT product_images_pkey PRIMARY KEY (id)
);
ALTER TABLE public.product_images ENABLE ROW LEVEL SECURITY;

CREATE TABLE IF NOT EXISTS public.products (
  id bigint NOT NULL,
  vendor_id bigint NOT NULL,
  name character varying NOT NULL,
  category character varying DEFAULT 'Pakaian'::character varying NOT NULL,
  description text NOT NULL,
  condition_desc character varying DEFAULT 'Baik'::character varying NOT NULL,
  price numeric NOT NULL,
  original_price numeric,
  stock_quantity integer DEFAULT 1 NOT NULL,
  has_variants boolean DEFAULT false NOT NULL,
  variant_name character varying DEFAULT ''::character varying,
  variants jsonb DEFAULT '[]'::jsonb NOT NULL,
  status public.product_status DEFAULT 'aktif'::product_status NOT NULL,
  is_active boolean DEFAULT true NOT NULL,
  created_at timestamp with time zone DEFAULT now() NOT NULL,
  updated_at timestamp with time zone DEFAULT now() NOT NULL,
  cost_price numeric DEFAULT 0 NOT NULL,
  low_stock_alert boolean DEFAULT false NOT NULL,
  CONSTRAINT products_check CHECK (((original_price IS NULL) OR (original_price >= price))),
  CONSTRAINT products_cost_price_check CHECK ((cost_price >= (0)::numeric)),
  CONSTRAINT products_price_check CHECK ((price >= (0)::numeric)),
  CONSTRAINT products_stock_quantity_check CHECK ((stock_quantity >= 0)),
  CONSTRAINT products_pkey PRIMARY KEY (id)
);
ALTER TABLE public.products ENABLE ROW LEVEL SECURITY;

CREATE TABLE IF NOT EXISTS public.reviews (
  id bigint NOT NULL,
  buyer_user_id bigint NOT NULL,
  product_id bigint NOT NULL,
  order_id bigint NOT NULL,
  rating smallint NOT NULL,
  comment text NOT NULL,
  moderation_status public.review_mod_status DEFAULT 'disetujui'::review_mod_status NOT NULL,
  created_at timestamp with time zone DEFAULT now() NOT NULL,
  CONSTRAINT reviews_rating_check CHECK (((rating >= 1) AND (rating <= 5))),
  CONSTRAINT reviews_pkey PRIMARY KEY (id),
  CONSTRAINT reviews_order_id_product_id_key UNIQUE (order_id, product_id)
);
ALTER TABLE public.reviews ENABLE ROW LEVEL SECURITY;

CREATE TABLE IF NOT EXISTS public.stock_movements (
  id bigint NOT NULL,
  vendor_id bigint NOT NULL,
  product_id bigint NOT NULL,
  movement_type public.stock_movement_type NOT NULL,
  quantity integer NOT NULL,
  reference_type character varying,
  reference_id bigint,
  reason character varying NOT NULL,
  created_by bigint NOT NULL,
  created_at timestamp with time zone DEFAULT now() NOT NULL,
  CONSTRAINT stock_movements_pkey PRIMARY KEY (id)
);
ALTER TABLE public.stock_movements ENABLE ROW LEVEL SECURITY;

CREATE TABLE IF NOT EXISTS public.user_sessions (
  token text NOT NULL,
  user_id bigint NOT NULL,
  created_at timestamp with time zone DEFAULT now() NOT NULL,
  expires_at timestamp with time zone DEFAULT (now() + '30 days'::interval) NOT NULL,
  last_activity_at timestamp with time zone DEFAULT now() NOT NULL,
  token_hashed boolean DEFAULT true NOT NULL,
  CONSTRAINT user_sessions_pkey PRIMARY KEY (token)
);
ALTER TABLE public.user_sessions ENABLE ROW LEVEL SECURITY;

CREATE TABLE IF NOT EXISTS public.users (
  id bigint NOT NULL,
  name character varying NOT NULL,
  email character varying NOT NULL,
  phone character varying DEFAULT ''::character varying,
  password_hash text NOT NULL,
  role public.user_role DEFAULT 'buyer'::user_role NOT NULL,
  status public.user_status DEFAULT 'active'::user_status NOT NULL,
  city character varying DEFAULT ''::character varying,
  shipping_address text DEFAULT ''::text,
  created_at timestamp with time zone DEFAULT now() NOT NULL,
  updated_at timestamp with time zone DEFAULT now() NOT NULL,
  deleted_at timestamp with time zone,
  ban_reason text,
  recovery_code_hash text,
  email_verified_at timestamp with time zone,
  province character varying DEFAULT ''::character varying,
  CONSTRAINT users_pkey PRIMARY KEY (id)
);
ALTER TABLE public.users ENABLE ROW LEVEL SECURITY;

CREATE TABLE IF NOT EXISTS public.vendor_payment_methods (
  id bigint NOT NULL,
  vendor_id bigint NOT NULL,
  type public.payment_method_type DEFAULT 'bank_transfer'::payment_method_type NOT NULL,
  display_name character varying NOT NULL,
  account_name character varying NOT NULL,
  account_number character varying,
  instructions text DEFAULT ''::text,
  qr_image_path text,
  is_active boolean DEFAULT true NOT NULL,
  created_at timestamp with time zone DEFAULT now() NOT NULL,
  CONSTRAINT vendor_payment_methods_pkey PRIMARY KEY (id)
);
ALTER TABLE public.vendor_payment_methods ENABLE ROW LEVEL SECURITY;

CREATE TABLE IF NOT EXISTS public.vendor_withdrawals (
  id bigint NOT NULL,
  vendor_id bigint NOT NULL,
  amount numeric NOT NULL,
  bank_name character varying NOT NULL,
  account_number character varying NOT NULL,
  account_holder character varying NOT NULL,
  status character varying DEFAULT 'pending'::character varying NOT NULL,
  transfer_ref character varying DEFAULT ''::character varying,
  admin_note text DEFAULT ''::text,
  requested_at timestamp with time zone DEFAULT now() NOT NULL,
  processed_at timestamp with time zone,
  processed_by bigint,
  payout_method_type character varying DEFAULT 'bank'::character varying NOT NULL,
  qris_image_url text,
  transfer_proof_url text,
  CONSTRAINT vendor_withdrawals_amount_check CHECK ((amount > (0)::numeric)),
  CONSTRAINT vendor_withdrawals_status_check CHECK (((status)::text = ANY ((ARRAY['pending'::character varying, 'paid'::character varying, 'rejected'::character varying])::text[]))),
  CONSTRAINT vendor_withdrawals_pkey PRIMARY KEY (id)
);
ALTER TABLE public.vendor_withdrawals ENABLE ROW LEVEL SECURITY;

CREATE TABLE IF NOT EXISTS public.vendors (
  id bigint NOT NULL,
  owner_user_id bigint NOT NULL,
  store_name character varying NOT NULL,
  specialty character varying DEFAULT 'Fashion Kurasi'::character varying,
  city character varying DEFAULT 'Indonesia'::character varying,
  description text DEFAULT ''::text,
  whatsapp_number character varying DEFAULT ''::character varying,
  status public.vendor_status DEFAULT 'aktif'::vendor_status NOT NULL,
  created_at timestamp with time zone DEFAULT now() NOT NULL,
  updated_at timestamp with time zone DEFAULT now() NOT NULL,
  province character varying DEFAULT ''::character varying,
  wallet_balance numeric DEFAULT 0 NOT NULL,
  payout_bank_name character varying DEFAULT ''::character varying NOT NULL,
  payout_account_number character varying DEFAULT ''::character varying NOT NULL,
  payout_account_holder character varying DEFAULT ''::character varying NOT NULL,
  cover_image_url text DEFAULT ''::text,
  is_featured boolean DEFAULT false,
  featured_order integer DEFAULT 0,
  payout_method_type character varying DEFAULT 'bank'::character varying NOT NULL,
  payout_qris_url text,
  CONSTRAINT vendors_pkey PRIMARY KEY (id),
  CONSTRAINT vendors_owner_user_id_key UNIQUE (owner_user_id)
);
ALTER TABLE public.vendors ENABLE ROW LEVEL SECURITY;

-- -----------------------------------------------------------------------------
-- 3. Foreign Key Constraints
-- -----------------------------------------------------------------------------
DO $$ BEGIN
  ALTER TABLE public.accounts ADD CONSTRAINT accounts_parent_account_id_fkey FOREIGN KEY (parent_account_id) REFERENCES accounts(id) ON DELETE SET NULL;
EXCEPTION WHEN duplicate_object THEN NULL; END $$;
DO $$ BEGIN
  ALTER TABLE public.accounts ADD CONSTRAINT accounts_vendor_id_fkey FOREIGN KEY (vendor_id) REFERENCES vendors(id) ON DELETE CASCADE;
EXCEPTION WHEN duplicate_object THEN NULL; END $$;
DO $$ BEGIN
  ALTER TABLE public.favorites ADD CONSTRAINT favorites_buyer_user_id_fkey FOREIGN KEY (buyer_user_id) REFERENCES users(id) ON DELETE CASCADE;
EXCEPTION WHEN duplicate_object THEN NULL; END $$;
DO $$ BEGIN
  ALTER TABLE public.favorites ADD CONSTRAINT favorites_product_id_fkey FOREIGN KEY (product_id) REFERENCES products(id) ON DELETE CASCADE;
EXCEPTION WHEN duplicate_object THEN NULL; END $$;
DO $$ BEGIN
  ALTER TABLE public.journal_entries ADD CONSTRAINT journal_entries_created_by_fkey FOREIGN KEY (created_by) REFERENCES users(id);
EXCEPTION WHEN duplicate_object THEN NULL; END $$;
DO $$ BEGIN
  ALTER TABLE public.journal_entries ADD CONSTRAINT journal_entries_vendor_id_fkey FOREIGN KEY (vendor_id) REFERENCES vendors(id) ON DELETE CASCADE;
EXCEPTION WHEN duplicate_object THEN NULL; END $$;
DO $$ BEGIN
  ALTER TABLE public.journal_lines ADD CONSTRAINT journal_lines_account_id_fkey FOREIGN KEY (account_id) REFERENCES accounts(id);
EXCEPTION WHEN duplicate_object THEN NULL; END $$;
DO $$ BEGIN
  ALTER TABLE public.journal_lines ADD CONSTRAINT journal_lines_journal_entry_id_fkey FOREIGN KEY (journal_entry_id) REFERENCES journal_entries(id) ON DELETE CASCADE;
EXCEPTION WHEN duplicate_object THEN NULL; END $$;
DO $$ BEGIN
  ALTER TABLE public.notifications ADD CONSTRAINT notifications_user_id_fkey FOREIGN KEY (user_id) REFERENCES users(id) ON DELETE CASCADE;
EXCEPTION WHEN duplicate_object THEN NULL; END $$;
DO $$ BEGIN
  ALTER TABLE public.order_items ADD CONSTRAINT order_items_order_id_fkey FOREIGN KEY (order_id) REFERENCES orders(id) ON DELETE CASCADE;
EXCEPTION WHEN duplicate_object THEN NULL; END $$;
DO $$ BEGIN
  ALTER TABLE public.order_items ADD CONSTRAINT order_items_product_id_fkey FOREIGN KEY (product_id) REFERENCES products(id);
EXCEPTION WHEN duplicate_object THEN NULL; END $$;
DO $$ BEGIN
  ALTER TABLE public.orders ADD CONSTRAINT orders_buyer_user_id_fkey FOREIGN KEY (buyer_user_id) REFERENCES users(id);
EXCEPTION WHEN duplicate_object THEN NULL; END $$;
DO $$ BEGIN
  ALTER TABLE public.orders ADD CONSTRAINT orders_payment_approved_by_fkey FOREIGN KEY (payment_approved_by) REFERENCES users(id);
EXCEPTION WHEN duplicate_object THEN NULL; END $$;
DO $$ BEGIN
  ALTER TABLE public.orders ADD CONSTRAINT orders_vendor_id_fkey FOREIGN KEY (vendor_id) REFERENCES vendors(id);
EXCEPTION WHEN duplicate_object THEN NULL; END $$;
DO $$ BEGIN
  ALTER TABLE public.payment_submissions ADD CONSTRAINT payment_submissions_order_id_fkey FOREIGN KEY (order_id) REFERENCES orders(id) ON DELETE CASCADE;
EXCEPTION WHEN duplicate_object THEN NULL; END $$;
DO $$ BEGIN
  ALTER TABLE public.payment_submissions ADD CONSTRAINT payment_submissions_reviewed_by_fkey FOREIGN KEY (reviewed_by) REFERENCES users(id);
EXCEPTION WHEN duplicate_object THEN NULL; END $$;
DO $$ BEGIN
  ALTER TABLE public.platform_journal_entries ADD CONSTRAINT platform_journal_entries_created_by_fkey FOREIGN KEY (created_by) REFERENCES users(id);
EXCEPTION WHEN duplicate_object THEN NULL; END $$;
DO $$ BEGIN
  ALTER TABLE public.platform_journal_lines ADD CONSTRAINT platform_journal_lines_account_id_fkey FOREIGN KEY (account_id) REFERENCES platform_accounts(id);
EXCEPTION WHEN duplicate_object THEN NULL; END $$;
DO $$ BEGIN
  ALTER TABLE public.platform_journal_lines ADD CONSTRAINT platform_journal_lines_journal_entry_id_fkey FOREIGN KEY (journal_entry_id) REFERENCES platform_journal_entries(id) ON DELETE CASCADE;
EXCEPTION WHEN duplicate_object THEN NULL; END $$;
DO $$ BEGIN
  ALTER TABLE public.product_images ADD CONSTRAINT product_images_product_id_fkey FOREIGN KEY (product_id) REFERENCES products(id) ON DELETE CASCADE;
EXCEPTION WHEN duplicate_object THEN NULL; END $$;
DO $$ BEGIN
  ALTER TABLE public.products ADD CONSTRAINT products_vendor_id_fkey FOREIGN KEY (vendor_id) REFERENCES vendors(id) ON DELETE CASCADE;
EXCEPTION WHEN duplicate_object THEN NULL; END $$;
DO $$ BEGIN
  ALTER TABLE public.reviews ADD CONSTRAINT reviews_buyer_user_id_fkey FOREIGN KEY (buyer_user_id) REFERENCES users(id) ON DELETE CASCADE;
EXCEPTION WHEN duplicate_object THEN NULL; END $$;
DO $$ BEGIN
  ALTER TABLE public.reviews ADD CONSTRAINT reviews_order_id_fkey FOREIGN KEY (order_id) REFERENCES orders(id) ON DELETE CASCADE;
EXCEPTION WHEN duplicate_object THEN NULL; END $$;
DO $$ BEGIN
  ALTER TABLE public.reviews ADD CONSTRAINT reviews_product_id_fkey FOREIGN KEY (product_id) REFERENCES products(id) ON DELETE CASCADE;
EXCEPTION WHEN duplicate_object THEN NULL; END $$;
DO $$ BEGIN
  ALTER TABLE public.stock_movements ADD CONSTRAINT stock_movements_created_by_fkey FOREIGN KEY (created_by) REFERENCES users(id);
EXCEPTION WHEN duplicate_object THEN NULL; END $$;
DO $$ BEGIN
  ALTER TABLE public.stock_movements ADD CONSTRAINT stock_movements_product_id_fkey FOREIGN KEY (product_id) REFERENCES products(id) ON DELETE CASCADE;
EXCEPTION WHEN duplicate_object THEN NULL; END $$;
DO $$ BEGIN
  ALTER TABLE public.stock_movements ADD CONSTRAINT stock_movements_vendor_id_fkey FOREIGN KEY (vendor_id) REFERENCES vendors(id) ON DELETE CASCADE;
EXCEPTION WHEN duplicate_object THEN NULL; END $$;
DO $$ BEGIN
  ALTER TABLE public.user_sessions ADD CONSTRAINT user_sessions_user_id_fkey FOREIGN KEY (user_id) REFERENCES users(id) ON DELETE CASCADE;
EXCEPTION WHEN duplicate_object THEN NULL; END $$;
DO $$ BEGIN
  ALTER TABLE public.vendor_payment_methods ADD CONSTRAINT vendor_payment_methods_vendor_id_fkey FOREIGN KEY (vendor_id) REFERENCES vendors(id) ON DELETE CASCADE;
EXCEPTION WHEN duplicate_object THEN NULL; END $$;
DO $$ BEGIN
  ALTER TABLE public.vendor_withdrawals ADD CONSTRAINT vendor_withdrawals_processed_by_fkey FOREIGN KEY (processed_by) REFERENCES users(id);
EXCEPTION WHEN duplicate_object THEN NULL; END $$;
DO $$ BEGIN
  ALTER TABLE public.vendor_withdrawals ADD CONSTRAINT vendor_withdrawals_vendor_id_fkey FOREIGN KEY (vendor_id) REFERENCES vendors(id) ON DELETE CASCADE;
EXCEPTION WHEN duplicate_object THEN NULL; END $$;
DO $$ BEGIN
  ALTER TABLE public.vendors ADD CONSTRAINT vendors_owner_user_id_fkey FOREIGN KEY (owner_user_id) REFERENCES users(id) ON DELETE CASCADE;
EXCEPTION WHEN duplicate_object THEN NULL; END $$;

-- -----------------------------------------------------------------------------
-- 4. Non-Constraint Indexes
-- -----------------------------------------------------------------------------
CREATE INDEX IF NOT EXISTS idx_accounts_parent_account_id ON public.accounts USING btree (parent_account_id);
CREATE INDEX IF NOT EXISTS idx_accounts_vendor ON public.accounts USING btree (vendor_id, code);
CREATE INDEX IF NOT EXISTS idx_email_otps_email_purpose ON public.email_otps USING btree (lower(email), purpose);
CREATE INDEX IF NOT EXISTS idx_favorites_product_id ON public.favorites USING btree (product_id);
CREATE INDEX IF NOT EXISTS idx_journal_entries_created_by ON public.journal_entries USING btree (created_by);
CREATE INDEX IF NOT EXISTS idx_journal_vendor_date ON public.journal_entries USING btree (vendor_id, entry_date DESC, id DESC);
CREATE UNIQUE INDEX IF NOT EXISTS uq_journal_order_sale_ref ON public.journal_entries USING btree (vendor_id, upper(btrim((order_reference_number)::text))) WHERE ((order_reference_number IS NOT NULL) AND (status = 'posted'::journal_status_type) AND ((description)::text !~~* 'Pembalikan%'::text) AND ((description)::text !~~* 'Pengakuan HPP%'::text));
CREATE INDEX IF NOT EXISTS idx_jlines_account ON public.journal_lines USING btree (account_id);
CREATE INDEX IF NOT EXISTS idx_jlines_entry ON public.journal_lines USING btree (journal_entry_id);
CREATE INDEX IF NOT EXISTS idx_notif_user ON public.notifications USING btree (user_id, id DESC);
CREATE INDEX IF NOT EXISTS idx_oitems_order ON public.order_items USING btree (order_id);
CREATE INDEX IF NOT EXISTS idx_order_items_product_id ON public.order_items USING btree (product_id);
CREATE INDEX IF NOT EXISTS idx_orders_buyer ON public.orders USING btree (buyer_user_id, id DESC);
CREATE INDEX IF NOT EXISTS idx_orders_payment_approved_by ON public.orders USING btree (payment_approved_by);
CREATE INDEX IF NOT EXISTS idx_orders_vendor ON public.orders USING btree (vendor_id, id DESC);
CREATE INDEX IF NOT EXISTS idx_payment_submissions_reviewed_by ON public.payment_submissions USING btree (reviewed_by);
CREATE INDEX IF NOT EXISTS idx_psub_order ON public.payment_submissions USING btree (order_id, id DESC);
CREATE INDEX IF NOT EXISTS idx_pje_date ON public.platform_journal_entries USING btree (entry_date DESC, id DESC);
CREATE INDEX IF NOT EXISTS idx_platform_journal_entries_created_by ON public.platform_journal_entries USING btree (created_by);
CREATE UNIQUE INDEX IF NOT EXISTS idx_platform_jrn_ref ON public.platform_journal_entries USING btree (source_type, reference_code) WHERE ((reference_code)::text <> ''::text);
CREATE INDEX IF NOT EXISTS idx_pjl_entry ON public.platform_journal_lines USING btree (journal_entry_id);
CREATE INDEX IF NOT EXISTS idx_platform_journal_lines_account_id ON public.platform_journal_lines USING btree (account_id);
CREATE INDEX IF NOT EXISTS idx_platform_jrn_lines_entry ON public.platform_journal_lines USING btree (journal_entry_id);
CREATE INDEX IF NOT EXISTS idx_pimages_prod ON public.product_images USING btree (product_id, is_primary, sort_order);
CREATE INDEX IF NOT EXISTS idx_products_catalog ON public.products USING btree (status, is_active, category);
CREATE INDEX IF NOT EXISTS idx_products_vendor ON public.products USING btree (vendor_id);
CREATE INDEX IF NOT EXISTS idx_reviews_buyer_user_id ON public.reviews USING btree (buyer_user_id);
CREATE INDEX IF NOT EXISTS idx_reviews_product_id ON public.reviews USING btree (product_id);
CREATE INDEX IF NOT EXISTS idx_smove_vendor ON public.stock_movements USING btree (vendor_id, id DESC);
CREATE INDEX IF NOT EXISTS idx_stock_movements_created_by ON public.stock_movements USING btree (created_by);
CREATE INDEX IF NOT EXISTS idx_stock_movements_product_id ON public.stock_movements USING btree (product_id);
CREATE INDEX IF NOT EXISTS idx_user_sessions_user ON public.user_sessions USING btree (user_id);
CREATE INDEX IF NOT EXISTS idx_users_role ON public.users USING btree (role, status);
CREATE UNIQUE INDEX IF NOT EXISTS uq_users_email_lower ON public.users USING btree (lower((email)::text));
CREATE INDEX IF NOT EXISTS idx_vpm_vendor ON public.vendor_payment_methods USING btree (vendor_id, is_active);
CREATE INDEX IF NOT EXISTS idx_vendor_withdrawals_processed_by ON public.vendor_withdrawals USING btree (processed_by);
CREATE INDEX IF NOT EXISTS idx_vendor_withdrawals_status ON public.vendor_withdrawals USING btree (status, id DESC);
CREATE INDEX IF NOT EXISTS idx_vendor_withdrawals_vendor ON public.vendor_withdrawals USING btree (vendor_id, id DESC);
CREATE INDEX IF NOT EXISTS idx_vw_status ON public.vendor_withdrawals USING btree (status, id DESC);
CREATE INDEX IF NOT EXISTS idx_vw_vendor ON public.vendor_withdrawals USING btree (vendor_id, id DESC);
CREATE INDEX IF NOT EXISTS idx_vendors_status ON public.vendors USING btree (status);
CREATE UNIQUE INDEX IF NOT EXISTS uq_vendors_store_name_lower ON public.vendors USING btree (lower((store_name)::text));

-- -----------------------------------------------------------------------------
-- 5. Recorded Migrations Ledger
-- -----------------------------------------------------------------------------
-- 20261203075950 : init_schema_and_rls
-- 20261203080238 : rpc_auth_and_session
-- 20261203080325 : rpc_catalog_and_media
-- 20261203081048 : rpc_orders_vendor_accounting_admin
-- 20261203081330 : seed_demo_data
-- 20261203103312 : hardening_security_and_fk_indexes
-- 20261203105133 : account_ban_and_self_deactivate
-- 20261203110511 : erp_period_filtering_sak_emkm
-- 20261203113124 : auto_journal_hpp_inventory
-- 20261203114437 : security_gmail_lock_and_backup
-- 20261203124553 : order_lifecycle_hardening
-- 20261203133722 : complete_audit_remediation_schema_rpcs
-- 20261203134114 : complete_audit_remediation_rpcs
-- 20261203135011 : native_pgnet_email_otp
-- 20261203180938 : profile_management_and_location
-- 20261203181113 : escrow_commission_and_admin_erp
-- 20261203182820 : 20261204000013_profile_management_and_location
-- 20261203183628 : 20261204000014a_escrow_schema_and_helpers
-- 20261203183810 : 20261204000014b_catalog_and_orders_rpc
-- 20261203183911 : 20261204000014c_vendor_and_admin_rpc
-- 20261203184030 : 20261204000014c_vendor_and_admin_rpc
-- 20261203185945 : rollback_escrow_triggers_to_5ebaa8a
-- 20261203190037 : rollback_rpcs_catalog_vendor_to_5ebaa8a
-- 20261203190138 : rollback_rpcs_orders_admin_to_5ebaa8a
-- 20261204060911 : trending_stores_banner_and_curation
-- 20261204062506 : fix_order_auto_complete_logic
-- 20261204062850 : link_orders_and_journals_no_duplicate
-- 20261204064408 : remove_auto_complete_add_admin_complete
-- 20261204064942 : admin_mini_erp_rpc
-- 20261204120845 : profile_otp_email_password
-- 20261204123153 : buyer_upgrade_vendor_and_flexible_buy
-- 20261205000026 : p2_marketplace_escrow_sla_and_hardening
-- 20261205000027 : p2a_critical_hotfixes_and_security
-- 20261205000028 : p2b_accounting_and_notifications_fixes
-- 20261205000029 : p2c_session_hardening_outbox_storage_and_indexes
-- 20261205054228 : product_low_stock_alert_toggle
-- 20261205055744 : escrow_commission_wallet_refund
-- 20261205061122 : escrow_wa_qris_and_withdraw_proof
-- 20261205105600 : email_notifications_workspace_badges_and_erp_guard
-- 20261205190000 : p0_security_and_accounting_hardening
-- 20261205230000 : p1_email_outbox_and_backup_export
