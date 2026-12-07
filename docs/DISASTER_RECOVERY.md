# Disaster Recovery (DR) Runbook - Prelovedia

Dokumen ini menjadi panduan resmi pemulihan sistem **Prelovedia** apabila terjadi insiden kehilangan data, migrasi proyek Supabase baru, atau kerusakan layanan backend.

## 1. Sasaran Pemulihan (RPO & RTO)
- **RPO (Recovery Point Objective):** Maksimal **24 jam** untuk backup harian terenkripsi AES-256 GPG (berjalan pukul `19:00 UTC` / `02:00 WIB` via `.github/workflows/supabase-backup.yml`), atau **Real-Time** bila mengaktifkan Supabase Point-in-Time Recovery (PITR) pada paket Pro.
- **RTO (Recovery Time Objective):** **30 hingga 60 menit** menggunakan bundel backup terenkripsi lengkap (Database PostgreSQL + 4 Bucket Storage + Edge Function `private-media` + ENV Vercel).

---

## 2. Daftar Secrets & Konfigurasi yang Wajib Tersimpan

### A. GitHub Actions Secrets (`Settings > Secrets and variables > Actions`)
| Secret | Sifat | Keterangan |
| :--- | :--- | :--- |
| `SUPABASE_DB_URL` | Wajib | Session Pooler PostgreSQL URI (IPv4) dari **Supabase > Connect** |
| `BACKUP_PASSPHRASE` | Wajib | Passphrase acak min. 16-24 karakter untuk enkripsi/dekripsi AES-256 GPG |
| `SUPABASE_URL` | Wajib | URL proyek Supabase (`https://<ref>.supabase.co`) |
| `SUPABASE_SERVICE_ROLE_KEY` | Wajib | Kunci `sb_secret_...` / service role dari **Supabase > API Keys** |
| `BACKUP_S3_BUCKET` | Disarankan | Bucket off-site privat (Cloudflare R2 / AWS S3 / Backblaze B2) |
| `BACKUP_S3_ENDPOINT` | Opsional | Endpoint R2/B2 (mis. `https://<account>.r2.cloudflarestorage.com`) |
| `BACKUP_S3_ACCESS_KEY_ID` | Opsional | Access Key ID bucket backup |
| `BACKUP_S3_SECRET_ACCESS_KEY` | Opsional | Secret Access Key bucket backup |
| `BACKUP_ALERT_WEBHOOK_URL` | Opsional | Webhook Discord/Slack/Telegram saat backup atau cron maintenance gagal |
| `BACKUP_HEARTBEAT_URL` | Opsional | URL dead-man's switch (Healthchecks.io / Better Stack) setelah backup sukses |

### B. Edge Function Secrets (`supabase/functions/private-media`)
- `ALLOWED_ORIGINS`: daftar origin produksi yang diizinkan CORS (pisahkan koma, mis. `https://prelovedia.vercel.app`)
- `ALLOW_LOCALHOST_CORS`: set `false` di produksi (`true` hanya untuk debug lokal)

---

## 3. Verifikasi & Dekripsi Backup Harian

Gunakan runner lintas platform Node.js (atau `scripts/buka-backup.bat` di Windows):

```bash
node scripts/dr-restore.mjs path/ke/prelovedia-backup-YYYYMMDD-HHMMSS.tar.gz.gpg
```

Runner secara otomatis:
1. Mengekstrak `.zip` artifact GitHub Actions jika input berupa arsip ZIP.
2. Memvalidasi checksum `.sha256` pendamping sebelum dekripsi.
3. Mendekripsi arsip AES-256 GPG dengan passphrase via `stdin` (aman dari kebocoran baris perintah maupun karakter spesial seperti `(1)`, `&`, dan spasi pada nama file Windows).
4. Memvalidasi integritas seluruh file Storage di `backup_work/storage/manifest.json`.

---

## 4. Prosedur Pemulihan Lengkap (Restore ke Proyek Supabase Target)

### Langkah 1: Restore Database + Security Grants + Storage Objects (1 Perintah)
Siapkan proyek Supabase kosong (atau target restore), lalu set environment variable target dan jalankan mode `--restore`:

```bash
SUPABASE_DB_URL="postgresql://postgres.<NEW_REF>:<PASS>@aws-0-ap-southeast-1.pooler.supabase.com:5432/postgres" \
SUPABASE_URL="https://<NEW_REF>.supabase.co" \
SUPABASE_SERVICE_ROLE_KEY="<NEW_SECRET_KEY>" \
node scripts/dr-restore.mjs path/ke/prelovedia-backup-YYYYMMDD-HHMMSS.tar.gz.gpg --restore
```

Urutan eksekusi SQL internal yang dijalankan `--restore`:
1. `backup_work/db/pre_restore_extensions.sql` (memastikan ekstensi `pgcrypto` dan `pg_net` aktif sebelum fungsi RPC dieksekusi)
2. `backup_work/db/prelovedia.sql` (seluruh tabel, ENUM, sequence, index, trigger, fungsi RPC, dan isi data)
3. `backup_work/db/post_restore_security_grants.sql` (`REVOKE`/`GRANT` keamanan skema `public`, tabel sensitif, serta hak akses `service_role`)
4. `backup_work/db/storage_policies.sql` (kebijakan RLS `storage.objects`)
5. `backup_work/db/migrations_ledger.sql` (sinkronisasi riwayat migrasi `supabase_migrations.schema_migrations`)
6. `node scripts/restore-storage.mjs backup_work/storage` (membuat/menyelaraskan 4 bucket + mengunggah seluruh berkas paralel dengan verifikasi SHA-256)

### Langkah 2: Deploy Ulang Edge Function `private-media`
Pastikan fungsi di-deploy ulang ke proyek Supabase target dengan `verify_jwt = false` (sesuai `supabase/config.toml`):

```bash
supabase functions deploy private-media --project-ref <NEW_REF> --no-verify-jwt
```

### Langkah 3: Migrasi URL Storage (Hanya Jika Domain Proyek Supabase Berubah)
Apabila pindah dari `<OLD_REF>` ke `<NEW_REF>`, jalankan semua query berikut di SQL Editor proyek baru agar seluruh media lama mengarah ke domain baru (mencakup kolom media di 8 tabel):

```sql
UPDATE public.users
SET avatar_url = replace(avatar_url, '<OLD_REF>.supabase.co', '<NEW_REF>.supabase.co')
WHERE avatar_url LIKE '%<OLD_REF>.supabase.co%';

UPDATE public.marketplace_config
SET explore_banners = replace(explore_banners::text, '<OLD_REF>.supabase.co', '<NEW_REF>.supabase.co')::jsonb
WHERE explore_banners::text LIKE '%<OLD_REF>.supabase.co%';

UPDATE public.product_images
SET image_path = replace(image_path, '<OLD_REF>.supabase.co', '<NEW_REF>.supabase.co')
WHERE image_path LIKE '%<OLD_REF>.supabase.co%';

UPDATE public.payment_submissions
SET proof_path = replace(proof_path, '<OLD_REF>.supabase.co', '<NEW_REF>.supabase.co')
WHERE proof_path LIKE '%<OLD_REF>.supabase.co%';

UPDATE public.banners
SET image_url = replace(image_url, '<OLD_REF>.supabase.co', '<NEW_REF>.supabase.co')
WHERE image_url LIKE '%<OLD_REF>.supabase.co%';

UPDATE public.vendors
SET cover_image_url = replace(cover_image_url, '<OLD_REF>.supabase.co', '<NEW_REF>.supabase.co'),
    payout_qris_url = replace(payout_qris_url, '<OLD_REF>.supabase.co', '<NEW_REF>.supabase.co')
WHERE cover_image_url LIKE '%<OLD_REF>.supabase.co%'
   OR payout_qris_url LIKE '%<OLD_REF>.supabase.co%';

UPDATE public.vendor_payment_methods
SET qr_image_path = replace(qr_image_path, '<OLD_REF>.supabase.co', '<NEW_REF>.supabase.co')
WHERE qr_image_path LIKE '%<OLD_REF>.supabase.co%';

UPDATE public.vendor_withdrawals
SET qris_image_url = replace(qris_image_url, '<OLD_REF>.supabase.co', '<NEW_REF>.supabase.co'),
    transfer_proof_url = replace(transfer_proof_url, '<OLD_REF>.supabase.co', '<NEW_REF>.supabase.co')
WHERE qris_image_url LIKE '%<OLD_REF>.supabase.co%'
   OR transfer_proof_url LIKE '%<OLD_REF>.supabase.co%';
```

### Langkah 4: Perbarui Environment Variables Vercel & Redeploy
Jika pindah proyek Supabase:
1. Perbarui `SUPABASE_URL` dan `SUPABASE_ANON_KEY` di **Vercel > Project Settings > Environment Variables**.
2. Trigger **Redeploy** agar `scripts/generate-env.mjs` menghasilkan `dist/assets/js/env.js` baru.

---

## 5. Jadwal Latihan DR & Rotasi Kunci
- **Latihan Restore Kuartalan (Setiap 3 Bulan):** Unduh salah satu backup harian terbaru, jalankan `node scripts/dr-restore.mjs <arsip> --restore` ke proyek Supabase staging terpisah, lalu uji login, katalog, bukti pembayaran terproteksi (`private-media`), dan ekspor laporan ERP.
- **Rotasi Rahasia Berkala (Setiap 6 Bulan atau Saat Pergantian Tim):**
  1. Rotasi `BACKUP_PASSPHRASE` di GitHub Actions Secrets (simpan passphrase lama selama 30 hari hingga arsip lama kedaluwarsa).
  2. Rotasi `SUPABASE_SERVICE_ROLE_KEY`, `OTP_WEBHOOK_SECRET`, dan `BACKUP_S3_*` credentials.
