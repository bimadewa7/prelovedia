# Daftar Akun & Panduan Akses Prelovedia

Dokumen ini memuat daftar lengkap akun bawaan yang tersimpan di database **PostgreSQL (Supabase)** serta panduan masuk untuk seluruh modul aplikasi **Prelovedia**:

- **Production URL:** https://prelovedia.vercel.app
- **Storefront Pembeli & Publik:** [index.html](index.html)
- **Halaman Masuk:** [login.html](login.html)
- **Halaman Pendaftaran Pembeli & Penjual:** [register.html](register.html)
- **Mode CMS Penjual (Operasional Toko):** [vendor.html](vendor.html)
- **ME Akuntansi UMKM (Pembukuan Penjual):** [erp.html](erp.html)

---

## 1. Kata Sandi Bawaan

Kata sandi untuk seluruh akun awal di bawah ini adalah:

```text
password123
```

---

## 2. Tabel Akun Pengguna

| No | Role | Nama Lengkap | Email | No. HP / WhatsApp | Nama Toko / Catatan | Kata Sandi | Halaman Utama |
|:---:|---|---|---|---|---|---|---|
| 1 | `admin` | Administrator Platform | `admin@shopme.test` | - | Manajemen platform, tarif komisi, banner & pengawasan toko | `password123` | `index.html` (Menu Admin) |
| 2 | `vendor` | Dina Kartika | `dina@shopme.test` | `6281234567890` | **Dina Vintage Wardrobe** (Fashion Kurasi, Bandung) | `password123` | `vendor.html` & `erp.html` |
| 3 | `vendor` | Budi Santoso | `budi@shopme.test` | `6289876543210` | **Retro Budi Corner** (Audio & Kamera, Yogyakarta) | `password123` | `vendor.html` & `erp.html` |
| 4 | `vendor` | Anita Wijaya | `anita@shopme.test` | `6281122334455` | **Langkah Klasik & Co.** (Sepatu & Jam, Jakarta Pusat) | `password123` | `vendor.html` & `erp.html` |
| 5 | `buyer` | Raka Pratama | `raka@shopme.test` | `081355667788` | Pembeli aktif (Jakarta Selatan) | `password123` | `index.html` |
| 6 | `buyer` | Siti Rahma | `siti@shopme.test` | `081299887766` | Pembeli aktif (Bandung) | `password123` | `index.html` |
| 7 | `buyer` | Dimas Aditya | `dimas@shopme.test` | `081744556677` | Pembeli aktif (Surabaya) | `password123` | `index.html` |

---

## 3. Aturan Login & Pendaftaran Akun Baru

1. **Satu Formulir Login Multi-Identifier:**
   - Di [login.html](login.html), Pembeli, Penjual, maupun Admin masuk lewat satu formulir yang sama tanpa perlu memilih tab role terlebih dahulu.
   - Identitas yang dapat dimasukkan: **Email**, **No. HP / WhatsApp** (`08...`, `628...`, atau `+628...`), atau **Nama Toko** (khusus Penjual, misal: `Dina Vintage Wardrobe`).
   - Setelah berhasil masuk, sistem otomatis mengarahkan ke halaman sesuai role (`index.html` untuk Pembeli, `vendor.html` untuk Penjual, atau `index.html#admin` untuk Admin).
2. **Daftar Akun Baru Tanpa Verifikasi Email:**
   - Pembeli dan Penjual baru dapat mendaftar langsung di [register.html](register.html).
   - Akun langsung aktif dan tersimpan ke database PostgreSQL Supabase tanpa kode verifikasi OTP email.
   - Akun Penjual baru otomatis memperoleh 13 akun pembukuan standar SAK EMKM dan jurnal modal awal (jika diisi saat mendaftar).

---

## 4. Detail Rekening & Spesialisasi Toko

### A. Dina Vintage Wardrobe (`dina@shopme.test`)
- **Spesialisasi:** Jaket denim vintage, tas selempang kulit, kemeja linen, sweater rajut wool, tote bag kanvas, kacamata aviator.
- **Rekening Pembayaran:**
  - BCA Virtual / Rekening: `8820129381` a.n. Dina Kartika
  - QRIS Toko Dina Wardrobe: `NMID: ID1029384756`

### B. Retro Budi Corner (`budi@shopme.test`)
- **Spesialisasi:** Kamera analog Canon Canonet QL17, piringan hitam vinyl Chrisye, Sony Walkman retro, radio tabung kayu, mesin tik portable.
- **Rekening Pembayaran:**
  - Bank Mandiri: `140009876543` a.n. Budi Santoso
  - GoPay / OVO: `089876543210` a.n. Budi Santoso

### C. Langkah Klasik & Co. (`anita@shopme.test`)
- **Spesialisasi:** Sepatu boots chunky, sneakers suede retro, jam tangan mekanik Seiko 5 Automatic.
- **Rekening Pembayaran:**
  - Bank BRI: `012301098765501` a.n. Anita Wijaya
  - QRIS Langkah Klasik: `NMID: ID2039485761`
