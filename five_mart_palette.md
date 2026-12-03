# Five Mart — Color Palette (untuk AI)

Sumber kebenaran warna Five Mart. Berasal dari `FIVE_MART.html` dan `design_update_2.md`. Baca bagian 1 dulu, lalu pakai token di bagian 2 sampai 4.

## 1. Aturan wajib

1. Pakai hanya token di file ini. Jangan membuat hex baru.
2. Biru = struktur dan aksi. Kuning (`accent`) = maksimal **satu** sorotan per layar (tombol Bayar atau Mulai Belanja, badge diskon, badge keranjang).
3. Kuning tidak pernah menjadi warna teks di latar terang. Kuning hanya sebagai fill, teksnya `ink-brand`.
4. Merah hanya untuk status bahaya. Jangan dipakai sebagai hiasan atau warna hover merek.
5. Status (sukses, peringatan, bahaya, info, klasifikasi akun) selalu **ikon + teks**, tidak hanya warna.
6. Teks normal wajib kontras ≥ 4,5:1. Pakai pasangan di bagian 5.
7. `icon-muted` (`#9CA3AF`) hanya untuk ikon dan placeholder, bukan teks.
8. Fokus keyboard: ring 2 px `primary`, offset 2 px. Di atas latar `ink-brand`, ring `accent`.
9. Etalase boleh dekoratif (gradien hero, blob). Kasir dan akuntansi datar, tanpa gradien.
10. Mode terang saja. Tidak ada dark mode di rilis pertama.
11. Font: Poppins.

## 2. Token (JSON, sumber kebenaran)

```json
{
  "meta": { "name": "Five Mart", "mode": "light-only", "font": "Poppins", "version": "1.0" },
  "color": {
    "primary":       { "hex": "#2563EB", "role": "aksi utama, tautan, harga, ikon aktif", "on": "#FFFFFF", "source": "html brand.blue" },
    "primary-hover": { "hex": "#1D4ED8", "role": "hover dan pressed", "on": "#FFFFFF", "source": "html hover:bg-blue-700" },
    "ink-brand":     { "hex": "#1E3A8A", "role": "judul, footer, teks di atas accent", "on": "#FFFFFF", "source": "html brand.darkblue" },
    "primary-soft":  { "hex": "#EFF6FF", "role": "latar tombol soft, input, baris terpilih", "on": "#1E3A8A", "source": "html brand.lightblue" },
    "primary-tint":  { "hex": "#DBEAFE", "role": "ujung gradien hero, pill info, border aktif", "on": "#1E3A8A", "source": "html blue-100" },
    "primary-line":  { "hex": "#BFDBFE", "role": "border tombol sekunder, teks sekunder di footer", "on": "#1E3A8A", "source": "html blue-200" },
    "accent":        { "hex": "#FACC15", "role": "satu sorotan per layar", "on": "#1E3A8A", "source": "html brand.yellow" },
    "accent-hover":  { "hex": "#EAB308", "role": "hover accent", "on": "#1E3A8A", "source": "html brand.yellowHover" },

    "page":          { "hex": "#F9FAFB", "role": "latar halaman", "source": "html gray-50" },
    "surface":       { "hex": "#FFFFFF", "role": "kartu, header, tabel", "source": "html" },
    "line":          { "hex": "#F3F4F6", "role": "border kartu", "source": "html gray-100" },
    "line-strong":   { "hex": "#E5E7EB", "role": "border input dan tabel", "source": "baru" },
    "text":          { "hex": "#1F2937", "role": "teks utama", "source": "html gray-800" },
    "text-2":        { "hex": "#4B5563", "role": "teks sekunder", "source": "html gray-600" },
    "text-muted":    { "hex": "#6B7280", "role": "keterangan, kategori, harga coret", "source": "dinaikkan dari gray-400" },
    "icon-muted":    { "hex": "#9CA3AF", "role": "ikon dan placeholder saja, bukan teks", "source": "html gray-400" }
  },
  "status": {
    "success": { "text": "#15803D", "bg": "#DCFCE7", "solid": "#15803D", "ratio_text_bg": 4.57 },
    "warning": { "text": "#92400E", "bg": "#FEF3C7", "ratio_text_bg": 6.37 },
    "danger":  { "text": "#B91C1C", "bg": "#FEE2E2", "solid": "#B91C1C", "ratio_text_bg": 5.30 },
    "info":    { "text": "#1D4ED8", "bg": "#DBEAFE", "solid": "#2563EB", "ratio_text_bg": 5.49 }
  },
  "account-class": {
    "aset":       { "text": "#1D4ED8", "bg": "#DBEAFE", "ratio": 5.49 },
    "liabilitas": { "text": "#92400E", "bg": "#FEF3C7", "ratio": 6.37 },
    "ekuitas":    { "text": "#5B21B6", "bg": "#EDE9FE", "ratio": 7.57 },
    "pendapatan": { "text": "#15803D", "bg": "#DCFCE7", "ratio": 4.57 },
    "beban":      { "text": "#374151", "bg": "#E5E7EB", "ratio": 8.33, "note": "sengaja netral, bukan merah" }
  }
}
```

## 3. CSS variables

```css
:root {
  --color-primary: #2563EB;
  --color-primary-hover: #1D4ED8;
  --color-ink-brand: #1E3A8A;
  --color-primary-soft: #EFF6FF;
  --color-primary-tint: #DBEAFE;
  --color-primary-line: #BFDBFE;
  --color-accent: #FACC15;
  --color-accent-hover: #EAB308;

  --color-page: #F9FAFB;
  --color-surface: #FFFFFF;
  --color-line: #F3F4F6;
  --color-line-strong: #E5E7EB;
  --color-text: #1F2937;
  --color-text-2: #4B5563;
  --color-text-muted: #6B7280;
  --color-icon-muted: #9CA3AF;

  --color-success-text: #15803D;  --color-success-bg: #DCFCE7;
  --color-warning-text: #92400E;  --color-warning-bg: #FEF3C7;
  --color-danger-text: #B91C1C;   --color-danger-bg: #FEE2E2;
  --color-info-text: #1D4ED8;     --color-info-bg: #DBEAFE;

  --color-class-ekuitas-text: #5B21B6;  --color-class-ekuitas-bg: #EDE9FE;
  --color-class-beban-text: #374151;    --color-class-beban-bg: #E5E7EB;
}
```

## 4. Tailwind config (kompatibel dengan `FIVE_MART.html`)

Nama lama (`blue`, `darkblue`, `lightblue`, `yellow`, `yellowHover`) dipertahankan agar kelas di HTML tetap jalan.

```js
tailwind.config = {
  theme: {
    extend: {
      fontFamily: { sans: ['Poppins', 'sans-serif'] },
      colors: {
        brand: {
          blue: '#2563EB',
          blueHover: '#1D4ED8',
          darkblue: '#1E3A8A',
          lightblue: '#EFF6FF',
          tint: '#DBEAFE',
          line: '#BFDBFE',
          yellow: '#FACC15',
          yellowHover: '#EAB308'
        },
        ui: {
          page: '#F9FAFB',
          line: '#F3F4F6',
          lineStrong: '#E5E7EB',
          text: '#1F2937',
          text2: '#4B5563',
          muted: '#6B7280',
          icon: '#9CA3AF'
        },
        status: {
          successText: '#15803D', successBg: '#DCFCE7',
          warningText: '#92400E', warningBg: '#FEF3C7',
          dangerText: '#B91C1C',  dangerBg: '#FEE2E2',
          infoText: '#1D4ED8',    infoBg: '#DBEAFE'
        }
      }
    }
  }
}
```

## 5. Pasangan teks dan latar yang disetujui

| Teks | Latar | Rasio | Pakai untuk |
|---|---|---|---|
| `#FFFFFF` | `#2563EB` | 5,17 | Tombol utama |
| `#FFFFFF` | `#1D4ED8` | 6,16 | Tombol utama (hover) |
| `#1E3A8A` | `#FACC15` | 6,76 | Tombol aksen, badge diskon |
| `#1E3A8A` | `#EAB308` | 5,40 | Tombol aksen (hover) |
| `#1E3A8A` | `#FFFFFF` | 10,36 | Judul |
| `#1E3A8A` | `#EFF6FF` | 9,52 | Teks di latar biru-muda |
| `#2563EB` | `#FFFFFF` | 5,17 | Harga, tautan |
| `#2563EB` | `#EFF6FF` | 4,75 | Tombol soft |
| `#BFDBFE` | `#1E3A8A` | 7,29 | Teks sekunder di footer |
| `#FACC15` | `#1E3A8A` | 6,76 | Judul kolom footer, ikon aksen |
| `#1F2937` | `#F9FAFB` | 14,05 | Teks utama |
| `#4B5563` | `#FFFFFF` | 7,56 | Teks sekunder |
| `#6B7280` | `#FFFFFF` | 4,83 | Keterangan |
| `#6B7280` | `#F9FAFB` | 4,63 | Keterangan di latar halaman |

## 6. Pasangan terlarang

| Pasangan | Rasio | Alasan | Ganti dengan |
|---|---|---|---|
| Teks `#FACC15` di latar putih | 1,53 | Tidak terbaca | Fill kuning + teks `#1E3A8A` |
| Teks `#EAB308` di latar putih | 1,92 | Tidak terbaca | Sama seperti di atas |
| Teks `#9CA3AF` di latar putih | 2,54 | Gagal AA | `#6B7280` |
| Teks `#EF4444` kecil di latar putih | 3,76 | Gagal AA | `#B91C1C` |
| Teks `#6B7280` di latar `#EFF6FF` | 4,44 | Gagal AA tipis | `#4B5563` |
| Hover merah pada chip kategori | — | Merah bukan warna merek | `primary` |
| Dua tombol kuning dalam satu layar | — | Sorotan hilang | Satu kuning, sisanya soft atau sekunder |

## 7. Pola komponen (ringkas)

| Komponen | Warna |
|---|---|
| Tombol utama | fill `primary`, teks putih, hover `primary-hover` |
| Tombol aksen | fill `accent`, teks `ink-brand`, hover `accent-hover` (maks. 1 per layar) |
| Tombol soft | fill `primary-soft`, teks `primary`, hover fill `primary` + teks putih |
| Tombol sekunder | fill putih, border `primary-line`, teks `primary` |
| Input pencarian | fill `primary-soft`, border `primary-soft`; fokus: fill putih + border `primary` |
| Kartu | fill `surface`, border `line`, radius 16 |
| Chip kategori | fill `surface`, border `line`; hover border dan teks `primary`; terpilih fill `primary` + teks putih |
| Badge diskon | fill `accent`, teks `ink-brand` |
| Badge label (TERLARIS) | fill `primary`, teks putih |
| Footer | fill `ink-brand`, judul `accent`, teks `primary-line` |
| Toast sukses | fill `ink-brand`, garis kiri `accent`, teks putih |
