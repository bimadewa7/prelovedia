# Daftar Akun Demo & Panduan Pengujian
## ShopME Marketplace & ME Akuntansi UMKM

Dokumen ini berisi daftar lengkap akun demo terverifikasi, peran (*role*), kredensial login, dan skenario pengujian untuk seluruh modul aplikasi:
- 🛒 **Marketplace Pembeli & Publik**: [index.html](file:///d:/pemprogaman_web/project/Project_e-commerce/index.html)
- 🏪 **Mode CMS Penjual (Operasional Toko)**: [vendor.html](file:///d:/pemprogaman_web/project/Project_e-commerce/vendor.html) *(alias: [cms.html](file:///d:/pemprogaman_web/project/Project_e-commerce/cms.html))*
- 📊 **ME Akuntansi & Pembukuan UMKM**: [erp.html](file:///d:/pemprogaman_web/project/Project_e-commerce/erp.html)

---

## 1. Kredensial Global

> **KATA SANDI UNTUK SEMUA AKUN:**
> ```
> password123
> ```

*Semua akun demo di bawah ini langsung aktif dan tersimpan di `localStorage` peramban Anda. Jika Anda ingin mengembalikan atau menyetel ulang data ke kondisi awal kapan saja, cukup klik tombol **`🔄 Muat Ulang Data Demo`** di bagian bawah (footer) setiap halaman.*

---

## 2. Tabel Lengkap Akun Pengguna

| No | Role | Nama Lengkap | Email | Kata Sandi | Toko / Spesialisasi | Halaman Utama |
|:---:|---|---|---|---|---|---|
| **1** | **Administrator** | Administrator Platform | `admin@shopme.test` | `password123` | Manajemen Platform & Komisi | [index.html](file:///d:/pemprogaman_web/project/Project_e-commerce/index.html) *(Menu Admin)* |
| **2** | **Penjual (Vendor 1)** | Dina Kartika | `dina@shopme.test` | `password123` | **Dina Vintage Wardrobe**<br>*(Pakaian, Tas & Aksesori)* | [vendor.html](file:///d:/pemprogaman_web/project/Project_e-commerce/vendor.html) & [erp.html](file:///d:/pemprogaman_web/project/Project_e-commerce/erp.html) |
| **3** | **Penjual (Vendor 2)** | Budi Santoso | `budi@shopme.test` | `password123` | **Retro Budi Corner**<br>*(Audio Analog, Kamera & Hobi)* | [vendor.html](file:///d:/pemprogaman_web/project/Project_e-commerce/vendor.html) & [erp.html](file:///d:/pemprogaman_web/project/Project_e-commerce/erp.html) |
| **4** | **Penjual (Vendor 3)** | Anita Wijaya | `anita@shopme.test` | `password123` | **Langkah Klasik & Co.**<br>*(Sepatu Boots & Jam Tangan)* | [vendor.html](file:///d:/pemprogaman_web/project/Project_e-commerce/vendor.html) & [erp.html](file:///d:/pemprogaman_web/project/Project_e-commerce/erp.html) |
| **5** | **Pembeli (Buyer 1)** | Raka Pratama | `raka@shopme.test` | `password123` | Pembeli Terdaftar *(Ada riwayat selesai & ulasan)* | [index.html](file:///d:/pemprogaman_web/project/Project_e-commerce/index.html) |
| **6** | **Pembeli (Buyer 2)** | Siti Rahma | `siti@shopme.test` | `password123` | Pembeli Terdaftar *(Ada pesanan menanti konfirmasi)* | [index.html](file:///d:/pemprogaman_web/project/Project_e-commerce/index.html) |
| **7** | **Pembeli (Buyer 3)** | Dimas Aditya | `dimas@shopme.test` | `password123` | Pembeli Terdaftar *(Ada pesanan diproses & dibatalkan)* | [index.html](file:///d:/pemprogaman_web/project/Project_e-commerce/index.html) |

---

## 3. Panduan & Skenario Pengujian per Akun

### A. Akun Administrator (`admin@shopme.test`)
- **Tujuan Pengujian**: Memastikan pengawasan operasional platform berjalan sesuai aturan bisnis.
- **Langkah Pengujian**:
  1. Buka [index.html](file:///d:/pemprogaman_web/project/Project_e-commerce/index.html) &rarr; Klik tombol **Masuk**.
  2. Input email `admin@shopme.test` dan password `password123`.
  3. Klik tombol **Admin** di bilah navigasi atas (`#view-admin`).
  4. **Periksa Metrik KPI**: Total GMV, Komisi Platform Terkumpul (5%), Jumlah Toko Aktif, dan Jumlah Produk.
  5. **Ubah Tarif Komisi**: Coba ubah komisi platform dari `5.00%` menjadi `7.50%` lalu simpan.
  6. **Pengawasan Toko**: Aktifkan atau tangguhkan toko terdaftar.
  7. *Catatan Keamanan*: Admin tidak memiliki akses melihat jurnal keuangan privat internal vendor (HTTP 403 Forbidden).

---

### B. Akun Penjual / Toko

#### 1. Toko Dina Vintage Wardrobe (`dina@shopme.test`)
- **Spesialisasi**: Pakaian vintage 90s, tas selempang kulit sapi, kemeja linen, sweater rajut wool, tote bag kanvas, kacamata aviator frame gold.
- **Rekening Toko**:
  - BCA Virtual / Rekening: `8820129381` a.n. Dina Kartika
  - QRIS Toko Dina Wardrobe: `NMID: ID1029384756`
- **Skenario Pengujian Mode CMS ([vendor.html](file:///d:/pemprogaman_web/project/Project_e-commerce/vendor.html))**:
  - **Katalog Produk CMS**: Coba klik tombol `+ Tambah Barang Preloved`, gunakan fitur **📷 Crop Foto 1:1 (Canvas Cropper)** untuk memposisikan dan memotong foto produk secara presisi.
  - **Pesanan Masuk & Verifikasi Bukti**: Buka pesanan `ORD-20261005-002` (pembeli Siti Rahma). Klik tombol **Periksa Bukti Bayar**, lalu terima pembayaran atau tolak dengan alasan.
  - **Pengiriman Pesanan**: Buka pesanan `ORD-20261006-003` (pembeli Dimas Aditya). Masukkan nama ekspedisi (misal: *JNE YES*) dan nomor resi pengiriman untuk mengubah status menjadi `dikirim`.
  - **Persediaan Stok**: Cek riwayat pergerakan stok (*Stock Movements*) dan coba lakukan penyesuaian stok opname manual dengan alasan yang jelas.
- **Skenario Pengujian ME ([erp.html](file:///d:/pemprogaman_web/project/Project_e-commerce/erp.html))**:
  - **Jurnal Manual Berimbang**: Coba input baris Debit dan Kredit. Sistem akan memvalidasi keseimbangan (*Debit == Kredit*) secara seketika sebelum tombol posting aktif.
  - **Buku Besar & Neraca Saldo**: Lihat mutasi akun Kas, Bank BCA, Persediaan, HPP, Pendapatan, dan Beban Komisi yang otomatis seimbang.
  - **Laporan Laba Rugi & Neraca**: Buka tab Laporan Keuangan, klik tombol **Cetak / PDF** untuk mencetak laporan resmi atau **Ekspor CSV** untuk mengunduh spreadsheet.

#### 2. Toko Retro Budi Corner (`budi@shopme.test`)
- **Spesialisasi**: Kamera analog Canon QL17, piringan hitam vinyl Chrisye, Sony Walkman kaset retro, radio tabung kayu jati, mesin tik Brother.
- **Rekening Toko**:
  - Bank Mandiri: `140009876543` a.n. Budi Santoso
  - GoPay / OVO: `089876543210` a.n. Budi Santoso
- **Skenario Pengujian**:
  - Masuk ke [vendor.html](file:///d:/pemprogaman_web/project/Project_e-commerce/vendor.html) menggunakan `budi@shopme.test`.
  - Periksa pesanan `ORD-20261007-004` yang berstatus `dikirim` dengan resi SiCepat `SICEPAT-0012938192`.
  - Periksa pesanan `ORD-20261008-006` yang dibatalkan dengan bukti bayar ditolak karena nominal kurang.
  - Buka [erp.html](file:///d:/pemprogaman_web/project/Project_e-commerce/erp.html) untuk melihat laporan keuangan terisolasi milik Toko Budi.

#### 3. Toko Langkah Klasik & Co. (`anita@shopme.test`)
- **Spesialisasi**: Sepatu boots chunky size 39, sneakers suede retro size 42, jam tangan Seiko 5 otomatis 21 jewels.
- **Rekening Toko**:
  - Bank BRI: `012301098765501` a.n. Anita Wijaya
  - QRIS Toko: `NMID: ID2039485761`
- **Skenario Pengujian**:
  - Masuk ke [vendor.html](file:///d:/pemprogaman_web/project/Project_e-commerce/vendor.html) menggunakan `anita@shopme.test`.
  - Lihat pesanan baru `ORD-20261008-005` (Siti Rahma membeli Sepatu Boots Chunky).
  - Buka [erp.html](file:///d:/pemprogaman_web/project/Project_e-commerce/erp.html) dan coba buat entri jurnal setor modal awal toko Anita.

---

### C. Akun Pembeli (Buyer)

#### 1. Raka Pratama (`raka@shopme.test`)
- **Karakteristik**: Penggemar jaket denim dan audio klasik.
- **Skenario Pengujian**:
  1. Masuk ke [index.html](file:///d:/pemprogaman_web/project/Project_e-commerce/index.html) menggunakan `raka@shopme.test`.
  2. Buka menu **Pesanan Saya**:
     - Lihat pesanan `ORD-20261001-001` (status **Selesai**, telah diberi ulasan bintang 5).
     - Lihat pesanan `ORD-20261007-004` (status **Dikirim**). Coba klik tombol **Konfirmasi Pesanan Diterima & Selesai**, lalu berikan rating bintang dan ulasan.
  3. Buka menu **Favorit**: Raka memfavoritkan Kamera Canon Analog dan Jam Tangan Seiko 5.

#### 2. Siti Rahma (`siti@shopme.test`)
- **Karakteristik**: Pembeli fashion dan tas.
- **Skenario Pengujian**:
  1. Masuk ke [index.html](file:///d:/pemprogaman_web/project/Project_e-commerce/index.html) menggunakan `siti@shopme.test`.
  2. Buka menu **Pesanan Saya**:
     - Pesanan `ORD-20261005-002`: Status **Menunggu Konfirmasi** (bukti QRIS sudah terupload).
     - Pesanan `ORD-20261008-005`: Status **Menunggu Pembayaran**. Coba klik tombol **Upload Bukti Transfer** dan unggah file gambar struk pembayaran untuk simulasi.

#### 3. Dimas Aditya (`dimas@shopme.test`)
- **Karakteristik**: Pembeli kemeja linen dan piringan hitam.
- **Skenario Pengujian**:
  1. Masuk ke [index.html](file:///d:/pemprogaman_web/project/Project_e-commerce/index.html) menggunakan `dimas@shopme.test`.
  2. Buka menu **Pesanan Saya**:
     - Pesanan `ORD-20261006-003`: Status **Diproses** (sedang dikemas penjual).
     - Pesanan `ORD-20261008-006`: Status **Dibatalkan**. Buka detail pesanan untuk membaca catatan penolakan dari penjual: *"Nominal pada resi (Rp 300.000) kurang dari total tagihan pesanan Rp 350.000"*.

---

## 4. Pengujian Fitur Proteksi Keranjang (Tamu / Guest)

Fitur proteksi keranjang belanja menjamin keamanan data dan integritas checkout single-vendor:

1. Buka [index.html](file:///d:/pemprogaman_web/project/Project_e-commerce/index.html) dalam kondisi **Belum Login** (*Guest*).
2. Di halaman katalog, klik tombol **`🛒 + Keranjang`** pada barang apa saja (misalnya *Jaket Denim*).
3. **Hasil yang Terjadi**:
   - Muncul notifikasi toast peringatan: *"Silakan login terlebih dahulu untuk menambahkan produk ke keranjang belanja"*.
   - Modal formulir login otomatis terbuka di layar.
   - Produk tidak akan masuk ke keranjang belanja sebelum login berhasil.
4. Coba juga klik tombol **Beli Langsung** pada detail produk:
   - Sistem memblokir aksi dan mewajibkan masuk ke akun terlebih dahulu.

---

## 5. Ringkasan Rekening Toko untuk Uji Coba Checkout

Saat melakukan checkout barang di [index.html](file:///d:/pemprogaman_web/project/Project_e-commerce/index.html), sistem otomatis menampilkan metode pembayaran toko yang bersangkutan:

| Toko Penjual | Metode Pembayaran | Nomor Rekening / NMID | Atas Nama |
|---|---|---|---|
| **Dina Vintage Wardrobe** | Transfer Bank BCA | `8820129381` | Dina Kartika |
| **Dina Vintage Wardrobe** | QRIS Barcode Toko | `ID1029384756` | Dina Vintage |
| **Retro Budi Corner** | Transfer Bank Mandiri | `140009876543` | Budi Santoso |
| **Retro Budi Corner** | E-Wallet (GoPay/OVO) | `089876543210` | Budi Santoso |
| **Langkah Klasik & Co.** | Transfer Bank BRI | `012301098765501` | Anita Wijaya |
| **Langkah Klasik & Co.** | QRIS Barcode Toko | `ID2039485761` | Langkah Klasik Co |
