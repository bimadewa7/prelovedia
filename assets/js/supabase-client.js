/**
 * Prelovedia Supabase Client Bridge
 * Initializes the Supabase client from window.__ENV__ and manages
 * session tokens, PostgreSQL RPC invocation, and Storage uploads.
 */
(function (global) {
  'use strict';

  const SESSION_TOKEN_KEY = 'prelovedia_session_token';
  let clientInstance = null;

  function getEnv() {
    return (global && global.__ENV__) ? global.__ENV__ : {};
  }

  function isConfigured() {
    const env = getEnv();
    const url = typeof env.SUPABASE_URL === 'string' ? env.SUPABASE_URL.trim() : '';
    const key = typeof env.SUPABASE_ANON_KEY === 'string' ? env.SUPABASE_ANON_KEY.trim() : '';
    return Boolean(url && key && url.startsWith('http') && !url.includes('your-project-ref'));
  }

  function getClient() {
    if (!isConfigured()) return null;
    if (clientInstance) return clientInstance;

    const env = getEnv();
    if (global.supabase && typeof global.supabase.createClient === 'function') {
      clientInstance = global.supabase.createClient(env.SUPABASE_URL, env.SUPABASE_ANON_KEY, {
        auth: {
          persistSession: false,
          autoRefreshToken: false,
          detectSessionInUrl: false
        }
      });
    }
    return clientInstance;
  }

  function getToken() {
    try {
      return localStorage.getItem(SESSION_TOKEN_KEY) || null;
    } catch (e) {
      return null;
    }
  }

  function setToken(token) {
    try {
      if (token) localStorage.setItem(SESSION_TOKEN_KEY, String(token));
    } catch (e) {}
  }

  function clearToken() {
    try {
      localStorage.removeItem(SESSION_TOKEN_KEY);
    } catch (e) {}
  }

  function extractErrorMessage(err) {
    if (!err) return 'Terjadi kesalahan pada server.';
    if (typeof err === 'string') return err;
    return err.message || err.details || err.hint || 'Permintaan gagal diproses.';
  }

  async function rpc(fnName, params = {}) {
    if (!isConfigured()) {
      throw new Error('Konfigurasi Supabase belum tersedia.');
    }

    const RPC_TIMEOUT_MS = 15000;
    const makeNetworkErr = (msg) => {
      const e = new Error(msg);
      e.isNetworkError = true;
      return e;
    };

    const client = getClient();
    if (client) {
      let timerId;
      try {
        const { data, error } = await Promise.race([
          client.rpc(fnName, params),
          new Promise((_, reject) => {
            timerId = setTimeout(() => reject(makeNetworkErr('Koneksi ke server melebihi batas waktu. Periksa internet Anda dan coba lagi.')), RPC_TIMEOUT_MS);
          })
        ]);
        if (error) {
          const msg = extractErrorMessage(error);
          if (/Failed to fetch|NetworkError|Load failed|timeout/i.test(msg)) {
            throw makeNetworkErr('Koneksi ke server terganggu. Periksa jaringan internet Anda.');
          }
          throw new Error(msg);
        }
        if (data && data.success === false && data.message && !data.fallback_available) {
          throw new Error(data.message);
        }
        return data;
      } catch (err) {
        if (err && /Failed to fetch|NetworkError|Load failed/i.test(err.message || '')) {
          err.isNetworkError = true;
        }
        throw err;
      } finally {
        clearTimeout(timerId);
      }
    }

    // Native fetch fallback if CDN script did not load
    const env = getEnv();
    const controller = typeof AbortController !== 'undefined' ? new AbortController() : null;
    const timerId = controller ? setTimeout(() => controller.abort(), RPC_TIMEOUT_MS) : null;
    let res;
    try {
      res = await fetch(`${env.SUPABASE_URL.replace(/\/+$/, '')}/rest/v1/rpc/${fnName}`, {
        method: 'POST',
        headers: {
          'Content-Type': 'application/json',
          'apikey': env.SUPABASE_ANON_KEY,
          'Authorization': `Bearer ${env.SUPABASE_ANON_KEY}`
        },
        body: JSON.stringify(params),
        signal: controller ? controller.signal : undefined
      });
    } catch (err) {
      if (err && err.name === 'AbortError') {
        throw makeNetworkErr('Koneksi ke server melebihi batas waktu. Periksa internet Anda dan coba lagi.');
      }
      throw makeNetworkErr('Koneksi ke server terganggu. Periksa jaringan internet Anda.');
    } finally {
      if (timerId) clearTimeout(timerId);
    }
    const json = await res.json().catch(() => ({}));
    if (!res.ok) {
      throw new Error(extractErrorMessage(json) || `Permintaan gagal (${res.status})`);
    }
    if (json && json.success === false && json.message && !json.fallback_available) {
      throw new Error(json.message);
    }
    return json;
  }

  function dataUrlToBlob(dataUrl) {
    const parts = String(dataUrl).split(',');
    const meta = parts[0] || '';
    const b64 = parts[1] || '';
    const mimeMatch = meta.match(/data:([^;]+);base64/i);
    const mime = mimeMatch ? mimeMatch[1] : 'image/png';
    const binary = atob(b64);
    const len = binary.length;
    const bytes = new Uint8Array(len);
    for (let i = 0; i < len; i++) {
      bytes[i] = binary.charCodeAt(i);
    }
    return new Blob([bytes], { type: mime });
  }

  function extFromMime(mime) {
    if (!mime) return 'png';
    if (mime.includes('pdf')) return 'pdf';
    if (mime.includes('jpeg') || mime.includes('jpg')) return 'jpg';
    if (mime.includes('webp')) return 'webp';
    if (mime.includes('gif')) return 'gif';
    if (mime.includes('bmp')) return 'bmp';
    if (mime.includes('avif')) return 'avif';
    return 'png';
  }

  const PRIVATE_MEDIA_BUCKETS = new Set(['payment-proofs', 'vendor-qris']);
  const PRIVATE_MEDIA_URL_RE = /\/storage\/v1\/object\/(?:authenticated|public|sign)\/(?:payment-proofs|vendor-qris)\/[^?#]+/i;

  function normalizePrivateMediaUrl(url) {
    if (typeof url !== 'string' || !url) return url;
    const m = url.match(/^(https?:\/\/[^/]+)\/storage\/v1\/object\/(?:sign|public|authenticated)\/(payment-proofs|vendor-qris)\/([^?#]+)/i);
    if (!m) return url;
    return `${m[1]}/storage/v1/object/authenticated/${m[2]}/${m[3]}`;
  }

  function blobToDataUrl(blob) {
    return new Promise((resolve, reject) => {
      const reader = new FileReader();
      reader.onload = () => resolve(String(reader.result || ''));
      reader.onerror = () => reject(new Error('Gagal membaca data gambar.'));
      reader.readAsDataURL(blob);
    });
  }

  async function callPrivateMediaFn(body) {
    const env = getEnv();
    const token = getToken();
    const baseUrl = String(env.SUPABASE_URL || '').replace(/\/+$/, '');
    const anonKey = String(env.SUPABASE_ANON_KEY || '');
    if (!baseUrl || !anonKey || !token) {
      throw new Error('Sesi autentikasi atau konfigurasi Supabase tidak tersedia.');
    }

    const controller = typeof AbortController !== 'undefined' ? new AbortController() : null;
    const timer = controller ? setTimeout(() => controller.abort(), 20000) : null;
    let res;
    try {
      res = await fetch(`${baseUrl}/functions/v1/private-media`, {
        method: 'POST',
        headers: {
          'Content-Type': 'application/json',
          apikey: anonKey,
          Authorization: `Bearer ${anonKey}`,
          'x-session-token': token
        },
        body: JSON.stringify(body),
        signal: controller ? controller.signal : undefined
      });
    } catch (fetchErr) {
      if (fetchErr && fetchErr.name === 'AbortError') {
        throw new Error('Koneksi ke server media melebihi batas waktu (20 detik). Silakan coba lagi.');
      }
      throw fetchErr;
    } finally {
      if (timer) clearTimeout(timer);
    }

    const json = await res.json().catch(() => null);
    if (!res.ok || !json || json.success === false) {
      throw new Error((json && json.message) || `Permintaan media privat gagal (${res.status}).`);
    }
    return json;
  }

  async function uploadMedia(bucket, fileOrDataUrl, prefix = 'img') {
    if (!fileOrDataUrl) return null;
    if (typeof fileOrDataUrl === 'string' && !fileOrDataUrl.startsWith('data:')) {
      return fileOrDataUrl;
    }

    try {
      const dataUrl = typeof fileOrDataUrl === 'string'
        ? fileOrDataUrl
        : await blobToDataUrl(fileOrDataUrl);
      const res = await callPrivateMediaFn({
        action: 'upload',
        bucket,
        dataUrl,
        prefix
      });
      if (PRIVATE_MEDIA_BUCKETS.has(bucket)) {
        return res.authenticatedUrl || res.signedUrl;
      }
      return res.publicUrl || res.signedUrl || res.authenticatedUrl;
    } catch (e) {
      console.warn('[SupabaseBridge] Upload Storage gagal:', e);
      throw new Error((e && e.message) ? `Gagal mengunggah berkas: ${e.message}` : 'Gagal mengunggah berkas ke server penyimpanan. Silakan coba lagi.');
    }
  }

  async function hydratePrivateMedia(data) {
    if (!data || typeof data !== 'object' || !getToken()) return data;
    const urls = new Set();

    const collect = (node) => {
      if (!node) return;
      if (Array.isArray(node)) {
        for (const item of node) collect(item);
        return;
      }
      if (typeof node === 'object') {
        for (const k of Object.keys(node)) {
          const v = node[k];
          if (typeof v === 'string' && PRIVATE_MEDIA_URL_RE.test(v)) {
            urls.add(v);
          } else if (v && typeof v === 'object') {
            collect(v);
          }
        }
      }
    };

    collect(data);
    if (urls.size === 0) return data;

    try {
      const urlList = Array.from(urls);
      const signedMap = {};
      for (let i = 0; i < urlList.length; i += 45) {
        const chunk = urlList.slice(i, i + 45);
        const res = await callPrivateMediaFn({
          action: 'sign_batch',
          urls: chunk
        });
        if (res && res.signedMap && typeof res.signedMap === 'object') {
          Object.assign(signedMap, res.signedMap);
        }
      }
      const replace = (node) => {
        if (!node) return;
        if (Array.isArray(node)) {
          for (const item of node) replace(item);
          return;
        }
        if (typeof node === 'object') {
          for (const k of Object.keys(node)) {
            const v = node[k];
            if (typeof v === 'string' && signedMap[v]) {
              node[k] = signedMap[v];
            } else if (v && typeof v === 'object') {
              replace(v);
            }
          }
        }
      };
      replace(data);
    } catch (e) {
      console.warn('[SupabaseBridge] Gagal menandatangani media privat:', e);
    }
    return data;
  }

  global.SupabaseBridge = {
    isConfigured,
    getClient,
    getToken,
    setToken,
    clearToken,
    rpc,
    uploadMedia,
    normalizePrivateMediaUrl,
    hydratePrivateMedia
  };
})(window);
