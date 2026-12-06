import { createClient } from 'https://esm.sh/@supabase/supabase-js@2.120.0';

const DEFAULT_ORIGIN = 'https://prelovedia.vercel.app';
const ALLOWED_ORIGIN_RE = /^(https:\/\/[a-z0-9-]*prelovedia[a-z0-9-]*\.vercel\.app|http:\/\/(?:localhost|127\.0\.0\.1)(?::\d+)?)$/i;

function getCorsHeaders(req: Request) {
  const reqOrigin = (req.headers.get('origin') || '').trim();
  const allowOrigin = ALLOWED_ORIGIN_RE.test(reqOrigin) ? reqOrigin : DEFAULT_ORIGIN;
  return {
    'Access-Control-Allow-Origin': allowOrigin,
    'Access-Control-Allow-Headers': 'authorization, x-client-info, apikey, content-type, x-session-token',
    'Access-Control-Allow-Methods': 'POST, OPTIONS',
    'Vary': 'Origin',
  };
}

const PRIVATE_BUCKETS = new Set(['payment-proofs', 'vendor-qris']);
const PUBLIC_BUCKETS = new Set(['product-images', 'cms-banners']);
const ALL_BUCKETS = new Set(['payment-proofs', 'vendor-qris', 'product-images', 'cms-banners']);

const MIME_TO_EXT: Record<string, string> = {
  'image/jpeg': 'jpg',
  'image/jpg': 'jpg',
  'image/png': 'png',
  'image/webp': 'webp',
  'image/gif': 'gif',
};

function jsonRes(req: Request, body: unknown, status = 200) {
  return new Response(JSON.stringify(body), {
    status,
    headers: { ...getCorsHeaders(req), 'Content-Type': 'application/json' },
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

function verifyMagicBytes(bytes: Uint8Array, mime: string): boolean {
  if (bytes.length < 12) return false;
  if (mime === 'image/jpeg') {
    return bytes[0] === 0xff && bytes[1] === 0xd8 && bytes[2] === 0xff;
  }
  if (mime === 'image/png') {
    return (
      bytes[0] === 0x89 && bytes[1] === 0x50 && bytes[2] === 0x4e && bytes[3] === 0x47 &&
      bytes[4] === 0x0d && bytes[5] === 0x0a && bytes[6] === 0x1a && bytes[7] === 0x0a
    );
  }
  if (mime === 'image/gif') {
    const hdr = String.fromCharCode(bytes[0], bytes[1], bytes[2], bytes[3], bytes[4], bytes[5]);
    return hdr === 'GIF87a' || hdr === 'GIF89a';
  }
  if (mime === 'image/webp') {
    const riff = String.fromCharCode(bytes[0], bytes[1], bytes[2], bytes[3]);
    const webp = String.fromCharCode(bytes[8], bytes[9], bytes[10], bytes[11]);
    return riff === 'RIFF' && webp === 'WEBP';
  }
  return false;
}

function parseBucketPath(raw: unknown): { bucket: string; path: string } | null {
  if (typeof raw !== 'string') return null;
  const match = raw.match(/\/storage\/v1\/object\/(?:authenticated|public|sign)\/(payment-proofs|vendor-qris)\/([^?#]+)/i);
  if (!match) return null;
  const bucket = match[1].toLowerCase();
  let objPath = '';
  try {
    objPath = decodeURIComponent(match[2]);
  } catch {
    return null;
  }
  if (
    !PRIVATE_BUCKETS.has(bucket) ||
    !objPath ||
    objPath.startsWith('/') ||
    objPath.includes('..') ||
    objPath.includes('\\') ||
    objPath.includes('//') ||
    /[\x00-\x1f\x7f]/.test(objPath)
  ) {
    return null;
  }
  return { bucket, path: objPath };
}

Deno.serve(async (req) => {
  if (req.method === 'OPTIONS') {
    return new Response('ok', { headers: getCorsHeaders(req) });
  }
  if (req.method !== 'POST') {
    return jsonRes(req, { success: false, message: 'Method not allowed' }, 405);
  }

  const supabaseUrl = Deno.env.get('SUPABASE_URL') || '';
  const serviceKey = Deno.env.get('SUPABASE_SERVICE_ROLE_KEY') || '';
  if (!supabaseUrl || !serviceKey) {
    return jsonRes(req, { success: false, message: 'Server storage configuration missing' }, 500);
  }

  const admin = createClient(supabaseUrl, serviceKey, {
    auth: { persistSession: false, autoRefreshToken: false },
  });

  const authHeader = req.headers.get('authorization') || '';
  const bearer = authHeader.toLowerCase().startsWith('bearer ') ? authHeader.slice(7).trim() : '';
  const sessionToken = (req.headers.get('x-session-token') || bearer || '').trim();
  if (!sessionToken) {
    return jsonRes(req, { success: false, message: 'Sesi autentikasi tidak ditemukan.' }, 401);
  }

  const { data: user, error: sessErr } = await admin.rpc('get_session_user', { p_token: sessionToken });
  if (sessErr || !user || !user.id) {
    return jsonRes(req, { success: false, message: 'Sesi tidak valid atau telah berakhir.' }, 401);
  }

  let body: Record<string, unknown> = {};
  try {
    body = await req.json();
  } catch {
    return jsonRes(req, { success: false, message: 'Payload JSON tidak valid.' }, 400);
  }

  const action = String(body.action || '');
  const uid = Number(user.id);
  const vid = user.vendor_id ? Number(user.vendor_id) : null;
  const isAdmin = user.role === 'admin';

  if (action === 'upload') {
    const bucket = String(body.bucket || '');
    if (!ALL_BUCKETS.has(bucket)) {
      return jsonRes(req, { success: false, message: 'Bucket tidak diizinkan.' }, 400);
    }
    if ((bucket === 'vendor-qris' || bucket === 'product-images' || bucket === 'cms-banners') && user.role !== 'vendor' && !isAdmin) {
      return jsonRes(req, { success: false, message: 'Hanya penjual atau admin yang dapat mengunggah media toko/katalog.' }, 403);
    }

    // Per-user upload throttling (max 40 uploads per 10 minutes)
    const rlIdentifier = `uid:${uid}`;
    const nowIso = new Date().toISOString();
    const { data: rlRow } = await admin
      .from('auth_rate_limits')
      .select('attempt_count, window_started_at, locked_until')
      .eq('identifier', rlIdentifier)
      .eq('action_type', 'media_upload')
      .maybeSingle();

    const tenMinAgo = Date.now() - 10 * 60 * 1000;
    if (rlRow && rlRow.locked_until && new Date(rlRow.locked_until).getTime() > Date.now()) {
      return jsonRes(req, { success: false, message: 'Terlalu banyak unggahan dalam waktu singkat. Coba lagi dalam beberapa menit.' }, 429);
    }

    const inWindow = rlRow && new Date(rlRow.window_started_at).getTime() >= tenMinAgo;
    const nextCount = inWindow ? Number(rlRow.attempt_count || 0) + 1 : 1;
    const lockUntil = inWindow && nextCount >= 40 ? new Date(Date.now() + 10 * 60 * 1000).toISOString() : null;
    await admin.from('auth_rate_limits').upsert(
      {
        identifier: rlIdentifier,
        action_type: 'media_upload',
        attempt_count: nextCount,
        window_started_at: inWindow ? rlRow.window_started_at : nowIso,
        locked_until: lockUntil,
        updated_at: nowIso,
      },
      { onConflict: 'identifier,action_type' }
    );

    const dataUrl = String(body.dataUrl || '');
    const m = dataUrl.match(/^data:(image\/(?:jpeg|jpg|png|webp|gif));base64,([A-Za-z0-9+/=\s]+)$/i);
    if (!m) {
      return jsonRes(req, { success: false, message: 'Format gambar harus PNG, JPG, WEBP, atau GIF (base64).' }, 400);
    }

    const mime = m[1].toLowerCase() === 'image/jpg' ? 'image/jpeg' : m[1].toLowerCase();
    const ext = MIME_TO_EXT[mime] || 'png';
    let bytes: Uint8Array;
    try {
      bytes = decodeBase64(m[2]);
    } catch {
      return jsonRes(req, { success: false, message: 'Data base64 gambar tidak valid.' }, 400);
    }
    if (bytes.byteLength === 0 || bytes.byteLength > 5 * 1024 * 1024) {
      return jsonRes(req, { success: false, message: 'Ukuran gambar maksimal 5 MB.' }, 400);
    }
    if (!verifyMagicBytes(bytes, mime)) {
      return jsonRes(req, { success: false, message: 'Header biner file tidak sesuai dengan format gambar yang dinyatakan.' }, 400);
    }

    const rawPrefix = String(body.prefix || 'img').toLowerCase().replace(/[^a-z0-9_-]/g, '');
    const prefix = rawPrefix.slice(0, 32) || 'img';
    const ownerSeg = (bucket === 'payment-proofs')
      ? `u_${uid}`
      : (isAdmin ? 'admin' : `v_${vid || uid}`);
    const rand = crypto.randomUUID().replace(/-/g, '').slice(0, 10);
    const filePath = `${ownerSeg}/${prefix}/${Date.now()}_${rand}.${ext}`;

    const { error: upErr } = await admin.storage
      .from(bucket)
      .upload(filePath, bytes, { contentType: mime, upsert: false });

    if (upErr) {
      return jsonRes(req, { success: false, message: upErr.message || 'Gagal mengunggah media.' }, 500);
    }

    if (PUBLIC_BUCKETS.has(bucket)) {
      const { data: pubData } = admin.storage.from(bucket).getPublicUrl(filePath);
      return jsonRes(req, {
        success: true,
        bucket,
        path: filePath,
        publicUrl: pubData?.publicUrl || `${supabaseUrl}/storage/v1/object/public/${bucket}/${filePath}`,
      });
    }

    const authenticatedUrl = `${supabaseUrl}/storage/v1/object/authenticated/${bucket}/${filePath}`;
    const { data: signedData } = await admin.storage.from(bucket).createSignedUrl(filePath, 3600);

    return jsonRes(req, {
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

    const allowed: Record<string, Set<string>> = {
      'payment-proofs': new Set<string>(),
      'vendor-qris': new Set<string>(),
    };

    if (!isAdmin && (grouped['payment-proofs'].length > 0 || grouped['vendor-qris'].length > 0)) {
      const addAllowedUrl = (rawUrl: unknown, expectedBucket: string) => {
        const parsed = parseBucketPath(rawUrl);
        if (parsed && parsed.bucket === expectedBucket) {
          allowed[expectedBucket].add(parsed.path);
        }
      };

      // Buyer orders -> buyer can sign their own payment submissions & active payment QRIS of ongoing/active orders
      const { data: buyerOrders } = await admin
        .from('orders')
        .select('id, vendor_id, order_status')
        .eq('buyer_user_id', uid);

      const buyerOrderIds = Array.isArray(buyerOrders) ? buyerOrders.map((o: { id: number }) => o.id) : [];
      const activeBuyerVendorIds = Array.isArray(buyerOrders)
        ? Array.from(
            new Set(
              buyerOrders
                .filter((o: { order_status: string }) => !['dibatalkan', 'retur'].includes(o.order_status))
                .map((o: { vendor_id: number }) => o.vendor_id)
                .filter(Boolean)
            )
          )
        : [];

      if (buyerOrderIds.length > 0) {
        const { data: subs } = await admin
          .from('payment_submissions')
          .select('proof_path')
          .in('order_id', buyerOrderIds);
        if (Array.isArray(subs)) {
          for (const s of subs) addAllowedUrl(s.proof_path, 'payment-proofs');
        }
      }

      const pmVendorIds = vid ? Array.from(new Set([vid, ...activeBuyerVendorIds])) : activeBuyerVendorIds;
      if (pmVendorIds.length > 0) {
        const { data: pms } = await admin
          .from('vendor_payment_methods')
          .select('qr_image_path')
          .in('vendor_id', pmVendorIds)
          .eq('is_active', true);
        if (Array.isArray(pms)) {
          for (const pm of pms) addAllowedUrl(pm.qr_image_path, 'vendor-qris');
        }
      }

      if (vid) {
        const { data: vRow } = await admin
          .from('vendors')
          .select('payout_qris_url')
          .eq('id', vid)
          .maybeSingle();
        if (vRow) addAllowedUrl(vRow.payout_qris_url, 'vendor-qris');

        const { data: wds } = await admin
          .from('vendor_withdrawals')
          .select('qris_image_url, transfer_proof_url')
          .eq('vendor_id', vid);
        if (Array.isArray(wds)) {
          for (const wd of wds) {
            addAllowedUrl(wd.qris_image_url, 'vendor-qris');
            addAllowedUrl(wd.transfer_proof_url, 'payment-proofs');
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

    return jsonRes(req, { success: true, signedMap });
  }

  return jsonRes(req, { success: false, message: 'Aksi tidak dikenal.' }, 400);
});
