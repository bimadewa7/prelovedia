# Plan Fitur Ubah Data Diri / Profil (Customer & Vendor)

## 1. Tujuan & Ruang Lingkup
Memungkinkan pengguna (**Customer** dan **Vendor**) memperbarui data diri mereka sendiri secara aman langsung dari halaman profil/pengaturan akun, mencakup:
1. **Nama Lengkap** (dan **Nama Toko** khusus Vendor jika diizinkan / atau tetap di Pengaturan Toko).
2. **Email** (validasi format & keunikan).
3. **Nomor HP / WhatsApp** (normalisasi `08xxx` & cek duplikasi).
4. **Kata Sandi (Password)** (ganti sandi mandiri dengan verifikasi sandi lama).
5. **Alamat & Lokasi:**
   - **Customer:** Provinsi, Kota/Kabupaten, dan Alamat Lengkap bersifat **opsional** (jika diisi, otomatis mengisi form pengiriman saat checkout).
   - **Vendor:** **Minimal wajib mengisi Provinsi dan Kota/Kabupaten** (alamat jalan/detail tidak wajib dan tidak ditampilkan ke publik, cukup menampilkan lokasi toko seperti `Bandung, Jawa Barat` di etalase & kartu toko).

---

## 2. Perubahan Database & Backend (Migration Baru `013`)

Buat file migrasi baru: `supabase/migrations/20261203000013_profile_management_and_location.sql`

### A. Penambahan Kolom `province`
- Tambahkan kolom `province VARCHAR(80) DEFAULT ''` pada:
  - `public.users`
  - `public.vendors`
- Backfill opsional untuk 3 toko demo yang sudah ada (`Dina Vintage Wardrobe` -> `Jawa Barat`, `Retro Budi Corner` -> `DKI Jakarta`, `Langkah Klasik & Co.` -> `DI Yogyakarta`) agar tampilan lokasi langsung rapi.

### B. Pembaruan Payload Session (`build_session_user` / `rpc_auth_me`)
- Sertakan field `province` (dari `users.province`) dan `store_province` (dari `vendors.province`) di payload session user agar langsung tersedia di frontend setelah login maupun reload.
- Sertakan `store_province` pada query katalog/toko publik (`rpc_get_catalog` / `rpc_get_stores`) agar lokasi penjual dapat ditampilkan sebagai `Kota, Provinsi` (contoh: `Bandung, Jawa Barat`).

### C. RPC Baru: `public.rpc_update_profile(p_session_token TEXT, p_payload JSONB)`
Aturan bisnis & validasi di sisi database (`SECURITY DEFINER`):
1. **Validasi Sesi:** Pastikan `p_session_token` valid, aktif, dan belum kedaluwarsa.
2. **Validasi Nama:** `name` wajib tidak kosong (minimal 2 karakter).
3. **Validasi Email:**
   - Normalisasi lowercase & trim.
   - Jika email berubah:
     - Cek format email valid (sesuai aturan registrasi `@gmail.com` atau format email standar yang berlaku di Prelovedia).
     - Cek tidak dipakai user lain (`WHERE lower(email) = v_email AND id <> v_user.id`).
     - **Keamanan:** Wajib menyertakan `current_password` yang cocok dengan `password_hash` saat ini ketika mengubah email (mencegah pengambilalihan akun jika perangkat sedang terbuka).
4. **Validasi Nomor HP / WhatsApp:**
   - Normalisasi dengan `public.normalize_phone_id(v_phone)`.
   - Jika diisi, panjang 9 hingga 15 digit dan belum dipakai user/vendor lain (`id <> v_user.id`).
   - Untuk Vendor, sinkronkan `users.phone` dan `vendors.whatsapp_number` (atau biarkan `whatsapp_number` ikut diperbarui bila tidak dibedakan).
5. **Validasi Alamat & Lokasi (Aturan Role):**
   - **Customer:** `province`, `city`, dan `shipping_address` boleh kosong (`''`).
   - **Vendor:** `province` dan `city` **wajib tidak kosong** (`IF v_province = '' OR v_city = '' THEN RAISE EXCEPTION ...`). `shipping_address` tetap opsional.
   - Simpan `province` & `city` ke `public.users`, dan khusus Vendor sinkronkan `province` & `city` ke `public.vendors`.
6. **Return:** Kembalikan object `user` terbaru agar frontend langsung memperbarui state session lokal tanpa perlu login ulang.

### D. RPC Baru: `public.rpc_change_password(p_session_token TEXT, p_current_password TEXT, p_new_password TEXT)`
Aturan keamanan di sisi database:
1. Validasi sesi aktif.
2. Wajib verifikasi `crypt(p_current_password, v_user.password_hash) = v_user.password_hash`.
3. Validasi `p_new_password` minimal 8 karakter dan berbeda dari sandi lama.
4. Update `password_hash = crypt(p_new_password, gen_salt('bf'))`.
5. Terapkan rate limit percobaan gagal (memanfaatkan tabel `auth_rate_limits` yang sudah ada dari Migration 011).

---

## 3. Desain UI & Alur Pengguna (Frontend)

### A. Titik Masuk (Entry Point)
1. **Customer (`index.html`):**
   - Di menu Akun / Profil pengguna (klik avatar/nama di header desktop atau tab `Akun` di bottom nav mobile), sediakan modal/panel **"Pengaturan Profil"** dengan 2 bagian rapi (atau 2 tab):
     - **Tab 1: Data Diri & Alamat** (Nama Lengkap, Email, Nomor HP, Provinsi [dropdown 38 provinsi, opsional], Kota/Kabupaten [opsional], Alamat Pengiriman [textarea, opsional]).
     - **Tab 2: Keamanan & Kata Sandi** (Kata Sandi Saat Ini, Kata Sandi Baru, Konfirmasi Kata Sandi Baru; semua input password memakai 1 ikon mata SVG bersih tanpa double-eye Edge).
2. **Vendor (`vendor.html`):**
   - Di tab/menu **Pengaturan Toko & Profil** pada sidebar Vendor CMS, sediakan 2 kartu/tab yang konsisten:
     - **Data Diri & Lokasi Penjual:** Nama Pemilik, Email, Nomor HP/WhatsApp, **Provinsi (Wajib, dropdown 38 provinsi)**, **Kota/Kabupaten (Wajib)**, dan Alamat Lengkap (Opsional, diberi keterangan *"Tidak ditampilkan ke pembeli; pembeli hanya melihat Kota & Provinsi"*).
     - **Keamanan & Kata Sandi:** Form ubah kata sandi dengan verifikasi sandi saat ini.

### B. UX Keamanan Saat Ubah Email
- Jika user tidak mengubah email, klik **"Simpan Profil"** langsung menyimpan Nama, Nomor HP, dan Alamat tanpa perlu mengetik sandi.
- Jika field **Email** diubah dari nilai awal, munculkan field kondisional **"Konfirmasi Kata Sandi Saat Ini"** tepat di bawah input email agar keamanan tetap terjaga tanpa merepotkan edit profil biasa.

### C. Tampilan Lokasi Vendor di Marketplace
- Pada kartu toko (*Toko Preloved Pilihan*) dan halaman detail produk (`index.html` / `catalog.js`), tampilkan lokasi penjual secara ringkas:
  - Jika `city` dan `province` terisi: `Bandung, Jawa Barat`
  - Jika hanya `city` terisi (data lama): `Bandung`

---

## 4. Daftar File yang Akan Dimodifikasi (Tahap Eksekusi Berikutnya)

1. **`supabase/migrations/20261203000013_profile_management_and_location.sql`** (baru)
   - Alter table `users` & `vendors` (`province`), update session/catalog RPC, tambah `rpc_update_profile` dan `rpc_change_password`.
2. **`assets/js/supabase-api.js` & `assets/js/db.js`**
   - Tambah wrapper API `updateProfile(payload)` dan `changePassword(currentPassword, newPassword)`.
   - Sinkronkan cache session lokal setelah profil berhasil diubah.
3. **`assets/js/app.js`** (atau modul kecil `assets/js/profile.js`)
   - Daftar konstanta 38 Provinsi Indonesia.
   - Handler modal/form **Pengaturan Profil Customer** (simpan data diri, konfirmasi sandi saat ubah email, form ubah password, toggle 1 ikon mata SVG).
4. **`index.html` & `assets/js/catalog.js`**
   - Tambah markup Modal Pengaturan Profil Customer.
   - Tampilkan format `Kota, Provinsi` pada informasi lokasi toko/penjual.
   - Auto-fill alamat checkout dari profil customer jika sudah diisi.
5. **`vendor.html` & `assets/js/vendor.js`**
   - Tambah/lengkapi bagian **Profil & Lokasi Penjual** (Provinsi & Kota wajib) serta form **Ubah Kata Sandi** di Vendor CMS.

---

## 5. Checklist Verifikasi Setelah Implementasi
- [ ] **Customer** dapat mengubah Nama, Nomor HP, dan mengosongkan atau mengisi Provinsi/Kota/Alamat tanpa error.
- [ ] **Customer** dapat mengubah Email hanya jika memasukkan Kata Sandi Saat Ini yang benar, dan ditolak jika email sudah dipakai akun lain.
- [ ] **Vendor** ditolak saat menyimpan profil jika Provinsi atau Kota dikosongkan, namun tetap bisa menyimpan walau Alamat Detail dikosongkan.
- [ ] **Lokasi Vendor** (`Kota, Provinsi`) langsung terbarui di etalase Marketplace (`index.html`) setelah disimpan.
- [ ] **Ganti Kata Sandi** berhasil untuk Customer & Vendor, menolak sandi lama yang salah, dan bisa login ulang menggunakan sandi baru.
- [ ] Tidak ada double ikon mata password di Microsoft Edge maupun browser mobile.
