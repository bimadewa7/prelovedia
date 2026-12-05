import { createClient } from 'https://esm.sh/@supabase/supabase-js@2.120.0';

const corsHeaders = {
  'Access-Control-Allow-Origin': '*',
  'Access-Control-Allow-Headers': 'authorization, x-client-info, apikey, content-type, x-session-token',
  'Access-Control-Allow-Methods': 'POST, OPTIONS',
};

const ALLOWED_BUCKETS = new Set(['payment-proofs', 'vendor-qris']);
const MIME_TO_EXT: Record<string, string> = {
  'image/jpeg': 'jpg',
  'image/jpg': 'jpg',
  'image/png': 'png',
  'image/webp': 'webp',
  'image/gif': 'gif',
};

function jsonRes(body: unknown, status = 200) {
  return new Response(JSON.stringify(body), {
    status,
    headers: { ...corsHeaders, 'Content-Type': 'application/json' },
  });
}

function decodeBase64(b64: string): Uint8Array {
  const clean = b64.replace(/\s+/g, '');
  const bin = atob(clean);
  const bytes = new Uint8Array(bin.length);
  for (let i = 0; i < bin.length; i++) {
    bytes[i] = bin.charCodeAt(i);
  }
  return bytes;
}

Deno.serve(async (req) => {
  if (req.method === 'OPTIONS') {
    return new Response('ok', { headers: corsHeaders });
  }
  if (req.method !== 'POST') {
    return jsonRes({ success: false, message: 'Method not allowed' }, 405);
  }

  const supabaseUrl = Deno.env.get('SUPABASE_URL') || '';
  const serviceKey = Deno.env.get('SUPABASE_SERVICE_ROLE_KEY') || '';
  if (!supabaseUrl || !serviceKey) {
    return jsonRes({ success: false, message: 'Server storage configuration missing' }, 500);
  }

  const admin = createClient(supabaseUrl, serviceKey, {
    auth: { persistSession: false, autoRefreshToken: false },
  });

  const authHeader = req.headers.get('authorization') || '';
  const bearer = authHeader.toLowerCase().startsWith('bearer ') ? authHeader.slice(7).trim() : '';
  const sessionToken = (req.headers.get('x-session-token') || bearer || '').trim();
  if (!sessionToken) {
    return jsonRes({ success: false, message: 'Sesi autentikasi tidak ditemukan.' }, 401);
  }

  const { data: user, error: sessErr } = await admin.rpc('get_session_user', { p_token: sessionToken });
  if (sessErr || !user || !user.id) {
    return jsonRes({ success: false, message: 'Sesi tidak valid atau telah berakhir.' }, 401);
  }

  let body: Record<string, unknown> = {};
  try {
    body = await req.json();
  } catch {
    return jsonRes({ success: false, message: 'Payload JSON tidak valid.' }, 400);
  }

  const action = String(body.action || '');

  if (action === 'upload') {
    const bucket = String(body.bucket || '');
    if (!ALLOWED_BUCKETS.has(bucket)) {
      return jsonRes({ success: false, message: 'Bucket tidak diizinkan.' }, 400);
    }
    if (bucket === 'vendor-qris' && user.role !== 'vendor' && user.role !== 'admin') {
      return jsonRes({ success: false, message: 'Hanya penjual atau admin yang dapat mengunggah QRIS toko.' }, 403);
    }

    const dataUrl = String(body.dataUrl || '');
    const m = dataUrl.match(/^data:(image\/(?:jpeg|jpg|png|webp|gif));base64,([A-Za-z0-9+/=\s]+)$/i);
    if (!m) {
      return jsonRes({ success: false, message: 'Format gambar harus PNG, JPG, WEBP, atau GIF (base64).' }, 400);
    }

    const mime = m[1].toLowerCase() === 'image/jpg' ? 'image/jpeg' : m[1].toLowerCase();
    const ext = MIME_TO_EXT[mime] || 'png';
    const bytes = decodeBase64(m[2]);
    if (bytes.byteLength === 0 || bytes.byteLength > 5 * 1024 * 1024) {
      return jsonRes({ success: false, message: 'Ukuran gambar maksimal 5 MB.' }, 400);
    }

    const rawPrefix = String(body.prefix || 'img').toLowerCase().replace(/[^a-z0-9_-]/g, '');
    const prefix = rawPrefix.slice(0, 32) || 'img';
    const rand = crypto.randomUUID().replace(/-/g, '').slice(0, 10);
    const filePath = `${prefix}/${Date.now()}_${rand}.${ext}`;

    const { error: upErr } = await admin.storage
      .from(bucket)
      .upload(filePath, bytes, { contentType: mime, upsert: false });

    if (upErr) {
      return jsonRes({ success: false, message: upErr.message || 'Gagal mengunggah media privat.' }, 500);
    }

    const authenticatedUrl = `${supabaseUrl}/storage/v1/object/authenticated/${bucket}/${filePath}`;
    const { data: signedData } = await admin.storage.from(bucket).createSignedUrl(filePath, 3600);

    return jsonRes({
      success: true,
      bucket,
      path: filePath,
      authenticatedUrl,
      signedUrl: signedData?.signedUrl || authenticatedUrl,
    });
  }

  if (action === 'sign_batch') {
    const urls = Array.isArray(body.urls) ? body.urls.slice(0, 50) : [];
    const grouped: Record<string, Array<{ orig: string; path: string }>> = {
      'payment-proofs': [],
      'vendor-qris': [],
    };

    for (const raw of urls) {
      if (typeof raw !== 'string') continue;
      const match = raw.match(/\/storage\/v1\/object\/(?:authenticated|public)\/(payment-proofs|vendor-qris)\/([^?#]+)/i);
      if (!match) continue;
      const bucket = match[1];
      const objPath = decodeURIComponent(match[2]);
      if (ALLOWED_BUCKETS.has(bucket) && objPath && !objPath.includes('..')) {
        grouped[bucket].push({ orig: raw, path: objPath });
      }
    }

    const signedMap: Record<string, string> = {};
    for (const bucket of Object.keys(grouped)) {
      const items = grouped[bucket];
      if (items.length === 0) continue;
      const uniquePaths = Array.from(new Set(items.map((x) => x.path)));
      const { data: signedList, error: signErr } = await admin.storage
        .from(bucket)
        .createSignedUrls(uniquePaths, 3600);

      if (!signErr && Array.isArray(signedList)) {
        const pathToSigned: Record<string, string> = {};
        signedList.forEach((entry, idx) => {
          if (entry && entry.signedUrl) {
            pathToSigned[uniquePaths[idx]] = entry.signedUrl;
          }
        });
        for (const it of items) {
          if (pathToSigned[it.path]) {
            signedMap[it.orig] = pathToSigned[it.path];
          }
        }
      }
    }

    return jsonRes({ success: true, signedMap });
  }

  return jsonRes({ success: false, message: 'Aksi tidak dikenal.' }, 400);
});
