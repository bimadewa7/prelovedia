/**
 * Prelovedia Supabase API Router
 * Translates legacy api/*.php?action=... calls into Supabase PostgreSQL RPC calls
 * and Supabase Storage uploads, keeping UI contracts intact.
 */
(function (global) {
  'use strict';

  function isEnabled() {
    return Boolean(global.SupabaseBridge && global.SupabaseBridge.isConfigured());
  }

  function parseEndpoint(endpoint, data) {
    const parts = String(endpoint || '').split('?');
    const urlPath = parts[0] || '';
    const params = new URLSearchParams(parts[1] || '');
    const paramsObj = {};
    for (const [k, v] of params.entries()) {
      paramsObj[k] = v;
    }
    const action = params.get('action') || (data && data.action) || '';
    return { urlPath, params, paramsObj, action };
  }

  async function handleRequest(endpoint, method = 'GET', data = null) {
    const bridge = global.SupabaseBridge;
    const token = bridge.getToken();
    const { urlPath, paramsObj, action } = parseEndpoint(endpoint, data);
    const payload = data ? { ...data } : {};

    // 1. Auth API
    if (urlPath.includes('auth.php')) {
      if (action === 'me' && !token) {
        return { success: true, user: null };
      }
      if (action === 'get_register_config') {
        return await bridge.rpc('rpc_register_otp_action', {
          p_action: 'get_config',
          p_token: null,
          p_payload: {}
        });
      }
      if (action === 'request_register_otp') {
        return await bridge.rpc('rpc_register_otp_action', {
          p_action: 'request',
          p_token: null,
          p_payload: payload
        });
      }
      if (action === 'verify_register_otp') {
        return await bridge.rpc('rpc_register_otp_action', {
          p_action: 'verify_and_consume',
          p_token: null,
          p_payload: payload
        });
      }
      if (action === 'request_profile_otp' || action === 'update_profile' || action === 'upgrade_to_vendor') {
        if (action === 'update_profile' && typeof payload.avatar_url === 'string' && payload.avatar_url.startsWith('data:')) {
          const uploadedAvatar = await bridge.uploadMedia('product-images', payload.avatar_url, 'avatar');
          if (!uploadedAvatar) {
            throw new Error('Gagal mengunggah foto profil ke server penyimpanan.');
          }
          payload.avatar_url = uploadedAvatar;
        }
        return await bridge.rpc('rpc_profile_security_action', {
          p_action: action,
          p_token: token,
          p_payload: payload
        });
      }
      const res = await bridge.rpc('rpc_auth_action', {
        p_action: action,
        p_token: token || payload.token || null,
        p_payload: payload
      });
      if ((action === 'login' || action === 'register') && res && res.token) {
        bridge.setToken(res.token);
      } else if (action === 'logout' || (action === 'delete_account' && res && res.success)) {
        bridge.clearToken();
      }
      return res;
    }

    // 2. Products API
    if (urlPath.includes('products.php')) {
      if (action === 'store') {
        const vendorId = Number(paramsObj.vendor_id || payload.vendor_id || 0);
        return await bridge.rpc('rpc_store_profile', {
          p_vendor_id: vendorId
        });
      }

      if (action === 'upload_cropped_image') {
        const uploadedUrl = await bridge.uploadMedia(
          'product-images',
          payload.image_data || payload.file,
          'cropped'
        );
        return { success: true, image_path: uploadedUrl || 'assets/images/denim-jacket.svg' };
      }

      if (action === 'save' && Array.isArray(payload.images) && payload.images.length) {
        const uploadedImages = [];
        for (const img of payload.images) {
          if (typeof img === 'string' && img.startsWith('data:')) {
            const pubUrl = await bridge.uploadMedia('product-images', img, 'items');
            if (!pubUrl) {
              throw new Error('Gagal mengunggah gambar produk ke storage.');
            }
            uploadedImages.push(pubUrl);
          } else if (img && typeof img === 'object') {
            uploadedImages.push({
              ...img,
              path: img.path || img.image_path || '',
              is_primary: (img.is_primary === true || img.is_primary === 1 || img.is_primary === '1' || img.is_primary === 'true') ? 1 : 0
            });
          } else {
            uploadedImages.push(img);
          }
        }
        payload.images = uploadedImages;
      }

      return await bridge.rpc('rpc_catalog_action', {
        p_action: `products:${action}`,
        p_token: token,
        p_params: paramsObj,
        p_payload: payload
      });
    }

    // 3. Banners API
    if (urlPath.includes('banners.php')) {
      if (action === 'list_categories') {
        return await bridge.rpc('rpc_cms_categories', {
          p_action: 'list',
          p_token: token,
          p_payload: {}
        });
      }
      if (action === 'save_categories') {
        return await bridge.rpc('rpc_cms_categories', {
          p_action: 'save',
          p_token: token,
          p_payload: payload
        });
      }
      if (action === 'get_pages') {
        return await bridge.rpc('rpc_cms_site_pages', {
          p_action: 'get',
          p_token: token,
          p_payload: {}
        });
      }
      if (action === 'save_pages') {
        return await bridge.rpc('rpc_cms_site_pages', {
          p_action: 'save',
          p_token: token,
          p_payload: payload
        });
      }
      if (action === 'list_explore') {
        return await bridge.rpc('rpc_cms_explore_banners', {
          p_action: 'list',
          p_token: token,
          p_payload: {}
        });
      }
      if (action === 'save_explore') {
        if (Array.isArray(payload.cards)) {
          const uploadedCards = [];
          for (const c of payload.cards) {
            const card = { ...(c || {}) };
            if (typeof card.image_url === 'string' && card.image_url.startsWith('data:')) {
              const pubUrl = await bridge.uploadMedia('cms-banners', card.image_url, 'explore');
              if (!pubUrl) {
                throw new Error('Gagal mengunggah foto banner Jelajahi ke storage.');
              }
              card.image_url = pubUrl;
            }
            uploadedCards.push(card);
          }
          payload.cards = uploadedCards;
        }
        return await bridge.rpc('rpc_cms_explore_banners', {
          p_action: 'save',
          p_token: token,
          p_payload: payload
        });
      }
      if (action === 'save' && typeof payload.image_url === 'string' && payload.image_url.startsWith('data:')) {
        const pubUrl = await bridge.uploadMedia('cms-banners', payload.image_url, 'banners');
        if (!pubUrl) {
          throw new Error('Gagal mengunggah foto banner ke storage.');
        }
        payload.image_url = pubUrl;
      }
      return await bridge.rpc('rpc_catalog_action', {
        p_action: `banners:${action}`,
        p_token: token,
        p_params: paramsObj,
        p_payload: payload
      });
    }

    // 4. Favorites & Notifications
    if (urlPath.includes('favorites.php')) {
      if (action === 'list' && !token) {
        return { success: true, favorites: [] };
      }
      return await bridge.rpc('rpc_catalog_action', {
        p_action: `favorites:${action}`,
        p_token: token,
        p_params: paramsObj,
        p_payload: payload
      });
    }

    if (urlPath.includes('notifications.php')) {
      if (action === 'workspace_badges') {
        if (!token) {
          return { success: true, role: 'guest', cms_badge: 0, erp_badge: 0, accounting_empty: false, cash_balance: 0, journal_count: 0 };
        }
        return await bridge.rpc('rpc_workspace_badges', {
          p_token: token
        });
      }
      if (action === 'list' && !token) {
        return { success: true, notifications: [], unread_count: 0 };
      }
      return await bridge.rpc('rpc_catalog_action', {
        p_action: `notifications:${action}`,
        p_token: token,
        p_params: paramsObj,
        p_payload: payload
      });
    }

    // 5. Orders, Payments & Reviews
    if (urlPath.includes('orders.php')) {
      if (action === 'resend_receipt') {
        return await bridge.rpc('rpc_email_invoice_action', {
          p_action: 'resend_receipt',
          p_token: token,
          p_payload: payload
        });
      }
      if ((action === 'request_return' || action === 'escalate_return') && typeof payload.proof_path === 'string' && payload.proof_path) {
        if (payload.proof_path.startsWith('data:')) {
          const uploadedRetProof = await bridge.uploadMedia('payment-proofs', payload.proof_path, 'return-proof');
          if (!uploadedRetProof) throw new Error('Gagal mengunggah foto bukti retur.');
          payload.proof_path = uploadedRetProof;
        } else {
          payload.proof_path = bridge.normalizePrivateMediaUrl(payload.proof_path);
        }
      }
      const res = await bridge.rpc('rpc_orders_action', {
        p_action: `orders:${action}`,
        p_token: token,
        p_params: paramsObj,
        p_payload: payload
      });
      if (action === 'detail' || action === 'list') {
        await bridge.hydratePrivateMedia(res);
      }
      return res;
    }

    if (urlPath.includes('payments.php')) {
      if (action === 'submit_proof') {
        const rawProof = payload.proof_path || payload.proof || '';
        if (typeof rawProof === 'string' && rawProof.startsWith('data:')) {
          const uploadedProof = await bridge.uploadMedia('payment-proofs', rawProof, 'proofs');
          if (!uploadedProof) throw new Error('Gagal mengunggah bukti pembayaran.');
          payload.proof_path = uploadedProof;
        } else if (typeof rawProof === 'string' && rawProof) {
          payload.proof_path = bridge.normalizePrivateMediaUrl(rawProof);
        } else {
          payload.proof_path = '';
        }
      }
      return await bridge.rpc('rpc_orders_action', {
        p_action: `payments:${action}`,
        p_token: token,
        p_params: paramsObj,
        p_payload: payload
      });
    }

    if (urlPath.includes('reviews.php')) {
      return await bridge.rpc('rpc_reviews_action', {
        p_action: action,
        p_token: token,
        p_payload: { ...paramsObj, ...payload }
      });
    }

    // 6. Vendor & Inventory
    if (urlPath.includes('vendor.php')) {
      if (action === 'save_payment_method') {
        const rawQr = payload.qr_image_path || payload.qr_image;
        if (typeof rawQr === 'string' && rawQr.startsWith('data:')) {
          const uploadedQr = await bridge.uploadMedia('vendor-qris', rawQr, 'qris');
          if (!uploadedQr) {
            throw new Error('Gagal mengunggah gambar QRIS toko.');
          }
          payload.qr_image_path = uploadedQr;
        } else if (typeof rawQr === 'string' && rawQr) {
          payload.qr_image_path = bridge.normalizePrivateMediaUrl(rawQr);
        }
      }
      if (action === 'update_profile' && typeof payload.cover_image_url === 'string' && payload.cover_image_url.startsWith('data:')) {
        const uploadedCover = await bridge.uploadMedia('product-images', payload.cover_image_url, 'store-banner');
        if (!uploadedCover) {
          throw new Error('Gagal mengunggah foto sampul toko.');
        }
        payload.cover_image_url = uploadedCover;
      }
      const res = await bridge.rpc('rpc_vendor_inventory_action', {
        p_action: `vendor:${action}`,
        p_token: token,
        p_params: paramsObj,
        p_payload: payload
      });
      return await bridge.hydratePrivateMedia(res);
    }

    if (urlPath.includes('inventory.php')) {
      return await bridge.rpc('rpc_vendor_inventory_action', {
        p_action: `inventory:${action}`,
        p_token: token,
        p_params: paramsObj,
        p_payload: payload
      });
    }

    // 7. Accounting SAK EMKM (Vendor & Admin)
    if (urlPath.includes('admin_accounting.php')) {
      return await bridge.rpc('rpc_admin_accounting_action', {
        p_action: action,
        p_token: token,
        p_params: paramsObj,
        p_payload: payload
      });
    }

    if (urlPath.includes('accounting.php')) {
      return await bridge.rpc('rpc_accounting_action', {
        p_action: action,
        p_token: token,
        p_params: paramsObj,
        p_payload: payload
      });
    }

    // 8. Escrow / Rekening Bersama
    if (urlPath.includes('escrow.php')) {
      if (action === 'vendor_save_payout_account' && typeof payload.qris_image_url === 'string') {
        if (payload.qris_image_url.startsWith('data:')) {
          const uploadedQris = await bridge.uploadMedia('vendor-qris', payload.qris_image_url, 'payout-qris');
          if (!uploadedQris) throw new Error('Gagal mengunggah gambar QRIS toko.');
          payload.qris_image_url = uploadedQris;
        } else if (payload.qris_image_url) {
          payload.qris_image_url = bridge.normalizePrivateMediaUrl(payload.qris_image_url);
        }
      }
      if (action === 'admin_process_withdraw' && typeof payload.transfer_proof_url === 'string') {
        if (payload.transfer_proof_url.startsWith('data:')) {
          const uploadedWdProof = await bridge.uploadMedia('payment-proofs', payload.transfer_proof_url, 'withdraw-proof');
          if (!uploadedWdProof) throw new Error('Gagal mengunggah bukti transfer withdraw.');
          payload.transfer_proof_url = uploadedWdProof;
        } else if (payload.transfer_proof_url) {
          payload.transfer_proof_url = bridge.normalizePrivateMediaUrl(payload.transfer_proof_url);
        }
      }
      const res = await bridge.rpc('rpc_escrow_action', {
        p_action: action,
        p_token: token,
        p_payload: Object.keys(payload).length > 0 ? payload : paramsObj
      });
      return await bridge.hydratePrivateMedia(res);
    }

    // 9. Admin Operations
    if (urlPath.includes('admin.php')) {
      if (action === 'get_email_settings' || action === 'save_email_settings') {
        return await bridge.rpc('rpc_email_invoice_action', {
          p_action: action,
          p_token: token,
          p_payload: payload
        });
      }
      if (action === 'users') {
        return await bridge.rpc('rpc_admin_list_users', {
          p_token: token
        });
      }
      if (action === 'update_login_image' && typeof payload.login_showcase_image === 'string' && payload.login_showcase_image.startsWith('data:')) {
        const uploadedShowcase = await bridge.uploadMedia('cms-banners', payload.login_showcase_image, 'showcase');
        if (!uploadedShowcase) {
          throw new Error('Gagal mengunggah foto showcase login.');
        }
        payload.login_showcase_image = uploadedShowcase;
      }
      if (action === 'update_vendor_trending' && typeof payload.cover_image_url === 'string' && payload.cover_image_url.startsWith('data:')) {
        const uploadedBanner = await bridge.uploadMedia('cms-banners', payload.cover_image_url, 'store-banner');
        if (!uploadedBanner) {
          throw new Error('Gagal mengunggah banner toko.');
        }
        payload.cover_image_url = uploadedBanner;
      }
      return await bridge.rpc('rpc_admin_action', {
        p_action: action,
        p_token: token,
        p_payload: payload
      });
    }

    throw new Error(`Endpoint API tidak dikenal: ${endpoint}`);
  }

  global.SupabaseAPI = {
    isEnabled,
    handleRequest
  };
})(window);
