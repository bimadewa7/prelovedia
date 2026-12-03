# Plan: Penyegaran Desain Palet Warna Global ShopME & ME

> **Status:** Ready to execute  
> **Antislop Mode:** Mode 1 (Selama Pengerjaan)  
> **Design Read:** Marketplace Preloved & Akuntansi UMKM untuk pembeli dan pemilik usaha lokal, dengan gaya Warm Editorial & Modern Retail, dial **ENERGY 2 / RHYTHM 2 / MOTION 1**.

---

## 1. Spesifikasi Palet & Pemetaan Token

Palet diambil dari referensi visual 6-tone:

| Hex | Nama Tone | Pemetaan Token (`variables.css`) | Penggunaan Utama | Rasio Kontras (WCAG AA) |
|---|---|---|---|---|
| `#0B132B` | Deep Midnight Navy | `--color-ink` | Teks utama, judul H1-H6, label kontras tinggi | 16.8:1 terhadap `#FAF8F5` (AAA) |
| `#1C2541` | Prussian Slate Navy | `--color-forest` (Brand Primary) | Tombol utama (`.btn-primary`), header bar, tautan aktif, border fokus | 13.5:1 terhadap `#FAF8F5` (AAA) |
| `#3A506B` | Steel Slate Blue | `--color-muted` | Teks sekunder, label tabel, tab non-aktif, divider | 6.8:1 terhadap `#FAF8F5` (AA) |
| `#5BC0DE` | Cerulean Sky Blue | `--color-info` / `--color-accent-sky` | Badge info, tag filter aktif, highlight status pengiriman | 6.2:1 dengan teks `#0B132B` (AA) |
| `#F4D6B0` | Warm Sand Peach | `--color-sand` | Panel aksen hangat, border kartu netral, latar nota | 11.2:1 dengan teks `#0B132B` (AAA) |
| `#D97706` | Amber Ochre | `--color-clay` (Brand Accent) | Tombol beli instan (`.btn-accent`), bintang ulasan, badge harga promo | 5.2:1 dengan teks `#FFFFFF` pada hover / `#0B132B` badge |
| `#FAF8F5` | Ivory Warm Paper | `--color-paper` | Background dasar halaman ShopME publik & ERP | Latar nyaman di mata (anti-fatigue) |
| `#FFFFFF` | Crisp White Surface | `--color-surface` | Background kartu produk, modal, panel input | Netral pemisah konten |

---

## 2. Aturan Antislop (Mode 1)

1. **R-01 & R-29 (Color Palette):** Menggunakan palet terstruktur: 2-3 warna inti (`#0B132B`, `#1C2541`, `#3A506B`) + 1 warna aksen hangat (`#D97706`) dan sentuhan pendukung (`#5BC0DE`, `#F4D6B0`). Tidak ada gradien neon / orb ungu acak.
2. **R-02 (Copywriting):** Tidak menggunakan em dash (`—`) dalam teks UI baru.
3. **R-03 (Mobile Layout):** Mempertahankan tap target minimum 44px dan padding konsisten tanpa overflow horizontal.
4. **R-11 (Border Radius):** Konsistensi radius terstruktur (`--radius-sm: 6px`, `--radius-md: 10px`, `--radius-lg: 16px`), bukan pill-shaped generik pada seluruh elemen.
5. **R-12 & R-13 (Shadow & Glow):** Bayangan realistis lembut dengan tint navy (`rgba(11, 19, 43, 0.08)`), tanpa glow dekoratif berlebihan.
6. **R-25 (Color Contrast):** Seluruh pasangan teks dan latar wajib lolos standar minimal 4.5:1 untuk teks normal dan 3:1 untuk teks besar.
7. **R-26 & R-32 (Interactivity & Keyboard):** Visible focus ring menggunakan navy cerulean ganda (`0 0 0 3px rgba(28, 37, 65, 0.25)`).

---

## 3. Tahapan Implementasi

### Langkah 1: `assets/css/variables.css`
- Ganti nilai warna dasar hex dengan palet baru.
- Update shadow elevation agar memakai navy tint `rgba(11, 19, 43, ...)`.
- Perbarui tone permukaan tabel dan header.

### Langkah 2: `assets/css/components.css` & `base.css`
- Sesuaikan varian tombol:
  - `.btn-primary`: background `#1C2541`, hover `#0B132B`, teks `#FFFFFF`.
  - `.btn-accent`: background `#D97706`, hover `#B45309`, teks `#FFFFFF`.
  - `.btn-secondary`: background `#FFFFFF`, border `#D5D9E0`, teks `#0B132B`.
- Perbarui focus outline ke `--color-forest` (`#1C2541`).
- Sesuaikan badge status (`badge-ready`, `badge-sent`, `badge-paid`).

### Langkah 3: `assets/css/marketplace.css` & `assets/css/erp.css`
- Perbarui aksen header navigasi, banner preloved, kartu katalog, dan filter kategori.
- Perbarui baris tabel akuntansi, header buku besar, dan ringkasan neraca saldo.

### Langkah 4: Verifikasi & Audit Antislop Delivery Gate
- Uji tampilan pada 3 file utama: `index.html`, `vendor.html`, `erp.html`.
- Periksa konsol browser dan kontras teks di semua breakpoint.
