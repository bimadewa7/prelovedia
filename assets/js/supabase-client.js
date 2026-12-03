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

    const client = getClient();
    if (client) {
      const { data, error } = await client.rpc(fnName, params);
      if (error) {
        throw new Error(extractErrorMessage(error));
      }
      if (data && data.success === false && data.message && !data.fallback_available) {
        throw new Error(data.message);
      }
      return data;
    }

    // Native fetch fallback if CDN script did not load
    const env = getEnv();
    const res = await fetch(`${env.SUPABASE_URL.replace(/\/+$/, '')}/rest/v1/rpc/${fnName}`, {
      method: 'POST',
      headers: {
        'Content-Type': 'application/json',
        'apikey': env.SUPABASE_ANON_KEY,
        'Authorization': `Bearer ${env.SUPABASE_ANON_KEY}`
      },
      body: JSON.stringify(params)
    });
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
    if (mime.includes('jpeg') || mime.includes('jpg')) return 'jpg';
    if (mime.includes('webp')) return 'webp';
    if (mime.includes('svg')) return 'svg';
    return 'png';
  }

  async function uploadMedia(bucket, fileOrDataUrl, prefix = 'img') {
    if (!fileOrDataUrl) return null;
    if (typeof fileOrDataUrl === 'string' && !fileOrDataUrl.startsWith('data:')) {
      return fileOrDataUrl;
    }

    const client = getClient();
    if (!client) {
      return typeof fileOrDataUrl === 'string' ? fileOrDataUrl : null;
    }

    try {
      let blob = fileOrDataUrl;
      if (typeof fileOrDataUrl === 'string' && fileOrDataUrl.startsWith('data:')) {
        blob = dataUrlToBlob(fileOrDataUrl);
      }
      const ext = extFromMime(blob.type);
      const rand = Math.random().toString(36).slice(2, 8);
      const filePath = `${prefix}/${Date.now()}_${rand}.${ext}`;

      const { error: uploadError } = await client.storage
        .from(bucket)
        .upload(filePath, blob, {
          contentType: blob.type || 'image/png',
          upsert: false
        });

      if (uploadError) {
        console.warn('[SupabaseBridge] Upload Storage gagal, gunakan fallback:', uploadError.message);
        return typeof fileOrDataUrl === 'string' ? fileOrDataUrl : null;
      }

      const { data: pub } = client.storage.from(bucket).getPublicUrl(filePath);
      return (pub && pub.publicUrl) ? pub.publicUrl : (typeof fileOrDataUrl === 'string' ? fileOrDataUrl : null);
    } catch (e) {
      console.warn('[SupabaseBridge] Exception upload Storage:', e);
      return typeof fileOrDataUrl === 'string' ? fileOrDataUrl : null;
    }
  }

  global.SupabaseBridge = {
    isConfigured,
    getClient,
    getToken,
    setToken,
    clearToken,
    rpc,
    uploadMedia
  };
})(window);
