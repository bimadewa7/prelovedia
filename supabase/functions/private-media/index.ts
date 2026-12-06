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

function parseBucketPath(raw: unknown): { bucket: string; path: string } | null {
  if (typeof raw !== 'string') return null;
  const match = raw.match(/\/storage\/v1\/object\/(?:authenticated|public|sign)\/(payment-proofs|vendor-qris)\/([^?#]+)/i);
  if (!match) return null;
  const bucket = match[1];
  const objPath = decodeURIComponent(match[2]);
  if (!ALLOWED_BUCKETS.has(bucket) || !objPath || objPath.includes('..')) return null;
  return { bucket, path: objPath };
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
      const parsed = parseBucketPath(raw);
      if (parsed && typeof raw === 'string') {
        grouped[parsed.bucket].push({ orig: raw, path: parsed.path });
      }
    }

    const isAdmin = user.role === 'admin';
    const allowed: Record<string, Set<string>> = {
      'payment-proofs': new Set<string>(),
      'vendor-qris': new Set<string>(),
    };

    if (!isAdmin && (grouped['payment-proofs'].length > 0 || grouped['vendor-qris'].length > 0)) {
      const addAllowedUrl = (rawUrl: unknown) => {
        const parsed = parseBucketPath(rawUrl);
        if (parsed) allowed[parsed.bucket].add(parsed.path);
      };

      const uid = Number(user.id);
      const vid = user.vendor_id ? Number(user.vendor_id) : null;

      let ordersQuery = admin.from('orders').select('id, vendor_id');
      ordersQuery = vid
        ? ordersQuery.or(`buyer_user_id.eq.${uid},vendor_id.eq.${vid}`)
        : ordersQuery.eq('buyer_user_id', uid);

      const { data: ordRows } = await ordersQuery;
      const orderIds = Array.isArray(ordRows) ? ordRows.map((o: { id: number }) => o.id) : [];
      const orderVendorIds = Array.isArray(ordRows)
        ? Array.from(new Set(ordRows.map((o: { vendor_id: number }) => o.vendor_id).filter(Boolean)))
        : [];

      if (orderIds.length > 0) {
        const { data: subs } = await admin
          .from('payment_submissions')
          .select('proof_path')
          .in('order_id', orderIds);
        if (Array.isArray(subs)) {
          for (const s of subs) addAllowedUrl(s.proof_path);
        }
      }

      const pmVendorIds = vid ? Array.from(new Set([vid, ...orderVendorIds])) : orderVendorIds;
      if (pmVendorIds.length > 0) {
        const { data: pms } = await admin
          .from('vendor_payment_methods')
          .select('qr_image_path')
          .in('vendor_id', pmVendorIds);
        if (Array.isArray(pms)) {
          for (const pm of pms) addAllowedUrl(pm.qr_image_path);
        }
      }

      if (vid) {
        const { data: vRow } = await admin
          .from('vendors')
          .select('payout_qris_url')
          .eq('id', vid)
          .maybeSingle();
        if (vRow) addAllowedUrl(vRow.payout_qris_url);

        const { data: wds } = await admin
          .from('vendor_withdrawals')
          .select('qris_image_url, transfer_proof_url')
          .eq('vendor_id', vid);
        if (Array.isArray(wds)) {
          for (const wd of wds) {
            addAllowedUrl(wd.qris_image_url);
            addAllowedUrl(wd.transfer_proof_url);
          }
        }
      }
    }

    const signedMap: Record<string, string> = {};
    for (const bucket of Object.keys(grouped)) {
      const items = isAdmin
        ? grouped[bucket]
        : grouped[bucket].filter((x) => allowed[bucket].has(x.path));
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
