# Plan Implementasi Dark Mode Native Prelovedia (Anti-Agresif Samsung Internet)

## 1. Latar Belakang & Akar Masalah
Browser **Samsung Internet** (Android) memiliki fitur *Force Dark Mode* yang sangat agresif. Ketika sebuah situs memaksa `color-scheme: light only` tanpa menyediakan stylesheet dark mode native, Samsung Internet sering mengabaikan aturan tersebut dan melakukan *auto-invert* warna secara paksa. Akibatnya:
- Warna biru brand (`#2563EB` / `#1E3A8A`) berubah menjadi pudar atau bertabrakan kontrasnya.
- Kartu produk, modal, dan input form memiliki halo/bayangan aneh.
- Teks pada badge atau tombol menjadi sulit dibaca.

**Solusi permanen:** Mendukung **Dark Mode Native** secara resmi menggunakan `<meta name="color-scheme" content="light dark">` dan CSS `@media (prefers-color-scheme: dark)` + atribut `[data-theme="dark"]`. Ketika Samsung Internet mendeteksi bahwa situs sudah memiliki dark mode native dengan latar gelap, fitur *force-invert* otomatis nonaktif dan browser merender palet gelap pilihan kita secara akurat.

---

## 2. Arah Visual & Palet Warna (Terinspirasi Referensi `shop.com` + Identitas Prelovedia)

Mengacu pada tangkapan layar referensi (`shop.com` di Samsung Internet):
- **Permukaan gelap tidak pakai hitam pekat `#000000`**, melainkan **Charcoal / Obsidian lembut** (`#111214` untuk kanvas, `#1A1C20` untuk kartu/navbar/search bar, `#23262D` untuk elemen elevated/hover). Ini nyaman di mata, mencegah *OLED smearing*, dan memberi kedalaman visual yang modern.
- **Identitas Brand Prelovedia tetap dijaga** (tidak berubah menjadi ungu seperti `shop.com`), melainkan mengadaptasi **Five Mart Blue** agar bersinar bersih di atas permukaan gelap:
  - Biru utama dinaikkan kecerahannya dari `#2563EB` ke `#3B82F6` agar kontras tetap tinggi (`>= 4.5:1`).
  - Biru gelap `#1E3A8A` (yang dipakai untuk teks brand/link di mode terang) diganti menjadi `#60A5FA` / `#93C5FD` pada mode gelap agar terbaca jelas.
  - Aksen kuning `#FACC15` (maksimal 1 sorotan per layar) dengan teks `#0F172A` justru tampil sangat kontras dan premium di atas latar gelap.
  - Permukaan *soft/tint* (`#EFF6FF`, `#DBEAFE`) diubah menjadi biru transparan gelap (`rgba(59, 130, 246, 0.14)` dan `0.22`) agar chip kategori dan badge tidak menyilaukan.
  - Untuk **Vendor CMS (`vendor.html`)** dan **Mini ERP SAK EMKM (`erp.html`)**, permukaan tetap datar (*flat*), tanpa gradien, dengan garis pemisah tabel tipis (`#272A32`) agar angka akuntansi tetap tenang dan mudah dipindai.

---

## 3. Peta Token Warna (Light vs Dark Mode)

| Token CSS (`variables.css`) | Light Mode (Saat Ini) | Dark Mode (Usulan) | Fungsi Utama |
| :--- | :--- | :--- | :--- |
| `--fm-bg` | `#F9FAFB` | `#111214` | Kanvas halaman utama (Obsidian Charcoal) |
| `--fm-surface` | `#FFFFFF` | `#1A1C20` | Kartu produk, navbar, modal, input, sidebar |
| `--fm-muted-surface` | `#F3F4F6` | `#23262D` | Header tabel, search bar, tab tidak aktif |
| `--fm-line` | `#F3F4F6` | `#23262D` | Garis pemisah tipis baris tabel / kartu |
| `--fm-border` | `#E5E7EB` | `#2D313B` | Border input, panel, kartu |
| `--fm-border-strong` | `#D1D5DB` | `#3D4250` | Border tombol sekunder |
| `--fm-ink` | `#111827` | `#F3F4F6` | Judul & teks utama (Kontras > 14:1) |
| `--fm-muted` | `#4B5563` | `#A1A6B3` | Teks deskripsi / sekunder (Kontras > 6.5:1) |
| `--fm-subtle` | `#6B7280` | `#838999` | Caption, timestamp, label kecil |
| `--fm-icon-muted` | `#9CA3AF` | `#6E7485` | Ikon & placeholder input |
| `--fm-primary` | `#2563EB` | `#3B82F6` | Tombol utama, active state, focus ring |
| `--fm-primary-hover` | `#1D4ED8` | `#60A5FA` | Hover tombol utama |
| `--fm-ink-brand` | `#1E3A8A` | `#93C5FD` | Teks brand / heading aksen biru di latar gelap |
| `--fm-primary-soft` | `#EFF6FF` | `rgba(59, 130, 246, 0.14)` | Background hover lembut, badge kategori |
| `--fm-primary-tint` | `#DBEAFE` | `rgba(59, 130, 246, 0.24)` | Chip aktif, info highlight |
| `--fm-primary-line` | `#BFDBFE` | `rgba(96, 165, 250, 0.30)` | Garis aksen biru lembut |
| `--fm-accent` | `#FACC15` | `#FACC15` | CTA sorotan (teks di atasnya tetap `#0F172A`) |
| `--color-success` / `bg` | `#047857` / `#ECFDF5` | `#34D399` / `rgba(16, 185, 129, 0.14)` | Status Terverifikasi / Neraca Seimbang |
| `--color-warning` / `bg` | `#B45309` / `#FFFBEB` | `#FBBF24` / `rgba(245, 158, 11, 0.14)` | Status Menunggu / Stok Menipis |
| `--color-danger` / `bg` | `#BE123C` / `#FFF1F2` | `#FB7185` / `rgba(244, 63, 94, 0.14)` | Error / Hapus / Pembatalan |
| `--color-info` / `bg` | `#1D4ED8` / `#EFF6FF` | `#60A5FA` / `rgba(59, 130, 246, 0.14)` | Info & Notifikasi |

**Catatan Khusus Komponen Hero & Footer:**
- **Hero Banner (`index.html`)**: Pada Dark Mode, gunakan latar `#172554` (Deep Navy) dengan border halus `rgba(96, 165, 250, 0.22)` agar menyatu dengan kanvas `#111214` tanpa terlihat seperti kotak biru menyala.
- **Footer (`index.html`)**: Pada Dark Mode, gunakan `#14161B` dengan border atas `#23262D` agar elegan dan tidak terlalu terang.
- **Split-Screen Auth (`login.html` & `register.html`)**: Panel showcase kiri yang sebelumnya `#EDF6FF` diubah menjadi `#151B2B` dengan teks `#F3F4F6` & `#93C5FD`, sementara panel form kanan menggunakan `#111214` / `#1A1C20`.
- **Bayangan (Elevation Shadows)**: Di mode gelap, *drop shadow* hitam kurang terlihat, sehingga elevation dipertegas oleh **border 1px `#2D313B`** dan shadow gelap lembut (`rgba(0, 0, 0, 0.45)`).

---

## 4. Mekanisme Deteksi, Toggle, & Anti-Kedip (Anti-FOUC)

1. **Meta Tag di Semua 6 Halaman HTML** (`index.html`, `login.html`, `register.html`, `vendor.html`, `erp.html`, `legal.html`):
   - Ubah / pastikan `<meta name="color-scheme" content="light dark">`.
   - Tambahkan `<meta name="theme-color" media="(prefers-color-scheme: light)" content="#FFFFFF">` dan `<meta name="theme-color" media="(prefers-color-scheme: dark)" content="#111214">` agar address bar & bottom bar Samsung Internet / Chrome Android otomatis menyatu.
2. **Script Anti-FOUC (Inline kecil di `<head>` sebelum CSS render):**
   - Membaca `localStorage.getItem('prelovedia_theme')` (`'light' | 'dark' | 'system'`).
   - Jika belum disetel (`'system'`), mengikuti `window.matchMedia('(prefers-color-scheme: dark)').matches`.
   - Langsung memasang `document.documentElement.dataset.theme = 'dark'` atau `'light'` sebelum body tampil agar tidak ada kedipan putih (*white flash*).
3. **Tombol Switcher Tema (Opsional & Ringan):**
   - Menambahkan tombol ikon Matahari/Bulan yang bersih di Header Marketplace, Sidebar Vendor CMS, Sidebar Mini ERP, dan pojok kanan atas Login/Register.
   - Mode default = **Ikuti Sistem HP/OS**, tetapi user tetap bisa memaksa Terang atau Gelap kapan saja.

---

## 5. Daftar File yang Akan Dikerjakan (Tahap Eksekusi Berikutnya)

### Tahap A: Pondasi Token & Theme Engine
1. **`assets/css/variables.css`**
   - Ubah `color-scheme: light only;` menjadi `color-scheme: light dark;`.
   - Tambahkan blok `:root[data-theme="dark"]` dan `@media (prefers-color-scheme: dark) { :root:not([data-theme="light"]) { ... } }` berisi seluruh token Dark Mode pada tabel Bagian 3.
   - Tambahkan token shadow khusus dark mode (`--shadow-card`, `--shadow-popover`).
2. **`assets/js/theme.js`** (modul baru, sangat ringan ~50 baris)
   - Mengelola inisialisasi tema, toggle `light`/`dark`, sinkronisasi `localStorage`, serta listener perubahan tema OS secara real-time.

### Tahap B: Audit & Pembersihan Warna Hardcoded di CSS
3. **`assets/css/base.css`**
   - Pastikan `body`, `input`, `select`, `textarea`, dan scrollbar menggunakan token variabel (`var(--fm-surface)`, `var(--fm-ink)`, `var(--fm-border)`), bukan `#fff` atau `#000` hardcoded.
   - Pastikan warna ikon mata SVG password (`currentColor` / `var(--fm-subtle)`) terlihat jelas di mode gelap.
4. **`assets/css/components.css`**
   - Audit modal overlay backdrop (`rgba(0, 0, 0, 0.65)` di dark mode), toast notification, dropdown, badge status, dan button states.
5. **`assets/css/marketplace.css`**
   - Audit warna hardcoded pada Hero Banner, Story Category Chips, Store Cards, Product Cards, Mobile Bottom Navigation Bar, Footer, dan Split-Screen Auth (`#EDF6FF` -> token variabel `--auth-panel-bg`).
6. **`assets/css/erp.css`**
   - Audit tabel Jurnal Umum, Buku Besar, Neraca, Laba Rugi, dan Vendor CMS agar baris zebra (`--color-row-alt`), hover baris (`--color-row-hover`), dan angka debit/kredit tetap tajam dan flat di dark mode.

### Tahap C: Integrasi HTML
7. **`index.html`, `login.html`, `register.html`, `vendor.html`, `erp.html`, `legal.html`**
   - Pasang `<meta name="color-scheme" content="light dark">` dan dual `<meta name="theme-color">`.
   - Pasang snippet anti-FOUC di `<head>` dan load `assets/js/theme.js`.
   - Pasang tombol toggle tema yang seragam dan aksesibel (`aria-label="Ganti tema tampilan"`).

### Tahap D: (Opsional) Sinkronisasi Figma
8. **File Figma `Prelovedia - Marketplace & Mini ERP SAK EMKM`**
   - Tambahkan mode `Dark` pada Variable Collection `Prelovedia Tokens` (jika akun Figma mendukung multi-mode variable) atau buat 1 frame pratinjau Dark Mode di kanvas untuk dokumentasi.

---

## 6. Checklist Verifikasi Setelah Implementasi
- [ ] **Samsung Internet (Android) Dark Mode ON:** Halaman `index.html`, `login.html`, `vendor.html`, dan `erp.html` tampil dengan palet `#111214` / `#1A1C20` secara konsisten tanpa warna terbalik aneh dari *Force Dark*.
- [ ] **Kontras WCAG AA:** Semua teks utama, placeholder, link, badge status, dan angka tabel ERP memiliki kontras minimal `4.5:1`.
- [ ] **Transisi & Anti-FOUC:** Refresh halaman saat Dark Mode aktif tidak memunculkan kilatan putih.
- [ ] **Light Mode Tidak Rusak:** Saat tema disetel ke Terang (`light`), tampilan 100% identik dengan versi produksi saat ini.
- [ ] **Gambar Produk:** Foto produk dengan latar putih tidak ikut ter-invert (tetap natural) dan diberi sudut membulat + border halus agar rapi di atas kartu gelap.
