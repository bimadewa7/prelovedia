# Rencana Migrasi Prelovedia: Local Database ke PostgreSQL (Supabase), GitHub, dan Vercel

Dokumen ini merinci rencana teknis langkah demi langkah untuk memigrasikan **Prelovedia** dari penyimpanan browser lokal (`localStorage` pada `assets/js/db.js` dan draf MySQL `database/schema.sql`) menuju arsitektur produksi berbasis **PostgreSQL 16 di Supabase**, manajemen kode di **GitHub**, dan deployment global di **Vercel**.

Seluruh rencana dirancang sesuai prinsip proyek pada `AGENTS.md`: mempertahankan antarmuka **HTML5, CSS3, dan Vanilla JavaScript** yang ringan tanpa memaksakan *framework* berat, menjaga modul tetap kecil, serta mendokumentasikan seluruh aturan bisnis secara eksplisit.

---

## Daftar Isi

1. [Ringkasan Arsitektur Saat Ini vs Target Produksi](#1-ringkasan-arsitektur-saat-ini-vs-target-produksi)
2. [Aturan Bisnis Inti yang Wajib Dijaga di Database](#2-aturan-bisnis-inti-yang-wajib-dijaga-di-database)
3. [Tahap 1: Desain & Migrasi Skema PostgreSQL di Supabase](#3-tahap-1-desain--migrasi-skema-postgresql-di-supabase)
4. [Tahap 2: Supabase Auth, Row Level Security (RLS), & Fungsi RPC](#4-tahap-2-supabase-auth-row-level-security-rls--fungsi-rpc)
5. [Tahap 3: Migrasi File & Gambar Base64 ke Supabase Storage](#5-tahap-3-migrasi-file--gambar-base64-ke-supabase-storage)
6. [Tahap 4: Refactor Modul JavaScript Tanpa Merombak UI](#6-tahap-4-refactor-modul-javascript-tanpa-merombak-ui)
7. [Tahap 5: Seeding Data Awal & Akun Demo](#7-tahap-5-seeding-data-awal--akun-demo)
8. [Tahap 6: Persiapan Repository & Upload ke GitHub](#8-tahap-6-persiapan-repository--upload-ke-github)
9. [Tahap 7: Deployment ke Vercel & Integrasi Domain/Auth](#9-tahap-7-deployment-ke-vercel--integrasi-domainauth)
10. [Tahap 8: Checklist Verifikasi End-to-End & Rencana Rollback](#10-tahap-8-checklist-verifikasi-end-to-end--rencana-rollback)

---

## 1. Ringkasan Arsitektur Saat Ini vs Target Produksi

### Kondisi Saat Ini
- **Penyimpanan Data:** Seluruh 17 koleksi data disimpan di browser per perangkat (`localStorage` key `shopme_preloved_db_v4` di `assets/js/db.js`, batas kuota sekitar 5 MB).
- **Skema Lama:** `database/schema.sql` masih memakai sintaks MySQL (`AUTO_INCREMENT`, `TINYINT(1)`, `ENUM` inline) dan belum memuat tabel/kolom terbaru seperti `banners`, `login_showcase_image`, aturan `auto_complete_days`, `return_window_days`, maupun varian `JSONB`.
- **Autentikasi:** *Session ID* disimpan di `localStorage` (`shopme_current_user_id`) dengan *hashing* SHA-256 di sisi klien.
- **Media Gambar:** Hasil *crop* foto produk, QRIS toko, banner Admin, dan bukti transfer disimpan sebagai string `DataURL` (Base64) di dalam JSON `localStorage`.
- **Repository:** Direktori proyek belum diinisialisasi dengan Git (`.git` belum ada).

### Arsitektur Target
```mermaid
flowchart LR
  User["Browser Pengguna\n(Desktop & Mobile)"] --> Vercel["Vercel Edge Network\n(index.html, login.html,\nvendor.html, erp.html)"]
  GitHub["GitHub Repository\n(main & preview branches)"] -->|Auto Deploy CI/CD| Vercel
  User -->|HTTPS + JWT Session| SupaAuth["Supabase Auth\n(Email/Password & Role)"]
  User -->|PostgREST & RPC| SupaDB["Supabase PostgreSQL 16\n(17 Tabel + RLS + Transaksi)"]
  User -->|Upload File Biner| SupaStorage["Supabase Storage\n(Public & Private Buckets)"]
  SupaCron["pg_cron Terjadwal"] -->|Auto-Complete & Expire| SupaDB
```

| Komponen | Sebelumnya (Lokal) | Target Produksi |
|---|---|---|
| **Frontend UI** | HTML, CSS, Vanilla JS | Tetap HTML, CSS, Vanilla JS (0 perubahan tampilan) |
| **Database Utama** | `localStorage` (`assets/js/db.js`) | Supabase PostgreSQL 16 |
| **Autentikasi** | `shopme_current_user_id` lokal | Supabase Auth (JWT + `public.profiles`) |
| **Otorisasi Data** | Filter array `if (role === ...)` di JS | PostgreSQL Row Level Security (RLS) |
| **Transaksi Kritis** | Mutasi array sinkron di memori | PostgreSQL RPC Functions (`SECURITY DEFINER` / Atomik) |
| **Penyimpanan Foto** | String Base64 di `localStorage` | Supabase Storage CDN (4 Bucket terpisah) |
| **Source Control** | Folder lokal Windows | GitHub Repository (`main` + PR Preview) |
| **Web Hosting** | Buka file lokal / Live Server | Vercel (Global CDN + HTTPS otomatis) |

---

## 2. Aturan Bisnis Inti yang Wajib Dijaga di Database

Sesuai pedoman proyek, seluruh aturan bisnis di bawah ini tidak boleh hanya divalidasi di antarmuka browser, melainkan wajib dikunci di level PostgreSQL (Constraint, RLS, dan RPC):

1. **Checkout Satu Toko per Pesanan (Single-Vendor Order):**
   - Pembeli dapat menyimpan barang dari berbagai toko di keranjang, tetapi satu transaksi *checkout* (`orders`) hanya memproses barang dari tepat satu `vendor_id` aktif.
   - Nilai `commission_rate_snapshot`, `commission_amount`, `unit_price_snapshot`, dan `product_name_snapshot` dibekukan saat pesanan dibuat agar perubahan harga atau komisi di masa depan tidak mengubah histori transaksi.
2. **Penguncian Stok Anti-Oversell (Barang Preloved Stok Terbatas):**
   - Mayoritas barang preloved memiliki stok 1 hingga 3 unit. Saat *checkout*, database wajib mengunci baris produk (`SELECT ... FOR UPDATE`), memastikan stok utama maupun stok varian mencukupi (`stock >= qty`), mengurangi stok, dan mencatat baris audit di `stock_movements` (`movement_type = 'penjualan'`) dalam satu transaksi atomik.
   - Penyesuaian stok manual oleh penjual wajib menolak hasil akhir stok negatif (`stock_quantity >= 0`).
3. **Alur Pembayaran Manual & Bukti Transfer Privat:**
   - Pembayaran dilakukan langsung ke rekening/QRIS toko (`vendor_payment_methods`).
   - Unggahan struk transfer (`payment_submissions`) mengubah status menjadi `menunggu_konfirmasi` / `menunggu_verifikasi`.
   - File bukti transfer bersifat sensitif dan hanya boleh diakses oleh Pembeli pemilik pesanan, Penjual pemilik toko terkait, dan Admin platform menggunakan *Signed URL*.
4. **Batas Waktu Otomatis (`auto_complete_days` & `return_window_days`):**
   - Pesanan berstatus `dikirim` yang melewati batas `auto_complete_days` (default 2 hari / 48 jam sejak `shipped_at`) tanpa pengajuan komplain otomatis ditandai `selesai` (`auto_completed = true`).
   - Pengajuan retur oleh pembeli hanya diizinkan pada jendela `return_window_days` sejak pesanan dikirim/diterima.
   - Pembatalan pesanan sebelum dikirim wajib mengembalikan stok produk dan mencatat `stock_movements` (`movement_type = 'pembatalan'`).
5. **Isolasi Akuntansi Privat UMKM (Modul ME di `erp.html`):**
   - Data `accounts` (COA), `journal_entries`, dan `journal_lines` bersifat privat milik masing-masing `vendor_id`. Penjual lain maupun publik dilarang keras membaca pembukuan toko lain.
   - Setiap jurnal berstatus `posted` wajib berimbang: `SUM(debit) = SUM(credit)` dan `SUM(debit) > 0`, minimal terdiri dari 2 baris akun aktif milik vendor tersebut.
6. **Provisioning Otomatis Saat Registrasi Penjual:**
   - Pendaftaran akun dengan peran `vendor` wajib secara atomik membuat profil toko di `vendors`, menanamkan 11 akun COA standar (`1-1001` Kas Tunai hingga `6-6002` Beban Pengemasan), dan menyiapkan 1 metode pembayaran awal.

---

## 3. Tahap 1: Desain & Migrasi Skema PostgreSQL di Supabase

Buat struktur folder `supabase/migrations/` di proyek, lalu siapkan skrip migrasi utama `supabase/migrations/20261202000001_init_prelovedia.sql`.

### Pemetaan Perubahan Tipe Data (MySQL/JS ke PostgreSQL)
- `INT AUTO_INCREMENT` diubah menjadi `BIGINT GENERATED BY DEFAULT AS IDENTITY` (memudahkan migrasi ID numerik data awal `1..14` sekaligus otomatis melanjutkan sequence).
- `users.id` dihubungkan langsung ke `auth.users(id)` bertipe `UUID` melalui tabel `public.profiles`.
- `TINYINT(1)` diubah menjadi `BOOLEAN`.
- `variants_json TEXT` diubah menjadi `variants JSONB DEFAULT '[]'::jsonb`.
- `DATETIME` / `TIMESTAMP` diubah menjadi `TIMESTAMPTZ DEFAULT now()`.
- `DECIMAL(12,2)` diubah menjadi `NUMERIC(14,2)` untuk presisi nilai Rupiah tanpa galat *floating-point*.

### Skrip Inti DDL PostgreSQL (`20261202000001_init_prelovedia.sql`)

```sql
-- Ekstensi standar
CREATE EXTENSION IF NOT EXISTS "pgcrypto";
CREATE EXTENSION IF NOT EXISTS "pg_trgm";

-- Tipe ENUM Domain Prelovedia
CREATE TYPE user_role AS ENUM ('buyer', 'vendor', 'admin');
CREATE TYPE user_status AS ENUM ('active', 'suspended');
CREATE TYPE vendor_status AS ENUM ('aktif', 'cuti', 'tutup', 'ditangguhkan');
CREATE TYPE payment_method_type AS ENUM ('bank_transfer', 'ewallet', 'qris');
CREATE TYPE product_status AS ENUM ('aktif', 'draft', 'diarsipkan');
CREATE TYPE order_status_type AS ENUM (
  'menunggu_pembayaran',
  'menunggu_konfirmasi',
  'diproses',
  'dikirim',
  'mengajukan_retur',
  'retur',
  'selesai',
  'dibatalkan'
);
CREATE TYPE payment_status_type AS ENUM ('belum_dibayar', 'menunggu_verifikasi', 'diterima', 'ditolak', 'dibatalkan');
CREATE TYPE stock_movement_type AS ENUM ('stok_awal', 'penjualan', 'pembatalan', 'penyesuaian');
CREATE TYPE coa_type AS ENUM ('aset', 'liabilitas', 'ekuitas', 'pendapatan', 'hpp', 'beban');
CREATE TYPE journal_source_type AS ENUM ('manual', 'order_ref');
CREATE TYPE journal_status_type AS ENUM ('posted', 'draft');
CREATE TYPE review_mod_status AS ENUM ('disetujui', 'menunggu', 'ditolak');

-- 1. Profiles (Sinkron 1:1 dengan auth.users Supabase)
CREATE TABLE public.profiles (
  id UUID PRIMARY KEY REFERENCES auth.users(id) ON DELETE CASCADE,
  name VARCHAR(100) NOT NULL,
  email VARCHAR(150) NOT NULL UNIQUE,
  role user_role NOT NULL DEFAULT 'buyer',
  status user_status NOT NULL DEFAULT 'active',
  created_at TIMESTAMPTZ NOT NULL DEFAULT now(),
  updated_at TIMESTAMPTZ NOT NULL DEFAULT now()
);

-- 2. Vendors (Toko Penjual)
CREATE TABLE public.vendors (
  id BIGINT GENERATED BY DEFAULT AS IDENTITY PRIMARY KEY,
  owner_user_id UUID NOT NULL UNIQUE REFERENCES public.profiles(id) ON DELETE CASCADE,
  store_name VARCHAR(120) NOT NULL,
  city VARCHAR(80) DEFAULT 'Indonesia',
  description TEXT DEFAULT '',
  whatsapp_number VARCHAR(30) DEFAULT '',
  status vendor_status NOT NULL DEFAULT 'aktif',
  created_at TIMESTAMPTZ NOT NULL DEFAULT now(),
  updated_at TIMESTAMPTZ NOT NULL DEFAULT now()
);

-- 3. Vendor Payment Methods
CREATE TABLE public.vendor_payment_methods (
  id BIGINT GENERATED BY DEFAULT AS IDENTITY PRIMARY KEY,
  vendor_id BIGINT NOT NULL REFERENCES public.vendors(id) ON DELETE CASCADE,
  type payment_method_type NOT NULL DEFAULT 'bank_transfer',
  display_name VARCHAR(100) NOT NULL,
  account_name VARCHAR(100) NOT NULL,
  account_number VARCHAR(100),
  instructions TEXT,
  qr_image_path TEXT,
  is_active BOOLEAN NOT NULL DEFAULT true,
  created_at TIMESTAMPTZ NOT NULL DEFAULT now()
);

-- 4. Products (Katalog Barang Preloved)
CREATE TABLE public.products (
  id BIGINT GENERATED BY DEFAULT AS IDENTITY PRIMARY KEY,
  vendor_id BIGINT NOT NULL REFERENCES public.vendors(id) ON DELETE CASCADE,
  name VARCHAR(200) NOT NULL,
  category VARCHAR(60) NOT NULL DEFAULT 'Pakaian',
  description TEXT NOT NULL,
  condition_desc VARCHAR(120) NOT NULL DEFAULT 'Kondisi Baik',
  price NUMERIC(14, 2) NOT NULL CHECK (price >= 0),
  original_price NUMERIC(14, 2) CHECK (original_price IS NULL OR original_price >= price),
  stock_quantity INT NOT NULL DEFAULT 1 CHECK (stock_quantity >= 0),
  has_variants BOOLEAN NOT NULL DEFAULT false,
  variant_name VARCHAR(60),
  variants JSONB NOT NULL DEFAULT '[]'::jsonb,
  status product_status NOT NULL DEFAULT 'aktif',
  is_active BOOLEAN NOT NULL DEFAULT true,
  created_at TIMESTAMPTZ NOT NULL DEFAULT now(),
  updated_at TIMESTAMPTZ NOT NULL DEFAULT now()
);

-- 5. Product Images
CREATE TABLE public.product_images (
  id BIGINT GENERATED BY DEFAULT AS IDENTITY PRIMARY KEY,
  product_id BIGINT NOT NULL REFERENCES public.products(id) ON DELETE CASCADE,
  image_path TEXT NOT NULL,
  sort_order INT NOT NULL DEFAULT 0,
  is_primary BOOLEAN NOT NULL DEFAULT false,
  created_at TIMESTAMPTZ NOT NULL DEFAULT now()
);

-- 6. Promotional Banners (Beranda & Deals)
CREATE TABLE public.banners (
  id BIGINT GENERATED BY DEFAULT AS IDENTITY PRIMARY KEY,
  title VARCHAR(160) NOT NULL,
  subtitle TEXT DEFAULT '',
  image_url TEXT NOT NULL,
  cta_text VARCHAR(80) NOT NULL DEFAULT 'Jelajahi Koleksi',
  target_action VARCHAR(120) NOT NULL DEFAULT 'explore',
  placement VARCHAR(30) NOT NULL DEFAULT 'home' CHECK (placement IN ('home', 'deals')),
  is_active BOOLEAN NOT NULL DEFAULT true,
  created_at TIMESTAMPTZ NOT NULL DEFAULT now()
);

-- 7. Marketplace Config (Singleton Row id = 1)
CREATE TABLE public.marketplace_config (
  id INT PRIMARY KEY DEFAULT 1 CHECK (id = 1),
  commission_type VARCHAR(20) NOT NULL DEFAULT 'percentage',
  commission_value NUMERIC(5, 2) NOT NULL DEFAULT 5.00,
  auto_complete_days INT NOT NULL DEFAULT 2 CHECK (auto_complete_days BETWEEN 1 AND 30),
  return_window_days INT NOT NULL DEFAULT 2 CHECK (return_window_days BETWEEN 1 AND 14),
  login_showcase_image TEXT NOT NULL DEFAULT 'mascot:rotate',
  updated_by UUID REFERENCES public.profiles(id),
  updated_at TIMESTAMPTZ NOT NULL DEFAULT now()
);

-- 8. Orders
CREATE TABLE public.orders (
  id BIGINT GENERATED BY DEFAULT AS IDENTITY PRIMARY KEY,
  order_number VARCHAR(50) NOT NULL UNIQUE,
  buyer_user_id UUID NOT NULL REFERENCES public.profiles(id),
  vendor_id BIGINT NOT NULL REFERENCES public.vendors(id),
  recipient_name VARCHAR(100) NOT NULL,
  recipient_phone VARCHAR(30) NOT NULL,
  shipping_address TEXT NOT NULL,
  shipping_notes TEXT,
  subtotal NUMERIC(14, 2) NOT NULL DEFAULT 0,
  commission_rate_snapshot NUMERIC(5, 2) NOT NULL DEFAULT 5.00,
  commission_amount NUMERIC(14, 2) NOT NULL DEFAULT 0,
  total NUMERIC(14, 2) NOT NULL DEFAULT 0,
  order_status order_status_type NOT NULL DEFAULT 'menunggu_pembayaran',
  payment_status payment_status_type NOT NULL DEFAULT 'belum_dibayar',
  courier_name VARCHAR(60),
  tracking_number VARCHAR(100),
  cancellation_reason TEXT,
  rejection_reason TEXT,
  return_reason VARCHAR(150),
  return_notes TEXT,
  return_requested_at TIMESTAMPTZ,
  return_review_note TEXT,
  auto_completed BOOLEAN NOT NULL DEFAULT false,
  paid_at TIMESTAMPTZ,
  shipped_at TIMESTAMPTZ,
  completed_at TIMESTAMPTZ,
  created_at TIMESTAMPTZ NOT NULL DEFAULT now(),
  updated_at TIMESTAMPTZ NOT NULL DEFAULT now()
);

-- 9. Order Items
CREATE TABLE public.order_items (
  id BIGINT GENERATED BY DEFAULT AS IDENTITY PRIMARY KEY,
  order_id BIGINT NOT NULL REFERENCES public.orders(id) ON DELETE CASCADE,
  product_id BIGINT NOT NULL REFERENCES public.products(id),
  product_name_snapshot VARCHAR(200) NOT NULL,
  unit_price_snapshot NUMERIC(14, 2) NOT NULL,
  variant_name_snapshot VARCHAR(100),
  quantity INT NOT NULL CHECK (quantity > 0),
  line_total NUMERIC(14, 2) NOT NULL
);

-- 10. Payment Submissions
CREATE TABLE public.payment_submissions (
  id BIGINT GENERATED BY DEFAULT AS IDENTITY PRIMARY KEY,
  order_id BIGINT NOT NULL REFERENCES public.orders(id) ON DELETE CASCADE,
  method_snapshot VARCHAR(150) NOT NULL,
  proof_path TEXT NOT NULL,
  notes TEXT,
  status payment_status_type NOT NULL DEFAULT 'menunggu_verifikasi',
  reviewed_by UUID REFERENCES public.profiles(id),
  reviewed_at TIMESTAMPTZ,
  review_note TEXT,
  created_at TIMESTAMPTZ NOT NULL DEFAULT now()
);

-- 11. Stock Movements
CREATE TABLE public.stock_movements (
  id BIGINT GENERATED BY DEFAULT AS IDENTITY PRIMARY KEY,
  vendor_id BIGINT NOT NULL REFERENCES public.vendors(id) ON DELETE CASCADE,
  product_id BIGINT NOT NULL REFERENCES public.products(id) ON DELETE CASCADE,
  movement_type stock_movement_type NOT NULL,
  quantity INT NOT NULL,
  reference_type VARCHAR(50),
  reference_id BIGINT,
  reason VARCHAR(255) NOT NULL,
  created_by UUID NOT NULL REFERENCES public.profiles(id),
  created_at TIMESTAMPTZ NOT NULL DEFAULT now()
);

-- 12. Accounts (COA Privat per Vendor)
CREATE TABLE public.accounts (
  id BIGINT GENERATED BY DEFAULT AS IDENTITY PRIMARY KEY,
  vendor_id BIGINT NOT NULL REFERENCES public.vendors(id) ON DELETE CASCADE,
  code VARCHAR(20) NOT NULL,
  name VARCHAR(100) NOT NULL,
  account_type coa_type NOT NULL,
  parent_account_id BIGINT REFERENCES public.accounts(id) ON DELETE SET NULL,
  is_active BOOLEAN NOT NULL DEFAULT true,
  created_at TIMESTAMPTZ NOT NULL DEFAULT now(),
  UNIQUE (vendor_id, code)
);

-- 13. Journal Entries (Header Jurnal ME)
CREATE TABLE public.journal_entries (
  id BIGINT GENERATED BY DEFAULT AS IDENTITY PRIMARY KEY,
  vendor_id BIGINT NOT NULL REFERENCES public.vendors(id) ON DELETE CASCADE,
  entry_number VARCHAR(50) NOT NULL,
  entry_date DATE NOT NULL,
  description VARCHAR(255) NOT NULL,
  source_type journal_source_type NOT NULL DEFAULT 'manual',
  order_reference_number VARCHAR(50),
  status journal_status_type NOT NULL DEFAULT 'posted',
  posted_at TIMESTAMPTZ DEFAULT now(),
  created_by UUID NOT NULL REFERENCES public.profiles(id),
  created_at TIMESTAMPTZ NOT NULL DEFAULT now(),
  UNIQUE (vendor_id, entry_number)
);

-- 14. Journal Lines (Baris Debit/Kredit)
CREATE TABLE public.journal_lines (
  id BIGINT GENERATED BY DEFAULT AS IDENTITY PRIMARY KEY,
  journal_entry_id BIGINT NOT NULL REFERENCES public.journal_entries(id) ON DELETE CASCADE,
  account_id BIGINT NOT NULL REFERENCES public.accounts(id),
  debit NUMERIC(14, 2) NOT NULL DEFAULT 0 CHECK (debit >= 0),
  credit NUMERIC(14, 2) NOT NULL DEFAULT 0 CHECK (credit >= 0),
  CHECK ((debit > 0 AND credit = 0) OR (credit > 0 AND debit = 0))
);

-- 15. Favorites, 16. Reviews, 17. Notifications & Audit Logs
CREATE TABLE public.favorites (
  id BIGINT GENERATED BY DEFAULT AS IDENTITY PRIMARY KEY,
  buyer_user_id UUID NOT NULL REFERENCES public.profiles(id) ON DELETE CASCADE,
  product_id BIGINT NOT NULL REFERENCES public.products(id) ON DELETE CASCADE,
  created_at TIMESTAMPTZ NOT NULL DEFAULT now(),
  UNIQUE (buyer_user_id, product_id)
);

CREATE TABLE public.reviews (
  id BIGINT GENERATED BY DEFAULT AS IDENTITY PRIMARY KEY,
  buyer_user_id UUID NOT NULL REFERENCES public.profiles(id) ON DELETE CASCADE,
  product_id BIGINT NOT NULL REFERENCES public.products(id) ON DELETE CASCADE,
  order_id BIGINT NOT NULL REFERENCES public.orders(id) ON DELETE CASCADE,
  rating SMALLINT NOT NULL CHECK (rating BETWEEN 1 AND 5),
  comment TEXT NOT NULL,
  moderation_status review_mod_status NOT NULL DEFAULT 'disetujui',
  created_at TIMESTAMPTZ NOT NULL DEFAULT now(),
  UNIQUE (order_id, product_id)
);

CREATE TABLE public.notifications (
  id BIGINT GENERATED BY DEFAULT AS IDENTITY PRIMARY KEY,
  user_id UUID NOT NULL REFERENCES public.profiles(id) ON DELETE CASCADE,
  type VARCHAR(50) NOT NULL,
  title VARCHAR(150) NOT NULL,
  body TEXT NOT NULL,
  target_type VARCHAR(50),
  target_id BIGINT,
  is_read BOOLEAN NOT NULL DEFAULT false,
  created_at TIMESTAMPTZ NOT NULL DEFAULT now()
);

CREATE TABLE public.audit_logs (
  id BIGINT GENERATED BY DEFAULT AS IDENTITY PRIMARY KEY,
  actor_user_id UUID NOT NULL REFERENCES public.profiles(id),
  vendor_id BIGINT REFERENCES public.vendors(id),
  action VARCHAR(100) NOT NULL,
  entity_type VARCHAR(50) NOT NULL,
  entity_id BIGINT,
  details JSONB,
  created_at TIMESTAMPTZ NOT NULL DEFAULT now()
);

-- Indeks Pencarian Cepat & Filter Katalog
CREATE INDEX idx_products_active_cat ON public.products(is_active, status, category);
CREATE INDEX idx_products_search_trgm ON public.products USING gin ((name || ' ' || description) gin_trgm_ops);
CREATE INDEX idx_orders_buyer ON public.orders(buyer_user_id, created_at DESC);
CREATE INDEX idx_orders_vendor ON public.orders(vendor_id, order_status, created_at DESC);
CREATE INDEX idx_journal_vendor_date ON public.journal_entries(vendor_id, entry_date DESC);
```

---

## 4. Tahap 2: Supabase Auth, Row Level Security (RLS), & Fungsi RPC

### A. Trigger Registrasi Pengguna & Provisioning Toko Otomatis
Buat trigger `on_auth_user_created` di `supabase/migrations/20261202000002_rls_and_rpc.sql` yang membaca `raw_user_meta_data` (`name`, `role`, `store_name`, `whatsapp_number`):
1. Menyisipkan baris ke `public.profiles`.
2. Jika `role = 'vendor'`, otomatis membuat baris di `public.vendors`, menyisipkan 11 akun COA standar (`1-1001` s/d `6-6002`), dan membuat metode pembayaran default.

### B. Matriks Kebijakan Row Level Security (RLS)
Aktifkan `ALTER TABLE ... ENABLE ROW LEVEL SECURITY;` pada seluruh 17 tabel dengan fungsi pembantu `public.my_role()` dan `public.my_vendor_id()`:

| Tabel | Public / Guest (`anon`) | Buyer (`authenticated`) | Vendor (`authenticated`) | Admin (`authenticated`) |
|---|---|---|---|---|
| `vendors`, `products`, `product_images`, `banners`, `marketplace_config` | `SELECT` data aktif | `SELECT` data aktif | `SELECT` semua + `INSERT/UPDATE` milik `my_vendor_id()` (khusus katalog/toko) | `ALL` (kelola banner, komisi, moderasi toko) |
| `favorites` | Ditolak | `SELECT/INSERT/DELETE` milik `auth.uid()` | Milik `auth.uid()` sendiri | `SELECT` |
| `orders`, `order_items` | Ditolak | `SELECT` pesanan sendiri; pembuatan via RPC | `SELECT/UPDATE` pesanan `vendor_id = my_vendor_id()` | `SELECT` semua pesanan |
| `payment_submissions` | Ditolak | `SELECT/INSERT` untuk order miliknya | `SELECT/UPDATE` untuk order tokonya | `SELECT` semua |
| `stock_movements` | Ditolak | Ditolak | `SELECT` milik `my_vendor_id()`; tulis via RPC | `SELECT` audit |
| `accounts`, `journal_entries`, `journal_lines` | **Ditolak Total** | **Ditolak Total** | **`ALL` khusus `vendor_id = my_vendor_id()`** | **Ditolak (Privat UMKM)** |

### C. Daftar Fungsi PostgreSQL RPC (Transaksi Atomik)
Gunakan `supabase.rpc(...)` untuk operasi lintas-tabel agar konsisten 100%:

1. `rpc('create_checkout_order', payload JSONB)`:
   - Validasi seluruh item berasal dari 1 `vendor_id` aktif.
   - Kunci baris produk dengan `FOR UPDATE`, validasi stok produk/varian, kurangi stok, simpan `orders` + `order_items` + `stock_movements` + `notifications` dalam satu transaksi.
2. `rpc('review_order_payment', { p_order_id, p_decision, p_note })`:
   - Validasi pemanggil adalah pemilik `vendor_id` pesanan terkait, perbarui `payment_submissions` serta status `orders` (`diproses` bila diterima, `menunggu_pembayaran` bila ditolak).
3. `rpc('cancel_order_and_restore_stock', { p_order_id, p_reason })`:
   - Batalkan pesanan yang belum dikirim, kembalikan `stock_quantity` (dan stok varian jika ada), serta catat `stock_movements` bertipe `pembatalan`.
4. `rpc('adjust_vendor_stock', { p_product_id, p_delta, p_reason })`:
   - Tolak jika `stock_quantity + p_delta < 0`, perbarui stok, dan catat mutasi `penyesuaian`.
5. `rpc('create_balanced_journal_entry', { p_entry_date, p_description, p_order_ref, p_lines JSONB })`:
   - Hitung total debit dan kredit di server PostgreSQL; tolak dengan `RAISE EXCEPTION` jika `total_debit <> total_credit` atau `total_debit <= 0`, lalu simpan `journal_entries` beserta `journal_lines`.
6. **Penjadwalan Otomatis (`pg_cron`):**
   - Jadwalkan fungsi `auto_complete_shipped_orders()` setiap 1 jam di Supabase (`SELECT cron.schedule('0 * * * *', $$SELECT public.auto_complete_shipped_orders();$$);`) untuk menyelesaikan pesanan `dikirim` yang telah melewati `marketplace_config.auto_complete_days`.

---

## 5. Tahap 3: Migrasi File & Gambar Base64 ke Supabase Storage

Hentikan penyimpanan string `data:image/...;base64` ke kolom database agar ukuran tabel tetap ringan dan gambar dimuat cepat lewat CDN Supabase.

### Struktur Bucket Supabase Storage

| Nama Bucket | Sifat Akses | Batas Ukuran & Format | Pola Path File | Pemakai di Aplikasi |
|---|---|---|---|---|
| `product-images` | **Public** | Maks 3 MB (`jpg, png, webp`) | `{vendor_id}/{product_id}/{timestamp}.jpg` | Hasil *crop* 1:1 di `vendor.js` |
| `cms-banners` | **Public** | Maks 5 MB (`jpg, png, webp, svg`) | `banners/{placement}-{timestamp}.{ext}` | Banner Beranda, Promo Deals, & foto HD `login.html` di `admin.js` |
| `vendor-qris` | **Public** | Maks 2 MB (`jpg, png, webp`) | `{vendor_id}/qris-{timestamp}.{ext}` | Gambar QRIS metode bayar di `vendor.js` |
| `payment-proofs` | **Private** | Maks 4 MB (`jpg, png, webp, pdf`) | `{order_id}/{buyer_uid}-{timestamp}.{ext}` | Upload bukti bayar pembeli di `order.js` |

### Alur Upload Baru di Sisi Klien
1. Untuk foto produk, `vendor.js` mengubah `<canvas>` hasil *crop* menjadi `Blob` (`canvas.toBlob(...)`, bukan `toDataURL`), lalu mengunggah ke bucket `product-images` memakai `supabase.storage.from('product-images').upload(path, blob)` dan menyimpan `publicUrl` ke `product_images.image_path`.
2. Untuk banner HD `login.html` (`<= 2,2 MB`), `admin.js` mengunggah objek `File` asli secara langsung tanpa kompresi ulang ke bucket `cms-banners`, sehingga ketajaman piksel 100% terjaga tanpa membebani memori browser.
3. Untuk bukti pembayaran (`payment-proofs`), `order.js` mengunggah file ke bucket privat dan menyimpan *object path* (misal `1042/uid-1733100.jpg`). Saat detail pesanan dibuka oleh Pembeli/Penjual/Admin, adapter memanggil `createSignedUrl(path, 3600)` yang berlaku selama 1 jam.

---

## 6. Tahap 4: Refactor Modul JavaScript Tanpa Merombak UI

Saat ini seluruh file UI (`catalog.js`, `order.js`, `vendor.js`, `admin.js`, `accounting.js`) sudah berkomunikasi melalui satu pintu tunggal: **`App.api(endpoint, method, data)`** di `assets/js/app.js`. Arsitektur ini sangat menguntungkan karena kita **tidak perlu merombak kode render HTML/DOM** di setiap halaman.

### Struktur File Baru yang Ditambahkan
```text
assets/
  js/
    env.js                # Di-generate saat build Vercel (berisi SUPABASE_URL & SUPABASE_ANON_KEY)
    supabase-client.js    # Inisialisasi client @supabase/supabase-js + helper Storage
    supabase-api.js       # Router pengganti DB.handleRequest() ke PostgREST & RPC
    app.js                # Memanggil SupabaseAPI.handleRequest() (fallback ke DB lokal hanya bila mode offline)
```

### Peta Konversi Endpoint di `assets/js/supabase-api.js`

| Endpoint Saat Ini (`App.api`) | Implementasi Baru di `supabase-api.js` |
|---|---|
| `api/auth.php?action=login` | `supabase.auth.signInWithPassword({ email, password })` + ambil `profiles` & `vendors` |
| `api/auth.php?action=register` | `supabase.auth.signUp({ email, password, options: { data: meta } })` |
| `api/auth.php?action=me` | `supabase.auth.getSession()` + join `profiles` & `vendors` |
| `api/auth.php?action=logout` | `supabase.auth.signOut()` |
| `api/products.php?action=list` | `supabase.from('products').select('*, vendors(store_name, city, whatsapp_number), product_images(*), reviews(rating)')` |
| `api/products.php?action=save` | Upsert ke `public.products` + upload `Blob` gambar ke bucket `product-images` |
| `api/orders.php?action=create` | `supabase.rpc('create_checkout_order', payload)` |
| `api/payments.php?action=submit_proof` | Upload `File` ke bucket privat `payment-proofs` + insert `payment_submissions` |
| `api/payments.php?action=review_payment` | `supabase.rpc('review_order_payment', { p_order_id, p_decision, p_note })` |
| `api/inventory.php?action=adjust_stock` | `supabase.rpc('adjust_vendor_stock', { p_product_id, p_delta, p_reason })` |
| `api/accounting.php?action=create_journal_entry` | `supabase.rpc('create_balanced_journal_entry', payload)` |
| `api/accounting.php?action=trial_balance` / `income_statement` / `balance_sheet` | Query ke SQL View `v_account_balances` milik `my_vendor_id()` |
| `api/admin.php?action=update_login_image` / `banners.php` | Upload ke bucket `cms-banners` + update `marketplace_config` / `banners` |

### Memuat SDK Supabase Tanpa Bundler Berat
Tambahkan sebelum `app.js` pada ke-4 file HTML (`index.html`, `login.html`, `vendor.html`, `erp.html`):
```html
<script src="https://cdn.jsdelivr.net/npm/@supabase/supabase-js@2"></script>
<script src="assets/js/env.js"></script>
<script src="assets/js/supabase-client.js"></script>
<script src="assets/js/supabase-api.js"></script>
```

---

## 7. Tahap 5: Seeding Data Awal & Akun Demo

Agar fitur **1-Klik Masuk Akun Demo** (Raka, Siti, Dimas, Dina, Budi, Anita, Admin) serta ke-14 produk kurasi tetap berfungsi saat dipresentasikan di lingkungan *Staging/Demo*:

1. Buat skrip satu kali jalan `scripts/seed-supabase.mjs` (dijalankan secara lokal dari terminal menggunakan `SUPABASE_SERVICE_ROLE_KEY` di `.env.local`, **bukan** di browser).
2. Skrip tersebut akan:
   - Membuat 7 pengguna demo di `auth.users` menggunakan `supabase.auth.admin.createUser({ email, password, email_confirm: true, user_metadata })`.
   - Memasukkan 3 toko (`Dina Vintage Wardrobe`, `Retro Budi Corner`, `Langkah Klasik & Co.`), metode pembayaran mereka, 2 banner awal (`home` dan `deals`), serta 14 produk beserta URL foto dan variasinya.
   - Memasukkan contoh pesanan, ulasan terverifikasi, dan jurnal awal ME untuk masing-masing toko.
3. Pada lingkungan produksi murni, tombol *1-Klik Masuk Akun Demo* dan tombol *Muat Ulang Data Demo* dapat disembunyikan secara otomatis melalui flag `window.ENV.ENABLE_DEMO_ACCOUNTS === false`.

---

## 8. Tahap 6: Persiapan Repository & Upload ke GitHub

Saat ini folder proyek belum memiliki `.git`. Lakukan pembersihan dan pengamanan kredensial terlebih dahulu sebelum melakukan *commit* pertama.

### 1. Buat File `.gitignore` di Root Proyek
Pastikan kunci rahasia, folder sampah kerja, dan artefak lokal tidak ikut terunggah ke GitHub:
```gitignore
# Environment & Kredensial Rahasia
.env
.env.*
!.env.example
assets/js/env.js

# Dependensi & Tooling Lokal
node_modules/
.vercel/
.supabase/

# Folder Arsip / Sementara Lokal Proyek
trash/
done/
screenshots/
.vscode/
.DS_Store
Thumbs.db
```

### 2. Buat File `.env.example` sebagai Dokumentasi Tim
```ini
PUBLIC_SUPABASE_URL=https://xxxx-project-ref.supabase.co
PUBLIC_SUPABASE_ANON_KEY=eyJhbGciOiJIUzI1NiIsInR5cCI6IkpXVCJ9...
ENABLE_DEMO_ACCOUNTS=true

# HANYA untuk skrip seeding lokal di komputer developer (JANGAN dimasukkan ke frontend):
SUPABASE_SERVICE_ROLE_KEY=
```

### 3. Buat Generator Konfigurasi Klien `scripts/generate-env.mjs`
Skrip kecil 15 baris ini dijalankan otomatis oleh Vercel saat *build* untuk menulis variabel publik ke `assets/js/env.js`:
```javascript
import fs from 'node:fs';

const envConfig = {
  SUPABASE_URL: process.env.PUBLIC_SUPABASE_URL || '',
  SUPABASE_ANON_KEY: process.env.PUBLIC_SUPABASE_ANON_KEY || '',
  ENABLE_DEMO_ACCOUNTS: (process.env.ENABLE_DEMO_ACCOUNTS || 'true') === 'true'
};

fs.writeFileSync(
  'assets/js/env.js',
  `window.ENV = ${JSON.stringify(envConfig, null, 2)};\n`,
  'utf8'
);
console.log('Generated assets/js/env.js successfully.');
```

### 4. Inisialisasi Git & Push ke GitHub
Jalankan perintah berikut di PowerShell dari root proyek:
```powershell
git init
git branch -M main
git add .
git status   # Pastikan .env, assets/js/env.js, dan trash/ TIDAK masuk daftar staging
git commit -m "Initial commit: Prelovedia multi-vendor marketplace & ME accounting"

# Buat repository baru di GitHub (via GitHub CLI atau dashboard github.com/new)
git remote add origin https://github.com/<username-anda>/prelovedia.git
git push -u origin main
```

---

## 9. Tahap 7: Deployment ke Vercel & Integrasi Domain/Auth

Karena Prelovedia menggunakan HTML, CSS, dan Vanilla JS murni, deployment di Vercel sangat cepat (waktu *build* di bawah 5 detik) dan bebas biaya server (*static edge hosting*).

### 1. Tambahkan Konfigurasi `vercel.json` di Root Proyek
```json
{
  "version": 2,
  "framework": null,
  "buildCommand": "node scripts/generate-env.mjs",
  "outputDirectory": ".",
  "cleanUrls": false,
  "headers": [
    {
      "source": "/(.*)",
      "headers": [
        { "key": "X-Content-Type-Options", "value": "nosniff" },
        { "key": "X-Frame-Options", "value": "DENY" },
        { "key": "Referrer-Policy", "value": "strict-origin-when-cross-origin" }
      ]
    },
    {
      "source": "/assets/images/(.*)",
      "headers": [
        { "key": "Cache-Control", "value": "public, max-age=604800, stale-while-revalidate=86400" }
      ]
    }
  ]
}
```
> **Catatan Penting:** `cleanUrls` disetel `false` agar tautan antar-halaman yang sudah dipakai di seluruh proyek (`login.html?returnTo=...`, `vendor.html`, `erp.html`, `index.html#explore`) tetap bekerja persis tanpa memutus URL parameter.

### 2. Hubungkan GitHub ke Vercel
1. Masuk ke [vercel.com](https://vercel.com) menggunakan akun GitHub Anda, lalu klik **Add New... -> Project**.
2. Pilih repository **`prelovedia`** yang baru diunggah.
3. Pada bagian **Build & Output Settings**:
   - **Framework Preset:** `Other`
   - **Build Command:** `node scripts/generate-env.mjs`
   - **Output Directory:** `.` (biarkan root default)
4. Pada bagian **Environment Variables**, tambahkan untuk environment `Production`, `Preview`, dan `Development`:
   - `PUBLIC_SUPABASE_URL` = URL Project Supabase Anda
   - `PUBLIC_SUPABASE_ANON_KEY` = `anon` / `publishable` key Supabase Anda (aman untuk browser karena seluruh tabel dilindungi RLS)
   - `ENABLE_DEMO_ACCOUNTS` = `true` (atau `false` jika ingin mematikan chip login demo di produksi)
5. Klik **Deploy**. Setiap `git push` ke `main` berikutnya akan otomatis memperbarui situs produksi, dan setiap *Pull Request* akan mendapat URL *Preview* terisolasi.

### 3. Sinkronisasi URL Vercel ke Dashboard Supabase
Setelah mendapat domain Vercel (misal `https://prelovedia.vercel.app`), buka **Supabase Dashboard -> Authentication -> URL Configuration**:
- **Site URL:** `https://prelovedia.vercel.app`
- **Redirect URLs:**
  - `https://prelovedia.vercel.app/**`
  - `https://*-<username-vercel>.vercel.app/**` (agar login di Preview Deployment tetap diizinkan)
  - `http://localhost:3000/**` dan `http://127.0.0.1:5500/**` (untuk pengembangan lokal)

---

## 10. Tahap 8: Checklist Verifikasi End-to-End & Rencana Rollback

### Urutan Eksekusi yang Disarankan (Estimasi Pengerjaan Bertahap)
1. **Fase A (Database & RLS):** Buat proyek Supabase, jalankan migrasi SQL 17 tabel, RLS, dan ke-5 fungsi RPC di SQL Editor / Supabase CLI.
2. **Fase B (Storage):** Buat 4 bucket (`product-images`, `cms-banners`, `vendor-qris`, `payment-proofs`) beserta *Storage Policies*-nya.
3. **Fase C (Seed Data):** Jalankan `scripts/seed-supabase.mjs` secara lokal dan pastikan 14 produk serta 7 akun demo muncul di Table Editor Supabase.
4. **Fase D (Adapter Frontend):** Pasang `supabase-client.js` dan `supabase-api.js`, uji seluruh alur di lokal memakai Live Server / `npx serve`.
5. **Fase E (GitHub & Vercel):** Buat `.gitignore` + `vercel.json`, push ke GitHub, hubungkan ke Vercel, dan daftarkan domain Vercel pada Supabase Auth.

### Checklist Pengujian Pasca-Deploy di Vercel
- [ ] **Katalog Publik & Deals:** Buka `https://prelovedia.vercel.app` dalam mode *Incognito* (Guest); pastikan katalog, halaman *Jelajahi*, filter kategori, pencarian, dan 6 produk kurasi *Deals* tampil cepat tanpa perlu login.
- [ ] **Autentikasi Multi-Peran:** Uji masuk di `login.html` sebagai Pembeli, Penjual, dan Admin; pastikan sesi bertahan saat halaman di-*refresh* maupun saat berpindah tab ke `vendor.html` dan `erp.html`.
- [ ] **Konkurensi Stok Checkout:** Lakukan *checkout* barang stok 1 unit; pastikan stok langsung berkurang menjadi `0` (Habis) bagi pengunjung di browser lain dan tercatat di `stock_movements`.
- [ ] **Keamanan Bukti Pembayaran Privat:** Unggah struk transfer dari akun Pembeli; pastikan URL publik langsung ditolak (403), namun gambar tampil melalui *Signed URL* di halaman detail pesanan Pembeli dan menu Verifikasi Penjual.
- [ ] **Isolasi RLS Akuntansi ME:** Masuk ke `erp.html` sebagai `Dina`, buat jurnal manual berimbang, lalu beralih ke akun `Budi`; pastikan Budi sama sekali tidak dapat melihat akun maupun jurnal milik Dina (baik lewat UI maupun pemanggilan konsol `supabase.from('journal_entries').select('*')`).
- [ ] **Upload Banner HD Admin:** Masuk sebagai `Admin`, unggah foto banner `login.html` ukuran ~2 MB; pastikan tersimpan ke bucket `cms-banners` tanpa kompresi ulang dan tampil tajam di `login.html`.

### Rencana Rollback Cepat
Karena modul `assets/js/db.js` tidak langsung dihapus pada rilis transisi pertama, jika terjadi gangguan konfigurasi kredensial saat *cutover* awal, pengelola cukup menyetel variabel lingkungan `FALLBACK_LOCAL_DB=true` di Vercel (dan melakukan *Redeploy* 5 detik) untuk mengembalikan aplikasi ke mode mandiri sambil memperbaiki konfigurasi Supabase tanpa membuat situs *down*.
