#!/usr/bin/env node
/**
 * Prelovedia Cross-Platform Backup Verifier, Decryptor & DR Restore Runner
 *
 * Usage:
 *   node scripts/dr-restore.mjs <path-to-.tar.gz.gpg|.zip|folder> [--out <dir>] [--restore]
 *
 * Environment options:
 *   BACKUP_PASSPHRASE       Optional passphrase (reads hidden TTY prompt or stdin if piped)
 *   PRELOVEDIA_BACKUP_PATH  Alternative path input (used by buka-backup.bat to bypass cmd metachar issues)
 *   PRELOVEDIA_NO_OPEN=1    Do not open extracted folder in OS file explorer
 *   PRELOVEDIA_NO_PAUSE=1   Exit immediately without interactive delete prompt
 *   PRELOVEDIA_AUTO_CLEAN=1 Automatically remove extracted plaintext folder after --restore
 *   SUPABASE_DB_URL         Target PostgreSQL connection URI (required with --restore)
 *   SUPABASE_URL            Target Supabase URL for storage restore (with --restore)
 *   SUPABASE_SERVICE_ROLE_KEY Target Supabase secret key for storage restore (with --restore)
 */
import fs from 'node:fs';
import path from 'node:path';
import crypto from 'node:crypto';
import readline from 'node:readline';
import { execFileSync, spawn, spawnSync } from 'node:child_process';
import { fileURLToPath } from 'node:url';

const __filename = fileURLToPath(import.meta.url);
const __dirname = path.dirname(__filename);
const isWin = process.platform === 'win32';
const fail = (msg) => { console.error(`[ERROR] ${msg}`); process.exit(1); };

function findExecutable(name, fallbacks = []) {
  const cmd = isWin ? 'where.exe' : 'which';
  try {
    const out = execFileSync(cmd, [name], { encoding: 'utf8', stdio: ['ignore', 'pipe', 'ignore'] });
    const first = out.split(/\r?\n/).map((s) => s.trim()).find(Boolean);
    if (first && fs.existsSync(first)) return first;
  } catch (_) {}
  for (const candidate of fallbacks) {
    if (candidate && fs.existsSync(candidate)) return candidate;
  }
  return null;
}

function findGpg() {
  return findExecutable('gpg', isWin ? [
    'C:\\Program Files\\Git\\usr\\bin\\gpg.exe',
    'C:\\Program Files (x86)\\GnuPG\\bin\\gpg.exe',
    'C:\\Program Files\\GnuPG\\bin\\gpg.exe',
  ] : ['/usr/bin/gpg', '/opt/homebrew/bin/gpg', '/usr/local/bin/gpg']);
}

function findTar() {
  if (isWin) {
    const sysTar = path.join(process.env.SystemRoot || 'C:\\Windows', 'System32', 'tar.exe');
    if (fs.existsSync(sysTar)) return sysTar;
  }
  return findExecutable('tar', ['/usr/bin/tar', '/bin/tar']);
}

function findPsql() {
  return findExecutable('psql', isWin ? [
    'C:\\Program Files\\PostgreSQL\\17\\bin\\psql.exe',
    'C:\\Program Files\\PostgreSQL\\16\\bin\\psql.exe',
  ] : ['/usr/bin/psql', '/opt/homebrew/bin/psql', '/usr/local/bin/psql']);
}

function askText(promptText) {
  return new Promise((resolve) => {
    const rl = readline.createInterface({ input: process.stdin, output: process.stdout });
    rl.question(promptText, (ans) => {
      rl.close();
      resolve(ans.trim());
    });
  });
}

function readHiddenPassphrase(promptText) {
  if (!process.stdin.isTTY) {
    const raw = fs.readFileSync(0, 'utf8');
    const firstLine = raw.split(/\r?\n/)[0] || '';
    return Promise.resolve(firstLine);
  }
  return new Promise((resolve) => {
    process.stdout.write(promptText);
    const stdin = process.stdin;
    const wasRaw = Boolean(stdin.isRaw);
    if (typeof stdin.setRawMode === 'function') stdin.setRawMode(true);
    stdin.resume();
    stdin.setEncoding('utf8');
    let value = '';
    const onData = (ch) => {
      for (const c of ch) {
        if (c === '\r' || c === '\n' || c === '\u0004') {
          if (typeof stdin.setRawMode === 'function') stdin.setRawMode(wasRaw);
          stdin.pause();
          stdin.removeListener('data', onData);
          process.stdout.write('\n');
          resolve(value);
          return;
        }
        if (c === '\u0003') {
          process.stdout.write('\n');
          process.exit(130);
        }
        if (c === '\u007f' || c === '\b') {
          value = value.slice(0, -1);
        } else {
          value += c;
        }
      }
    };
    stdin.on('data', onData);
  });
}

function parseArgs(argv) {
  let inputPath = (process.env.PRELOVEDIA_BACKUP_PATH || '').trim();
  let customOut = '';
  let doRestore = false;

  for (let i = 0; i < argv.length; i++) {
    const arg = argv[i];
    if (arg === '--restore') {
      doRestore = true;
    } else if (arg === '--out' && argv[i + 1]) {
      customOut = argv[++i];
    } else if (arg === '--help' || arg === '-h') {
      console.log('Usage: node scripts/dr-restore.mjs <backup.tar.gz.gpg|backup.zip|dir> [--out <dir>] [--restore]');
      process.exit(0);
    } else if (!arg.startsWith('-') && !inputPath) {
      inputPath = arg;
    }
  }
  return { inputPath, customOut, doRestore };
}

function stripOuterQuotes(str) {
  const s = (str || '').trim();
  if ((s.startsWith('"') && s.endsWith('"')) || (s.startsWith("'") && s.endsWith("'"))) {
    return s.slice(1, -1);
  }
  return s;
}

function pickLatestFromDir(dirPath) {
  const entries = fs.readdirSync(dirPath, { withFileTypes: true })
    .filter((d) => d.isFile())
    .map((d) => {
      const full = path.join(dirPath, d.name);
      return { name: d.name, full, mtime: fs.statSync(full).mtimeMs };
    })
    .sort((a, b) => b.mtime - a.mtime);

  return (
    entries.find((e) => /\.tar\.gz\.gpg$/i.test(e.name)) ||
    entries.find((e) => /\.gpg$/i.test(e.name)) ||
    entries.find((e) => /\.zip$/i.test(e.name)) ||
    null
  )?.full || null;
}

function findGpgInsideDir(dirPath) {
  const entries = fs.readdirSync(dirPath, { withFileTypes: true });
  for (const e of entries) {
    const full = path.join(dirPath, e.name);
    if (e.isFile() && /\.tar\.gz\.gpg$/i.test(e.name)) return full;
  }
  for (const e of entries) {
    const full = path.join(dirPath, e.name);
    if (e.isFile() && /\.gpg$/i.test(e.name)) return full;
  }
  for (const e of entries) {
    if (e.isDirectory()) {
      const found = findGpgInsideDir(path.join(dirPath, e.name));
      if (found) return found;
    }
  }
  return null;
}

function sha256File(filePath) {
  return new Promise((resolve, reject) => {
    const hash = crypto.createHash('sha256');
    const stream = fs.createReadStream(filePath);
    stream.on('data', (chunk) => hash.update(chunk));
    stream.on('end', () => resolve(hash.digest('hex').toLowerCase()));
    stream.on('error', reject);
  });
}

function decryptWithGpg(gpgExe, srcFile, outTarGz, passphrase) {
  return new Promise((resolve, reject) => {
    const child = spawn(
      gpgExe,
      [
        '--batch',
        '--yes',
        '--pinentry-mode',
        'loopback',
        '--passphrase-fd',
        '0',
        '--output',
        outTarGz,
        '--decrypt',
        srcFile,
      ],
      { stdio: ['pipe', 'inherit', 'inherit'] }
    );
    child.on('error', reject);
    child.stdin.write(`${passphrase}\n`);
    child.stdin.end();
    child.on('close', (code) => {
      if (code === 0) resolve();
      else reject(new Error(`gpg keluar dengan kode ${code}. Pastikan BACKUP_PASSPHRASE benar.`));
    });
  });
}

function verifyExtractedManifest(outDir) {
  const storageDir = path.join(outDir, 'backup_work', 'storage');
  const manifestPath = path.join(storageDir, 'manifest.json');
  if (!fs.existsSync(manifestPath)) {
    return { checked: 0, skipped: true };
  }
  const manifest = JSON.parse(fs.readFileSync(manifestPath, 'utf8').replace(/^\uFEFF/, ''));
  if (manifest.skipped) return { checked: 0, skipped: true };

  let checked = 0;
  for (const [bucket, entries] of Object.entries(manifest.buckets || {})) {
    if (!Array.isArray(entries)) continue;
    const bucketRoot = path.resolve(storageDir, bucket);
    for (const entry of entries) {
      const rel = typeof entry.path === 'string' ? entry.path : '';
      const target = path.resolve(bucketRoot, rel);
      if (!rel || !target.startsWith(bucketRoot + path.sep) || !fs.existsSync(target)) {
        throw new Error(`Berkas manifest tidak valid atau hilang: ${bucket}/${rel}`);
      }
      if (entry.sha256) {
        const digest = crypto.createHash('sha256').update(fs.readFileSync(target)).digest('hex');
        if (digest !== entry.sha256.toLowerCase()) {
          throw new Error(`Checksum mismatch pada ${bucket}/${rel}`);
        }
      }
      checked++;
    }
  }
  return { checked, skipped: false };
}

function runPsqlFile(psqlExe, dbUrl, sqlFile) {
  if (!fs.existsSync(sqlFile)) return;
  console.log(`  -> Menjalankan ${path.basename(sqlFile)}...`);
  const res = spawnSync(psqlExe, ['-v', 'ON_ERROR_STOP=1', dbUrl, '-f', sqlFile], {
    stdio: 'inherit',
  });
  if (res.status !== 0) {
    throw new Error(`psql gagal saat menjalankan ${path.basename(sqlFile)} (kode ${res.status})`);
  }
}

async function main() {
  const { inputPath: rawInput, customOut, doRestore } = parseArgs(process.argv.slice(2));
  const gpgExe = findGpg();
  if (!gpgExe) fail('gpg tidak ditemukan. Install Git for Windows, Gpg4win, atau gnupg terlebih dahulu.');

  const tarExe = findTar();
  if (!tarExe) fail('tar tidak ditemukan di sistem ini.');

  let resolvedInput = stripOuterQuotes(rawInput);
  if (!resolvedInput) {
    if (!process.stdin.isTTY) fail('Path backup tidak diberikan.');
    resolvedInput = stripOuterQuotes(
      await askText('Masukkan path file backup (.tar.gz.gpg / .zip) atau folder backup: ')
    );
  }
  if (!resolvedInput) fail('Path tidak boleh kosong.');
  resolvedInput = path.resolve(resolvedInput);
  if (!fs.existsSync(resolvedInput)) fail(`Path tidak ditemukan: ${resolvedInput}`);

  let targetFile = resolvedInput;
  if (fs.statSync(resolvedInput).isDirectory()) {
    targetFile = pickLatestFromDir(resolvedInput);
    if (!targetFile) fail(`Tidak ada file .tar.gz.gpg, .gpg, atau .zip di folder: ${resolvedInput}`);
    console.log(`[INFO] File terbaru dipilih: ${targetFile}`);
  }

  const stamp = `${Date.now()}-${crypto.randomBytes(3).toString('hex')}`;
  const tmpRoot = path.join(fs.realpathSync(isWin ? (process.env.TEMP || '.') : '/tmp'), `prelovedia-dr-${stamp}`);
  fs.mkdirSync(tmpRoot, { recursive: true });

  let gpgFile = targetFile;
  const cleanupTemp = () => {
    try { fs.rmSync(tmpRoot, { recursive: true, force: true }); } catch (_) {}
  };

  try {
    if (/\.zip$/i.test(targetFile)) {
      const zipStage = path.join(tmpRoot, 'zip');
      fs.mkdirSync(zipStage, { recursive: true });
      console.log('[1/4] Mengekstrak artifact .zip...');
      const uz = spawnSync(tarExe, ['-xf', targetFile, '-C', zipStage], { stdio: 'inherit' });
      if (uz.status !== 0) throw new Error('Gagal mengekstrak file .zip.');
      gpgFile = findGpgInsideDir(zipStage);
      if (!gpgFile) throw new Error('Tidak ditemukan file .gpg di dalam artifact .zip tersebut.');
    }

    const shaFile = `${gpgFile}.sha256`;
    if (fs.existsSync(shaFile)) {
      console.log('[2/4] Memverifikasi checksum SHA-256...');
      const expected = fs.readFileSync(shaFile, 'utf8').trim().split(/\s+/)[0].toLowerCase();
      const actual = await sha256File(gpgFile);
      if (!expected || expected !== actual) {
        throw new Error(`Checksum SHA-256 tidak cocok! Expected=${expected} Actual=${actual}`);
      }
      console.log(`[OK] SHA-256 valid: ${actual}`);
    } else {
      console.log('[2/4] File .sha256 pendamping tidak ditemukan, lanjut ke dekripsi...');
    }

    let passphrase = process.env.BACKUP_PASSPHRASE || '';
    if (!passphrase) {
      passphrase = await readHiddenPassphrase('Masukkan BACKUP_PASSPHRASE: ');
    }
    if (!passphrase) throw new Error('BACKUP_PASSPHRASE kosong.');

    // Copy source to a neutral temp path so parentheses/special chars never affect gpg
    const neutralGpg = path.join(tmpRoot, 'archive.tar.gz.gpg');
    const tmpTarGz = path.join(tmpRoot, 'decrypted.tar.gz');
    fs.copyFileSync(gpgFile, neutralGpg);

    console.log('[3/4] Mendekripsi arsip AES-256 GPG...');
    await decryptWithGpg(gpgExe, neutralGpg, tmpTarGz, passphrase);

    const parsedTarget = path.parse(targetFile);
    const cleanBaseName = parsedTarget.name.replace(/\.tar\.gz$/i, '').replace(/\.tar$/i, '');
    const baseOutDir = customOut
      ? path.resolve(customOut)
      : path.join(path.dirname(targetFile), `prelovedia-extracted-${cleanBaseName}`);
    const outDir = fs.existsSync(baseOutDir) ? `${baseOutDir}-${stamp}` : baseOutDir;
    fs.mkdirSync(outDir, { recursive: true });

    console.log(`[4/4] Mengekstrak ke: ${outDir}`);
    const extRes = spawnSync(tarExe, ['-xzf', tmpTarGz, '-C', outDir], { stdio: 'inherit' });
    if (extRes.status !== 0) throw new Error('Gagal mengekstrak arsip .tar.gz.');

    const storageCheck = verifyExtractedManifest(outDir);
    if (!storageCheck.skipped) {
      console.log(`[OK] Integritas ${storageCheck.checked} objek Storage pada manifest.json terverifikasi.`);
    }

    cleanupTemp();

    const dbDir = path.join(outDir, 'backup_work', 'db');
    const storageDir = path.join(outDir, 'backup_work', 'storage');
    console.log('\n============================================================');
    console.log('  SUKSES! BACKUP BERHASIL DIDEKRIPSI & DIVERIFIKASI');
    console.log('============================================================');
    console.log(`Folder ekstrak : ${outDir}`);
    if (fs.existsSync(path.join(dbDir, 'prelovedia.sql'))) {
      console.log(`Database SQL   : ${path.join(dbDir, 'prelovedia.sql')}`);
    }
    if (fs.existsSync(storageDir)) {
      console.log(`Storage files  : ${storageDir}`);
    }

    if (doRestore) {
      const dbUrl = (process.env.SUPABASE_DB_URL || '').trim();
      if (!dbUrl) throw new Error('--restore memerlukan environment variable SUPABASE_DB_URL.');
      const psqlExe = findPsql();
      if (!psqlExe) throw new Error('psql tidak ditemukan untuk --restore database.');

      console.log('\n[RESTORE] Memulihkan skema & data PostgreSQL...');
      runPsqlFile(psqlExe, dbUrl, path.join(dbDir, 'pre_restore_extensions.sql'));
      runPsqlFile(psqlExe, dbUrl, path.join(dbDir, 'prelovedia.sql'));
      runPsqlFile(psqlExe, dbUrl, path.join(dbDir, 'post_restore_security_grants.sql'));
      runPsqlFile(psqlExe, dbUrl, path.join(dbDir, 'storage_policies.sql'));
      runPsqlFile(psqlExe, dbUrl, path.join(dbDir, 'migrations_ledger.sql'));

      if (process.env.SUPABASE_URL && process.env.SUPABASE_SERVICE_ROLE_KEY && fs.existsSync(storageDir)) {
        console.log('[RESTORE] Mengunggah ulang objek Supabase Storage...');
        const restoreScript = path.join(__dirname, 'restore-storage.mjs');
        const stRes = spawnSync(process.execPath, [restoreScript, storageDir], { stdio: 'inherit' });
        if (stRes.status !== 0) throw new Error('restore-storage.mjs gagal.');
      } else {
        console.log('[INFO] SUPABASE_URL/SUPABASE_SERVICE_ROLE_KEY tidak diset; restore Storage dilewati.');
      }
      console.log('[OK] Disaster Recovery restore selesai!');
      if (process.env.PRELOVEDIA_AUTO_CLEAN === '1') {
        fs.rmSync(outDir, { recursive: true, force: true });
        console.log('[INFO] Folder ekstrak sementara dihapus (PRELOVEDIA_AUTO_CLEAN=1).');
      }
      return;
    }

    if (isWin && process.env.PRELOVEDIA_NO_OPEN !== '1') {
      spawn('explorer.exe', [outDir], { detached: true, stdio: 'ignore' }).unref();
    }

    if (process.env.PRELOVEDIA_NO_PAUSE !== '1' && process.stdin.isTTY) {
      const ans = await askText(
        '\nKetik H lalu Enter untuk HAPUS folder ekstrak setelah cek, atau Enter untuk simpan: '
      );
      if (ans.toUpperCase() === 'H') {
        fs.rmSync(outDir, { recursive: true, force: true });
        console.log('[INFO] Folder ekstrak sementara telah dihapus agar data sensitif tetap aman.');
      }
    }
  } catch (err) {
    cleanupTemp();
    fail(err.message || String(err));
  }
}

main();
