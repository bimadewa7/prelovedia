# Rencana Pengembangan Skala Penuh: Marketplace Multi-Vendor Model Shopee

Dokumen ini memuat cetak biru teknis dan arsitektur untuk mentransformasi purwarupa **ShopME & ME (Mini-ERP)** menjadi platform **marketplace multi-vendor skala produksi** berstandar industri (model marketplace seperti Shopee atau Tokopedia).

---

## 1. Perbandingan Status: Eksisting vs Target Skala Shopee

| Domain / Aspek | Kondisi Saat Ini (ShopME MVP) | Standar Target (Model Shopee) |
|---|---|---|
| **Penyimpanan Data** | `localStorage` peramban (kapasitas ~5MB, client-only) | Basis data relasional terdistribusi (PostgreSQL / MySQL) + Cache Redis |
| **Arsitektur Sistem** | Tanpa backend (mock API via `db.js`) | Backend REST / GraphQL (Node.js / Go / Laravel) + Workers Queue |
| **Alur Keranjang & Checkout** | *Single-Vendor Lock* (1 pesanan hanya boleh 1 toko) | *Order Splitting* (checkout sekaligus banyak toko dalam 1 transaksi pembayaran) |
| **Mekanisme Pembayaran** | Transfer manual ke rekening masing-masing penjual | Rekening Bersama (*Escrow / Payment Gateway*) via Midtrans/Xendit/DOKU |
| **Logistik & Kurir** | Penjual menginput nama kurir dan nomor resi manual | Integrasi API Kurir Otomatis (Biteship / Shipper / RajaOngkir Pro + AWB otomatis) |
| **Komunikasi / Chat** | Tautan eksternal WhatsApp (`wa.me/...`) | Chat langsung dalam aplikasi (*Real-time WebSocket / Socket.io*) |
| **Promosi & Diskon** | Harga statis tanpa kupon diskon platform | Mesin Voucher Dinamis (Diskon Toko, Diskon Platform, Cashback Koin, Gratis Ongkir) |
| **Manajemen Gambar** | File SVG lokal & Canvas cropper client-side | Object Storage (AWS S3 / Cloudflare R2) + Image CDN (Cloudinary / BunnyCDN) |
| **Autentikasi & Keamanan** | Objek session sederhana di localStorage | JWT Access + Refresh Tokens, OAuth2 Google, 2FA OTP SMS/WhatsApp |

---

## 2. Arsitektur Sasaran (Target Architecture)

```
                              ┌───────────────────────────────────┐
                              │     Cloudflare Edge / WAF / CDN   │
                              └─────────────────┬─────────────────┘
                                                │
                                    ┌───────────▼───────────┐
                                    │    API Gateway / Nginx │
                                    └───────────┬───────────┘
                                                │
         ┌──────────────────────────────────────┼──────────────────────────────────────┐
         │                                      │                                      │
┌────────▼────────┐                   ┌────────▼────────┐                   ┌────────▼────────┐
│  Auth & Users   │                   │  Catalog & Cart │                   │ Order & Payment │
│     Service     │                   │     Service     │                   │  Escrow Engine  │
└────────┬────────┘                   └────────┬────────┘                   └────────┬────────┘
         │                                      │                                      │
         ├──────────────────────────────────────┼──────────────────────────────────────┤
         │                                      │                                      │
┌────────▼────────┐                   ┌────────▼────────┐                   ┌────────▼────────┐
│ Logistic/Ongkir │                   │ In-App Chatting │                   │ Vendor ERP &    │
│     Service     │                   │ (WebSocket Hub) │                   │ Financial Engine│
└─────────────────┘                   └─────────────────┘                   └─────────────────┘
                                                │
                      ┌─────────────────────────┴─────────────────────────┐
                      │                                                   │
             ┌────────▼────────┐                                 ┌────────▼────────┐
             │ PostgreSQL DB   │                                 │ Redis Cluster   │
             │ (Read/Write Reo)│                                 │ (Sessions/Queue)│
             └─────────────────┘                                 └─────────────────┘
```

---

## 3. Komponen Inti yang Wajib Dibangun

### 3.1 Transisi Data & Backend Server
- **Pelepasan `db.js`**:
  - Ganti seluruh logika simulasi `DB.handleRequest()` menjadi *client fetcher* HTTP terautentikasi (`Bearer <JWT>`).
  - Terapkan skema basis data relasional formal menggunakan skrip [`database/schema.sql`](file:///d:/pemprogaman_web/project/Project_e-commerce/database/schema.sql) sebagai titik awal, lalu perluas dengan tabel relasi skala besar.
- **Pencegahan Kondisi Balapan (*Race Conditions*)**:
  - Gunakan transaksi database berbasis baris ber-kunci (`SELECT ... FOR UPDATE` atau Redis Distributed Lock) saat pemesanan barang agar stok tidak mengalami *overselling*.

### 3.2 Keranjang Belanja Lintas Toko & Pemecahan Pesanan (Multi-Vendor Order Splitting)
Pada model Shopee, pembeli dapat mencentang barang dari Toko A, Toko B, dan Toko C lalu menekan satu tombol "Checkout":
1. **Master Transaction ID**: Satu transaksi induk mewadahi total pembayaran gabungan.
2. **Sub-Orders**: Sistem otomatis memecah pesanan menjadi 3 sub-order independen:
   - `SUB-ORD-A` &rarr; Toko Dina (ongkir kurir X)
   - `SUB-ORD-B` &rarr; Toko Budi (ongkir kurir Y)
   - `SUB-ORD-C` &rarr; Toko Anita (ongkir kurir Z)
3. Masing-masing penjual hanya menerima notifikasi, memproses, dan mengirim sub-order miliknya sendiri.

### 3.3 Sistem Rekening Bersama (Escrow / Payment Gateway)
- **Alur Dana Aman**:
  1. Pembeli membayar ke rekening penampung resmi platform (Virtual Account BCA/Mandiri/BRI, QRIS, GoPay, ShopeePay via Midtrans/Xendit).
  2. Status pesanan langsung berubah otomatis ke `Diproses` melalui *Webhook Callback* instan (tanpa perlu verifikasi struk transfer manual oleh penjual).
  3. Dana ditahan oleh platform dalam status **Escrow**.
  4. Setelah kurir mengirim barang dan pembeli mengonfirmasi `Pesanan Diterima` (atau lewat batas waktu otomatis 2x24 jam), dana dilepas ke **Saldo Penjual (*Seller Balance*)** dikurangi komisi platform.
  5. Penjual dapat mencairkan (*withdraw/payout*) saldo ke rekening bank pribadinya.

### 3.4 Mesin Ongkir Dinamis & Resi Otomatis (Automated Logistics)
- Hubungkan sistem ke agregator logistik (Biteship, Shipper, atau RajaOngkir Pro).
- Penjual memasukkan alamat asal toko beserta titik koordinat (kecamatan, kode pos).
- Di layar checkout, pembeli memilih varian kurir (Reguler, Instant, Hemat, Kargo) beserta tarif real-time berdasarkan total berat volume barang.
- Saat penjual menekan tombol "Kirim Barang", sistem otomatis memanggil API kurir untuk melakukan *Request Pickup* dan menghasilkan nomor resi (AWB) beserta label pengiriman siap cetak (*thermal barcode shipping label*).

### 3.5 Sistem Chat Terintegrasi (In-App Real-Time Chat)
- Menggantikan ketergantungan pada redirect WhatsApp pihak ketiga.
- Menggunakan arsitektur WebSocket (Socket.io atau Pusher):
  - Negosiasi tawaran harga langsung di dalam chat.
  - Kartu ringkasan produk tertaut otomatis saat memulai obrolan dengan penjual.
  - Pengiriman foto detail kondisi preloved secara aman tanpa bertukar nomor telepon pribadi.

### 3.6 Mesin Promosi, Voucher & Flash Sale
- **Voucher Platform**: Diskon tanggungan platform (misal: Gratis Ongkir s.d. Rp 20.000).
- **Voucher Toko**: Kupon diskon potongan harga atau persentase yang dibiayai oleh margin penjual itu sendiri.
- **Flash Sale Engine**: Antrean pesanan khusus menggunakan Redis Streams untuk menangani ribuan transaksi per detik pada periode diskon kilat terbatas.

---

## 4. Rencana Kerja Bertahap (Roadmap 4 Fase)

```
[FASE 1: Fondasi Backend & DB Relasional] ──► Durasi: 4-6 Minggu
[FASE 2: Escrow, Payment Gateway & Splitting] ──► Durasi: 4 Minggu
[FASE 3: Logistik Otomatis & Chat Real-Time] ──► Durasi: 4 Minggu
[FASE 4: Promosi, Skalabilitas & Hardening]  ──► Durasi: 3-4 Minggu
```

### Fase 1: Fondasi Backend & Database Relasional (Minggu 1–6)
- Bangun backend API menggunakan Node.js (NestJS / Express) atau Go / Laravel.
- Migrasi model data dari `db.js` ke PostgreSQL dengan indeks performa tinggi.
- Terapkan autentikasi aman: JWT Token, otorisasi RBAC (Admin, Vendor, Customer), dan rate limiting.
- Hubungkan media storage ke Cloudflare R2 / AWS S3 untuk upload foto barang beresolusi tinggi.

### Fase 2: Payment Gateway, Escrow & Order Splitting (Minggu 7–10)
- Rombak logika keranjang belanja di `app.js` dan `order.js`: hilangkan sekat single-vendor, aktifkan *Multi-Vendor Cart*.
- Bangun modul pemecahan pesanan otomatis (*Order Splitter Engine*).
- Integrasikan Payment Gateway (Midtrans / Xendit) untuk pembayaran instan via Virtual Account dan QRIS.
- Bangun modul dompet digital penjual (*Seller Wallet Ledger*) untuk penampungan dana escrow dan pengajuan penarikan dana (*payout*).

### Fase 3: Logistik Otomatis & Komunikasi Dalam Aplikasi (Minggu 11–14)
- Integrasikan API logistik untuk kalkulasi ongkir presisi per kecamatan.
- Terapkan fitur *Generate Shipping Label* (cetak resi ber-barcode otomatis untuk penjual).
- Bangun server WebSocket untuk fitur chat live antara pembeli dan penjual langsung di etalase.

### Fase 4: Fitur Promosi, Optimasi Kinerja & Keamanan (Minggu 15–18)
- Bangun mesin kalkulasi diskon, voucher cashback, dan kupon gratis ongkir.
- Pasang Redis untuk caching katalog terpopuler dan session storage.
- Terapkan Content Delivery Network (Cloudflare) dan proteksi Anti-DDoS.
- Audit keamanan menyeluruh (OWASP Top 10, validasi input berlapis, perlindungan SQL Injection & XSS).

---

## 5. Rekomendasi Teknologi (Recommended Tech Stack)

| Lapisan Sistem | Teknologi Pilihan | Alasan Pemilihan |
|---|---|---|
| **Frontend** | Vanilla JS / React / Vue.js + Tailwind CSS | Mempertahankan kecepatan UI dan kemudahan interaksi reaktif |
| **Backend Core** | Node.js (NestJS / Express) atau Go | Penanganan I/O asinkron tinggi untuk pesanan dan notifikasi instan |
| **Database** | PostgreSQL 16 + TimescaleDB | Integritas transaksi ACID tinggi untuk pembukuan ERP dan pemesanan |
| **Caching & Queue** | Redis Cluster + BullMQ | Antrean pembayaran, background jobs notifikasi, dan counter stok kilat |
| **Payment Gateway** | Midtrans / Xendit API | Dukungan terlengkap untuk perbankan Indonesia (BCA, Mandiri, BRI, QRIS, e-Wallet) |
| **Logistik** | Biteship / Shipper API | Satu integrasi untuk akses ke 15+ kurir nasional (JNE, J&T, SiCepat, Anteraja, GoSend) |
| **Media Storage** | Cloudflare R2 + CDN | Bebas biaya egress bandwidth untuk ribuan gambar katalog preloved |
| **Realtime Chat** | Socket.io / WebSocket Server | Komunikasi instan dua arah dengan latensi rendah |
