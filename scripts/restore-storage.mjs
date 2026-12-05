import fs from 'node:fs';
import path from 'node:path';

const storageDir = path.resolve(process.argv[2] || 'backup_work/storage');
const sbUrl = (process.env.SUPABASE_URL || '').trim().replace(/\/+$/, '');
const svcKey = (process.env.SUPABASE_SERVICE_ROLE_KEY || '').trim();

if (!sbUrl || !svcKey) {
  console.error('ERROR: Set SUPABASE_URL and SUPABASE_SERVICE_ROLE_KEY environment variables first.');
  process.exit(1);
}

const manifestPath = path.join(storageDir, 'manifest.json');
if (!fs.existsSync(manifestPath)) {
  console.error(`ERROR: manifest.json tidak ditemukan di ${manifestPath}`);
  process.exit(1);
}

const manifest = JSON.parse(fs.readFileSync(manifestPath, 'utf8'));
if (manifest.skipped) {
  console.error('ERROR: Backup storage di manifest.json berstatus skipped.');
  process.exit(1);
}

const authHeaders = svcKey.startsWith('sb_secret_')
  ? { apikey: svcKey }
  : { apikey: svcKey, Authorization: `Bearer ${svcKey}` };

let uploaded = 0;
let failed = 0;

for (const [bucket, files] of Object.entries(manifest.buckets || {})) {
  if (!Array.isArray(files)) continue;
  for (const entry of files) {
    const relPath = entry.path;
    const localFile = path.join(storageDir, bucket, relPath);
    if (!fs.existsSync(localFile)) {
      console.error(`MISSING: ${localFile}`);
      failed++;
      continue;
    }

    const encodedPath = relPath.split('/').map(encodeURIComponent).join('/');
    const url = `${sbUrl}/storage/v1/object/${bucket}/${encodedPath}`;
    const buf = fs.readFileSync(localFile);

    const res = await fetch(url, {
      method: 'POST',
      headers: {
        ...authHeaders,
        'x-upsert': 'true',
        'Content-Type': 'application/octet-stream'
      },
      body: buf
    });

    if (!res.ok) {
      const msg = await res.text().catch(() => '');
      console.error(`FAILED [${bucket}/${relPath}]: HTTP ${res.status} ${msg}`);
      failed++;
    } else {
      uploaded++;
    }
  }
}

console.log(`Storage restore selesai: ${uploaded} berhasil, ${failed} gagal.`);
if (failed > 0) process.exit(1);
