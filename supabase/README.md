# Supabase Schema & Migrations (Prelovedia)

Direktori ini menyimpan:
- `schema_baseline_snapshot.sql` : Snapshot DDL skema `public` (enum, tabel, constraint PK/FK/CHECK, index, dan status RLS) dari project live `hwlbmjmuaoeygqaliros`.
- `migrations/` : Riwayat migrasi SQL inkremental yang tercatat di `supabase_migrations.schema_migrations`.
- `functions/private-media/` : Supabase Edge Function terautentikasi untuk upload dan penandatanganan Signed URL media privat (`payment-proofs` dan `vendor-qris`).

## Reproduksi Skema dari Nol (Fresh Environment)
1. Jalankan `supabase/schema_baseline_snapshot.sql` di PostgreSQL / Supabase SQL Editor untuk membentuk seluruh tipe enum, tabel, relasi FK, index, dan status RLS.
2. Terapkan fungsi RPC, trigger, dan RLS policy dari `supabase/migrations/` secara berurutan berdasarkan timestamp versi.
3. Deploy Edge Function `private-media` dengan `--no-verify-jwt` (validasi sesi dilakukan di dalam fungsi melalui RPC `get_session_user`).
4. Catat versi migrasi di `supabase_migrations.schema_migrations` dan jalankan `NOTIFY pgrst, 'reload schema';`.
