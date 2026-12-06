# Prelovedia - Marketplace Preloved Multi-Vendor & Mini ERP SAK EMKM

**Prelovedia** adalah platform e-commerce barang preloved kurasi multi-toko yang terintegrasi langsung dengan **Vendor CMS** untuk operasional toko dan **Mini ERP Akuntansi** berbasis standar **SAK EMKM**.

- **Production URL:** https://prelovedia.vercel.app
- **Arsitektur:** Static Frontend (HTML5, Vanilla CSS, Vanilla JS) + Serverless Backend via **Supabase** (PostgreSQL, Row Level Security, RPC `SECURITY DEFINER`, Storage) + Automated Deployment di **Vercel**.

---

## Fitur Utama

### 1. Marketplace Pembeli & Publik (`index.html`, `login.html`, `register.html`, `legal.html`)
- **Katalog Publik & Filter Kurasi:** Penjelajahan produk berdasarkan kategori, pencarian kata kunci, pengurutan harga/popularitas, diskon, dan profil toko.
- **Autentikasi Terpadu & Keamanan Lupa Kata Sandi:** Satu halaman masuk menggunakan Email, Nomor WhatsApp, atau Nama Toko dengan pembatasan percobaan gagal (rate limit 5 kali / 10 menit), pendaftaran `@gmail.com` tervalidasi database, serta pemulihan sandi hybrid (Kode Pemulihan 8 karakter, OTP Gmail gratis via `pg_net` + Google Apps Script, dan Reset Sandi Admin).
- **Checkout Single-Vendor & Pembayaran Manual:** Pemesanan per toko dengan pengurangan stok atomik, instruksi transfer bank/QRIS per toko, serta unggah bukti pembayaran.
- **Siklus Pesanan Lengkap:** Pelacakan status (`Menunggu Pembayaran`, `Menunggu Konfirmasi`, `Diproses`, `Dikirim`, `Selesai`, `Retur`, `Dibatalkan`), konfirmasi otomatis setelah batas hari kirim, pengajuan garansi retur, ulasan produk, dan daftar favorit.
- **Keamanan & Privasi Akun:** Hapus/nonaktifkan akun mandiri dengan konfirmasi kata sandi, serta halaman [Ketentuan Layanan & Kebijakan Privasi](legal.html).

### 2. Vendor CMS - Operasional Toko (`vendor.html`)
- **Manajemen Produk & Varian:** Tambah/ubah/arsipkan produk, harga jual dasar, harga modal/HPP (`cost_price`), kustomisasi opsi varian bebas, serta **Canvas Image Cropper (1:1)** bawaan peramban.
- **Persediaan & Mutasi Stok:** Layout penuh untuk memantau saldo SKU, stok menipis, nilai etalase, audit trail pergerakan stok (`StockMovement`), dan penyesuaian stok manual berpenjelasan.
- **Verifikasi Pembayaran & Pengiriman:** Tinjau bukti transfer pembeli, tandai lunas, input resi ekspedisi, serta kelola pengajuan retur pembeli.
- **Pengaturan Toko & Metode Bayar:** Profil toko, status operasional (`aktif`, `cuti`, `tutup`), dan pengelolaan rekening bank/e-wallet/QRIS.

### 3. Mini ERP Akuntansi UMKM - SAK EMKM (`erp.html`)
- **Chart of Accounts (COA) Standar Toko:** 12 akun dasar otomatis untuk setiap toko baru dengan akun kas tunggal (`1101` Kas, `1102` Piutang Usaha, `1103` Persediaan, `1201` Peralatan, `2101` Utang Usaha, `2102` Utang Komisi, `3101` Modal Pemilik, `4101` Pendapatan Penjualan, `5101` HPP, `6101-6103` Beban) beserta opsi menambah akun kustom.
- **Jurnal Umum & Pencatatan Otomatis:**
  - Validasi keseimbangan ganda seketika (`Total Debit == Total Kredit`) serta template cepat UMKM (`Penjualan Barang`, `Pengakuan HPP`, `Beli Stok`, `Ongkir & Kemasan`, `Listrik & Internet`, `Setor Modal`).
  - **Auto-Journaling Penambahan Stok:** Setiap penambahan produk baru atau penyesuaian stok dengan `cost_price > 0` otomatis menjurnal `Debit 1103` terhadap sumber perolehan (`1101 Kas`, `3101 Modal`, atau `2101 Utang`).
  - **Auto-Journaling Penjualan, Komisi & HPP:** Pembayaran pesanan yang disetujui otomatis mencatat jurnal penjualan, beban/utang komisi marketplace, dan pengakuan HPP (`Debit 5101 / Kredit 1103`), serta otomatis membalik jurnal saat retur disetujui.
- **Buku Besar, Persediaan & Laporan Keuangan Dinamis:**
  - Filter periode global (**Semua**, **Per Hari**, **Per Bulan**, **Per Tahun**, **Rentang Tanggal**) di seluruh modul akuntansi.
  - Laporan **Laba Rugi**, **Neraca (Posisi Keuangan)** dengan pemisahan **Laba Ditahan (Periode Sebelumnya)** dan **Laba Periode Berjalan** sesuai SAK EMKM, **Catatan atas Laporan Keuangan (CALK) Ringkas**, **Cetak / PDF**, serta **Ekspor CSV**.
- **Isolasi Data Finansial:** Data akuntansi terisolasi ketat per `vendor_id` dan tidak dapat diakses oleh pembeli maupun toko lain.

### 4. Modul Operasional Admin (`index.html#admin`)
- **KPI Platform & Kebijakan Marketplace:** Pantau total pembeli, vendor, produk aktif, GMV, komisi platform, tarif komisi, serta batas hari otomatis selesai & masa retur.
- **Manajemen Banner & Showcase Login:** Kelola banner promo beranda/deals dan gambar showcase halaman login.
- **Moderasi Toko & Pengguna:** Tangguhkan (ban) atau aktifkan kembali akun pengguna maupun toko dengan alasan tertulis dan pencabutan sesi aktif otomatis.
- **Backup Database 1-Klik:** Unduh snapshot seluruh 15 tabel platform ke file JSON (`prelovedia-backup-YYYYMMDD-HHMM.json`, tanpa `password_hash`) langsung dari dashboard Admin.

---

## Struktur Repositori

```text
prelovedia/
├── .github/
│   └── workflows/
│       ├── ci-build.yml                 # Validasi syntax JS/MJS & build dist/ pada setiap push/PR
│       ├── supabase-backup.yml          # Jadwal harian backup terenkripsi AES-256 GPG (DB + Storage)
│       └── supabase-maintenance.yml     # Cron kedaluwarsa order, auto-complete & outbox email
├── assets/
│   ├── css/
│   │   ├── base.css                     # Reset CSS, tipografi, dukungan light/dark mode
│   │   ├── components.css               # Komponen UI (modal, badge, tombol, form, tabel)
│   │   ├── erp.css                      # Layout sidebar/bottom-nav CMS & Mini ERP
│   │   ├── marketplace.css              # Tampilan katalog, hero, detail produk & checkout
│   │   └── variables.css                # Design tokens (palette, spacing, radius)
│   ├── images/                          # Ilustrasi maskot, SVG produk & OG image
│   └── js/
│       ├── accounting.js                # UI Mini ERP UMKM, filter periode, COA, Jurnal & Laporan
│       ├── admin.js                     # Dashboard Admin, moderasi akun, escrow, banner & backup
│       ├── admin-accounting.js          # Mini ERP Akuntansi Platform Admin
│       ├── app.js                       # Core app router, session state, tema & modal helpers
│       ├── catalog.js                   # Katalog publik, pencarian, detail & favorit
│       ├── cropper.js                   # HTML5 Canvas Image Cropper (1:1)
│       ├── order.js                     # Checkout single-vendor, escrow, status pesanan & retur
│       ├── supabase-api.js              # Router API frontend -> Supabase RPC & Edge Function
│       ├── supabase-client.js           # Inisialisasi client Supabase & upload media terautentikasi
│       ├── vendor.js                    # UI Vendor CMS (produk, pesanan, persediaan, toko)
│       └── wallet.js                    # Dompet Escrow & pengajuan withdraw vendor
├── docs/
│   └── DISASTER_RECOVERY.md             # SOP pemulihan bencana, RPO/RTO & migrasi proyek Supabase
├── scripts/
│   ├── buka-backup.bat                  # Utilitas Windows 1-klik membuka & memeriksa backup terenkripsi
│   ├── dr-restore.mjs                   # Runner lintas platform verifikasi, dekripsi & DR --restore
│   ├── generate-env.mjs                 # Generator env.js & build folder dist/ saat deploy Vercel
│   └── restore-storage.mjs              # Utilitas CLI restore seluruh objek Storage dari manifest
├── supabase/
│   ├── config.toml                      # Konfigurasi Edge Function (verify_jwt = false)
│   ├── functions/
│   │   └── private-media/               # Edge Function upload tervalidasi magic-bytes & signed URL
│   ├── migrations/                      # Skema PostgreSQL, RLS, RPC & seed data (001 - 033)
│   └── schema_baseline_snapshot.sql     # Snapshot DDL baseline skema public
├── admin.html                           # Halaman mandiri CMS Admin Platform
├── admin-erp.html                       # Halaman mandiri Mini ERP Akuntansi Platform
├── erp.html                             # Halaman mandiri Mini ERP Akuntansi UMKM
├── index.html                           # Marketplace Publik
├── legal.html                           # Ketentuan Layanan & Kebijakan Privasi
├── login.html                           # Halaman Masuk Terpadu
├── register.html                        # Halaman Pendaftaran Pembeli & Penjual (@gmail.com)
├── vendor.html                          # Halaman mandiri Vendor CMS
├── 404.html                             # Halaman error 404
├── robots.txt                           # Kebijakan peramban mesin pencari
├── sitemap.xml                          # Peta situs publik Prelovedia
├── vercel.json                          # Konfigurasi build, cache & header keamanan (CSP)
├── .env.example                         # Contoh variabel lingkungan yang dibutuhkan
└── .gitignore
```

---

## Menjalankan & Deploy

### 1. Konfigurasi Lingkungan
Salin `.env.example` menjadi `.env` untuk penggunaan lokal, lalu isi variabel Supabase Anda:

```env
SUPABASE_URL=https://<project-ref>.supabase.co
SUPABASE_ANON_KEY=<supabase-publishable-or-anon-key>
APP_NAME=Prelovedia
```

Generate file runtime `assets/js/env.js`:

```bash
node scripts/generate-env.mjs
```

> **Catatan:** File `.env` dan `assets/js/env.js` diabaikan oleh `.gitignore`. Saat deploy ke **Vercel**, tambahkan ketiga environment variable di atas pada **Project Settings > Environment Variables** sehingga `vercel.json` otomatis menjalankan `node scripts/generate-env.mjs` ketika build.

### 2. Migrasi Database & Edge Function (Supabase)
Jalankan seluruh berkas SQL di folder `supabase/migrations/` secara berurutan mulai dari `20261203000001_init_schema_and_rls.sql` hingga `20261206000033_p5b_auth_catalog_admin_and_erp_rpcs.sql` melalui Supabase CLI atau SQL Editor, lalu deploy Edge Function `supabase/functions/private-media/index.ts` (`verify_jwt: false`).

### 3. Backup Terenkripsi Tingkat Server & Disaster Recovery
Workflow [`.github/workflows/supabase-backup.yml`](.github/workflows/supabase-backup.yml) membungkus `pg_dump` database beserta seluruh objek gambar Supabase Storage, lalu mengenkripsinya dengan **AES-256 GPG** setiap hari pukul 02.00 WIB (`19:00 UTC`) atau manual melalui tab **Actions**.
1. Ambil **Session pooler URI** (IPv4) dari **Supabase Dashboard > Connect > Direct > Session pooler**, lalu simpan sebagai secret `SUPABASE_DB_URL` di **GitHub Settings > Secrets and variables > Actions**.
2. Buat secret `BACKUP_PASSPHRASE` (minimal 16 karakter acak; disarankan 24+ karakter) agar file backup terenkripsi aman disimpan di artifact repositori publik.
3. Simpan `SUPABASE_URL` dan `SUPABASE_SERVICE_ROLE_KEY` di GitHub Actions Secrets agar seluruh bucket Storage ikut dicadangkan.
4. Untuk verifikasi, dekripsi, maupun restore darurat lintas platform, gunakan:
   ```bash
   node scripts/dr-restore.mjs prelovedia-backup-YYYYMMDD-HHMMSS.tar.gz.gpg
   ```
   Lihat panduan lengkap RPO/RTO & prosedur pemulihan di [`docs/DISASTER_RECOVERY.md`](docs/DISASTER_RECOVERY.md).

### 4. Opsional: OTP Gmail Gratis untuk Lupa Kata Sandi
Pengguna otomatis mendapat **Kode Pemulihan 8 karakter** saat mendaftar. Untuk mengaktifkan pengiriman OTP 6 digit ke inbox `@gmail.com`:
1. Buka `script.google.com`, tempel skrip `doPost` Google Apps Script Web App (`MailApp.sendEmail`), lalu deploy sebagai Web App (`Who has access: Anyone`).
2. Masuk sebagai Admin di Prelovedia (`index.html#admin`) dan simpan URL Web App pada kartu **Konfigurasi OTP Gmail Gratis**.
