import fs from 'node:fs';
import path from 'node:path';
import crypto from 'node:crypto';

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

const manifest = JSON.parse(fs.readFileSync(manifestPath, 'utf8').replace(/^\uFEFF/, ''));
if (manifest.skipped) {
  console.error('ERROR: Backup storage di manifest.json berstatus skipped.');
  process.exit(1);
}

const authHeaders = svcKey.startsWith('sb_secret_')
  ? { apikey: svcKey }
  : { apikey: svcKey, Authorization: `Bearer ${svcKey}` };

function inferMimeType(relPath, manifestMime) {
  if (manifestMime && manifestMime !== 'application/octet-stream') {
    return manifestMime;
  }
  const ext = path.extname(relPath).toLowerCase();
  if (ext === '.jpg' || ext === '.jpeg') return 'image/jpeg';
  if (ext === '.png') return 'image/png';
  if (ext === '.webp') return 'image/webp';
  if (ext === '.gif') return 'image/gif';
  if (ext === '.svg') return 'image/svg+xml';
  return 'application/octet-stream';
}

async function fetchWithRetry(url, options, retries = 3) {
  let lastErr = null;
  for (let attempt = 1; attempt <= retries; attempt++) {
    try {
      const res = await fetch(url, { ...options, signal: AbortSignal.timeout(30000) });
      if (res.ok || res.status === 409) return res;
      const errTxt = await res.text().catch(() => '');
      lastErr = new Error(`HTTP ${res.status}: ${errTxt.slice(0, 200)}`);
    } catch (err) {
      lastErr = err;
    }
    if (attempt < retries) {
      await new Promise(r => setTimeout(r, 500 * Math.pow(2, attempt - 1)));
    }
  }
  throw lastErr;
}

// Ensure target buckets exist using buckets-config.json if available
const bucketsCfgPath = path.join(storageDir, 'buckets-config.json');
if (fs.existsSync(bucketsCfgPath)) {
  try {
    const cfgList = JSON.parse(fs.readFileSync(bucketsCfgPath, 'utf8').replace(/^\uFEFF/, ''));
    if (Array.isArray(cfgList)) {
      for (const b of cfgList) {
        if (!b || !b.id) continue;
        const bucketPayload = {
          id: b.id,
          name: b.name || b.id,
          public: Boolean(b.public),
          file_size_limit: b.file_size_limit || null,
          allowed_mime_types: b.allowed_mime_types || null
        };
        const createRes = await fetchWithRetry(`${sbUrl}/storage/v1/bucket`, {
          method: 'POST',
          headers: { ...authHeaders, 'Content-Type': 'application/json' },
          body: JSON.stringify(bucketPayload)
        });
        if (createRes && createRes.status === 409) {
          await fetchWithRetry(`${sbUrl}/storage/v1/bucket/${encodeURIComponent(b.id)}`, {
            method: 'PUT',
            headers: { ...authHeaders, 'Content-Type': 'application/json' },
            body: JSON.stringify({
              public: bucketPayload.public,
              file_size_limit: bucketPayload.file_size_limit,
              allowed_mime_types: bucketPayload.allowed_mime_types
            })
          });
        }
      }
    }
  } catch (e) {
    console.error(`ERROR: gagal memulihkan konfigurasi bucket dari buckets-config.json: ${e.message}`);
    process.exit(1);
  }
}

let uploaded = 0;
let failed = 0;
const CONCURRENCY = 5;

async function uploadEntry(bucket, bucketRoot, entry) {
  const relPath = typeof entry.path === 'string' ? entry.path : '';
  if (!relPath || relPath.startsWith('/') || relPath.includes('..') || relPath.includes('\\')) {
    console.error(`UNSAFE PATH SKIPPED [${bucket}]: ${relPath}`);
    failed++;
    return;
  }
  const localFile = path.resolve(bucketRoot, relPath);
  if (!localFile.startsWith(bucketRoot + path.sep)) {
    console.error(`PATH TRAVERSAL BLOCKED [${bucket}]: ${relPath}`);
    failed++;
    return;
  }
  if (!fs.existsSync(localFile)) {
    console.error(`MISSING: ${localFile}`);
    failed++;
    return;
  }

  const buf = fs.readFileSync(localFile);
  if (entry.sha256) {
    const actualHash = crypto.createHash('sha256').update(buf).digest('hex');
    if (actualHash !== entry.sha256) {
      console.error(`CHECKSUM MISMATCH [${bucket}/${relPath}]: expected ${entry.sha256}, got ${actualHash}`);
      failed++;
      return;
    }
  }

  const contentType = inferMimeType(relPath, entry.mimetype);
  const encodedPath = relPath.split('/').map(encodeURIComponent).join('/');
  const url = `${sbUrl}/storage/v1/object/${bucket}/${encodedPath}`;

  try {
    const res = await fetchWithRetry(url, {
      method: 'POST',
      headers: {
        ...authHeaders,
        'x-upsert': 'true',
        'Content-Type': contentType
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
  } catch (err) {
    console.error(`FAILED [${bucket}/${relPath}]: ${err.message}`);
    failed++;
  }
}

for (const [bucket, files] of Object.entries(manifest.buckets || {})) {
  if (!Array.isArray(files)) continue;
  const bucketRoot = path.resolve(storageDir, bucket);
  for (let i = 0; i < files.length; i += CONCURRENCY) {
    const batch = files.slice(i, i + CONCURRENCY);
    await Promise.all(batch.map((entry) => uploadEntry(bucket, bucketRoot, entry)));
  }
}

console.log(`Storage restore selesai: ${uploaded} berhasil, ${failed} gagal.`);
if (failed > 0) process.exit(1);
