# Cetak Biru Database PostgreSQL: Marketplace Multi-Vendor Skala Shopee

Dokumen ini memuat arsitektur dan spesifikasi skema basis data **PostgreSQL 16** tingkat *enterprise* untuk platform **Marketplace Multi-Vendor Skala Penuh** dengan fitur *Multi-Store Order Splitting*, Rekening Bersama (*Escrow Engine*), Saldo Dompet Penjual (*Seller Balance*), Multi-Ekspedisi Logistik, Chat Real-Time, dan Isolasi Keuangan Toko.

---

## 1. Arsitektur Inti & Prinsip Desain

| Dimensi | Spesifikasi & Strategi |
|---|---|
| **Engine RDBMS** | PostgreSQL 16 Enterprise + Ekstensi `pg_trgm`, `btree_gist`, `pgcrypto` |
| **Model Pesanan** | **Master-Sub Order (Order Splitting)**: 1 transaksi checkout pembeli (`master_transactions`) dipecah otomatis ke banyak sub-pesanan (`orders`) sesuai `vendor_id`. |
| **Penyelesaian Finansial** | **Escrow Ledger**: Uang masuk ke platform &rarr; ditahan &rarr; pesanan terkonfirmasi selesai &rarr; pelepasan dana otomatis ke dompet toko (`seller_wallets`). |
| **Konkurensi Stok** | Dua tahap penguncian: `stock_quantity` &rarr; `reserved_quantity` via transaksi `SELECT ... FOR UPDATE` + Timer Expire otomatis. |
| **Keamanan Multi-Tenant** | **Row-Level Security (RLS)** PostgreSQL: Penjual hanya dapat melihat mutasi pembukuan dan pesanan miliknya sendiri. |
| **Logistik Dinamis** | Struktur data mendukung tarif multi-kurir (JNE, SiCepat, J&T, GoSend) berbasis berat volume dan kode distrik asal-tujuan. |
| **Komunikasi Langsung** | Skema chat percakapan dan pesan terindeks waktu untuk WebSocket. |

---

## 2. Diagram Hubungan Master-Sub Order & Escrow

```
[Pembeli Checkout]
       │
       ▼
[master_transactions] ◄─── Pembayaran Tunggal via Payment Gateway (Midtrans/Xendit)
       ├───► [platform_escrow_ledger] (Dana Tertahan Status: HOLDING)
       │
       ├───► [orders (Vendor A)] ───► [order_items (Produk A1, A2)]
       │            │
       │            └── (Pesanan Selesai) ──► Rilis Escrow ──► [seller_wallets (Vendor A)]
       │                                                              │
       │                                                              └──► [payout_requests]
       │
       └───► [orders (Vendor B)] ───► [order_items (Produk B1)]
                    │
                    └── (Pesanan Selesai) ──► Rilis Escrow ──► [seller_wallets (Vendor B)]
```

---

## 3. Skrip DDL Lengkap PostgreSQL 16

```sql
-- =====================================================================
-- SHOPME ENTERPRISE MARKETPLACE SCHEMA (POSTGRESQL 16)
-- Encoding: UTF8, Timezone: UTC / Asia/Jakarta
-- =====================================================================

CREATE EXTENSION IF NOT EXISTS "pgcrypto";
CREATE EXTENSION IF NOT EXISTS "pg_trgm";
CREATE EXTENSION IF NOT EXISTS "btree_gist";

-- -------------------------------------------------------------
-- TIPE ENUM SISTEM
-- -------------------------------------------------------------
CREATE TYPE app_role AS ENUM ('super_admin', 'platform_finance', 'vendor', 'buyer');
CREATE TYPE store_status AS ENUM ('aktif', 'libur', 'ditangguhkan', 'nonaktif');
CREATE TYPE tx_payment_status AS ENUM ('menunggu_pembayaran', 'lunas', 'kadaluarsa', 'gagal', 'dikembalikan');
CREATE TYPE sub_order_status AS ENUM (
    'menunggu_pembayaran',
    'diproses',
    'dikirim',
    'selesai',
    'dibatalkan',
    'retur_diajukan',
    'retur_diterima',
    'retur_selesai'
);
CREATE TYPE escrow_state AS ENUM ('holding', 'released', 'refunded', 'disputed');
CREATE TYPE wallet_mutation_type AS ENUM ('order_income', 'withdrawal', 'platform_deduction', 'refund_charge');
CREATE TYPE payout_status AS ENUM ('pending', 'approved', 'processing', 'completed', 'rejected');

-- -------------------------------------------------------------
-- 1. PENGGUNA, TOKO & PROFIL
-- -------------------------------------------------------------
CREATE TABLE users (
    id BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    public_id UUID DEFAULT gen_random_uuid() UNIQUE NOT NULL,
    email VARCHAR(150) UNIQUE NOT NULL,
    phone VARCHAR(30) UNIQUE,
    password_hash VARCHAR(255) NOT NULL,
    full_name VARCHAR(120) NOT NULL,
    role app_role NOT NULL DEFAULT 'buyer',
    is_verified BOOLEAN NOT NULL DEFAULT FALSE,
    created_at TIMESTAMPTZ DEFAULT CURRENT_TIMESTAMP,
    updated_at TIMESTAMPTZ DEFAULT CURRENT_TIMESTAMP
);

CREATE TABLE user_addresses (
    id BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    user_id BIGINT NOT NULL REFERENCES users(id) ON DELETE CASCADE,
    label VARCHAR(50) NOT NULL DEFAULT 'Alamat Utama',
    recipient_name VARCHAR(120) NOT NULL,
    phone_number VARCHAR(30) NOT NULL,
    full_address TEXT NOT NULL,
    province_id INT NOT NULL,
    city_id INT NOT NULL,
    district_id INT NOT NULL,
    postal_code VARCHAR(10) NOT NULL,
    latitude NUMERIC(10, 7),
    longitude NUMERIC(10, 7),
    is_default BOOLEAN NOT NULL DEFAULT FALSE,
    created_at TIMESTAMPTZ DEFAULT CURRENT_TIMESTAMP
);

CREATE TABLE vendors (
    id BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    owner_user_id BIGINT UNIQUE NOT NULL REFERENCES users(id) ON DELETE RESTRICT,
    store_name VARCHAR(120) UNIQUE NOT NULL,
    slug VARCHAR(140) UNIQUE NOT NULL,
    description TEXT,
    logo_url VARCHAR(255),
    banner_url VARCHAR(255),
    whatsapp_number VARCHAR(30),
    origin_district_id INT NOT NULL, -- Titik asal pengiriman kurir
    origin_postal_code VARCHAR(10) NOT NULL,
    custom_commission_rate NUMERIC(5,2) DEFAULT NULL, -- Override komisi jika ada
    status store_status NOT NULL DEFAULT 'aktif',
    rating_avg NUMERIC(3,2) NOT NULL DEFAULT 5.00,
    total_reviews INT NOT NULL DEFAULT 0,
    created_at TIMESTAMPTZ DEFAULT CURRENT_TIMESTAMP,
    updated_at TIMESTAMPTZ DEFAULT CURRENT_TIMESTAMP
);

CREATE TABLE vendor_bank_accounts (
    id BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    vendor_id BIGINT NOT NULL REFERENCES vendors(id) ON DELETE CASCADE,
    bank_name VARCHAR(50) NOT NULL, -- BCA, Mandiri, BRI, BNI
    account_number VARCHAR(60) NOT NULL,
    account_holder_name VARCHAR(120) NOT NULL,
    is_verified BOOLEAN NOT NULL DEFAULT FALSE,
    is_primary BOOLEAN NOT NULL DEFAULT TRUE,
    created_at TIMESTAMPTZ DEFAULT CURRENT_TIMESTAMP,
    UNIQUE (vendor_id, bank_name, account_number)
);

-- -------------------------------------------------------------
-- 2. KATALOG PRODUK, KATEGORI & VARIAN
-- -------------------------------------------------------------
CREATE TABLE categories (
    id INT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    parent_id INT REFERENCES categories(id) ON DELETE SET NULL,
    name VARCHAR(100) NOT NULL,
    slug VARCHAR(120) UNIQUE NOT NULL,
    icon_svg TEXT,
    level SMALLINT NOT NULL DEFAULT 1,
    sort_order INT NOT NULL DEFAULT 0,
    is_active BOOLEAN NOT NULL DEFAULT TRUE
);

CREATE TABLE products (
    id BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    public_id UUID DEFAULT gen_random_uuid() UNIQUE NOT NULL,
    vendor_id BIGINT NOT NULL REFERENCES vendors(id) ON DELETE RESTRICT,
    category_id INT NOT NULL REFERENCES categories(id) ON DELETE RESTRICT,
    sku VARCHAR(64) NOT NULL,
    name VARCHAR(200) NOT NULL,
    slug VARCHAR(240) UNIQUE NOT NULL,
    description TEXT NOT NULL,
    condition_grade VARCHAR(50) NOT NULL DEFAULT 'Bekas Wajar',
    is_active BOOLEAN NOT NULL DEFAULT TRUE,
    deleted_at TIMESTAMPTZ NULL, -- Soft Delete
    created_at TIMESTAMPTZ DEFAULT CURRENT_TIMESTAMP,
    updated_at TIMESTAMPTZ DEFAULT CURRENT_TIMESTAMP,
    UNIQUE (vendor_id, sku)
);

CREATE TABLE product_variants (
    id BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    product_id BIGINT NOT NULL REFERENCES products(id) ON DELETE CASCADE,
    variant_sku VARCHAR(64) UNIQUE NOT NULL,
    name VARCHAR(100) NOT NULL DEFAULT 'Standar', -- Warna/Ukuran (e.g. Size 42 / Cokelat)
    price NUMERIC(15,2) NOT NULL CHECK (price >= 0),
    stock_quantity INT NOT NULL DEFAULT 0 CHECK (stock_quantity >= 0),
    reserved_quantity INT NOT NULL DEFAULT 0 CHECK (reserved_quantity >= 0),
    weight_grams INT NOT NULL DEFAULT 500 CHECK (weight_grams > 0),
    is_active BOOLEAN NOT NULL DEFAULT TRUE
);

CREATE TABLE product_images (
    id BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    product_id BIGINT NOT NULL REFERENCES products(id) ON DELETE CASCADE,
    variant_id BIGINT REFERENCES product_variants(id) ON DELETE SET NULL,
    image_url VARCHAR(255) NOT NULL,
    sort_order INT NOT NULL DEFAULT 0,
    is_primary BOOLEAN NOT NULL DEFAULT FALSE
);

-- -------------------------------------------------------------
-- 3. KERANJANG BELANJA LINTAS TOKO
-- -------------------------------------------------------------
CREATE TABLE carts (
    id BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    user_id BIGINT UNIQUE NOT NULL REFERENCES users(id) ON DELETE CASCADE,
    updated_at TIMESTAMPTZ DEFAULT CURRENT_TIMESTAMP
);

CREATE TABLE cart_items (
    id BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    cart_id BIGINT NOT NULL REFERENCES carts(id) ON DELETE CASCADE,
    product_id BIGINT NOT NULL REFERENCES products(id) ON DELETE CASCADE,
    variant_id BIGINT NOT NULL REFERENCES product_variants(id) ON DELETE CASCADE,
    vendor_id BIGINT NOT NULL REFERENCES vendors(id) ON DELETE CASCADE,
    quantity INT NOT NULL DEFAULT 1 CHECK (quantity > 0),
    is_selected BOOLEAN NOT NULL DEFAULT TRUE, -- Untuk checkout parsial
    created_at TIMESTAMPTZ DEFAULT CURRENT_TIMESTAMP,
    UNIQUE (cart_id, variant_id)
);

-- -------------------------------------------------------------
-- 4. TRANSAKSI INDUK & SUB-PESANAN (ORDER SPLITTING)
-- -------------------------------------------------------------
CREATE TABLE master_transactions (
    id BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    transaction_code VARCHAR(64) UNIQUE NOT NULL, -- e.g. TRX-20261017-9921
    buyer_user_id BIGINT NOT NULL REFERENCES users(id) ON DELETE RESTRICT,
    total_goods_amount NUMERIC(15,2) NOT NULL CHECK (total_goods_amount >= 0),
    total_shipping_amount NUMERIC(15,2) NOT NULL CHECK (total_shipping_amount >= 0),
    platform_discount_amount NUMERIC(15,2) NOT NULL DEFAULT 0.00,
    platform_service_fee NUMERIC(15,2) NOT NULL DEFAULT 1000.00,
    grand_total_payable NUMERIC(15,2) NOT NULL CHECK (grand_total_payable >= 0),
    payment_gateway_ref VARCHAR(100), -- Transaction ID Midtrans / Xendit
    payment_method VARCHAR(50),      -- 'bca_va', 'qris', 'gopay', 'shopeepay'
    payment_status tx_payment_status NOT NULL DEFAULT 'menunggu_pembayaran',
    paid_at TIMESTAMPTZ,
    expires_at TIMESTAMPTZ NOT NULL,
    created_at TIMESTAMPTZ DEFAULT CURRENT_TIMESTAMP
);

CREATE TABLE orders (
    id BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    master_transaction_id BIGINT NOT NULL REFERENCES master_transactions(id) ON DELETE RESTRICT,
    vendor_id BIGINT NOT NULL REFERENCES vendors(id) ON DELETE RESTRICT,
    sub_order_number VARCHAR(64) UNIQUE NOT NULL, -- e.g. ORD-20261017-V1-001
    buyer_user_id BIGINT NOT NULL REFERENCES users(id) ON DELETE RESTRICT,
    shipping_address_snapshot JSONB NOT NULL,
    goods_subtotal NUMERIC(15,2) NOT NULL CHECK (goods_subtotal >= 0),
    shipping_cost NUMERIC(15,2) NOT NULL CHECK (shipping_cost >= 0),
    vendor_discount_amount NUMERIC(15,2) NOT NULL DEFAULT 0.00,
    commission_rate_snapshot NUMERIC(5,2) NOT NULL DEFAULT 5.00,
    platform_commission_amount NUMERIC(15,2) NOT NULL DEFAULT 0.00,
    seller_net_earnings NUMERIC(15,2) GENERATED ALWAYS AS (goods_subtotal - vendor_discount_amount - platform_commission_amount) STORED,
    order_status sub_order_status NOT NULL DEFAULT 'menunggu_pembayaran',
    courier_code VARCHAR(30) NOT NULL, -- 'jne', 'sicepat', 'jnt'
    courier_service VARCHAR(30) NOT NULL, -- 'REG', 'YES', 'BEST'
    waybill_number VARCHAR(100), -- Nomor Resi Kurir
    shipped_at TIMESTAMPTZ,
    delivered_at TIMESTAMPTZ,
    completed_at TIMESTAMPTZ,
    created_at TIMESTAMPTZ DEFAULT CURRENT_TIMESTAMP,
    updated_at TIMESTAMPTZ DEFAULT CURRENT_TIMESTAMP
);

CREATE TABLE order_items (
    id BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    order_id BIGINT NOT NULL REFERENCES orders(id) ON DELETE RESTRICT,
    product_id BIGINT NOT NULL REFERENCES products(id) ON DELETE RESTRICT,
    variant_id BIGINT NOT NULL REFERENCES product_variants(id) ON DELETE RESTRICT,
    product_name_snapshot VARCHAR(200) NOT NULL,
    variant_name_snapshot VARCHAR(100) NOT NULL,
    unit_price_snapshot NUMERIC(15,2) NOT NULL CHECK (unit_price_snapshot >= 0),
    quantity INT NOT NULL CHECK (quantity > 0),
    line_total NUMERIC(15,2) GENERATED ALWAYS AS (unit_price_snapshot * quantity) STORED
);

-- -------------------------------------------------------------
-- 5. REKENING BERSAMA (ESCROW) & DOMPET PENJUAL (SELLER BALANCE)
-- -------------------------------------------------------------
CREATE TABLE platform_escrow_ledger (
    id BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    master_transaction_id BIGINT NOT NULL REFERENCES master_transactions(id) ON DELETE RESTRICT,
    order_id BIGINT UNIQUE NOT NULL REFERENCES orders(id) ON DELETE RESTRICT,
    held_amount NUMERIC(15,2) NOT NULL CHECK (held_amount >= 0),
    state escrow_state NOT NULL DEFAULT 'holding',
    released_at TIMESTAMPTZ,
    refunded_at TIMESTAMPTZ,
    created_at TIMESTAMPTZ DEFAULT CURRENT_TIMESTAMP
);

CREATE TABLE seller_wallets (
    vendor_id BIGINT PRIMARY KEY REFERENCES vendors(id) ON DELETE RESTRICT,
    available_balance NUMERIC(15,2) NOT NULL DEFAULT 0.00 CHECK (available_balance >= 0),
    pending_payout_balance NUMERIC(15,2) NOT NULL DEFAULT 0.00 CHECK (pending_payout_balance >= 0),
    total_withdrawn NUMERIC(15,2) NOT NULL DEFAULT 0.00,
    updated_at TIMESTAMPTZ DEFAULT CURRENT_TIMESTAMP
);

CREATE TABLE seller_wallet_mutations (
    id BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    vendor_id BIGINT NOT NULL REFERENCES vendors(id) ON DELETE RESTRICT,
    order_id BIGINT REFERENCES orders(id) ON DELETE SET NULL,
    mutation_type wallet_mutation_type NOT NULL,
    amount NUMERIC(15,2) NOT NULL,
    balance_after NUMERIC(15,2) NOT NULL,
    reference_number VARCHAR(100) NOT NULL,
    description TEXT NOT NULL,
    created_at TIMESTAMPTZ DEFAULT CURRENT_TIMESTAMP
);

CREATE TABLE payout_requests (
    id BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    payout_code VARCHAR(60) UNIQUE NOT NULL, -- e.g. WD-20261017-001
    vendor_id BIGINT NOT NULL REFERENCES vendors(id) ON DELETE RESTRICT,
    bank_account_id BIGINT NOT NULL REFERENCES vendor_bank_accounts(id) ON DELETE RESTRICT,
    amount NUMERIC(15,2) NOT NULL CHECK (amount >= 50000), -- Min penarikan Rp 50.000
    fee NUMERIC(15,2) NOT NULL DEFAULT 0.00,
    status payout_status NOT NULL DEFAULT 'pending',
    transfer_proof_url VARCHAR(255),
    processed_by BIGINT REFERENCES users(id),
    processed_at TIMESTAMPTZ,
    created_at TIMESTAMPTZ DEFAULT CURRENT_TIMESTAMP
);

-- -------------------------------------------------------------
-- 6. MESIN PROMOSI & VOUCHER
-- -------------------------------------------------------------
CREATE TABLE promotions (
    id BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    vendor_id BIGINT REFERENCES vendors(id) ON DELETE CASCADE, -- NULL = Voucher Platform
    code VARCHAR(50) UNIQUE NOT NULL,
    title VARCHAR(150) NOT NULL,
    discount_type VARCHAR(20) NOT NULL CHECK (discount_type IN ('percentage', 'fixed_amount', 'free_shipping')),
    discount_value NUMERIC(15,2) NOT NULL CHECK (discount_value > 0),
    max_discount_cap NUMERIC(15,2),
    min_order_spend NUMERIC(15,2) NOT NULL DEFAULT 0.00,
    total_quota INT NOT NULL,
    used_quota INT NOT NULL DEFAULT 0,
    user_usage_limit INT NOT NULL DEFAULT 1,
    start_date TIMESTAMPTZ NOT NULL,
    end_date TIMESTAMPTZ NOT NULL,
    is_active BOOLEAN NOT NULL DEFAULT TRUE
);

CREATE TABLE promotion_redemptions (
    id BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    promotion_id BIGINT NOT NULL REFERENCES promotions(id) ON DELETE RESTRICT,
    user_id BIGINT NOT NULL REFERENCES users(id) ON DELETE RESTRICT,
    order_id BIGINT NOT NULL REFERENCES orders(id) ON DELETE RESTRICT,
    discount_given NUMERIC(15,2) NOT NULL,
    redeemed_at TIMESTAMPTZ DEFAULT CURRENT_TIMESTAMP,
    UNIQUE (promotion_id, user_id, order_id)
);

-- -------------------------------------------------------------
-- 7. CHAT LANGSUNG (IN-APP REALTIME CHAT)
-- -------------------------------------------------------------
CREATE TABLE chat_conversations (
    id BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    buyer_user_id BIGINT NOT NULL REFERENCES users(id) ON DELETE RESTRICT,
    vendor_id BIGINT NOT NULL REFERENCES vendors(id) ON DELETE RESTRICT,
    last_message_at TIMESTAMPTZ DEFAULT CURRENT_TIMESTAMP,
    created_at TIMESTAMPTZ DEFAULT CURRENT_TIMESTAMP,
    UNIQUE (buyer_user_id, vendor_id)
);

CREATE TABLE chat_messages (
    id BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    conversation_id BIGINT NOT NULL REFERENCES chat_conversations(id) ON DELETE CASCADE,
    sender_user_id BIGINT NOT NULL REFERENCES users(id) ON DELETE RESTRICT,
    message_type VARCHAR(20) NOT NULL DEFAULT 'text' CHECK (message_type IN ('text', 'image', 'product_link', 'offer')),
    content TEXT NOT NULL,
    attached_product_id BIGINT REFERENCES products(id) ON DELETE SET NULL,
    is_read BOOLEAN NOT NULL DEFAULT FALSE,
    created_at TIMESTAMPTZ DEFAULT CURRENT_TIMESTAMP
);

-- -------------------------------------------------------------
-- 8. PEMBUKUAN ERP PENJUAL (MULTI-TENANT ISOLATED)
-- -------------------------------------------------------------
CREATE TABLE vendor_chart_of_accounts (
    id BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    vendor_id BIGINT NOT NULL REFERENCES vendors(id) ON DELETE CASCADE,
    code VARCHAR(15) NOT NULL,
    name VARCHAR(100) NOT NULL,
    category VARCHAR(30) NOT NULL,
    normal_balance VARCHAR(10) NOT NULL,
    is_active BOOLEAN NOT NULL DEFAULT TRUE,
    UNIQUE (vendor_id, code)
);

CREATE TABLE vendor_journals (
    id BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    vendor_id BIGINT NOT NULL REFERENCES vendors(id) ON DELETE CASCADE,
    order_id BIGINT REFERENCES orders(id) ON DELETE SET NULL,
    entry_number VARCHAR(60) NOT NULL,
    entry_date DATE NOT NULL DEFAULT CURRENT_DATE,
    description TEXT NOT NULL,
    debit_code VARCHAR(15) NOT NULL,
    credit_code VARCHAR(15) NOT NULL,
    amount NUMERIC(15,2) NOT NULL CHECK (amount > 0),
    created_at TIMESTAMPTZ DEFAULT CURRENT_TIMESTAMP,
    UNIQUE (vendor_id, entry_number)
);

-- -------------------------------------------------------------
-- INDEKS PERFORMA TINGGI & PARTISI
-- -------------------------------------------------------------
CREATE INDEX idx_products_ft_search ON products USING gin (name gin_trgm_ops, description gin_trgm_ops);
CREATE INDEX idx_orders_vendor_status ON orders (vendor_id, order_status, created_at DESC);
CREATE INDEX idx_orders_master ON orders (master_transaction_id);
CREATE INDEX idx_chat_msg_conv ON chat_messages (conversation_id, created_at DESC);
CREATE INDEX idx_cart_user ON cart_items (cart_id, vendor_id);
```

---

## 4. Mekanisme Kunci: Penanganan Stok Konkuren (*Two-Phase Stock Lock*)

Ketika ribuan pembeli checkout bersamaan:

```sql
-- 1. Kunci baris varian saat pembeli memulai sesi pembayaran checkout:
SELECT stock_quantity, reserved_quantity 
FROM product_variants 
WHERE id = :variant_id 
FOR UPDATE;

-- 2. Validasi stok riil tersedia:
-- IF (stock_quantity - reserved_quantity) >= :requested_qty THEN:
UPDATE product_variants 
SET reserved_quantity = reserved_quantity + :requested_qty 
WHERE id = :variant_id;

-- 3. Saat pembayaran LUNAS diverifikasi via Webhook:
UPDATE product_variants 
SET stock_quantity = stock_quantity - :requested_qty,
    reserved_quantity = reserved_quantity - :requested_qty 
WHERE id = :variant_id;

-- 4. Jika pesanan KADALUARSA / Batal:
UPDATE product_variants 
SET reserved_quantity = reserved_quantity - :requested_qty 
WHERE id = :variant_id;
```

---

## 5. Mekanisme Rilis Escrow Otomatis (Database Trigger / Worker)

Ketika `order_status` pada tabel `orders` diperbarui menjadi `'selesai'`:

```sql
CREATE OR REPLACE FUNCTION fn_release_order_escrow()
RETURNS TRIGGER AS $$
BEGIN
    IF NEW.order_status = 'selesai' AND OLD.order_status <> 'selesai' THEN
        -- 1. Perbarui status escrow ledger menjadi released
        UPDATE platform_escrow_ledger 
        SET state = 'released', released_at = CURRENT_TIMESTAMP 
        WHERE order_id = NEW.id;

        -- 2. Tambahkan dana bersih ke dompet saldo penjual
        UPDATE seller_wallets 
        SET available_balance = available_balance + NEW.seller_net_earnings,
            updated_at = CURRENT_TIMESTAMP 
        WHERE vendor_id = NEW.vendor_id;

        -- 3. Catat audit mutasi dompet
        INSERT INTO seller_wallet_mutations (
            vendor_id, order_id, mutation_type, amount, balance_after, reference_number, description
        )
        SELECT 
            NEW.vendor_id, 
            NEW.id, 
            'order_income', 
            NEW.seller_net_earnings,
            w.available_balance,
            NEW.sub_order_number,
            'Pencairan dana pesanan selesai ref: ' || NEW.sub_order_number
        FROM seller_wallets w 
        WHERE w.vendor_id = NEW.vendor_id;
    END IF;
    RETURN NEW;
END;
$$ LANGUAGE plpgsql;

CREATE TRIGGER trg_release_order_escrow
AFTER UPDATE OF order_status ON orders
FOR EACH ROW
EXECUTE FUNCTION fn_release_order_escrow();
```
