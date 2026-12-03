# ShopME & ME — Marketplace Preloved & Akuntansi UMKM

Aplikasi web marketplace multi-vendor untuk barang preloved (**ShopME**) yang terintegrasi dengan sistem pencatatan akuntansi dan pembukuan **ME** untuk UMKM.

Dibangun menggunakan stack murni dan ringan: **HTML5, Vanilla CSS, Vanilla JavaScript, PHP Native (PDO), dan Database MySQL**, dirancang sesuai baseline desain [design.md](file:///d:/pemprogaman_web/project/Project_e-commerce/design.md) dan rencana fast-track [marketplace-preloved-mini-erp-fast-track-plan.MD](file:///d:/pemprogaman_web/project/Project_e-commerce/marketplace-preloved-mini-erp-fast-track-plan.MD).

---

## 1. Fitur Utama

### A. ShopME (Marketplace Pembeli & Publik)
- **Katalog Publik Bebas Jelajah:** Telusuri barang preloved tanpa harus login lebih dulu.
- **Wajib Login untuk Keranjang & Checkout:** Penambahan produk ke keranjang belanja (`addToCart`) maupun pembelian langsung (`buyNow`) mewajibkan login akun terlebih dahulu untuk keamanan data pesanan dan keranjang pribadi.
- **Pencarian & Filter Kategori:** Filter instan kategori (Pakaian, Tas & Aksesori, Sepatu, Gadget, Hobi) dan sorting harga.
- **Detail Barang & Kejujuran Kondisi:** Informasi kondisi preloved, galeri multi-foto, badge kondisi, dan ulasan terverifikasi.
- **Chat Penjual via WhatsApp:** Tombol interaktif membuka WhatsApp resmi penjual via link eksternal `https://wa.me/...`.
- **Checkout Single-Vendor (Login Wajib):** Menjamin transaksi checkout hanya memproses barang dari 1 toko per pesanan dengan proteksi stok race-condition.
- **Pembayaran Manual & Upload Bukti:** Petunjuk nomor rekening / QRIS barcode toko penjual dan formulir upload bukti transfer (JPG, PNG, PDF).
- **Pelacakan Status Pesanan:** Alur status transparan: `Menunggu Pembayaran` &rarr; `Menunggu Konfirmasi` &rarr; `Diproses` &rarr; `Dikirim` (dengan kurir & no resi) &rarr; `Selesai`.
- **Ulasan & Rating Bintang:** Pembeli dapat memberikan rating 1-5 bintang setelah pesanan berstatus selesai.
- **Favorit / Wishlist:** Simpan barang idaman ke daftar favorit pribadi.

### B. ME (Pembukuan & Akuntansi Penjual)
- **Halaman Mandiri Khusus:** Dipisahkan menjadi halaman web mandiri (`vendor.html` dan `erp.html`) dengan autentikasi vendor terlindungi (*Auth Gate*).
- **Isolasi Data Finansial Vendor:** Akses pembukuan terisolasi penuh per `vendor_id`. Administrator dilarang membaca jurnal privat vendor di backend (HTTP 403 Forbidden).
- **CMS Produk & Canvas Image Cropper:** Kelola produk dengan fitur crop foto persegi (1:1) client-side berbasis HTML5 Canvas murni (zoom, pan, preview, reset).
- **Verifikasi Pembayaran Manual:** Penjual memeriksa bukti transfer, dapat menerima atau menolak (dengan alasan penolakan wajib).
- **Pengiriman & Resi:** Input nama ekspedisi dan nomor resi pengiriman manual.
- **Manajemen Persediaan:** Saldo stok produk dan pencatatan riwayat `StockMovement` otomatis (stok awal, penjualan, pembatalan, penyesuaian manual berpenjelasan).
- **Daftar Akun (COA):** Template akun default standar toko (Aset, Liabilitas, Ekuitas, Pendapatan, HPP, Beban), dengan kemampuan menambah akun baru.
- **Catat Transaksi (Jurnal Manual):** Input baris debit dan kredit dinamis dengan **validasi keseimbangan matematis seketika (Debit == Kredit)** sebelum diposting.
- **Rincian Akun (Buku Besar / General Ledger):** Menampilkan saldo awal periode, mutasi debit/kredit, dan saldo akhir berjalan.
- **Cek Keseimbangan (Neraca Saldo / Trial Balance):** Verifikasi keseimbangan saldo debit dan kredit seluruh akun dengan indikator balance.
- **Laporan Keuangan:** Laporan Laba Rugi sederhana dan Neraca Sederhana dengan fitur **Cetak / PDF** dan **Ekspor ke CSV**.

### C. Modul Operasional Admin
- **Ringkasan KPI Platform:** Total pembeli, total vendor, barang aktif, total GMV, dan komisi platform terkumpul.
- **Pengaturan Tarif Komisi:** Konfigurasi tarif komisi marketplace (default 5%).
- **Pengawasan Toko:** Mengaktifkan atau menangguhkan toko yang melanggar ketentuan operasional.

---

## 2. Struktur Berkas & Halaman Aplikasi

Aplikasi menyediakan halaman HTML terpisah sesuai peran dan modul fungsional:

```
Project_e-commerce/
├── index.html               # 🛒 Halaman Marketplace Pembeli (ShopME Publik)
├── vendor.html              # 🏪 Halaman ShopME Mode CMS Penjual (Operasional Toko)
├── cms.html                 # 🔗 Alias redirect ke vendor.html
├── erp.html                 # 📊 Halaman ME Akuntansi & Pembukuan UMKM
├── assets/
│   ├── css/
│   │   ├── variables.css    # Token desain (warna ink, paper, forest, clay, sand)
│   │   ├── base.css         # Reset CSS, tipografi DM Sans & Fraunces, angka tabular
│   │   ├── components.css   # Tombol, form, modal dialog, toast, cropper, badge
│   │   ├── marketplace.css  # Tampilan katalog ShopME, kartu produk, checkout
│   │   └── erp.css          # Tampilan ME, tabel akuntansi, print CSS
│   ├── js/
│   │   ├── db.js            # Client-Side Database & Mock Server (localStorage)
│   │   ├── cropper.js       # Canvas Image Cropper (1:1 aspect ratio) murni
│   │   ├── app.js           # State store, SPA router, cart & auth manager (wajib login)
│   │   ├── catalog.js       # Pencarian, filter kategori, detail produk, proteksi keranjang
│   │   ├── order.js         # Checkout single-vendor, status pesanan, bukti bayar
│   │   ├── vendor.js        # CMS produk, verifikasi bukti bayar, stok toko (vendor.html)
│   │   ├── accounting.js    # Engine akuntansi ME (COA, Jurnal live, Ledger, Laporan di erp.html)
│   │   └── admin.js         # Dashboard metrik & pengaturan komisi platform
│   └── images/              # Aset gambar vektor produk preloved & QRIS
├── database/
│   ├── schema.sql           # Skema DDL tabel relasional MySQL (arsip tugas)
│   └── seed.sql             # Data demo realistis MySQL (arsip tugas)
├── design.md                # Dokumentasi baseline desain UI & token
├── marketplace-preloved...  # Dokumen rencana fast-track & aturan bisnis
└── AGENTS.md                # Panduan arsitektur & antislop
```

---

## 3. Cara Menjalankan Aplikasi

Aplikasi berjalan secara murni menggunakan **HTML5, CSS, dan JavaScript**, sehingga sangat simpel dan tidak memerlukan instalasi Apache, Node.js, Python, atau MySQL.

1. Buka folder proyek ini di File Explorer.
2. Anda dapat membuka halaman sesuai kebutuhan:
   - **Marketplace Pembeli**: Buka [index.html](file:///d:/pemprogaman_web/project/Project_e-commerce/index.html)
   - **Mode CMS Penjual**: Buka [vendor.html](file:///d:/pemprogaman_web/project/Project_e-commerce/vendor.html) (atau [cms.html](file:///d:/pemprogaman_web/project/Project_e-commerce/cms.html))
   - **ME (Akuntansi UMKM)**: Buka [erp.html](file:///d:/pemprogaman_web/project/Project_e-commerce/erp.html)
3. Aplikasi langsung aktif seketika! Semua halaman berbagi data sesi dan penyimpanan yang sama melalui `localStorage` peramban.

> **Catatan Berkas Database SQL:**
> Skrip skema tabel relasional ([`database/schema.sql`](file:///d:/pemprogaman_web/project/Project_e-commerce/database/schema.sql)) dan data awal ([`database/seed.sql`](file:///d:/pemprogaman_web/project/Project_e-commerce/database/seed.sql)) tetap disimpan di dalam folder `database/` sebagai arsip dokumentasi rancangan basis data untuk keperluan penilaian tugas kuliah.

---

## 4. Akun Demo untuk Pengujian

Semua akun demo menggunakan kata sandi: **`password123`**

| Role | Email | Nama / Keterangan |
|---|---|---|
| **Administrator** | `admin@shopme.test` | Admin Operasional Platform |
| **Penjual (Vendor 1)** | `dina@shopme.test` | Dina Kartika (Toko: Dina Vintage Wardrobe — Fashion & Tas) |
| **Penjual (Vendor 2)** | `budi@shopme.test` | Budi Santoso (Toko: Retro Budi Corner — Audio & Kamera) |
| **Penjual (Vendor 3)** | `anita@shopme.test` | Anita Wijaya (Toko: Langkah Klasik & Co. — Sepatu & Jam Tangan) |
| **Pembeli (Buyer 1)** | `raka@shopme.test` | Raka Pratama |
| **Pembeli (Buyer 2)** | `siti@shopme.test` | Siti Rahma |
| **Pembeli (Buyer 3)** | `dimas@shopme.test` | Dimas Aditya |

> **Tombol Reset Data Demo:**
> Pada bagian bawah (footer) setiap halaman, tersedia tombol **`🔄 Muat Ulang Data Demo`** untuk me-reset data kembali ke dataset demo lengkap kapan saja.

---

## 5. Kepatuhan Aturan Desain & Antislop

- **Warna & Karakter:** Menggunakan palet ramah UMKM (`ink #26322E`, `paper #F7F4EC`, `forest #315E4B`, `clay #C66B4E`, `sand #E9DFC9`). Tidak menggunakan gradasi biru-ungu AI generik atau dark mode tak beralasan.
- **Tipografi:** `DM Sans` untuk UI dan angka tabular keuangan; `Fraunces` editorial untuk headline marketplace.
- **Aksesibilitas (WCAG AA):** Kontras teks teruji, indikator fokus `:focus-visible`, target sentuh minimal 44×44 px, dan status berteks jelas tanpa bergantung pada warna semata.
- **Tata Bahasa UMKM:** Menggunakan istilah Indonesia yang mudah dipahami: *"Catat transaksi (Jurnal)"*, *"Daftar akun"*, *"Buku besar"*, dan *"Cek keseimbangan akun"*.
