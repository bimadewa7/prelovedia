import { createClient } from 'https://esm.sh/@supabase/supabase-js@2.120.0';

const DEFAULT_ORIGIN = 'https://prelovedia.vercel.app';

function getAllowedOrigins(): Set<string> {
  const raw = (Deno.env.get('ALLOWED_ORIGINS') || DEFAULT_ORIGIN).trim();
  const list = raw
    .split(',')
    .map((s) => s.trim().replace(/\/+$/, ''))
    .filter(Boolean);
  return new Set(list.length ? list : [DEFAULT_ORIGIN]);
}

function isOriginAllowed(reqOrigin: string): boolean {
  if (!reqOrigin) return false;
  const clean = reqOrigin.replace(/\/+$/, '');
  if (getAllowedOrigins().has(clean)) return true;
  const allowLocal = Deno.env.get('ALLOW_LOCALHOST_CORS') === 'true' || Deno.env.get('DENO_ENV') === 'development';
  if (allowLocal && /^http:\/\/(?:localhost|127\.0\.0\.1)(?::\d+)?$/i.test(clean)) {
    return true;
  }
  return false;
}

function getCorsHeaders(req: Request) {
  const reqOrigin = (req.headers.get('origin') || '').trim();
  const allowOrigin = isOriginAllowed(reqOrigin) ? reqOrigin : DEFAULT_ORIGIN;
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
const MAX_JSON_CONTENT_LENGTH = 7_500_000;
const MAX_DATAURL_CHARS = 7_200_000;

const MIME_TO_EXT: Record<string, string> = {
  'image/jpeg': 'jpg',
  'image/jpg': 'jpg',
  'image/png': 'png',
  'image/webp': 'webp',
  'image/gif': 'gif',
  'image/bmp': 'bmp',
  'image/avif': 'avif',
  'application/pdf': 'pdf',
};
const IMAGE_ONLY_MIMES = new Set(['image/jpeg', 'image/png', 'image/webp', 'image/gif']);
const PROOF_ALLOWED_MIMES = new Set([
  'image/jpeg',
  'image/png',
  'image/webp',
  'image/gif',
  'image/bmp',
  'image/avif',
  'application/pdf',
]);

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

function detectMimeFromMagicBytes(bytes: Uint8Array): string | null {
  if (bytes.length >= 3 && bytes[0] === 0xff && bytes[1] === 0xd8 && bytes[2] === 0xff) {
    return 'image/jpeg';
  }
  if (
    bytes.length >= 8 &&
    bytes[0] === 0x89 && bytes[1] === 0x50 && bytes[2] === 0x4e && bytes[3] === 0x47 &&
    bytes[4] === 0x0d && bytes[5] === 0x0a && bytes[6] === 0x1a && bytes[7] === 0x0a
  ) {
    return 'image/png';
  }
  if (bytes.length >= 6) {
    const hdr = String.fromCharCode(bytes[0], bytes[1], bytes[2], bytes[3], bytes[4], bytes[5]);
    if (hdr === 'GIF87a' || hdr === 'GIF89a') return 'image/gif';
  }
  if (bytes.length >= 12) {
    const riff = String.fromCharCode(bytes[0], bytes[1], bytes[2], bytes[3]);
    const webp = String.fromCharCode(bytes[8], bytes[9], bytes[10], bytes[11]);
    if (riff === 'RIFF' && webp === 'WEBP') return 'image/webp';
  }
  if (bytes.length >= 2 && bytes[0] === 0x42 && bytes[1] === 0x4d) {
    return 'image/bmp';
  }
  if (bytes.length >= 12) {
    const boxType = String.fromCharCode(bytes[4], bytes[5], bytes[6], bytes[7]);
    if (boxType === 'ftyp') {
      const scanEnd = Math.min(bytes.length, 32);
      const brands = String.fromCharCode(...bytes.slice(8, scanEnd));
      if (brands.includes('avif') || brands.includes('avis')) return 'image/avif';
    }
  }
  if (bytes.length >= 5) {
    let offset = 0;
    if (bytes[0] === 0xef && bytes[1] === 0xbb && bytes[2] === 0xbf) offset = 3;
    while (offset < Math.min(bytes.length, 16) && (bytes[offset] === 0x20 || bytes[offset] === 0x09 || bytes[offset] === 0x0a || bytes[offset] === 0x0d)) {
      offset++;
    }
    if (bytes.length - offset >= 5) {
      const pdfHdr = String.fromCharCode(bytes[offset], bytes[offset + 1], bytes[offset + 2], bytes[offset + 3], bytes[offset + 4]);
      if (pdfHdr === '%PDF-') return 'application/pdf';
    }
  }
  return null;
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

  const contentLength = Number(req.headers.get('content-length') || 0);
  if (Number.isFinite(contentLength) && contentLength > MAX_JSON_CONTENT_LENGTH) {
    return jsonRes(req, { success: false, message: 'Ukuran payload melebihi batas maksimal (5 MB gambar).' }, 413);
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
    const rawText = await req.text();
    if (rawText.length > MAX_JSON_CONTENT_LENGTH) {
      return jsonRes(req, { success: false, message: 'Ukuran payload melebihi batas maksimal (5 MB gambar).' }, 413);
    }
    body = JSON.parse(rawText || '{}');
  } catch {
    return jsonRes(req, { success: false, message: 'Payload JSON tidak valid.' }, 400);
  }

  const action = String(body.action || '');
  const uid = Number(user.id);
  const vid = user.vendor_id ? Number(user.vendor_id) : null;
  const isAdmin = user.role === 'admin';
  const isSuspendedStore = !isAdmin && user.role === 'vendor' && user.store_status === 'ditangguhkan';

  if (action === 'upload') {
    const bucket = String(body.bucket || '');
    if (!ALL_BUCKETS.has(bucket)) {
      return jsonRes(req, { success: false, message: 'Bucket tidak diizinkan.' }, 400);
    }
    const rawPrefix = String(body.prefix || 'img').toLowerCase().replace(/[^a-z0-9_-]/g, '');
    const prefix = rawPrefix.slice(0, 32) || 'img';
    const isAvatarUpload = (bucket === 'product-images' && prefix === 'avatar');
    if (bucket === 'cms-banners' && !isAdmin) {
      return jsonRes(req, { success: false, message: 'Hanya administrator yang dapat mengunggah banner CMS.' }, 403);
    }
    if ((bucket === 'vendor-qris' || (bucket === 'product-images' && !isAvatarUpload)) && user.role !== 'vendor' && !isAdmin) {
      return jsonRes(req, { success: false, message: 'Hanya penjual atau admin yang dapat mengunggah media toko/katalog.' }, 403);
    }
    if (isSuspendedStore && bucket !== 'payment-proofs' && !isAvatarUpload) {
      return jsonRes(req, { success: false, message: 'Toko sedang ditangguhkan sehingga tidak dapat mengunggah media toko.' }, 403);
    }

    const { data: rlData, error: rlErr } = await admin.rpc('internal_check_rate_limit', {
      p_identifier: `uid:${uid}`,
      p_action_type: isAvatarUpload ? 'avatar_upload' : 'media_upload',
      p_max_attempts: isAvatarUpload ? 10 : 40,
      p_window_minutes: 10,
      p_lock_minutes: 10,
    });
    if (rlErr || !rlData) {
      return jsonRes(req, { success: false, message: 'Layanan pembatasan unggahan sedang sibuk. Silakan coba lagi.' }, 503);
    }
    if (rlData.allowed === false) {
      return jsonRes(req, { success: false, message: 'Terlalu banyak unggahan dalam waktu singkat. Coba lagi dalam beberapa menit.' }, 429);
    }

    const dataUrl = String(body.dataUrl || '');
    if (dataUrl.length > MAX_DATAURL_CHARS) {
      return jsonRes(req, { success: false, message: 'Ukuran gambar maksimal 5 MB.' }, 413);
    }
    const m = dataUrl.match(/^data:([a-z0-9.+-]+\/[a-z0-9.+-]+)?;base64,([A-Za-z0-9+/=\s]+)$/i);
    if (!m) {
      return jsonRes(
        req,
        {
          success: false,
          message: bucket === 'payment-proofs'
            ? 'Format berkas bukti harus PNG, JPG, WEBP, GIF, BMP, AVIF, atau PDF (base64).'
            : 'Format gambar harus PNG, JPG, WEBP, atau GIF (base64).',
        },
        400,
      );
    }

    let bytes: Uint8Array;
    try {
      bytes = decodeBase64(m[2]);
    } catch {
      return jsonRes(req, { success: false, message: 'Data base64 berkas tidak valid.' }, 400);
    }
    const maxBytes = isAvatarUpload ? 1 * 1024 * 1024 : 5 * 1024 * 1024;
    if (bytes.byteLength === 0 || bytes.byteLength > maxBytes) {
      return jsonRes(req, { success: false, message: isAvatarUpload ? 'Ukuran foto profil maksimal 1 MB.' : 'Ukuran berkas maksimal 5 MB.' }, 400);
    }
    const detectedMime = detectMimeFromMagicBytes(bytes);
    const allowedMimes = bucket === 'payment-proofs' ? PROOF_ALLOWED_MIMES : IMAGE_ONLY_MIMES;
    if (!detectedMime || !allowedMimes.has(detectedMime)) {
      return jsonRes(
        req,
        {
          success: false,
          message: bucket === 'payment-proofs'
            ? 'Format file bukti tidak didukung atau file rusak. Gunakan gambar (JPG, PNG, WEBP, GIF, BMP, AVIF) atau PDF.'
            : 'Format gambar tidak didukung atau file rusak. Gunakan JPG, PNG, WEBP, atau GIF.',
        },
        400,
      );
    }
    const mime = detectedMime;
    const ext = MIME_TO_EXT[mime] || 'png';

    const ownerSeg = (bucket === 'payment-proofs' || isAvatarUpload)
      ? `u_${uid}`
      : (isAdmin ? 'admin' : `v_${vid || uid}`);
    const rand = crypto.randomUUID().replace(/-/g, '').slice(0, 10);
    const filePath = isAvatarUpload
      ? `${ownerSeg}/avatar/current.${ext}`
      : `${ownerSeg}/${prefix}/${Date.now()}_${rand}.${ext}`;

    const { error: upErr } = await admin.storage
      .from(bucket)
      .upload(filePath, bytes, { contentType: mime, upsert: isAvatarUpload });

    if (upErr) {
      console.error('[private-media] upload failed:', upErr.message);
      return jsonRes(req, { success: false, message: 'Gagal mengunggah media ke server penyimpanan.' }, 500);
    }

    if (PUBLIC_BUCKETS.has(bucket)) {
      const { data: pubData } = admin.storage.from(bucket).getPublicUrl(filePath);
      const basePublicUrl = pubData?.publicUrl || `${supabaseUrl}/storage/v1/object/public/${bucket}/${filePath}`;
      return jsonRes(req, {
        success: true,
        bucket,
        path: filePath,
        publicUrl: isAvatarUpload ? `${basePublicUrl}?v=${Date.now()}` : basePublicUrl,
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
    const { data: signRl, error: signRlErr } = await admin.rpc('internal_check_rate_limit', {
      p_identifier: `uid:${uid}`,
      p_action_type: 'media_sign',
      p_max_attempts: 120,
      p_window_minutes: 10,
      p_lock_minutes: 10,
    });
    if (signRlErr || !signRl) {
      return jsonRes(req, { success: false, message: 'Layanan media sedang sibuk. Coba lagi nanti.' }, 503);
    }
    if (signRl.allowed === false) {
      return jsonRes(req, { success: false, message: 'Terlalu banyak permintaan akses media. Coba lagi nanti.' }, 429);
    }

    const urls = Array.isArray(body.urls) ? body.urls.slice(0, 100) : [];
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
      const addAllowedUrl = (rawUrl: unknown, expectedBucket: string, requiredPrefix?: string) => {
        const parsed = parseBucketPath(rawUrl);
        if (!parsed || parsed.bucket !== expectedBucket) return;
        if (requiredPrefix && !parsed.path.startsWith(requiredPrefix)) return;
        allowed[expectedBucket].add(parsed.path);
      };

      const { data: buyerOrders } = await admin
        .from('orders')
        .select('id, vendor_id, order_status, return_request')
        .eq('buyer_user_id', uid);

      const buyerOrderIds = Array.isArray(buyerOrders) ? buyerOrders.map((o: { id: number }) => o.id) : [];
      if (Array.isArray(buyerOrders)) {
        for (const bo of buyerOrders) {
          const rp = (bo as { return_request?: { proof_path?: string } | null }).return_request?.proof_path;
          if (rp) addAllowedUrl(rp, 'payment-proofs', `u_${uid}/`);
        }
      }
      const activeBuyerVendorIds = Array.isArray(buyerOrders)
        ? Array.from(
            new Set(
              buyerOrders
                .filter((o: { order_status: string }) => ['menunggu_pembayaran', 'menunggu_konfirmasi'].includes(o.order_status))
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
          for (const s of subs) addAllowedUrl(s.proof_path, 'payment-proofs', `u_${uid}/`);
        }
      }

      const pmVendorIds = vid ? Array.from(new Set([vid, ...activeBuyerVendorIds])) : activeBuyerVendorIds;
      if (pmVendorIds.length > 0) {
        const { data: pms } = await admin
          .from('vendor_payment_methods')
          .select('vendor_id, qr_image_path')
          .in('vendor_id', pmVendorIds)
          .eq('is_active', true);
        if (Array.isArray(pms)) {
          for (const pm of pms) addAllowedUrl(pm.qr_image_path, 'vendor-qris', `v_${pm.vendor_id}/`);
        }
      }

      if (vid) {
        const { data: vReturnOrders } = await admin
          .from('orders')
          .select('buyer_user_id, return_request')
          .eq('vendor_id', vid)
          .not('return_request', 'is', null);
        if (Array.isArray(vReturnOrders)) {
          for (const ro of vReturnOrders) {
            const rp = (ro as { buyer_user_id?: number; return_request?: { proof_path?: string } | null }).return_request?.proof_path;
            const buyerUid = (ro as { buyer_user_id?: number }).buyer_user_id;
            if (rp && buyerUid) {
              addAllowedUrl(rp, 'payment-proofs', `u_${buyerUid}/`);
            }
          }
        }

        const { data: vRow } = await admin
          .from('vendors')
          .select('payout_qris_url')
          .eq('id', vid)
          .maybeSingle();
        if (vRow) addAllowedUrl(vRow.payout_qris_url, 'vendor-qris', `v_${vid}/`);

        const { data: wds } = await admin
          .from('vendor_withdrawals')
          .select('qris_image_url, transfer_proof_url')
          .eq('vendor_id', vid);
        if (Array.isArray(wds)) {
          for (const wd of wds) {
            addAllowedUrl(wd.qris_image_url, 'vendor-qris', `v_${vid}/`);
            const parsedProof = parseBucketPath(wd.transfer_proof_url);
            if (parsedProof && parsedProof.bucket === 'payment-proofs' && /^(?:admin|u_\d+)\//.test(parsedProof.path)) {
              allowed['payment-proofs'].add(parsedProof.path);
            }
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
