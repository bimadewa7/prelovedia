# Plan Sistem Komisi Escrow, Withdraw Vendor, & Mini ERP Admin Prelovedia

## 1. Keputusan Bisnis yang Disepakati
- **Alur Uang (Opsi 1 - Escrow Manual via Admin):** Pembeli transfer ke rekening resmi **Prelovedia**. Dana ditahan oleh platform sampai pesanan berstatus **Selesai (`completed`)**, lalu hak bersih vendor masuk ke **Saldo Dompet Vendor** untuk dicairkan lewat **Request Withdraw**.
- **Skema Tarif Berjenjang + Cap (Global):**
  - **Di bawah Rp 100.000 (`subtotal < 100.000`):** Komisi flat **Rp 3.000 / transaksi**.
  - **Rp 100.000 ke atas (`subtotal >= 100.000`):** Komisi **5%** dengan **batas maksimal (cap) Rp 50.000** per transaksi.
- **Tarif Global Dinamis:** Semua parameter (`threshold = 100.000`, `flat_fee = 3.000`, `rate = 5%`, `cap = 50.000`) dikelola oleh Admin melalui Pengaturan Platform. Setiap order menyimpan **snapshot** perhitungan (`commission_type`, `commission_rate`, `commission_cap`, `commission_amount`, `vendor_net_amount`) agar perubahan tarif di masa depan tidak mengubah transaksi lama.
- **CMS Admin Operasional & Mini ERP Admin:** Memperluas Admin Dashboard menjadi pusat kendali penuh: monitoring seluruh transaksi yang sedang berlangsung (per status), **Approve / Tolak pembayaran buyer** dengan pratinjau bukti transfer, antrean *Request Withdraw* vendor (lengkap dengan nominal bersih siap transfer), dan **Mini ERP Akuntansi Platform**.

---

## 2. Rumus Perhitungan Komisi & Hak Bersih Vendor

Misal sebuah order memiliki `subtotal_produk` dan `shipping_fee`:
```text
JIKA subtotal_produk < commission_threshold (100.000):
  commission_type   = 'flat'
  commission_amount = LEAST(commission_flat_fee, subtotal_produk)  -- default Rp 3.000
SELAIN ITU (subtotal_produk >= 100.000):
  commission_type   = 'percent'
  komisi_raw        = ROUND(subtotal_produk * (commission_rate / 100))  -- default 5%
  commission_amount = LEAST(komisi_raw, commission_cap)                 -- default max Rp 50.000

vendor_net_amount = (subtotal_produk - commission_amount) + shipping_fee
```
*(Catatan: Komisi dihitung dari nilai barang, bukan dari ongkos kirim, agar adil bagi penjual yang mengirim keluar pulau.)*

**Contoh Nyata (Flat Rp 3.000 untuk `< Rp 100rb`, 5% Cap Rp 50.000 untuk `>= Rp 100rb`):**
1. **Kaus Vintage Rp 65.000 + Ongkir Rp 12.000 (`< Rp 100.000`)**
   - Total dibayar pembeli ke Admin: `Rp 77.000`
   - Komisi Platform (Flat): `Rp 3.000`
   - Hak Bersih Vendor (masuk Saldo Withdraw): `Rp 74.000`
2. **Jaket Denim Rp 200.000 + Ongkir Rp 15.000 (`>= Rp 100.000`)**
   - Total dibayar pembeli ke Admin: `Rp 215.000`
   - Komisi Platform (5%): `Rp 10.000`
   - Hak Bersih Vendor (masuk Saldo Withdraw): `Rp 205.000`
3. **Kamera Analog Rp 2.500.000 + Ongkir Rp 25.000 (`>= Rp 100.000`)**
   - Total dibayar pembeli ke Admin: `Rp 2.525.000`
   - Komisi 5% = Rp 125.000, terkena batas maksimal **Cap Rp 50.000**
   - Hak Bersih Vendor (masuk Saldo Withdraw): `Rp 2.475.000`

---

## 3. Desain Akuntansi Double-Entry (Mini ERP Admin vs Mini ERP Vendor)

Kunci terpenting dalam sistem Escrow adalah **memisahkan uang titipan vendor dari pendapatan asli platform**, agar Admin tidak pernah salah memakai uang milik vendor.

### A. Buku Besar Platform (Mini ERP Admin - Entitas `platform`)
Menggunakan entitas akuntansi khusus Admin (misal `vendor_id = NULL` atau `scope = 'platform'`):

| Peristiwa | Debit | Kredit | Nilai |
| :--- | :--- | :--- | :--- |
| **1. Pembayaran Pembeli Diverifikasi Admin** | `1101 - Kas Escrow Platform` | `2103 - Utang Dana Titipan Vendor` | Total Bayar Pembeli |
| **2. Pesanan Selesai (`completed`)** | `2103 - Utang Dana Titipan Vendor` | `4102 - Pendapatan Komisi Platform` | `commission_amount` |
| **3. Admin Transfer Withdraw ke Vendor (`paid`)** | `2103 - Utang Dana Titipan Vendor` | `1101 - Kas Escrow Platform` | Nominal Withdraw |
| **4. Order Batal / Refund ke Pembeli** | `2103 - Utang Dana Titipan Vendor` | `1101 - Kas Escrow Platform` | Total Refund |

**Manfaat bagi Admin di Mini ERP Admin:**
- Saldo `1101 - Kas Escrow Platform` = Total uang riil yang ada di rekening bank Prelovedia.
- Saldo `2103 - Utang Dana Titipan Vendor` = Total uang milik seluruh vendor (gabungan dana pesanan berjalan + saldo siap tarik) yang **harus dijaga**.
- Saldo `4102 - Pendapatan Komisi Platform` = Laba/pendapatan murni milik Prelovedia yang boleh dipakai untuk operasional.

### B. Buku Besar Vendor (Mini ERP Vendor - SAK EMKM 12 Akun)
| Peristiwa | Debit | Kredit | Nilai |
| :--- | :--- | :--- | :--- |
| **1. Pesanan Selesai (`completed`)** | `1102 - Piutang Usaha` (Saldo di Prelovedia)<br>`6101 - Beban Operasional` (Komisi Platform) | `4101 - Pendapatan Penjualan` | `vendor_net_amount`<br>`commission_amount`<br>Bruto (`subtotal + ongkir`) |
| **2. HPP Barang Terjual (`completed`)** | `5101 - Harga Pokok Penjualan` | `1103 - Persediaan Barang` | Total HPP |
| **3. Withdraw Cair ke Rekening Vendor** | `1101 - Kas` | `1102 - Piutang Usaha` (Saldo di Prelovedia) | Nominal Withdraw |

*(Semua angka 100% seimbang, tidak ada pencatatan kas ganda sebelum uang benar-benar ditransfer Admin ke rekening Vendor.)*

---

## 4. Perubahan Database & Backend (Migration Baru `014`)

Buat file migrasi baru: `supabase/migrations/20261204000014_escrow_commission_and_admin_erp.sql`

### A. Tabel & Kolom Baru
1. **`public.platform_settings` (singleton config)**
   - `commission_threshold BIGINT DEFAULT 100000` (batas bawah tarif persen)
   - `commission_flat_fee BIGINT DEFAULT 3000` (komisi flat untuk transaksi `< 100.000`)
   - `commission_rate NUMERIC(5,2) DEFAULT 5.00` (komisi persen untuk transaksi `>= 100.000`)
   - `commission_cap BIGINT DEFAULT 50000` (batas maksimal komisi per transaksi)
   - `min_withdraw_amount BIGINT DEFAULT 20000`
   - `escrow_bank_name VARCHAR(60)`, `escrow_account_number VARCHAR(60)`, `escrow_account_holder VARCHAR(100)`, `escrow_qris_url TEXT`
2. **Kolom tambahan pada `public.orders`**
   - `commission_type VARCHAR(16) DEFAULT 'flat'` (`flat` atau `percent`)
   - `commission_rate NUMERIC(5,2) DEFAULT 0`
   - `commission_cap BIGINT DEFAULT 0`
   - `commission_amount BIGINT DEFAULT 0`
   - `vendor_net_amount BIGINT DEFAULT 0`
   - `escrow_status VARCHAR(30) DEFAULT 'unpaid'` (`unpaid`, `waiting_approval`, `held`, `released_to_wallet`, `refunded`)
   - `payment_approved_at TIMESTAMPTZ`, `payment_approved_by UUID`, `payment_reject_reason TEXT`
3. **Kolom rekening pencairan pada `public.vendors`**
   - `payout_bank_name VARCHAR(60) DEFAULT ''`
   - `payout_account_number VARCHAR(60) DEFAULT ''`
   - `payout_account_holder VARCHAR(100) DEFAULT ''`
   - `wallet_balance BIGINT DEFAULT 0` (saldo siap tarik hasil order `completed`)
4. **Tabel baru `public.vendor_withdrawals`**
   - `id UUID PRIMARY KEY`
   - `vendor_id UUID REFERENCES public.vendors(id)`
   - `amount BIGINT NOT NULL`
   - `bank_name`, `account_number`, `account_holder` (snapshot saat request)
   - `status VARCHAR(20) DEFAULT 'pending'` (`pending`, `paid`, `rejected`)
   - `admin_note TEXT`, `transfer_ref VARCHAR(100)`, `proof_url TEXT`
   - `requested_at TIMESTAMPTZ`, `processed_at TIMESTAMPTZ`, `processed_by UUID`

### B. RPC Inti (Atomic & `SECURITY DEFINER`)
1. **`rpc_admin_get_platform_settings` / `rpc_admin_update_platform_settings`**: Baca & ubah tarif komisi global, cap, dan rekening escrow.
2. **Pembaruan `rpc_create_order` & RPC Baru `rpc_admin_approve_payment(p_session_token, p_order_id, p_action, p_reason)`**:
   - Snapshot `commission_type`, `commission_rate`, `commission_cap`, `commission_amount`, `vendor_net_amount` saat checkout.
   - **Approve Pembayaran Buyer (Khusus Admin):** Ketika pembeli mengunggah bukti transfer, status order menjadi `Menunggu Approval Admin` (`escrow_status = 'waiting_approval'`). Hanya Admin yang dapat menekan **Approve Pembayaran** -> status berubah jadi `Diproses/Dikemas` (`escrow_status = 'held'`), otomatis mencatat jurnal Escrow Admin (`Debit 1101 / Kredit 2103`), dan memberi sinyal ke Vendor bahwa pesanan aman untuk dikirim. Jika Admin klik **Tolak Pembayaran**, alasan disimpan (`payment_reject_reason`) dan pembeli dapat mengunggah ulang bukti transfer atau order dibatalkan.
   - Saat order `completed` -> `escrow_status = 'released_to_wallet'`, tambah `vendors.wallet_balance += vendor_net_amount`, catat jurnal Komisi Admin + jurnal Penjualan/Beban Komisi Vendor.
3. **`rpc_vendor_request_withdraw(p_session_token, p_amount)`**:
   - Kunci baris vendor (`FOR UPDATE`), validasi `p_amount >= min_withdraw_amount` dan `p_amount <= wallet_balance`, pastikan data rekening bank vendor sudah diisi.
   - Kurangi `wallet_balance` sementara (atau tandai *locked*), buat baris di `vendor_withdrawals` berstatus `pending`.
4. **`rpc_admin_process_withdraw(p_session_token, p_withdraw_id, p_action, p_transfer_ref, p_admin_note)`**:
   - Jika `action = 'paid'`: ubah status jadi `paid`, catat jurnal Admin (`Debit 2103 / Kredit 1101`) dan jurnal Vendor (`Debit 1101 / Kredit 1102`).
   - Jika `action = 'rejected'`: kembalikan dana ke `vendors.wallet_balance`, simpan alasan penolakan.
5. **`rpc_admin_get_erp_summary(p_session_token, p_period)`**:
   - Mengembalikan KPI Escrow (Kas Escrow, Total Utang Titipan Vendor, Total Pendapatan Komisi, Total Withdraw Dibayar), Jurnal Umum Platform, dan Neraca Saldo Platform.

---

## 5. Rancangan UI (CMS Admin, Vendor CMS, & Checkout)

### A. CMS Admin Operasional & Detail (`erp.html` mode Admin atau halaman khusus `admin.html`)
Sediakan sidebar navigasi khusus **Admin Platform** dengan 5 menu utama yang detail:
1. **Ringkasan Platform (Overview):**
   - Kartu KPI real-time: **GMV Total**, **Pendapatan Komisi Bersih**, **Dana Escrow Sedang Ditahan**, **Perlu Approval Pembayaran (badge angka merah/kuning)**, dan **Antrean Withdraw Pending**.
   - Grafik/ringkasan distribusi status order (berapa yang menunggu bayar, sedang dikemas/dikirim, selesai, dan dibatalkan).
2. **Monitoring Transaksi & Approval Pembayaran Buyer:**
   - **Tab Filter Status Lengkap:** `Semua`, `Perlu Approve Bayar`, `Berlangsung (Dikemas & Dikirim)`, `Selesai`, `Dibatalkan / Refund`.
   - **Pencarian & Filter:** Cari berdasarkan Order ID, nama pembeli, nama toko, atau rentang tanggal.
   - **Tabel Transaksi Detail:** Order ID & waktu, Pembeli, Toko Vendor, Status Order & Status Escrow, Total Bayar Pembeli, **Komisi Platform** (beserta label `Flat 3rb` / `5%` / `Cap 50rb`), dan **Hak Bersih Vendor**.
   - **Modal Detail Order & Approve Pembayaran:** Menampilkan daftar item & varian, alamat pengiriman, **foto bukti transfer pembeli (bisa diperbesar)**, riwayat status (*timeline*: Checkout -> Upload Bukti -> Approved Admin -> Dikirim Vendor -> Selesai), serta tombol langsung **"Approve Pembayaran Buyer"** dan **"Tolak Pembayaran"** (dengan input alasan).
3. **Request Withdraw Vendor (Payout):**
   - Daftar pengajuan penarikan dana dari vendor.
   - Menampilkan jelas: **Nama Toko**, **Bank & No. Rekening Tujuan**, **Atas Nama**, **Nominal yang Harus Ditransfer** (sudah bersih setelah komisi), serta tombol **"Tandai Sudah Ditransfer"** (dengan input nomor referensi transfer) atau **"Tolak"**.
4. **Mini ERP Admin (Akuntansi Platform):**
   - Filter periode (`Bulan Ini`, `Kuartal Ini`, `Tahun Berjalan`, `Semua`).
   - Kartu saldo: `1101 - Kas Escrow`, `2103 - Utang Titipan Vendor`, `4102 - Pendapatan Komisi`, dan status `Neraca Seimbang (Selisih Rp 0)`.
   - Tabel **Jurnal Umum Platform** dan **Neraca Saldo Platform**.
5. **Pengaturan Platform & User:**
   - Form tarif komisi global (`Batas Nominal Rp 100.000`, `Komisi Flat Rp 3.000`, `Komisi Persen 5%`, `Cap Maksimal Rp 50.000`), minimal penarikan, rekening Escrow Prelovedia, serta manajemen user/vendor & reset sandi/webhook OTP yang sudah ada.

*(Catatan Pemisahan Peran: Di `vendor.html`, Vendor tidak lagi meng-approve pembayaran pembeli secara langsung karena dana masuk ke rekening Escrow Admin. Vendor melihat status "Menunggu Approval Admin" -> setelah Admin approve, Vendor baru memproses pengiriman & input resi.)*

### B. Tambahan di Vendor CMS (`vendor.html`)
- Kartu **Dompet & Pencairan Dana**:
  - Menampilkan **Saldo Siap Tarik (`wallet_balance`)**, **Dana Masih di Escrow** (order berjalan), dan **Total Komisi Terpotong**.
  - Form pengaturan rekening bank tujuan pencairan (`Bank`, `No. Rekening`, `Atas Nama`).
  - Tombol **"Ajukan Withdraw"** + riwayat status penarikan (`Menunggu Transfer Admin`, `Sudah Ditransfer`, `Ditolak`).

### C. Pembaruan Checkout (`index.html` / `order.js`)
- Instruksi transfer pembayaran menampilkan **Rekening Escrow Resmi Prelovedia** (diambil dari `platform_settings`), sehingga pembeli tahu dana mereka aman melalui rekening bersama platform.

---

## 6. Urutan Eksekusi Bertahap (Sesi Berikutnya)
1. **Tahap 1 (Database):** Buat dan jalankan Migration `014` (`platform_settings`, kolom escrow/komisi pada `orders`, `wallet_balance` + rekening bank pada `vendors`, tabel `vendor_withdrawals`, serta seluruh RPC & jurnal otomatis).
2. **Tahap 2 (Vendor Wallet & Withdraw):** Tambahkan panel Dompet & Request Withdraw di `vendor.html` + `vendor.js`.
3. **Tahap 3 (CMS Admin & Mini ERP Admin):** Bangun tab Transaksi Global, Antrean Withdraw, Pengaturan Komisi/Escrow, dan Mini ERP Platform di panel Admin (`admin.js` + halaman Admin/ERP).
4. **Tahap 4 (Checkout & Verifikasi End-to-End):** Arahkan instruksi transfer checkout ke Rekening Escrow Platform, lalu uji alur lengkap: Checkout -> Admin Verifikasi -> Order Selesai -> Saldo Vendor Bertambah (dikurangi komisi) -> Vendor Request Withdraw -> Admin Tandai Sudah Ditransfer -> Cek Neraca Admin & Vendor sama-sama selisih Rp 0.
