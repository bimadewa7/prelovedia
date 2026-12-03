# Plan: Redesign Landing Page ShopME Menyerupai Shop.app

> **Referensi:** `DESIGN2.md` & Live Production `https://shop.app`  
> **Tema:** White Canvas & Floating Shopping Constellation  
> **Aksen Tunggal:** Shop Violet (`#5433EB`) dengan Juicy Bevel Effect  

---

## 1. Sasaran Perubahan
Membuat antarmuka beranda dan etalase `index.html` identik dengan karakter Shop.app:
- Kanvas `#F2F4F5` yang lapang.
- Hero terpusat dengan Wordmark `ShopME.` + Omnibox pencarian pill besar (58px) berlatar putih dengan tombol submit bulat violet bersiluet juicy button.
- Tag kategori dan suggested search chip berbentuk pill bulat `9999px`.
- Kartu produk melayang (radius `28px`, gambar inner `20px` memberi frame putih 8px, dual-layer soft shadow).
- Tipografi `Inter` dengan tight negative tracking `-0.03em`.

---

## 2. Rincian Modifikasi File

### A. `assets/css/variables.css` & `assets/css/components.css`
- Menambahkan token bayangan juicy submit:
  `--shadow-juicy-violet: -.5px -.5px 1px rgba(255,255,255,0.35) inset, 1px 1px .5px rgba(255,255,255,0.35) inset, 0 4px 24px rgba(84,51,235,0.38);`
- Menambahkan kelas `.btn-juicy-violet` untuk tombol bulat submit dan CTA utama.

### B. `index.html`
- Membangun struktur Hero Shop.app:
  - Header wordmark besar terpusat: `ShopME<span class="brand-dot">.</span>`
  - Subhead minimalis: *"Shopping designed around you"*
  - Hero Omnibox Search Bar dengan input `What are you shopping for today?` dan tombol lingkaran ungu submit.
  - Suggested searches & category pills terintegrasi rapi di bawah input pencarian.

### C. `assets/css/marketplace.css`
- Styling `.hero-omnibox-wrap`, `.hero-omnibox-input`, `.hero-omnibox-btn`.
- Penyempurnaan floating product card 28px/20px sesuai spesifikasi `DESIGN2.md`.
- Penataan grid produk 4-kolom desktop dengan gap 20px yang bernapas lapang.

### D. `assets/js/catalog.js`
- Sinkronisasi event input pada Hero Omnibox ke fungsi `Catalog.search()`.
- Filter instan saat chip suggested searches diklik.

---

## 3. Verifikasi & Delivery Gate
- Uji syntax JavaScript `node -c`.
- Pastikan pencarian berfungsi real-time pada kedua input (navbar & hero).
- Periksa kepatuhan anti-slop (zero em dash di UI, tap target 44px, kontras WCAG AA).
