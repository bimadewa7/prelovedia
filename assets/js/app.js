/**
 * ShopME & ME Core Application
 * State Store, API Fetcher, UI Helpers & Navigation
 */

const App = {
  currentUser: null,
  cart: [],
  activeView: 'catalog',
  currentOrder: null,
  currentProduct: null,

  THEME_STORAGE_KEY: 'prelovedia_theme',
  GUEST_CART_KEY: 'prelovedia_guest_cart',
  INACTIVITY_TIMEOUT_MS: 45 * 60 * 1000,
  INACTIVITY_STORAGE_KEY: 'prelovedia_last_activity_at',
  _inactivityTimer: null,
  _inactivityInterval: null,
  _inactivityBound: false,
  _lastActivityWriteAt: 0,
  _inactivityLoggingOut: false,
  _pendingAvatarDataUrl: null,
  _removeAvatar: false,

  getSafeAvatarUrl(url) {
    const val = String(url || '').trim();
    if (!val) return '';
    if (/^https:\/\//i.test(val) || /^data:image\/(png|jpeg|jpg|webp|gif);base64,/i.test(val)) {
      return val;
    }
    return '';
  },

  renderAvatarContent(name, avatarUrl) {
    const safeUrl = this.getSafeAvatarUrl(avatarUrl);
    if (safeUrl) {
      return `<img src="${this.escapeHtml(safeUrl)}" alt="${this.escapeHtml(name || 'Profil')}" class="avatar-img">`;
    }
    const initials = String(name || 'U')
      .trim()
      .split(/\s+/)
      .filter(Boolean)
      .map(w => w[0])
      .join('')
      .slice(0, 2)
      .toUpperCase() || 'U';
    return this.escapeHtml(initials);
  },

  isStandalonePage() {
    const pathname = (window.location.pathname || '').toLowerCase();
    return pathname.includes('vendor.html') ||
           pathname.includes('cms.html') ||
           pathname.includes('erp.html') ||
           pathname.includes('mini-erp.html') ||
           pathname.includes('admin.html') ||
           pathname.includes('admin-erp.html') ||
           pathname.includes('login.html') ||
           pathname.includes('register.html');
  },

  async init() {
    this.applyTheme(this.getTheme());
    await this.checkAuth();
    this.loadCart();
    this.bindEvents();
    this.setupInactivityMonitor();
    try {
      const notice = sessionStorage.getItem('prelovedia_logout_notice');
      if (notice) {
        sessionStorage.removeItem('prelovedia_logout_notice');
        this.toast(notice, 'warning');
      }
    } catch (e) {}
    if (!this.isStandalonePage()) {
      this.navigateFromHash();
    }
  },

  // -------------------------------------------------------------
  // API Fetch Wrapper (Supports LocalStorage DB & Live Fetch)
  // -------------------------------------------------------------
  async api(endpoint, method = 'GET', data = null) {
    const endpointStr = String(endpoint || '');
    const isAuthEndpoint = endpointStr.includes('auth.php');
    if (!this._inactivityLoggingOut && this.currentUser && !isAuthEndpoint) {
      if (this.isSessionTimedOutByInactivity()) {
        await this.handleInactivityTimeout();
        throw new Error('Sesi Anda telah berakhir karena tidak ada aktivitas selama 45 menit.');
      }
      this.touchActivity(false);
    }

    const useSupabase = Boolean(window.SupabaseAPI && typeof window.SupabaseAPI.isEnabled === 'function' && window.SupabaseAPI.isEnabled());
    if (!useSupabase) {
      throw new Error('Layanan database sedang tidak terhubung. Muat ulang halaman atau hubungi admin.');
    }

    let reqData = data;
    if (data instanceof FormData) {
      reqData = {};
      for (const [key, value] of data.entries()) {
        if (value instanceof File) {
          const dataUrl = await this.prepareProofFile(value);
          reqData[key] = dataUrl;
          reqData['proof_path'] = dataUrl;
        } else {
          reqData[key] = value;
        }
      }
    }
    return await window.SupabaseAPI.handleRequest(endpoint, method, reqData);
  },

  // -------------------------------------------------------------
  // Authentication & Session
  // -------------------------------------------------------------
  async checkAuth() {
    try {
      const res = await this.api('api/auth.php?action=me');
      this.currentUser = res.user;
    } catch (e) {
      const isNetErr = Boolean(
        e && (e.isNetworkError || (typeof navigator !== 'undefined' && navigator.onLine === false) || /Failed to fetch|NetworkError|batas waktu/i.test(e.message || ''))
      );
      if (isNetErr) {
        this.toast('Koneksi terganggu. Beberapa data mungkin tidak termuat.', 'warning');
      } else {
        this.currentUser = null;
      }
    }
    if (this.currentUser) {
      if (this.isSessionTimedOutByInactivity()) {
        await this.handleInactivityTimeout();
        return;
      }
      this.touchActivity(true);
      this.startInactivityMonitor();
    } else {
      this.stopInactivityMonitor();
    }
    this.renderHeader();
    if (this.currentUser) {
      this.loadNotifications();
    }
  },

  async login(identifier, password, options = {}) {
    try {
      const res = await this.api('api/auth.php?action=login', 'POST', {
        email: identifier,
        identifier,
        password,
        expected_role: options.expectedRole || ''
      });
      this.currentUser = res.user;
      this.touchActivity(true);
      this.startInactivityMonitor();
      this.loadCart();
      this.renderHeader();
      this.closeModal('modal-login');
      this.toast(`Selamat datang kembali, ${this.currentUser.name}!`, 'success');

      if (options.silentRedirect) {
        return res.user;
      }

      if (typeof window.onAuthChanged === 'function') {
        window.onAuthChanged();
      } else if (this.isStandalonePage()) {
        const pathname = (window.location.pathname || '').toLowerCase();
        if (pathname.includes('vendor.html') || pathname.includes('cms.html')) {
          if (window.Vendor) Vendor.init();
        } else if (pathname.includes('erp.html') || pathname.includes('mini-erp.html')) {
          if (window.Accounting) Accounting.init();
        } else if (pathname.includes('admin.html')) {
          if (window.Admin) Admin.init();
        } else if (pathname.includes('admin-erp.html')) {
          if (window.AdminAccounting) AdminAccounting.init();
        }
      } else if (this.activeView === 'checkout') {
        if (window.Order) Order.initCheckout();
      } else {
        this.navigate(this.activeView || 'catalog');
      }
      return res.user;
    } catch (err) {
      if (options.rethrow) {
        throw err;
      }
      this.toast(err.message, 'error');
      return null;
    }
  },

  async register(formData, options = {}) {
    try {
      const res = await this.api('api/auth.php?action=register', 'POST', formData);
      this.currentUser = res.user;
      this.touchActivity(true);
      this.startInactivityMonitor();
      this.loadCart();
      this.renderHeader();
      this.closeModal('modal-register');
      this.toast(res.message || 'Pendaftaran akun berhasil!', 'success');

      if (options.silentRedirect) {
        return res;
      }

      if (typeof window.onAuthChanged === 'function') {
        window.onAuthChanged();
      } else if (this.currentUser && this.currentUser.role === 'vendor') {
        window.location.href = 'vendor.html';
      } else {
        this.navigate('catalog');
      }
      return res;
    } catch (err) {
      if (options.rethrow) {
        throw err;
      }
      this.toast(err.message, 'error');
      return null;
    }
  },

  async logout(options = {}) {
    this.stopInactivityMonitor();
    try {
      localStorage.removeItem(this.INACTIVITY_STORAGE_KEY);
    } catch (e) {}

    const prevToken = (window.SupabaseBridge && typeof window.SupabaseBridge.getToken === 'function')
      ? window.SupabaseBridge.getToken()
      : null;

    try {
      if (prevToken) {
        await this.api('api/auth.php?action=logout', 'POST', { token: prevToken });
      } else {
        await this.api('api/auth.php?action=logout');
      }
    } catch (err) {
      // Tetap lanjutkan pembersihan sesi lokal meski request logout gagal
    } finally {
      if (window.SupabaseBridge && typeof window.SupabaseBridge.clearToken === 'function') {
        window.SupabaseBridge.clearToken();
      }
    }

    this.currentUser = null;
    this.cart = [];
    this.updateCartBadge();
    this.renderHeader();

    const msg = options.reason || 'Anda telah keluar dari akun.';
    const toastType = options.reason ? 'warning' : 'info';
    if (options.reason && (this.isStandalonePage() || typeof window.onAuthChanged !== 'function')) {
      try {
        sessionStorage.setItem('prelovedia_logout_notice', msg);
      } catch (e) {}
    }
    this.toast(msg, toastType);

    if (typeof window.onAuthChanged === 'function') {
      window.onAuthChanged();
    } else if (this.isStandalonePage()) {
      window.location.href = 'index.html#catalog';
    } else {
      this.navigate('catalog');
    }
  },

  getLastActivityAt() {
    try {
      const raw = localStorage.getItem(this.INACTIVITY_STORAGE_KEY);
      const parsed = raw ? parseInt(raw, 10) : 0;
      return Number.isFinite(parsed) && parsed > 0 ? parsed : 0;
    } catch (e) {
      return 0;
    }
  },

  isSessionTimedOutByInactivity() {
    const lastAt = this.getLastActivityAt();
    if (!lastAt) return false;
    return (Date.now() - lastAt) >= this.INACTIVITY_TIMEOUT_MS;
  },

  touchActivity(forceWrite = false) {
    if (!this.currentUser || this._inactivityLoggingOut) return;
    const now = Date.now();
    if (forceWrite || (now - this._lastActivityWriteAt) >= 5000) {
      this._lastActivityWriteAt = now;
      try {
        localStorage.setItem(this.INACTIVITY_STORAGE_KEY, String(now));
      } catch (e) {}
    }
    this.scheduleInactivityTimer();
  },

  scheduleInactivityTimer() {
    if (this._inactivityTimer) {
      clearTimeout(this._inactivityTimer);
      this._inactivityTimer = null;
    }
    if (!this.currentUser || this._inactivityLoggingOut) return;

    const lastAt = this.getLastActivityAt() || Date.now();
    const remaining = Math.max(0, (lastAt + this.INACTIVITY_TIMEOUT_MS) - Date.now());
    this._inactivityTimer = setTimeout(() => {
      if (this.currentUser && this.isSessionTimedOutByInactivity()) {
        this.handleInactivityTimeout();
      } else {
        this.scheduleInactivityTimer();
      }
    }, remaining + 250);
  },

  startInactivityMonitor() {
    this._inactivityLoggingOut = false;
    if (!this.getLastActivityAt()) {
      this.touchActivity(true);
    } else {
      this.scheduleInactivityTimer();
    }
    if (!this._inactivityInterval) {
      this._inactivityInterval = setInterval(() => {
        if (this.currentUser && this.isSessionTimedOutByInactivity()) {
          this.handleInactivityTimeout();
        }
      }, 5000);
    }
  },

  stopInactivityMonitor() {
    if (this._inactivityTimer) {
      clearTimeout(this._inactivityTimer);
      this._inactivityTimer = null;
    }
    if (this._inactivityInterval) {
      clearInterval(this._inactivityInterval);
      this._inactivityInterval = null;
    }
  },

  setupInactivityMonitor() {
    if (this._inactivityBound) return;
    this._inactivityBound = true;

    const onActivity = () => {
      if (!this.currentUser || this._inactivityLoggingOut) return;
      if (this.isSessionTimedOutByInactivity()) {
        this.handleInactivityTimeout();
        return;
      }
      this.touchActivity(false);
    };

    ['pointerdown', 'click', 'keydown', 'touchstart', 'scroll'].forEach(evt => {
      window.addEventListener(evt, onActivity, { passive: true });
    });

    const checkExpiryNow = () => {
      if (this.currentUser && this.isSessionTimedOutByInactivity()) {
        this.handleInactivityTimeout();
      }
    };

    document.addEventListener('visibilitychange', () => {
      if (!document.hidden) checkExpiryNow();
    });
    window.addEventListener('focus', checkExpiryNow);
    window.addEventListener('pageshow', checkExpiryNow);

    window.addEventListener('storage', (e) => {
      if (e.key === this.THEME_STORAGE_KEY) {
        this.applyTheme(this.getTheme());
        return;
      }
      if ((e.key === this.INACTIVITY_STORAGE_KEY || e.key === 'prelovedia_session_token') && !e.newValue && this.currentUser && !this._inactivityLoggingOut) {
        this.handleInactivityTimeout();
      } else if (e.key === this.INACTIVITY_STORAGE_KEY && e.newValue && this.currentUser) {
        this.scheduleInactivityTimer();
      }
    });
  },

  async handleInactivityTimeout() {
    if (this._inactivityLoggingOut || !this.currentUser) return;
    this._inactivityLoggingOut = true;
    try {
      await this.logout({
        reason: 'Sesi Anda berakhir otomatis karena tidak ada aktivitas selama 45 menit.'
      });
    } finally {
      this._inactivityLoggingOut = false;
    }
  },

  // -------------------------------------------------------------
  // Cart Management (Login Required & Single-Vendor Enforcement)
  // -------------------------------------------------------------
  sanitizeCartItems(rawList) {
    if (!Array.isArray(rawList)) return [];
    const safe = [];
    for (const raw of rawList) {
      if (!raw || typeof raw !== 'object') continue;
      const pid = parseInt(raw.product_id, 10);
      const price = Number(raw.price);
      const maxStock = parseInt(raw.max_stock, 10);
      const qty = Math.max(1, parseInt(raw.quantity, 10) || 1);
      if (!Number.isFinite(pid) || pid <= 0 || !Number.isFinite(price) || price < 0) continue;
      const vid = raw.vendor_id !== undefined && raw.vendor_id !== null ? (parseInt(raw.vendor_id, 10) || 1) : 1;
      const safeImg = this.sanitizeUrl(raw.image_path, { allowDataImage: true }) || 'assets/images/denim-jacket.svg';
      safe.push({
        product_id: pid,
        name: String(raw.name || 'Produk Preloved').slice(0, 200),
        price: Math.trunc(price),
        quantity: Number.isFinite(maxStock) && maxStock > 0 ? Math.min(qty, maxStock) : qty,
        max_stock: Number.isFinite(maxStock) && maxStock >= 0 ? maxStock : 0,
        selected_variant: raw.selected_variant ? String(raw.selected_variant).slice(0, 120) : null,
        selected_variant_id: raw.selected_variant_id ? String(raw.selected_variant_id).slice(0, 80) : null,
        variant_name: raw.variant_name ? String(raw.variant_name).slice(0, 120) : null,
        vendor_id: vid,
        store_name: String(raw.store_name || 'Toko Preloved').slice(0, 140),
        image_path: safeImg,
        selected: raw.selected === undefined ? true : Boolean(raw.selected)
      });
    }
    return safe;
  },

  loadCart() {
    if (!this.currentUser) {
      this.cart = [];
      this.updateCartBadge();
      return;
    }
    try {
      const saved = localStorage.getItem(`shopme_cart_${this.currentUser.id}`);
      this.cart = saved ? this.sanitizeCartItems(JSON.parse(saved)) : [];
    } catch (e) {
      this.cart = [];
    }

    if (this.currentUser.role !== 'admin') {
      try {
        const guestRaw = localStorage.getItem(this.GUEST_CART_KEY);
        if (guestRaw) {
          const guestItems = this.sanitizeCartItems(JSON.parse(guestRaw));
          if (guestItems.length > 0) {
            let merged = 0;
            guestItems.forEach(gi => {
              if (!gi || !gi.product_id) return;
              if (this.currentUser.role === 'vendor' && this.currentUser.vendor_id && Number(this.currentUser.vendor_id) === Number(gi.vendor_id)) {
                return;
              }
              const existing = this.cart.find(item =>
                String(item.product_id) === String(gi.product_id) &&
                (item.selected_variant || '') === (gi.selected_variant || '')
              );
              if (existing) {
                const maxS = parseInt(existing.max_stock || gi.max_stock, 10) || 1;
                existing.quantity = Math.min(maxS, existing.quantity + (parseInt(gi.quantity, 10) || 1));
              } else {
                this.cart.push(gi);
              }
              merged++;
            });
            if (merged > 0) {
              localStorage.setItem(`shopme_cart_${this.currentUser.id}`, JSON.stringify(this.cart));
            }
          }
          localStorage.removeItem(this.GUEST_CART_KEY);
        }
      } catch (e) {}
    }
    this.updateCartBadge();
  },

  saveCart() {
    if (!this.currentUser) {
      this.cart = [];
      this.updateCartBadge();
      return;
    }
    localStorage.setItem(`shopme_cart_${this.currentUser.id}`, JSON.stringify(this.cart));
    this.updateCartBadge();
  },

  async addToCart(product, quantity = 1, options = {}) {
    if (!this.currentUser) {
      if (product && product.id) {
        try {
          const addQty = parseInt(quantity, 10) || 1;
          const selectedVariant = options.selected_variant || product.selected_variant || null;
          const selectedVariantId = options.selected_variant_id || product.selected_variant_id || null;
          const variantGroupName = options.variant_name || product.variant_name || null;
          const itemPrice = options.price !== undefined ? parseFloat(options.price) : parseFloat(product.price);
          const maxStock = options.stock !== undefined ? parseInt(options.stock, 10) : (parseInt(product.stock_quantity, 10) || 1);
          const guestRaw = localStorage.getItem(this.GUEST_CART_KEY);
          const guestCart = guestRaw ? JSON.parse(guestRaw) : [];
          const list = Array.isArray(guestCart) ? guestCart : [];
          const existing = list.find(it =>
            String(it.product_id) === String(product.id) &&
            (it.selected_variant || '') === (selectedVariant || '')
          );
          if (existing) {
            existing.quantity = Math.min(maxStock, (parseInt(existing.quantity, 10) || 1) + addQty);
          } else {
            list.push({
              product_id: parseInt(product.id, 10),
              name: product.name,
              price: itemPrice,
              quantity: addQty,
              max_stock: maxStock,
              selected_variant: selectedVariant,
              selected_variant_id: selectedVariantId,
              variant_name: variantGroupName,
              vendor_id: product.vendor_id,
              store_name: product.store_name,
              image_path: product.primary_image || (product.images && product.images[0]?.image_path) || 'assets/images/denim-jacket.svg',
              selected: true
            });
          }
          localStorage.setItem(this.GUEST_CART_KEY, JSON.stringify(list));
        } catch (e) {}
      }
      this.toast('Barang disimpan sementara. Silakan masuk untuk melanjutkan ke keranjang.', 'info');
      window.location.href = 'login.html?returnTo=' + encodeURIComponent('index.html#checkout');
      return false;
    }

    if (this.currentUser.role === 'admin') {
      this.toast('Akun Admin Platform tidak dapat melakukan pemesanan atau belanja.', 'warning');
      return false;
    }

    if (!product) return false;

    if (this.currentUser.role === 'vendor' && this.currentUser.vendor_id && Number(this.currentUser.vendor_id) === Number(product.vendor_id)) {
      this.toast('Anda tidak dapat membeli produk dari toko Anda sendiri.', 'warning');
      return false;
    }

    const addQty = parseInt(quantity) || 1;
    const selectedVariant = options.selected_variant || product.selected_variant || null;
    const selectedVariantId = options.selected_variant_id || product.selected_variant_id || null;
    const variantGroupName = options.variant_name || product.variant_name || null;
    const itemPrice = options.price !== undefined ? parseFloat(options.price) : parseFloat(product.price);
    const maxStock = options.stock !== undefined ? parseInt(options.stock) : (parseInt(product.stock_quantity) || 1);

    // Grouping item berdasarkan product_id DAN varian terpilih
    const existing = this.cart.find(item => 
      String(item.product_id) === String(product.id) &&
      (item.selected_variant || '') === (selectedVariant || '')
    );

    if (options.select_only_this) {
      this.cart.forEach(it => it.selected = false);
    } else {
      // Pastikan hanya item dari toko yang sama yang tercentang aktif
      this.cart.forEach(it => {
        if (it.vendor_id !== product.vendor_id) {
          it.selected = false;
        }
      });
    }

    if (existing) {
      if (existing.quantity + addQty > maxStock) {
        this.toast(`Stok produk tidak mencukupi (tersisa ${maxStock} unit).`, 'warning');
        return false;
      }
      existing.quantity += addQty;
      existing.max_stock = maxStock;
      existing.selected = true;
    } else {
      this.cart.push({
        product_id: parseInt(product.id),
        name: product.name,
        price: itemPrice,
        quantity: addQty,
        max_stock: maxStock,
        selected_variant: selectedVariant,
        selected_variant_id: selectedVariantId,
        variant_name: variantGroupName,
        vendor_id: product.vendor_id,
        store_name: product.store_name,
        image_path: product.primary_image || (product.images && product.images[0]?.image_path) || 'assets/images/denim-jacket.svg',
        selected: true
      });
    }

    this.saveCart();
    const currentTotalQty = existing ? existing.quantity : addQty;
    const variantTag = selectedVariant ? ` [${selectedVariant}]` : '';
    this.toast(`"${product.name}${variantTag}" (${currentTotalQty} unit) berhasil disimpan di keranjang belanja.`, 'success');
    return true;
  },

  updateCartBadge() {
    const totalCount = (this.currentUser && Array.isArray(this.cart))
      ? this.cart.reduce((sum, item) => sum + item.quantity, 0)
      : 0;
    ['nav-cart-badge', 'nav-drawer-cart-badge', 'drawer-dock-cart-badge'].forEach(id => {
      const badge = document.getElementById(id);
      if (badge) {
        const prevCount = parseInt(badge.textContent || '0', 10);
        badge.textContent = totalCount;
        badge.style.display = totalCount > 0 ? 'inline-flex' : 'none';
        if (id === 'nav-cart-badge' && totalCount > 0 && totalCount !== prevCount) {
          badge.classList.remove('is-bumping');
          void badge.offsetWidth;
          badge.classList.add('is-bumping');
        }
      }
    });
  },

  // -------------------------------------------------------------
  // Navigation & View Routing
  // -------------------------------------------------------------
  prefersReducedMotion() {
    return typeof window !== 'undefined'
      && typeof window.matchMedia === 'function'
      && window.matchMedia('(prefers-reduced-motion: reduce)').matches;
  },

  withViewTransition(mutateFn) {
    const isMobileOrTouch = typeof window !== 'undefined' && (
      window.innerWidth <= 899
      || (typeof window.matchMedia === 'function' && window.matchMedia('(pointer: coarse)').matches)
    );
    if (
      typeof document !== 'undefined'
      && typeof document.startViewTransition === 'function'
      && !this.prefersReducedMotion()
      && !isMobileOrTouch
    ) {
      try {
        const vt = document.startViewTransition(() => {
          const res = mutateFn();
          if (res && typeof res.then === 'function') {
            return Promise.race([
              res,
              new Promise(resolve => setTimeout(resolve, 160))
            ]);
          }
          return res;
        });
        if (vt && vt.finished && typeof vt.finished.catch === 'function') {
          vt.finished.catch(() => {});
        }
        return vt;
      } catch (e) {
        return mutateFn();
      }
    }
    return mutateFn();
  },

  setFloatingOmniboxVisible(visible) {
    const btmOmnibox = document.getElementById('floating-bottom-omnibox-wrap');
    if (!btmOmnibox) return;
    if (this._omniboxHideTimer) {
      clearTimeout(this._omniboxHideTimer);
      this._omniboxHideTimer = null;
    }
    const shouldShow = Boolean(visible) && (typeof window === 'undefined' || window.innerWidth >= 900);
    const raf = typeof requestAnimationFrame === 'function' ? requestAnimationFrame : (fn) => setTimeout(fn, 16);
    if (shouldShow) {
      btmOmnibox.style.display = 'flex';
      btmOmnibox.classList.remove('is-leaving');
      raf(() => btmOmnibox.classList.add('is-visible'));
    } else if (btmOmnibox.style.display !== 'none') {
      btmOmnibox.classList.remove('is-visible');
      btmOmnibox.classList.add('is-leaving');
      this._omniboxHideTimer = setTimeout(() => {
        btmOmnibox.style.display = 'none';
        btmOmnibox.classList.remove('is-leaving');
      }, 200);
    }
  },

  navigate(viewName, params = {}) {
    const isOtherHtml = this.isStandalonePage();

    if (isOtherHtml) {
      const pathname = (window.location.pathname || '').toLowerCase();
      if (viewName === 'vendor_erp') {
        if (!pathname.includes('vendor.html') && !pathname.includes('cms.html')) {
          window.location.href = 'vendor.html';
        }
        return;
      }
      if (viewName === 'accounting') {
        if (!pathname.includes('erp.html') && !pathname.includes('mini-erp.html')) {
          window.location.href = 'erp.html';
        }
        return;
      }
      if (viewName === 'admin') {
        if (!pathname.includes('admin.html')) {
          window.location.href = 'admin.html';
        }
        return;
      }
      if (viewName === 'admin_erp') {
        if (!pathname.includes('admin-erp.html')) {
          window.location.href = 'admin-erp.html';
        }
        return;
      }
      if (['catalog', 'checkout', 'orders', 'order_detail', 'favorites', 'explore', 'deals', 'store', 'login'].includes(viewName)) {
        if (viewName === 'store' && params.vendorId) {
          window.location.href = `index.html#store/${params.vendorId}`;
        } else {
          window.location.href = `index.html#${viewName}`;
        }
        return;
      }
      return;
    }

    if (viewName === 'vendor_erp') {
      window.location.href = 'vendor.html';
      return;
    }
    if (viewName === 'accounting') {
      window.location.href = 'erp.html';
      return;
    }
    if (viewName === 'admin') {
      window.location.href = 'admin.html';
      return;
    }
    if (viewName === 'admin_erp') {
      window.location.href = 'admin-erp.html';
      return;
    }

    if (viewName === 'login') {
      try { history.replaceState(null, '', 'index.html#catalog'); } catch (e) {}
      window.location.href = `login.html?returnTo=${encodeURIComponent(params.returnTo || 'index.html')}`;
      return;
    }

    this.closeMobileMenu();
    this.closeProfileDropdown();

    const targetEl = document.getElementById(`view-${viewName}`);
    if (
      this.activeView === viewName
      && viewName !== 'order_detail'
      && viewName !== 'store'
      && !params.forceReload
      && targetEl
      && targetEl.style.display === 'block'
    ) {
      if (typeof window.scrollTo === 'function') {
        window.scrollTo({ top: 0, behavior: this.prefersReducedMotion() ? 'auto' : 'smooth' });
      }
      return;
    }

    const prevView = this.activeView;
    this.activeView = viewName;
    const targetHash = (viewName === 'store' && params.vendorId) ? `store/${params.vendorId}` : viewName;
    if (!params.fromHash && window.location.hash !== `#${targetHash}` && viewName !== 'order_detail') {
      try {
        history.pushState(null, '', `#${targetHash}`);
      } catch (e) {
        window.location.hash = targetHash;
      }
    }

    // Sync left rail active button states
    document.querySelectorAll('.shop-rail-btn').forEach(btn => btn.classList.remove('active'));
    if (viewName === 'catalog') {
      const btn = document.getElementById('rail-btn-home');
      if (btn) btn.classList.add('active');
    } else if (viewName === 'explore') {
      const btn = document.getElementById('rail-btn-categories');
      if (btn) btn.classList.add('active');
    } else if (viewName === 'checkout') {
      const btn = document.getElementById('rail-btn-cart');
      if (btn) btn.classList.add('active');
    } else if (viewName === 'deals') {
      const btn = document.getElementById('rail-btn-deals');
      if (btn) btn.classList.add('active');
    } else if (viewName === 'orders' || viewName === 'order_detail') {
      const btn = document.getElementById('rail-btn-orders');
      if (btn) btn.classList.add('active');
    } else if (viewName === 'favorites') {
      const btn = document.getElementById('rail-btn-favorites');
      if (btn) btn.classList.add('active');
    } else if (viewName === 'admin') {
      const btn = document.getElementById('rail-btn-admin');
      if (btn) btn.classList.add('active');
    }

    // Sync Mobile Bottom Tab Bar active highlight
    const normalizedDrawerView = viewName === 'order_detail' ? 'orders' : viewName;
    document.querySelectorAll('.mobile-bottom-nav [data-bottom-view]').forEach(tab => {
      tab.classList.toggle('active', tab.getAttribute('data-bottom-view') === normalizedDrawerView);
    });
    const dockLabels = {
      catalog: 'Beranda',
      explore: 'Jelajahi',
      checkout: 'Keranjang',
      deals: 'Promo',
      favorites: 'Favorit',
      orders: 'Pesanan',
      store: 'Toko',
      admin: 'Admin'
    };
    const dockLabelEl = document.getElementById('mobile-drawer-dock-label');
    if (dockLabelEl) {
      dockLabelEl.textContent = dockLabels[normalizedDrawerView] || 'Menu';
    }

    // Toggle top header search vs bottom floating omnibox smoothly (desktop >= 900px only)
    const headerOmnibox = document.querySelector('.shop-header-omnibox');
    const isDesktopNav = typeof window !== 'undefined' && window.innerWidth >= 900;
    if ((viewName === 'explore' || viewName === 'deals') && isDesktopNav) {
      if (headerOmnibox) headerOmnibox.style.display = 'none';
      this.setFloatingOmniboxVisible(true);
    } else {
      if (headerOmnibox) headerOmnibox.style.display = 'flex';
      this.setFloatingOmniboxVisible(false);
    }

    const performSwitch = () => {
      document.querySelectorAll('.view-container').forEach(el => {
        el.style.display = 'none';
        el.classList.remove('view-entering');
      });

      if (targetEl) {
        targetEl.style.display = 'block';
        if (typeof document.startViewTransition !== 'function') {
          void targetEl.offsetWidth;
          targetEl.classList.add('view-entering');
        }
      }

      if (prevView && prevView !== viewName && typeof window.scrollTo === 'function') {
        window.scrollTo({ top: 0, behavior: 'instant' });
      }

      switch (viewName) {
        case 'catalog':
          return window.Catalog ? Catalog.init() : undefined;
        case 'explore':
          return window.Catalog ? Catalog.renderExploreView() : undefined;
        case 'deals':
          return window.Catalog ? Catalog.renderDealsView() : undefined;
        case 'store':
          return window.Catalog ? Catalog.openStorePage(params.vendorId, { fromNavigate: true }) : undefined;
        case 'checkout':
          return window.Order ? Order.initCheckout() : undefined;
        case 'orders':
          return window.Order ? Order.loadOrderList() : undefined;
        case 'order_detail':
          return (window.Order && params.orderId) ? Order.loadOrderDetail(params.orderId) : undefined;
        case 'favorites':
          return window.Catalog ? Catalog.loadFavorites() : undefined;
      }
    };

    if (prevView && prevView !== viewName) {
      this.withViewTransition(performSwitch);
    } else {
      performSwitch();
    }
  },

  navigateFromHash() {
    const hash = window.location.hash.replace('#', '') || 'catalog';
    if (hash.startsWith('order/')) {
      const orderId = hash.split('/')[1];
      this.navigate('order_detail', { orderId, fromHash: true });
    } else if (hash.startsWith('store/')) {
      const vendorId = parseInt(hash.split('/')[1], 10);
      if (vendorId > 0) {
        this.navigate('store', { vendorId, fromHash: true });
      } else {
        this.navigate('explore', { fromHash: true });
      }
    } else {
      this.navigate(hash, { fromHash: true });
    }
  },

  // -------------------------------------------------------------
  // UI Helpers: Notifications, Modals, Formatters
  // -------------------------------------------------------------
  dismissToast(el) {
    if (!el || el.classList.contains('is-leaving')) return;
    el.classList.add('is-leaving');
    setTimeout(() => {
      if (el.parentNode) el.remove();
    }, 220);
  },

  toast(message, type = 'info') {
    const container = document.getElementById('toast-container');
    if (!container) return;

    const el = document.createElement('div');
    el.className = `toast toast-${type}`;
    el.innerHTML = `
      <span>${this.escapeHtml(message)}</span>
      <button type="button" style="background:none; border:none; color:inherit; cursor:pointer; font-size:16px; line-height:1; padding:2px 4px;" aria-label="Tutup notifikasi">&times;</button>
    `;
    const closeBtn = el.querySelector('button');
    if (closeBtn) closeBtn.onclick = () => this.dismissToast(el);

    container.appendChild(el);
    setTimeout(() => {
      this.dismissToast(el);
    }, 3800);
  },

  _activeModals: [],
  _previousActiveElement: null,
  _focusTrapBound: false,

  showModal(modalId) {
    const modal = document.getElementById(modalId);
    if (!modal) return;

    if (!this._previousActiveElement) {
      this._previousActiveElement = document.activeElement;
    }

    modal.classList.add('active');
    modal.setAttribute('aria-hidden', 'false');

    if (!this._activeModals.includes(modalId)) {
      this._activeModals.push(modalId);
    }
    if (typeof document !== 'undefined' && document.body) {
      document.body.classList.toggle('modal-open', this._activeModals.length > 0);
    }

    // Move focus out of background main content BEFORE setting aria-hidden="true"
    const mainContent = document.getElementById('main-content') || document.querySelector('main');
    const focusables = modal.querySelectorAll('button:not([disabled]), [href], input:not([disabled]), select:not([disabled]), textarea:not([disabled]), [tabindex]:not([tabindex="-1"])');
    if (focusables.length > 0 && typeof focusables[0].focus === 'function') {
      try { focusables[0].focus({ preventScroll: true }); } catch { focusables[0].focus(); }
    } else {
      if (!modal.hasAttribute('tabindex')) modal.setAttribute('tabindex', '-1');
      try { modal.focus({ preventScroll: true }); } catch { modal.focus(); }
    }
    if (mainContent && document.activeElement && mainContent.contains(document.activeElement) && typeof document.activeElement.blur === 'function') {
      document.activeElement.blur();
    }

    // Set aria-hidden on main content to prevent screen readers from leaking focus
    if (mainContent) mainContent.setAttribute('aria-hidden', 'true');

    // Focus trap keyboard event listener
    if (!this._focusTrapBound) {
      this._focusTrapBound = true;
      document.addEventListener('keydown', (e) => {
        if (this._activeModals.length === 0) return;
        const currentModalId = this._activeModals[this._activeModals.length - 1];
        const currentModal = document.getElementById(currentModalId);
        if (!currentModal) return;

        // Escape closes top modal
        if (e.key === 'Escape') {
          e.preventDefault();
          this.closeModal(currentModalId);
          return;
        }

        // Tab focus trap loop
        if (e.key === 'Tab') {
          const elements = Array.from(currentModal.querySelectorAll('button:not([disabled]), [href], input:not([disabled]), select:not([disabled]), textarea:not([disabled]), [tabindex]:not([tabindex="-1"])')).filter(el => el.offsetParent !== null);
          if (elements.length === 0) return;
          const first = elements[0];
          const last = elements[elements.length - 1];

          if (e.shiftKey) {
            if (document.activeElement === first || !currentModal.contains(document.activeElement)) {
              e.preventDefault();
              last.focus();
            }
          } else {
            if (document.activeElement === last || !currentModal.contains(document.activeElement)) {
              e.preventDefault();
              first.focus();
            }
          }
        }
      });
    }
  },

  closeModal(modalId) {
    const modal = document.getElementById(modalId);
    if (!modal) return;

    if (document.activeElement && modal.contains(document.activeElement) && typeof document.activeElement.blur === 'function') {
      document.activeElement.blur();
    }

    modal.classList.remove('active');
    modal.setAttribute('aria-hidden', 'true');

    this._activeModals = this._activeModals.filter(id => id !== modalId);
    if (typeof document !== 'undefined' && document.body) {
      document.body.classList.toggle('modal-open', this._activeModals.length > 0);
    }

    if (this._activeModals.length === 0) {
      const mainContent = document.getElementById('main-content') || document.querySelector('main');
      if (mainContent) mainContent.removeAttribute('aria-hidden');

      if (this._previousActiveElement && this._previousActiveElement.isConnected && typeof this._previousActiveElement.focus === 'function') {
        this._previousActiveElement.focus();
      }
      this._previousActiveElement = null;
    }

    if (this._modalOnCloseMap && typeof this._modalOnCloseMap[modalId] === 'function') {
      const cb = this._modalOnCloseMap[modalId];
      delete this._modalOnCloseMap[modalId];
      cb();
    }
  },

  // Custom Accessible Confirmation Modal (Item C15)
  confirm(message, title = 'Konfirmasi Tindakan', confirmText = 'Lanjutkan', cancelText = 'Batal') {
    return new Promise((resolve) => {
      let confirmModal = document.getElementById('modal-app-confirm');
      if (!confirmModal) {
        confirmModal = document.createElement('div');
        confirmModal.id = 'modal-app-confirm';
        confirmModal.className = 'modal-backdrop';
        confirmModal.setAttribute('role', 'dialog');
        confirmModal.setAttribute('aria-modal', 'true');
        confirmModal.setAttribute('aria-hidden', 'true');
        confirmModal.innerHTML = `
          <div class="modal-dialog" style="max-width: 420px;">
            <div class="modal-header">
              <h3 id="app-confirm-title" class="modal-title" style="font-size:16px;">Konfirmasi</h3>
              <button type="button" class="modal-close" id="app-confirm-close-btn" aria-label="Tutup dialog">&times;</button>
            </div>
            <div class="modal-body">
              <p id="app-confirm-message" style="font-size:14px; color:var(--color-ink); line-height:1.5; margin:0 0 20px;"></p>
              <div style="display:flex; justify-content:flex-end; gap:10px;">
                <button type="button" id="app-confirm-cancel" class="btn btn-secondary btn-sm">Batal</button>
                <button type="button" id="app-confirm-ok" class="btn btn-primary btn-sm">Lanjutkan</button>
              </div>
            </div>
          </div>
        `;
        document.body.appendChild(confirmModal);
      }

      const titleEl = document.getElementById('app-confirm-title');
      const msgEl = document.getElementById('app-confirm-message');
      const okBtn = document.getElementById('app-confirm-ok');
      const cancelBtn = document.getElementById('app-confirm-cancel');
      const closeBtn = document.getElementById('app-confirm-close-btn');

      if (titleEl) titleEl.textContent = title;
      if (msgEl) msgEl.textContent = message;
      if (okBtn) okBtn.textContent = confirmText;
      if (cancelBtn) cancelBtn.textContent = cancelText;

      this._modalOnCloseMap = this._modalOnCloseMap || {};
      let settled = false;
      const cleanup = (result, fromCloseModal = false) => {
        if (settled) return;
        settled = true;
        okBtn.onclick = null;
        cancelBtn.onclick = null;
        closeBtn.onclick = null;
        delete this._modalOnCloseMap['modal-app-confirm'];
        if (!fromCloseModal) {
          this.closeModal('modal-app-confirm');
        }
        resolve(result);
      };

      this._modalOnCloseMap['modal-app-confirm'] = () => cleanup(false, true);
      okBtn.onclick = () => cleanup(true);
      cancelBtn.onclick = () => cleanup(false);
      closeBtn.onclick = () => cleanup(false);

      this.showModal('modal-app-confirm');
    });
  },

  prompt(message, { title = 'Masukkan Keterangan', placeholder = 'Tulis keterangan...', confirmText = 'Simpan', cancelText = 'Batal', defaultValue = '', allowEmpty = false } = {}) {
    return new Promise((resolve) => {
      let promptModal = document.getElementById('modal-app-prompt');
      if (!promptModal) {
        promptModal = document.createElement('div');
        promptModal.id = 'modal-app-prompt';
        promptModal.className = 'modal-backdrop';
        promptModal.setAttribute('role', 'dialog');
        promptModal.setAttribute('aria-modal', 'true');
        promptModal.setAttribute('aria-hidden', 'true');
        promptModal.innerHTML = `
          <div class="modal-dialog" style="max-width: 440px;">
            <div class="modal-header">
              <h3 id="app-prompt-title" class="modal-title" style="font-size:16px;">Masukkan Keterangan</h3>
              <button type="button" class="modal-close" id="app-prompt-close-btn" aria-label="Tutup dialog">&times;</button>
            </div>
            <div class="modal-body">
              <form id="app-prompt-form">
                <label id="app-prompt-message" for="app-prompt-input" style="display:block; font-size:13.5px; font-weight:600; color:var(--color-ink); line-height:1.45; margin:0 0 10px;"></label>
                <input type="text" id="app-prompt-input" class="form-control" required style="margin-bottom:18px;">
                <div style="display:flex; justify-content:flex-end; gap:10px;">
                  <button type="button" id="app-prompt-cancel" class="btn btn-secondary btn-sm">Batal</button>
                  <button type="submit" id="app-prompt-ok" class="btn btn-primary btn-sm">Simpan</button>
                </div>
              </form>
            </div>
          </div>
        `;
        document.body.appendChild(promptModal);
      }

      const titleEl = document.getElementById('app-prompt-title');
      const msgEl = document.getElementById('app-prompt-message');
      const inputEl = document.getElementById('app-prompt-input');
      const formEl = document.getElementById('app-prompt-form');
      const okBtn = document.getElementById('app-prompt-ok');
      const cancelBtn = document.getElementById('app-prompt-cancel');
      const closeBtn = document.getElementById('app-prompt-close-btn');

      if (titleEl) titleEl.textContent = title;
      if (msgEl) msgEl.textContent = message;
      if (inputEl) {
        inputEl.placeholder = placeholder;
        inputEl.value = defaultValue;
        inputEl.required = !allowEmpty;
      }
      if (okBtn) okBtn.textContent = confirmText;
      if (cancelBtn) cancelBtn.textContent = cancelText;

      this._modalOnCloseMap = this._modalOnCloseMap || {};
      let settled = false;
      const cleanup = (result, fromCloseModal = false) => {
        if (settled) return;
        settled = true;
        if (formEl) formEl.onsubmit = null;
        cancelBtn.onclick = null;
        closeBtn.onclick = null;
        delete this._modalOnCloseMap['modal-app-prompt'];
        if (!fromCloseModal) {
          this.closeModal('modal-app-prompt');
        }
        resolve(result);
      };

      this._modalOnCloseMap['modal-app-prompt'] = () => cleanup(null, true);
      formEl.onsubmit = (e) => {
        e.preventDefault();
        const val = (inputEl.value || '').trim();
        if (!allowEmpty && !val) return;
        cleanup(val);
      };
      cancelBtn.onclick = () => cleanup(null);
      closeBtn.onclick = () => cleanup(null);

      this.showModal('modal-app-prompt');
      setTimeout(() => { if (inputEl) inputEl.focus(); }, 60);
    });
  },

  // Mobile Navigation Helpers (Item C1 & C6)
  toggleMobileSearch() {
    const bar = document.getElementById('nav-mobile-search-bar');
    const btn = document.getElementById('btn-toggle-mobile-search');
    if (!bar) return;
    const isHidden = (bar.style.display === 'none' || !bar.style.display);
    bar.style.display = isHidden ? 'block' : 'none';
    if (btn) btn.setAttribute('aria-expanded', String(isHidden));
    if (isHidden) {
      const inp = document.getElementById('nav-search-input-mobile');
      if (inp) {
        inp.value = (document.getElementById('nav-search-input') || {}).value || '';
        inp.focus();
      }
    }
  },

  toggleMobileMenu() {
    const drawer = document.getElementById('nav-mobile-menu-drawer');
    const backdrop = document.getElementById('mobile-drawer-backdrop');
    const btn = document.getElementById('btn-toggle-mobile-menu');
    if (!drawer) return;

    const isHidden = (drawer.style.display === 'none' || !drawer.style.display || drawer.classList.contains('is-closing'));
    if (!isHidden) {
      this.closeMobileMenu();
      return;
    }

    if (this._mobileMenuTimer) {
      clearTimeout(this._mobileMenuTimer);
      this._mobileMenuTimer = null;
    }
    drawer.classList.remove('is-closing');
    if (backdrop) backdrop.classList.remove('is-closing');
    drawer.style.display = 'block';
    if (backdrop) backdrop.style.display = 'block';
    const raf = typeof requestAnimationFrame === 'function' ? requestAnimationFrame : (fn) => setTimeout(fn, 16);
    raf(() => {
      drawer.classList.add('is-open');
      if (backdrop) backdrop.classList.add('is-open');
    });
    if (btn) btn.setAttribute('aria-expanded', 'true');
  },

  closeMobileMenu() {
    const drawer = document.getElementById('nav-mobile-menu-drawer');
    const backdrop = document.getElementById('mobile-drawer-backdrop');
    const btn = document.getElementById('btn-toggle-mobile-menu');
    if (btn) btn.setAttribute('aria-expanded', 'false');
    if (!drawer || drawer.style.display === 'none' || !drawer.style.display || drawer.classList.contains('is-closing')) return;

    drawer.classList.remove('is-open');
    drawer.classList.add('is-closing');
    if (backdrop) {
      backdrop.classList.remove('is-open');
      backdrop.classList.add('is-closing');
    }

    if (this._mobileMenuTimer) clearTimeout(this._mobileMenuTimer);
    this._mobileMenuTimer = setTimeout(() => {
      drawer.style.display = 'none';
      drawer.classList.remove('is-closing');
      if (backdrop) {
        backdrop.style.display = 'none';
        backdrop.classList.remove('is-closing');
      }
      this._mobileMenuTimer = null;
    }, 200);
  },

  formatRupiah(number) {
    return 'Rp ' + Number(number || 0).toLocaleString('id-ID');
  },

  formatDate(dateStr) {
    if (!dateStr) return '-';
    const d = new Date(dateStr);
    return d.toLocaleDateString('id-ID', {
      day: 'numeric',
      month: 'short',
      year: 'numeric'
    });
  },

  formatDateTime(dateStr) {
    if (!dateStr) return '-';
    const d = new Date(dateStr);
    return d.toLocaleDateString('id-ID', {
      day: 'numeric',
      month: 'short',
      year: 'numeric',
      hour: '2-digit',
      minute: '2-digit'
    }) + ' WIB';
  },

  normalizePhone(raw) {
    let digits = String(raw || '').replace(/[^\d]/g, '');
    if (digits.startsWith('0')) {
      digits = '62' + digits.slice(1);
    }
    return digits;
  },

  escapeHtml(str) {
    if (!str) return '';
    return String(str)
      .replace(/&/g, '&amp;')
      .replace(/</g, '&lt;')
      .replace(/>/g, '&gt;')
      .replace(/"/g, '&quot;')
      .replace(/'/g, '&#039;');
  },

  sanitizeUrl(rawUrl, opts = {}) {
    const val = String(rawUrl || '').trim();
    if (!val) return '';
    if (opts.allowDataImage && /^data:image\/(png|jpeg|jpg|webp|gif|bmp|avif);base64,[A-Za-z0-9+/=\s]+$/i.test(val)) {
      return val;
    }
    if (/^https?:\/\//i.test(val)) {
      return val;
    }
    if (/^assets\/[A-Za-z0-9._\-\/]+$/.test(val) && !val.includes('..')) {
      return val;
    }
    return '';
  },

  isPdfUrl(rawUrl) {
    const val = String(rawUrl || '').trim();
    if (!val) return false;
    return /^data:application\/pdf;base64,/i.test(val) || /\.pdf(?:$|[?#])/i.test(val);
  },

  renderProofPreviewLink(rawUrl, opts = {}) {
    const val = String(rawUrl || '').trim();
    if (!val || val === 'assets/images/proof-sample.svg') return '';
    const safeHref = this.sanitizeUrl(val);
    if (this.isPdfUrl(val)) {
      const label = App.escapeHtml(opts.pdfLabel || 'Dokumen Bukti (PDF)');
      const badgeHtml = `
        <div style="display:inline-flex; align-items:center; gap:10px; padding:10px 12px; border-radius:8px; border:1px solid var(--color-border); background:var(--color-paper); color:var(--color-ink); font-size:12.5px; font-weight:600; ${opts.extraStyle || ''}">
          <span style="display:inline-flex; align-items:center; justify-content:center; padding:3px 7px; border-radius:6px; background:var(--color-danger-bg, #FEF2F2); color:var(--color-danger, #DC2626); font-size:11px; font-weight:800; letter-spacing:.03em;">PDF</span>
          <span>${label}</span>
          ${safeHref ? '<span style="color:var(--color-primary); font-weight:700;">Buka &nearr;</span>' : ''}
        </div>
      `;
      return safeHref
        ? `<a href="${this.escapeHtml(safeHref)}" target="_blank" rel="noopener noreferrer" style="text-decoration:none;">${badgeHtml}</a>`
        : badgeHtml;
    }
    const safeImg = this.sanitizeUrl(val, { allowDataImage: true });
    if (!safeImg) return '';
    const width = opts.width || '120px';
    const height = opts.height || 'auto';
    const fit = opts.fit || 'cover';
    const alt = this.escapeHtml(opts.alt || 'Bukti Dokumen');
    const imgHtml = `<img src="${this.escapeHtml(safeImg)}" alt="${alt}" style="width:${width}; height:${height}; object-fit:${fit}; border-radius:8px; border:1px solid var(--color-border); ${opts.extraStyle || ''}">`;
    return safeHref
      ? `<a href="${this.escapeHtml(safeHref)}" target="_blank" rel="noopener noreferrer">${imgHtml}</a>`
      : imgHtml;
  },

  sanitizeReturnTo(raw, fallback = 'index.html') {
    const val = String(raw || '').trim();
    if (/^(index|vendor|erp|admin|admin-erp|legal)\.html(#[\w\/-]*)?$/i.test(val)) {
      return val;
    }
    return fallback;
  },

  renderHeader() {
    const authActions = document.getElementById('nav-auth-actions');
    const authActionsMobile = document.getElementById('nav-auth-actions-mobile');
    const railAuthLabel = document.getElementById('rail-auth-label');
    const railAvatarIcon = document.getElementById('rail-avatar-icon');

    if (!authActions && !authActionsMobile && !railAvatarIcon) return;

    if (this.currentUser) {
      if (railAuthLabel) {
        const firstName = this.currentUser.name.split(' ')[0] || 'User';
        railAuthLabel.textContent = firstName;
        railAuthLabel.title = this.currentUser.name;
      }
      if (railAvatarIcon) {
        const safeAvatar = this.getSafeAvatarUrl(this.currentUser.avatar_url);
        railAvatarIcon.innerHTML = this.renderAvatarContent(this.currentUser.name, safeAvatar);
        if (safeAvatar) {
          railAvatarIcon.style.background = 'transparent';
          railAvatarIcon.style.color = 'inherit';
        } else {
          railAvatarIcon.style.background = 'var(--color-primary, #2563EB)';
          railAvatarIcon.style.color = '#FFFFFF';
        }
      }

      let roleBadge = '';
      if (this.currentUser.role === 'vendor') {
        const storeLabel = this.currentUser.store_name ? ` • ${this.currentUser.store_name}` : '';
        roleBadge = `<span class="badge badge-forest nav-user-badge" title="Penjual${this.escapeHtml(storeLabel)}">Penjual${this.escapeHtml(storeLabel)}</span>`;
      } else if (this.currentUser.role === 'admin') {
        roleBadge = `<span class="badge badge-warning nav-user-badge">Admin Platform</span>`;
      } else {
        roleBadge = `<span class="badge badge-secondary nav-user-badge">Pembeli</span>`;
      }

      if (authActions) {
        authActions.innerHTML = `
          <div class="nav-user-block">
            <div class="nav-user-info">
              <div class="nav-user-name" title="${this.escapeHtml(this.currentUser.name)}">${this.escapeHtml(this.currentUser.name)}</div>
              ${roleBadge}
            </div>
            <button class="btn btn-secondary btn-sm" onclick="App.logout()">Keluar</button>
          </div>
        `;
      }

      const isVendor = (this.currentUser.role === 'vendor');
      const isAdmin = (this.currentUser.role === 'admin');
      const isAdminOnly = isAdmin;

      ['rail-btn-cart', 'rail-btn-favorites', 'rail-btn-orders', 'bottom-btn-favorites', 'bottom-btn-cart', 'bottom-btn-orders', 'header-btn-favorites'].forEach(id => {
        const el = document.getElementById(id);
        if (el) el.style.display = isAdminOnly ? 'none' : '';
      });

      const railVendor = document.getElementById('rail-btn-vendor');
      const railErp = document.getElementById('rail-btn-erp');
      const railAdmin = document.getElementById('rail-btn-admin');
      const railAdminErp = document.getElementById('rail-btn-admin-erp');
      if (railVendor) railVendor.style.display = isVendor ? '' : 'none';
      if (railErp) railErp.style.display = isVendor ? '' : 'none';
      if (railAdmin) railAdmin.style.display = isAdmin ? '' : 'none';
      if (railAdminErp) railAdminErp.style.display = isAdmin ? '' : 'none';

      const bottomDeals = document.getElementById('bottom-btn-deals');
      const bottomManage = document.getElementById('bottom-btn-manage');
      const manageVendor = document.getElementById('mobile-manage-vendor');
      const manageErp = document.getElementById('mobile-manage-erp');
      const manageAdmin = document.getElementById('mobile-manage-admin');
      const manageAdminErp = document.getElementById('mobile-manage-admin-erp');
      if (bottomDeals) bottomDeals.style.display = isVendor ? 'none' : '';
      if (bottomManage) bottomManage.style.display = (isVendor || isAdmin) ? '' : 'none';
      if (manageVendor) manageVendor.style.display = isVendor ? '' : 'none';
      if (manageErp) manageErp.style.display = isVendor ? '' : 'none';
      if (manageAdmin) manageAdmin.style.display = isAdmin ? '' : 'none';
      if (manageAdminErp) manageAdminErp.style.display = isAdmin ? '' : 'none';
      if (!isVendor && !isAdmin) this.closeMobileManageMenu();
    } else {
      ['rail-btn-cart', 'rail-btn-favorites', 'rail-btn-orders', 'bottom-btn-favorites', 'bottom-btn-cart', 'bottom-btn-orders', 'header-btn-favorites'].forEach(id => {
        const el = document.getElementById(id);
        if (el) el.style.display = '';
      });
      const bottomDeals = document.getElementById('bottom-btn-deals');
      if (bottomDeals) bottomDeals.style.display = '';
      ['rail-btn-vendor', 'rail-btn-erp', 'rail-btn-admin', 'rail-btn-admin-erp', 'bottom-btn-manage', 'mobile-manage-vendor', 'mobile-manage-erp', 'mobile-manage-admin', 'mobile-manage-admin-erp'].forEach(id => {
        const el = document.getElementById(id);
        if (el) el.style.display = 'none';
      });
      this.closeMobileManageMenu();

      if (railAuthLabel) railAuthLabel.textContent = 'Masuk';
      if (railAvatarIcon) {
        railAvatarIcon.innerHTML = `<svg viewBox="0 0 24 24" width="16" height="16" fill="none" stroke="currentColor" stroke-width="2" stroke-linecap="round" stroke-linejoin="round" aria-hidden="true"><path d="M20 21v-2a4 4 0 0 0-4-4H8a4 4 0 0 0-4 4v2"></path><circle cx="12" cy="7" r="4"></circle></svg>`;
        railAvatarIcon.style.background = 'var(--color-canvas-mist, #F2F4F5)';
        railAvatarIcon.style.color = 'var(--color-ink-black, #000000)';
      }

      if (authActions) {
        authActions.innerHTML = `
          <a href="login.html" class="btn btn-secondary btn-sm">Masuk</a>
          <a href="register.html" class="btn btn-primary btn-sm">Daftar Akun</a>
        `;
      }
    }
    if (window.EscrowWallet && typeof window.EscrowWallet.refreshFabBalance === 'function') {
      window.EscrowWallet.refreshFabBalance();
    }
  },

  async loadNotifications() {
    try {
      const res = await this.api('api/notifications.php?action=list');
      const badge = document.getElementById('nav-notif-badge');
      if (badge) {
        const parent = badge.closest('.nav-action-btn, .workbench-nav-link, .workbench-topbar-actions');
        if (parent && res.unread_count > 0) {
          badge.textContent = res.unread_count;
          badge.style.display = 'inline-flex';
          badge.classList.add('has-anchor');
        } else {
          badge.style.display = 'none';
          badge.classList.remove('has-anchor');
        }
      }
      if (this.currentUser && (this.currentUser.role === 'vendor' || this.currentUser.role === 'admin')) {
        const wb = await this.api('api/notifications.php?action=workspace_badges');
        if (wb && wb.success) {
          this.workspaceBadges = wb;
          this.syncWorkspaceBadgesUI();
        }
      } else {
        this.workspaceBadges = { cms_badge: 0, erp_badge: 0, cms_hint: '', erp_hint: '', accounting_empty: false };
        this.syncWorkspaceBadgesUI();
      }
    } catch (e) {
      // Quiet fail
    }
  },

  syncWorkspaceBadgesUI() {
    const wb = this.workspaceBadges || {};
    const cmsCount = parseInt(wb.cms_badge, 10) || 0;
    const erpCount = parseInt(wb.erp_badge, 10) || 0;
    const totalCount = cmsCount + erpCount;
    const isVendor = Boolean(this.currentUser && this.currentUser.role === 'vendor');
    const isAdmin = Boolean(this.currentUser && this.currentUser.role === 'admin');

    const applyBadge = (elId, count, badgeClass, titleHint = '') => {
      const el = document.getElementById(elId);
      if (!el) return;
      let b = el.querySelector(`.${badgeClass}`);
      if (count > 0) {
        if (!b) {
          b = document.createElement('span');
          b.className = badgeClass;
          el.appendChild(b);
        }
        b.textContent = count > 99 ? '99+' : String(count);
        b.style.display = 'inline-flex';
        if (titleHint) {
          el.setAttribute('title', `${el.dataset.baseTitle || el.getAttribute('title') || ''} (${titleHint})`.trim());
        }
      } else if (b) {
        b.style.display = 'none';
      }
    };

    if (isVendor) {
      applyBadge('rail-btn-vendor', cmsCount, 'shop-rail-badge', wb.cms_hint);
      applyBadge('rail-btn-erp', erpCount, 'shop-rail-badge', wb.erp_hint);
      applyBadge('bottom-btn-manage', totalCount, 'shop-bottom-badge');
      applyBadge('mobile-manage-vendor', cmsCount, 'shop-inline-badge');
      applyBadge('mobile-manage-erp', erpCount, 'shop-inline-badge');
      applyBadge('drawer-btn-vendor', cmsCount, 'shop-inline-badge');
      applyBadge('drawer-btn-erp', erpCount, 'shop-inline-badge');
    } else if (isAdmin) {
      applyBadge('rail-btn-admin', cmsCount, 'shop-rail-badge', wb.cms_hint);
      applyBadge('rail-btn-admin-erp', erpCount, 'shop-rail-badge', wb.erp_hint);
      applyBadge('bottom-btn-manage', totalCount, 'shop-bottom-badge');
      applyBadge('mobile-manage-admin', cmsCount, 'shop-inline-badge');
      applyBadge('mobile-manage-admin-erp', erpCount, 'shop-inline-badge');
      applyBadge('drawer-btn-admin', cmsCount, 'shop-inline-badge');
      applyBadge('drawer-btn-admin-erp', erpCount, 'shop-inline-badge');
    } else {
      ['rail-btn-vendor', 'rail-btn-erp', 'rail-btn-admin', 'rail-btn-admin-erp'].forEach(id => applyBadge(id, 0, 'shop-rail-badge'));
      applyBadge('bottom-btn-manage', 0, 'shop-bottom-badge');
      ['mobile-manage-vendor', 'mobile-manage-erp', 'mobile-manage-admin', 'mobile-manage-admin-erp', 'drawer-btn-vendor', 'drawer-btn-erp', 'drawer-btn-admin', 'drawer-btn-admin-erp'].forEach(id => applyBadge(id, 0, 'shop-inline-badge'));
    }
  },

  toggleMobileManageMenu(e) {
    if (e) e.stopPropagation();
    const popover = document.getElementById('mobile-manage-popover');
    const btn = document.getElementById('bottom-btn-manage');
    if (!popover || !btn) return;
    const isOpen = !popover.hasAttribute('hidden');
    if (isOpen) {
      this.closeMobileManageMenu();
    } else {
      popover.removeAttribute('hidden');
      popover.classList.add('is-open');
      btn.setAttribute('aria-expanded', 'true');
      btn.classList.add('is-popover-open');
    }
  },

  closeMobileManageMenu() {
    const popover = document.getElementById('mobile-manage-popover');
    const btn = document.getElementById('bottom-btn-manage');
    if (popover) {
      popover.classList.remove('is-open');
      popover.setAttribute('hidden', '');
    }
    if (btn) {
      btn.setAttribute('aria-expanded', 'false');
      btn.classList.remove('is-popover-open');
    }
  },

  bindEvents() {
    const handleHistoryNavigation = () => {
      if (!this.isStandalonePage()) {
        this.navigateFromHash();
      }
    };
    window.addEventListener('hashchange', handleHistoryNavigation);
    window.addEventListener('popstate', handleHistoryNavigation);

    // Subtle elevation shadow on floating header when scrolled
    const topHeader = document.querySelector('.shop-top-header');
    if (topHeader) {
      const syncScrollState = () => {
        topHeader.classList.toggle('is-scrolled', (window.scrollY || 0) > 12);
      };
      window.addEventListener('scroll', syncScrollState, { passive: true });
      syncScrollState();
    }

    // Hide floating omnibox automatically when footer enters viewport
    const footerEl = document.querySelector('.shop-clean-footer');
    const floatingOmnibox = document.getElementById('floating-bottom-omnibox-wrap');
    if (footerEl && floatingOmnibox && typeof IntersectionObserver !== 'undefined') {
      const footerObserver = new IntersectionObserver((entries) => {
        const isVisible = entries.some(entry => entry.isIntersecting);
        floatingOmnibox.classList.toggle('is-near-footer', isVisible);
        document.body.classList.toggle('is-near-footer', isVisible);
      }, { threshold: 0.05 });
      footerObserver.observe(footerEl);
    }

    // Network status feedback
    window.addEventListener('offline', () => {
      this.toast('Koneksi internet terputus. Beberapa fitur tidak tersedia sementara.', 'warning');
    });
    window.addEventListener('online', () => {
      this.toast('Koneksi internet kembali tersambung.', 'success');
    });

    // Close modals on Escape key (delegate to closeModal so aria-hidden & focus restore stay synced)
    window.addEventListener('keydown', (e) => {
      if (e.key === 'Escape') {
        if (!this._focusTrapBound) {
          document.querySelectorAll('.modal-backdrop.active').forEach(modal => {
            this.closeModal(modal.id);
          });
        }
        this.closeProfileDropdown();
        this.closeMobileMenu();
        this.closeMobileManageMenu();
      }
    });

    // Close modal when backdrop clicked
    document.querySelectorAll('.modal-backdrop').forEach(modal => {
      modal.addEventListener('click', (e) => {
        if (e.target === modal) {
          this.closeModal(modal.id);
        }
      });
    });

    // Close profile dropdown or mobile bottom drawer when clicking outside
    document.addEventListener('click', (e) => {
      const wrap = document.querySelector('.shop-top-user-wrap');
      if (wrap && !wrap.contains(e.target)) {
        this.closeProfileDropdown();
      }
      const drawer = document.getElementById('nav-mobile-menu-drawer');
      const dockBtn = document.getElementById('btn-toggle-mobile-menu');
      if (drawer && drawer.style.display !== 'none' && !drawer.contains(e.target) && (!dockBtn || !dockBtn.contains(e.target))) {
        this.closeMobileMenu();
      }
      const managePopover = document.getElementById('mobile-manage-popover');
      const manageBtn = document.getElementById('bottom-btn-manage');
      if (managePopover && !managePopover.hasAttribute('hidden') && !managePopover.contains(e.target) && (!manageBtn || !manageBtn.contains(e.target))) {
        this.closeMobileManageMenu();
      }
    });
  },

  renderLoginPromptCard({ title = 'Login Diperlukan', returnHash = 'index.html', ctaText = 'Masuk Sekarang &rarr;' } = {}) {
    const safeReturn = this.sanitizeReturnTo(returnHash, 'index.html');
    return `
      <div class="empty-state empty-state-mascot-card">
        <div class="empty-state-mascot-wrap">
          <img class="empty-state-mascot" src="assets/images/mascot-login-prompt.jpg" alt="Masuk ke Prelovedia">
        </div>
        <h3 class="empty-state-title" style="margin-bottom:18px;">${this.escapeHtml(title)}</h3>
        <a href="login.html?returnTo=${encodeURIComponent(safeReturn)}" class="btn btn-primary" style="padding:10px 26px;">${ctaText}</a>
      </div>
    `;
  },

  toggleProfileDropdown(e) {
    if (e) e.stopPropagation();

    const dropdown = document.getElementById('shop-profile-dropdown');
    if (!dropdown) return;

    const isOpen = dropdown.style.display === 'block' && !dropdown.classList.contains('is-closing');
    if (isOpen) {
      this.closeProfileDropdown();
    } else {
      if (this._profileDropdownTimer) {
        clearTimeout(this._profileDropdownTimer);
        this._profileDropdownTimer = null;
      }
      this.renderProfileDropdown();
      dropdown.classList.remove('is-closing');
      dropdown.style.display = 'block';
      const raf = typeof requestAnimationFrame === 'function' ? requestAnimationFrame : (fn) => setTimeout(fn, 16);
      raf(() => dropdown.classList.add('is-open'));
    }
  },

  closeProfileDropdown() {
    const dropdown = document.getElementById('shop-profile-dropdown');
    if (!dropdown || dropdown.style.display === 'none' || !dropdown.style.display || dropdown.classList.contains('is-closing')) return;

    dropdown.classList.remove('is-open');
    dropdown.classList.add('is-closing');
    if (this._profileDropdownTimer) clearTimeout(this._profileDropdownTimer);
    this._profileDropdownTimer = setTimeout(() => {
      dropdown.style.display = 'none';
      dropdown.classList.remove('is-closing');
      this._profileDropdownTimer = null;
    }, 160);
  },

  renderProfileDropdown() {
    const dropdown = document.getElementById('shop-profile-dropdown');
    if (!dropdown) return;

    if (!this.currentUser) {
      const currentHash = (window.location.hash || '').trim();
      const rawReturnTarget = currentHash ? `index.html${currentHash}` : 'index.html';
      const returnTarget = this.sanitizeReturnTo(rawReturnTarget, 'index.html');
      dropdown.innerHTML = `
        <div class="dropdown-user-header">
          <div class="dropdown-user-avatar" style="background:var(--color-primary-soft, #EFF6FF); color:var(--color-primary, #2563EB);">
            <svg viewBox="0 0 24 24" width="20" height="20" fill="none" stroke="currentColor" stroke-width="2" stroke-linecap="round" stroke-linejoin="round" aria-hidden="true"><path d="M20 21v-2a4 4 0 0 0-4-4H8a4 4 0 0 0-4 4v2"></path><circle cx="12" cy="7" r="4"></circle></svg>
          </div>
          <div class="dropdown-user-meta">
            <div class="dropdown-user-name">Tamu Prelovedia</div>
            <div class="dropdown-user-email">Masuk untuk mulai berbelanja</div>
          </div>
        </div>
        <div style="padding:12px 14px; display:flex; flex-direction:column; gap:8px;">
          <a href="login.html?returnTo=${encodeURIComponent(returnTarget)}" class="btn btn-primary btn-block btn-sm" onclick="App.closeProfileDropdown();">
            Masuk ke Akun &rarr;
          </a>
          <a href="register.html?returnTo=${encodeURIComponent(returnTarget)}" class="btn btn-secondary btn-block btn-sm" onclick="App.closeProfileDropdown();">
            Buat Akun Baru
          </a>
        </div>
        <div class="dropdown-menu-divider" style="margin:0;"></div>
        <div class="dropdown-menu-list">
          <a href="register.html?role=vendor" class="dropdown-menu-item" onclick="App.closeProfileDropdown();">
            <svg viewBox="0 0 24 24" width="15" height="15" fill="none" stroke="currentColor" stroke-width="2" stroke-linecap="round" stroke-linejoin="round" aria-hidden="true"><path d="M3 9l1.6-5h14.8L21 9"></path><path d="M3 9a3 3 0 0 0 6 0 3 3 0 0 0 6 0 3 3 0 0 0 6 0"></path><path d="M5 12v8a1 1 0 0 0 1 1h12a1 1 0 0 0 1-1v-8"></path></svg>
            <span>Buka Toko Preloved</span>
          </a>
          <button type="button" class="dropdown-menu-item" onclick="App.closeProfileDropdown(); App.navigate('checkout');">
            <svg viewBox="0 0 24 24" width="15" height="15" fill="none" stroke="currentColor" stroke-width="2" stroke-linecap="round" stroke-linejoin="round" aria-hidden="true"><circle cx="9" cy="21" r="1"></circle><circle cx="20" cy="21" r="1"></circle><path d="M1 1h4l2.68 13.39a2 2 0 0 0 2 1.61h9.72a2 2 0 0 0 2-1.61L23 6H6"></path></svg>
            <span>Keranjang Belanja</span>
          </button>
          <button type="button" class="dropdown-menu-item" onclick="App.closeProfileDropdown(); App.navigate('favorites');">
            <svg viewBox="0 0 24 24" width="15" height="15" fill="none" stroke="currentColor" stroke-width="2" stroke-linecap="round" stroke-linejoin="round" aria-hidden="true"><path d="M20.84 4.61a5.5 5.5 0 0 0-7.78 0L12 5.67l-1.06-1.06a5.5 5.5 0 0 0-7.78 7.78l1.06 1.06L12 21.23l7.78-7.78 1.06-1.06a5.5 5.5 0 0 0 0-7.78z"></path></svg>
            <span>Barang Favorit</span>
          </button>
          <button type="button" class="dropdown-menu-item" onclick="App.closeProfileDropdown(); App.navigate('orders');">
            <svg viewBox="0 0 24 24" width="15" height="15" fill="none" stroke="currentColor" stroke-width="2" stroke-linecap="round" stroke-linejoin="round" aria-hidden="true"><path d="M6 2L3 6v14a2 2 0 0 0 2 2h14a2 2 0 0 0 2-2V6l-3-4z"></path><line x1="3" y1="6" x2="21" y2="6"></line><path d="M16 10a4 4 0 0 1-8 0"></path></svg>
            <span>Pesanan Saya</span>
          </button>
          <div class="dropdown-menu-divider"></div>
          ${this.renderThemeSwitchRowHtml()}
        </div>
      `;
      return;
    }

    const u = this.currentUser;
    const isVendor = u.role === 'vendor';
    const isAdmin = u.role === 'admin';
    const initials = u.name.split(' ').map(w => w[0]).join('').slice(0, 2).toUpperCase();

    let roleBadgeText = 'Pembeli';
    let roleBadgeClass = 'badge-secondary';
    if (isVendor) {
      roleBadgeText = `Penjual (${u.store_name || 'Toko'})`;
      roleBadgeClass = 'badge-forest';
    } else if (isAdmin) {
      roleBadgeText = 'Admin';
      roleBadgeClass = 'badge-warning';
    }

    dropdown.innerHTML = `
      <div class="dropdown-user-header">
        <div class="dropdown-user-avatar">${this.renderAvatarContent(u.name, u.avatar_url)}</div>
        <div class="dropdown-user-meta">
          <div class="dropdown-user-name">${this.escapeHtml(u.name)}</div>
          <div class="dropdown-user-email">${this.escapeHtml(u.email)}</div>
          <div style="margin-top:4px;"><span class="badge ${roleBadgeClass}" style="font-size:10px;">${this.escapeHtml(roleBadgeText)}</span></div>
        </div>
      </div>

      <div class="dropdown-menu-list">
        ${isVendor ? `
          <a href="vendor.html" class="dropdown-menu-item" onclick="App.closeProfileDropdown();">
            <svg viewBox="0 0 24 24" width="15" height="15" fill="none" stroke="currentColor" stroke-width="2" stroke-linecap="round" stroke-linejoin="round" aria-hidden="true"><path d="M3 9l1.6-5h14.8L21 9"></path><path d="M3 9a3 3 0 0 0 6 0 3 3 0 0 0 6 0 3 3 0 0 0 6 0"></path><path d="M5 12v8a1 1 0 0 0 1 1h12a1 1 0 0 0 1-1v-8"></path></svg>
            <span>Mode CMS Penjual &rarr;</span>
            ${(this.workspaceBadges && this.workspaceBadges.cms_badge > 0) ? `<span class="shop-inline-badge">${this.workspaceBadges.cms_badge}</span>` : ''}
          </a>
          <a href="erp.html" class="dropdown-menu-item" onclick="App.closeProfileDropdown();">
            <svg viewBox="0 0 24 24" width="15" height="15" fill="none" stroke="currentColor" stroke-width="2" stroke-linecap="round" stroke-linejoin="round" aria-hidden="true"><line x1="18" y1="20" x2="18" y2="10"></line><line x1="12" y1="20" x2="12" y2="4"></line><line x1="6" y1="20" x2="6" y2="14"></line></svg>
            <span>Akuntansi UMKM &rarr;</span>
            ${(this.workspaceBadges && this.workspaceBadges.erp_badge > 0) ? `<span class="shop-inline-badge">${this.workspaceBadges.erp_badge}</span>` : ''}
          </a>
          <button type="button" class="dropdown-menu-item" onclick="App.closeProfileDropdown(); if (window.EscrowWallet) EscrowWallet.openModal();">
            <svg viewBox="0 0 24 24" width="15" height="15" fill="none" stroke="currentColor" stroke-width="2" stroke-linecap="round" stroke-linejoin="round" aria-hidden="true"><path d="M21 12V7H5a2 2 0 0 1 0-4h14v4"></path><path d="M3 5v14a2 2 0 0 0 2 2h16v-5"></path><path d="M18 12a2 2 0 0 0 0 4h4v-4Z"></path></svg>
            <span>Dompet &amp; Withdraw &rarr;</span>
          </button>
          <div class="dropdown-menu-divider"></div>
        ` : ''}

        ${isAdmin ? `
          <a href="admin.html" class="dropdown-menu-item" onclick="App.closeProfileDropdown();">
            <svg viewBox="0 0 24 24" width="15" height="15" fill="none" stroke="currentColor" stroke-width="2" stroke-linecap="round" stroke-linejoin="round" aria-hidden="true"><path d="M12 22s8-4 8-10V5l-8-3-8 3v7c0 6 8 10 8 10z"></path></svg>
            <span>CMS Admin Platform &rarr;</span>
            ${(this.workspaceBadges && this.workspaceBadges.cms_badge > 0) ? `<span class="shop-inline-badge">${this.workspaceBadges.cms_badge}</span>` : ''}
          </a>
          <a href="admin-erp.html" class="dropdown-menu-item" onclick="App.closeProfileDropdown();">
            <svg viewBox="0 0 24 24" width="15" height="15" fill="none" stroke="currentColor" stroke-width="2" stroke-linecap="round" stroke-linejoin="round" aria-hidden="true"><line x1="18" y1="20" x2="18" y2="10"></line><line x1="12" y1="20" x2="12" y2="4"></line><line x1="6" y1="20" x2="6" y2="14"></line></svg>
            <span>Mini ERP Admin &rarr;</span>
            ${(this.workspaceBadges && this.workspaceBadges.erp_badge > 0) ? `<span class="shop-inline-badge">${this.workspaceBadges.erp_badge}</span>` : ''}
          </a>
          <div class="dropdown-menu-divider"></div>
        ` : `
          <button type="button" class="dropdown-menu-item" onclick="App.closeProfileDropdown(); App.navigate('orders');">
            <svg viewBox="0 0 24 24" width="15" height="15" fill="none" stroke="currentColor" stroke-width="2" stroke-linecap="round" stroke-linejoin="round" aria-hidden="true"><path d="M6 2L3 6v14a2 2 0 0 0 2 2h14a2 2 0 0 0 2-2V6l-3-4z"></path><line x1="3" y1="6" x2="21" y2="6"></line><path d="M16 10a4 4 0 0 1-8 0"></path></svg>
            <span>Pesanan Saya</span>
          </button>
          <button type="button" class="dropdown-menu-item" onclick="App.closeProfileDropdown(); App.navigate('favorites');">
            <svg viewBox="0 0 24 24" width="15" height="15" fill="none" stroke="currentColor" stroke-width="2" stroke-linecap="round" stroke-linejoin="round" aria-hidden="true"><path d="M20.84 4.61a5.5 5.5 0 0 0-7.78 0L12 5.67l-1.06-1.06a5.5 5.5 0 0 0-7.78 7.78l1.06 1.06L12 21.23l7.78-7.78 1.06-1.06a5.5 5.5 0 0 0 0-7.78z"></path></svg>
            <span>Barang Favorit</span>
          </button>
          ${!isVendor ? `
            <button type="button" class="dropdown-menu-item" onclick="App.closeProfileDropdown(); App.openUserProfile('upgrade-vendor');">
              <svg viewBox="0 0 24 24" width="15" height="15" fill="none" stroke="currentColor" stroke-width="2" stroke-linecap="round" stroke-linejoin="round" aria-hidden="true"><path d="M3 9l1.6-5h14.8L21 9"></path><path d="M3 9a3 3 0 0 0 6 0 3 3 0 0 0 6 0 3 3 0 0 0 6 0"></path><path d="M5 12v8a1 1 0 0 0 1 1h12a1 1 0 0 0 1-1v-8"></path></svg>
              <span>Buka Toko Preloved &rarr;</span>
            </button>
          ` : ''}
          <div class="dropdown-menu-divider"></div>
        `}

        <button type="button" class="dropdown-menu-item" onclick="App.closeProfileDropdown(); App.openUserProfile();">
          <svg viewBox="0 0 24 24" width="15" height="15" fill="none" stroke="currentColor" stroke-width="2" stroke-linecap="round" stroke-linejoin="round" aria-hidden="true"><circle cx="12" cy="12" r="3"></circle><path d="M19.4 15a1.65 1.65 0 0 0 .33 1.82l.06.06a2 2 0 0 1 0 2.83 2 2 0 0 1-2.83 0l-.06-.06a1.65 1.65 0 0 0-1.82-.33 1.65 1.65 0 0 0-1 1.51V21a2 2 0 0 1-4 0v-.09A1.65 1.65 0 0 0 9 19.4a1.65 1.65 0 0 0-1.82.33l-.06.06a2 2 0 0 1-2.83-2.83l.06-.06a1.65 1.65 0 0 0 .33-1.82 1.65 1.65 0 0 0-1.51-1H3a2 2 0 0 1 0-4h.09A1.65 1.65 0 0 0 4.6 9a1.65 1.65 0 0 0-.33-1.82l-.06-.06a2 2 0 0 1 2.83-2.83l.06.06a1.65 1.65 0 0 0 1.82.33H9a1.65 1.65 0 0 0 1-1.51V3a2 2 0 0 1 4 0v.09a1.65 1.65 0 0 0 1 1.51 1.65 1.65 0 0 0 1.82-.33l.06-.06a2 2 0 0 1 2.83 2.83l-.06.06a1.65 1.65 0 0 0-.33 1.82V9a1.65 1.65 0 0 0 1.51 1H21a2 2 0 0 1 0 4h-.09a1.65 1.65 0 0 0-1.51 1z"></path></svg>
          <span>Ubah Profil Akun</span>
        </button>

        ${this.renderThemeSwitchRowHtml()}

        <div class="dropdown-menu-divider"></div>

        <button type="button" class="dropdown-menu-item" style="color:var(--color-danger);" onclick="App.closeProfileDropdown(); App.logout();">
          <svg viewBox="0 0 24 24" width="15" height="15" fill="none" stroke="currentColor" stroke-width="2" stroke-linecap="round" stroke-linejoin="round" aria-hidden="true"><path d="M9 21H5a2 2 0 0 1-2-2V5a2 2 0 0 1 2-2h4"></path><polyline points="16 17 21 12 16 7"></polyline><line x1="21" y1="12" x2="9" y2="12"></line></svg>
          <span>Keluar (Logout)</span>
        </button>
      </div>
    `;
  },

  async resetDemoData() {
    const ok = await this.confirm(
      'Kembalikan seluruh data ke dataset demo terlengkap (14 barang preloved, 3 toko, 6 pesanan dengan seluruh status, & akuntansi seimbang)?',
      'Muat Ulang Data Demo',
      'Muat Ulang',
      'Batal'
    );
    if (ok) {
      this.toast('Reset data demo dinonaktifkan pada mode produksi Supabase.', 'warning');
    }
  },

  openUserProfile(focusSection = '') {
    if (!this.currentUser) {
      window.location.href = 'login.html?returnTo=' + encodeURIComponent('index.html');
      return;
    }
    this.renderUserProfileModal(focusSection);
    this.showModal('modal-user-profile');
    if (focusSection === 'upgrade-vendor') {
      setTimeout(() => {
        const el = document.getElementById('details-upgrade-vendor');
        if (el) el.scrollIntoView({ behavior: 'smooth', block: 'center' });
      }, 120);
    }
  },

  renderUserProfileModal(focusSection = '') {
    const body = document.getElementById('modal-user-profile-body');
    if (!body || !this.currentUser) return;

    this._pendingAvatarDataUrl = null;
    this._removeAvatar = false;

    const u = this.currentUser;
    const isVendor = u.role === 'vendor';
    const isAdmin = u.role === 'admin';
    const hasAvatar = Boolean(this.getSafeAvatarUrl(u.avatar_url));

    let roleBadgeText = 'Pembeli Terdaftar';
    let roleBadgeClass = 'badge-secondary';
    if (isVendor) {
      roleBadgeText = `Penjual (${u.store_name || 'Toko Preloved'})`;
      roleBadgeClass = 'badge-forest';
    } else if (isAdmin) {
      roleBadgeText = 'Administrator Platform';
      roleBadgeClass = 'badge-warning';
    }

    body.innerHTML = `
      <!-- Profile Hero Card & Photo Control -->
      <div class="profile-hero-card">
        <div class="profile-avatar-wrap">
          <div class="profile-avatar-circle" id="profile-avatar-preview">
            ${this.renderAvatarContent(u.name, u.avatar_url)}
          </div>
          <input type="file" id="edit-profile-avatar-file" accept="image/png,image/jpeg,image/webp" hidden onchange="App.handleProfileAvatarSelect(event)">
          <button type="button" class="profile-avatar-cam-btn" title="Ganti foto profil" aria-label="Ganti foto profil" onclick="document.getElementById('edit-profile-avatar-file')?.click()">
            <svg viewBox="0 0 24 24" width="14" height="14" fill="none" stroke="currentColor" stroke-width="2.1" stroke-linecap="round" stroke-linejoin="round" aria-hidden="true"><path d="M23 19a2 2 0 0 1-2 2H3a2 2 0 0 1-2-2V8a2 2 0 0 1 2-2h4l2-3h6l2 3h4a2 2 0 0 1 2 2z"></path><circle cx="12" cy="13" r="4"></circle></svg>
          </button>
        </div>
        <div style="flex:1; min-width:0;">
          <div style="font-size:16px; font-weight:700; color:var(--color-ink, #111827); white-space:nowrap; overflow:hidden; text-overflow:ellipsis;">${this.escapeHtml(u.name)}</div>
          <div style="font-size:12.5px; color:var(--color-muted, #4B5563); white-space:nowrap; overflow:hidden; text-overflow:ellipsis;">${this.escapeHtml(u.email)}</div>
          <div style="margin-top:5px;"><span class="badge ${roleBadgeClass}">${this.escapeHtml(roleBadgeText)}</span></div>
          <div class="profile-avatar-actions">
            <button type="button" class="btn btn-secondary btn-sm" style="min-height:30px; font-size:11.5px; padding:4px 10px;" onclick="document.getElementById('edit-profile-avatar-file')?.click()">
              ${hasAvatar ? 'Ganti Foto Profil' : 'Unggah Foto Profil'}
            </button>
            <button type="button" id="btn-clear-profile-avatar" class="btn btn-secondary btn-sm" style="min-height:30px; font-size:11.5px; padding:4px 10px; color:var(--color-danger); ${hasAvatar ? '' : 'display:none;'}" onclick="App.clearProfileAvatar()">
              Hapus Foto
            </button>
          </div>
          <div id="profile-avatar-status" class="profile-avatar-status">Format JPG, PNG, atau WEBP (maks. 5 MB).</div>
        </div>
      </div>

      <!-- Quick Workspaces Access Hub -->
      <div style="margin-bottom:20px;">
        <div style="font-size:11.5px; font-weight:700; text-transform:uppercase; color:var(--color-muted, #4B5563); letter-spacing:0.04em; margin-bottom:8px;">Akses Ruang Kerja</div>
        <div class="profile-form-grid-2" style="gap:10px;">
          ${isVendor ? `
            <a href="vendor.html" class="btn btn-secondary btn-sm" style="padding:10px; text-align:left; justify-content:space-between; font-size:13px; font-weight:600; border-radius:12px;">
              <span>CMS Penjual &rarr;</span>
              ${(this.workspaceBadges && this.workspaceBadges.cms_badge > 0) ? `<span class="shop-inline-badge">${this.workspaceBadges.cms_badge}</span>` : ''}
            </a>
            <a href="erp.html" class="btn btn-secondary btn-sm" style="padding:10px; text-align:left; justify-content:space-between; font-size:13px; font-weight:600; border-radius:12px;">
              <span>Akuntansi &rarr;</span>
              ${(this.workspaceBadges && this.workspaceBadges.erp_badge > 0) ? `<span class="shop-inline-badge">${this.workspaceBadges.erp_badge}</span>` : ''}
            </a>
            <button type="button" class="btn btn-primary btn-sm" style="grid-column:1 / -1; padding:10px; text-align:left; justify-content:space-between; font-size:13px; font-weight:600; border-radius:12px;" onclick="App.closeModal('modal-user-profile'); if (window.EscrowWallet) EscrowWallet.openModal();">
              <span>Dompet Escrow &amp; Withdraw</span>
              <span>&rarr;</span>
            </button>
          ` : ''}
          ${isAdmin ? `
            <a href="admin.html" class="btn btn-secondary btn-sm" style="padding:10px; text-align:left; justify-content:space-between; font-size:13px; font-weight:600; border-radius:12px;">
              <span>CMS Admin &rarr;</span>
              ${(this.workspaceBadges && this.workspaceBadges.cms_badge > 0) ? `<span class="shop-inline-badge">${this.workspaceBadges.cms_badge}</span>` : ''}
            </a>
            <a href="admin-erp.html" class="btn btn-secondary btn-sm" style="padding:10px; text-align:left; justify-content:space-between; font-size:13px; font-weight:600; border-radius:12px;">
              <span>Mini ERP Admin &rarr;</span>
              ${(this.workspaceBadges && this.workspaceBadges.erp_badge > 0) ? `<span class="shop-inline-badge">${this.workspaceBadges.erp_badge}</span>` : ''}
            </a>
          ` : `
            <button type="button" class="btn btn-secondary btn-sm" style="padding:10px; text-align:left; justify-content:flex-start; font-size:13px; font-weight:600; border-radius:12px;" onclick="App.closeModal('modal-user-profile'); App.navigate('orders');">
              Pesanan Saya &rarr;
            </button>
            <button type="button" class="btn btn-secondary btn-sm" style="padding:10px; text-align:left; justify-content:flex-start; font-size:13px; font-weight:600; border-radius:12px;" onclick="App.closeModal('modal-user-profile'); App.navigate('favorites');">
              Barang Favorit &rarr;
            </button>
          `}
        </div>
      </div>

      <!-- Edit Profile Section -->
      <div style="margin-bottom:16px;">
        <form onsubmit="App.updateProfile(event)">
          <div class="profile-form-card">
            <div class="profile-form-card-title">Data Diri &amp; Alamat</div>
            <div class="form-group" style="margin-bottom:12px;">
              <label class="form-label" for="edit-profile-name" style="font-size:12px;">Nama Lengkap *</label>
              <input type="text" id="edit-profile-name" class="form-control" value="${this.escapeHtml(u.name)}" required style="padding:9px 12px;">
            </div>
            <div class="profile-form-grid-2" style="margin-bottom:12px;">
              <div class="form-group" style="margin-bottom:0;">
                <label class="form-label" for="edit-profile-province" style="font-size:12px;">Provinsi</label>
                <input type="text" id="edit-profile-province" class="form-control" value="${this.escapeHtml(u.province || '')}" placeholder="Contoh: Jawa Barat" style="padding:9px 12px;">
              </div>
              <div class="form-group" style="margin-bottom:0;">
                <label class="form-label" for="edit-profile-city" style="font-size:12px;">Kota / Kabupaten ${isVendor ? '*' : ''}</label>
                <input type="text" id="edit-profile-city" class="form-control" value="${this.escapeHtml(u.city || '')}" placeholder="Contoh: Bandung" ${isVendor ? 'required' : ''} style="padding:9px 12px;">
              </div>
            </div>
            <div class="form-group" style="margin-bottom:12px;">
              <label class="form-label" for="edit-profile-phone" style="font-size:12px;">No. Handphone</label>
              <input type="tel" id="edit-profile-phone" class="form-control" value="${this.escapeHtml(u.phone || '')}" placeholder="081234567890" style="padding:9px 12px;">
            </div>
            <div class="form-group" style="margin-bottom:${isVendor ? '12px' : '0'};">
              <label class="form-label" for="edit-profile-address" style="font-size:12px;">Alamat Pengiriman</label>
              <textarea id="edit-profile-address" class="form-control" rows="2" placeholder="Jalan, RT/RW, Kelurahan, Kecamatan, Kode Pos..." style="padding:9px 12px;">${this.escapeHtml(u.shipping_address || '')}</textarea>
            </div>
            ${isVendor ? `
              <div class="profile-form-grid-2" style="margin-top:12px;">
                <div class="form-group" style="margin-bottom:0;">
                  <label class="form-label" for="edit-profile-store" style="font-size:12px;">Nama Toko</label>
                  <input type="text" id="edit-profile-store" class="form-control" value="${this.escapeHtml(u.store_name || '')}" style="padding:9px 12px;">
                </div>
                <div class="form-group" style="margin-bottom:0;">
                  <label class="form-label" for="edit-profile-wa" style="font-size:12px;">No. WhatsApp Toko</label>
                  <input type="text" id="edit-profile-wa" class="form-control" value="${this.escapeHtml(u.whatsapp_number || '')}" placeholder="628..." style="padding:9px 12px;">
                </div>
              </div>
            ` : ''}
          </div>

          <details id="details-profile-security" class="profile-security-card">
            <summary class="profile-security-summary">
              <div class="profile-security-summary-left">
                <span class="profile-security-icon" aria-hidden="true">
                  <svg viewBox="0 0 24 24" width="16" height="16" fill="none" stroke="currentColor" stroke-width="2" stroke-linecap="round" stroke-linejoin="round"><rect x="3" y="11" width="18" height="11" rx="2" ry="2"></rect><path d="M7 11V7a5 5 0 0 1 10 0v4"></path></svg>
                </span>
                <div style="min-width:0;">
                  <div style="font-size:13px; font-weight:700; color:var(--color-ink, #111827);">Keamanan Akun (Email &amp; Kata Sandi)</div>
                  <div style="font-size:11.5px; color:var(--color-muted, #4B5563); white-space:nowrap; overflow:hidden; text-overflow:ellipsis;">${this.escapeHtml(u.email || '')}</div>
                </div>
              </div>
              <span class="profile-security-pill">Ubah</span>
            </summary>
            <div class="profile-security-body">
              <div class="form-group" style="margin-bottom:12px;">
                <label class="form-label" for="edit-profile-email" style="font-size:12px;">Email *</label>
                <input type="email" id="edit-profile-email" class="form-control" value="${this.escapeHtml(u.email || '')}" required placeholder="nama@gmail.com" style="padding:9px 12px;">
              </div>
              <div class="profile-form-grid-2" style="margin-bottom:12px;">
                <div class="form-group" style="margin-bottom:0;">
                  <label class="form-label" for="edit-profile-current-pwd" style="font-size:12px;">Kata Sandi Saat Ini</label>
                  <input type="password" id="edit-profile-current-pwd" class="form-control" placeholder="Wajib jika ganti email/sandi" autocomplete="current-password" style="padding:9px 12px;">
                </div>
                <div class="form-group" style="margin-bottom:0;">
                  <label class="form-label" for="edit-profile-pwd" style="font-size:12px;">Kata Sandi Baru</label>
                  <input type="password" id="edit-profile-pwd" class="form-control" placeholder="Min. 8 karakter" minlength="8" autocomplete="new-password" style="padding:9px 12px;">
                </div>
              </div>
              <div class="profile-otp-box">
                <div style="display:flex; justify-content:space-between; align-items:center; gap:8px; flex-wrap:wrap; margin-bottom:8px;">
                  <label class="form-label" for="edit-profile-otp" style="font-size:12px; margin:0;">Kode OTP Email (Wajib jika ganti Email / Sandi)</label>
                  <button type="button" id="btn-send-profile-otp" class="btn btn-secondary btn-sm" style="min-height:36px; font-size:12px; padding:4px 10px;" onclick="App.requestProfileOtp()">Kirim Kode OTP</button>
                </div>
                <input type="text" id="edit-profile-otp" class="form-control" inputmode="numeric" maxlength="6" placeholder="Masukkan 6 digit kode OTP" style="padding:8px 12px; letter-spacing:2px;">
                <div id="profile-otp-status" style="font-size:11.5px; color:var(--color-muted, #4B5563); margin-top:6px; line-height:1.4;">
                  Jika mengubah email, OTP dikirim ke email baru. Jika hanya ganti kata sandi, OTP dikirim ke email saat ini.
                </div>
              </div>
            </div>
          </details>

          <button type="submit" id="btn-save-profile" class="btn btn-primary btn-block" style="min-height:42px; font-weight:700;">Simpan Perubahan Profil</button>
        </form>
      </div>

      ${u.role !== 'admin' ? `
        <div style="margin-top:16px; border-top:1px solid var(--color-faint-border, #EBEBEB); padding-top:16px;">
          <div style="display:flex; justify-content:space-between; align-items:center; gap:8px; margin-bottom:8px;">
            <div style="font-size:12px; font-weight:700; text-transform:uppercase; color:var(--color-muted, #4B5563); letter-spacing:0.04em;">Kode Pemulihan Kata Sandi</div>
            <span class="badge ${u.has_recovery_code ? 'badge-success' : 'badge-warning'}">${u.has_recovery_code ? 'Sudah Aktif' : 'Belum Dibuat'}</span>
          </div>
          <p style="font-size:12px; color:var(--color-muted, #4B5563); line-height:1.5; margin:0 0 10px;">
            Simpan kode pemulihan 8 karakter ini sebagai cadangan darurat apabila suatu saat Anda lupa kata sandi.
          </p>
          <div id="profile-recovery-result" style="display:none; padding:10px 12px; margin-bottom:10px; border-radius:10px; background:var(--color-primary-soft, #EFF6FF); border:1px solid var(--color-primary-line, #BFDBFE); color:var(--color-ink, #1E3A8A);">
            <div style="font-size:11.5px; font-weight:600;">Kode Pemulihan Baru (hanya tampil sekali):</div>
            <div style="display:flex; align-items:center; justify-content:space-between; gap:8px; margin-top:4px;">
              <code id="profile-recovery-code-text" style="font-size:16px; font-weight:800; letter-spacing:2px; color:var(--color-primary, #1E3A8A);"></code>
              <button type="button" class="btn btn-secondary btn-sm" style="min-height:36px;" onclick="App.copyTextValue(document.getElementById('profile-recovery-code-text')?.textContent || '', 'Kode Pemulihan disalin.')">Salin Kode</button>
            </div>
          </div>
          <form onsubmit="App.regenerateRecoveryCode(event)" style="display:flex; gap:8px; flex-wrap:wrap;">
            <input type="password" id="regen-recovery-pwd" class="form-control" placeholder="Konfirmasi kata sandi saat ini" autocomplete="current-password" required style="flex:1; min-width:170px; padding:8px 12px;">
            <button type="submit" class="btn btn-secondary btn-sm" style="min-height:40px;">Buat / Perbarui Kode</button>
          </form>
        </div>
      ` : ''}

      ${u.role === 'buyer' ? `
        <details id="details-upgrade-vendor" ${focusSection === 'upgrade-vendor' ? 'open' : ''} style="margin-top:16px; border-top:1px solid var(--color-faint-border, #EBEBEB); padding-top:16px;">
          <summary style="cursor:pointer; font-size:13px; font-weight:700; color:var(--color-primary, #2563EB); user-select:none; display:flex; align-items:center; justify-content:space-between;">
            <span>Buka Toko Preloved (Daftar Jadi Penjual)</span>
            <span class="badge badge-primary" style="font-size:10px;">1 Akun</span>
          </summary>
          <form onsubmit="App.upgradeToVendor(event)" style="margin-top:12px; padding:14px; background:var(--color-primary-soft, #EFF6FF); border:1px solid var(--color-primary-line, #BFDBFE); border-radius:12px;">
            <p style="font-size:12px; color:var(--color-ink, #1E3A8A); line-height:1.5; margin:0 0 12px;">
              Aktifkan fitur toko di akun ini tanpa membuat akun baru. Anda tetap bisa berbelanja di toko lain (kecuali toko sendiri).
            </p>
            <div class="form-group" style="margin-bottom:10px;">
              <label class="form-label" for="upgrade-store-name" style="font-size:12px;">Nama Toko *</label>
              <input type="text" id="upgrade-store-name" class="form-control" placeholder="Contoh: Lemari Kurasi Sinta" minlength="3" required style="padding:8px 12px;">
            </div>
            <div class="form-group" style="margin-bottom:10px;">
              <label class="form-label" for="upgrade-store-wa" style="font-size:12px;">Nomor WhatsApp Toko *</label>
              <input type="tel" id="upgrade-store-wa" class="form-control" value="${this.escapeHtml(u.phone || '')}" placeholder="081234567890" required style="padding:8px 12px;">
            </div>
            <div class="profile-form-grid-2" style="gap:8px; margin-bottom:10px;">
              <div class="form-group" style="margin-bottom:0;">
                <label class="form-label" for="upgrade-store-province" style="font-size:12px;">Provinsi *</label>
                <input type="text" id="upgrade-store-province" class="form-control" value="${this.escapeHtml(u.province || '')}" placeholder="Contoh: Jawa Barat" required style="padding:8px 12px;">
              </div>
              <div class="form-group" style="margin-bottom:0;">
                <label class="form-label" for="upgrade-store-city" style="font-size:12px;">Kota / Kabupaten *</label>
                <input type="text" id="upgrade-store-city" class="form-control" value="${this.escapeHtml(u.city || '')}" placeholder="Contoh: Bandung" required style="padding:8px 12px;">
              </div>
            </div>
            <div class="form-group" style="margin-bottom:12px;">
              <label class="form-label" for="upgrade-store-specialty" style="font-size:12px;">Spesialisasi / Kategori Toko (Opsional)</label>
              <input type="text" id="upgrade-store-specialty" class="form-control" placeholder="Contoh: Fashion Vintage &amp; Tas" style="padding:8px 12px;">
            </div>
            <button type="submit" id="btn-submit-upgrade-vendor" class="btn btn-primary btn-block btn-sm">Buka Toko Sekarang &rarr;</button>
          </form>
        </details>
      ` : ''}

      <!-- Logout Button -->
      <div style="border-top:1px solid var(--color-faint-border, #EBEBEB); margin-top:16px; padding-top:16px;">
        <button type="button" class="btn btn-danger btn-block btn-sm" onclick="App.closeModal('modal-user-profile'); App.logout();">
          Keluar dari Akun (${this.escapeHtml(u.name)})
        </button>
      </div>

      ${u.role !== 'admin' ? `
        <details style="margin-top:16px; border-top:1px solid var(--color-faint-border, #EBEBEB); padding-top:14px;">
          <summary style="cursor:pointer; font-size:12.5px; font-weight:700; color:var(--color-danger, #B91C1C); user-select:none;">Hapus / Nonaktifkan Akun</summary>
          <form onsubmit="App.deleteOwnAccount(event)" style="margin-top:12px; padding:12px; background:var(--color-danger-bg, #FEF2F2); border:1px solid var(--color-border, #FECACA); border-radius:10px;">
            <p style="font-size:12px; color:var(--color-ink, #7F1D1D); line-height:1.5; margin:0 0 10px;">
              Akun akan dinonaktifkan permanen dan sesi login diputus. Akun tidak dapat dihapus jika masih memiliki pesanan aktif yang belum selesai.
            </p>
            <div class="form-group" style="margin-bottom:10px;">
              <label class="form-label" for="delete-account-pwd" style="font-size:12px; color:var(--color-danger, #7F1D1D);">Konfirmasi Kata Sandi *</label>
              <input type="password" id="delete-account-pwd" class="form-control" placeholder="Masukkan kata sandi Anda" autocomplete="current-password" required style="padding:8px 12px;">
            </div>
            <button type="submit" class="btn btn-danger btn-block btn-sm">Nonaktifkan &amp; Hapus Akun Saya</button>
          </form>
        </details>
      ` : ''}
    `;
  },

  async copyTextValue(text, successMsg = 'Teks disalin ke clipboard.') {
    const val = String(text || '').trim();
    if (!val) return;
    try {
      if (navigator.clipboard && navigator.clipboard.writeText) {
        await navigator.clipboard.writeText(val);
        this.toast(successMsg, 'success');
        return;
      }
    } catch (e) {}
    this.toast(`Salin manual kode berikut: ${val}`, 'info');
  },

  async regenerateRecoveryCode(e) {
    e.preventDefault();
    const pwdEl = document.getElementById('regen-recovery-pwd');
    const password = pwdEl ? pwdEl.value : '';
    if (!password) {
      this.toast('Masukkan kata sandi saat ini untuk membuat Kode Pemulihan.', 'warning');
      return;
    }
    try {
      const res = await this.api('api/auth.php?action=regenerate_recovery_code', 'POST', { password });
      if (res && res.user) this.currentUser = res.user;
      if (pwdEl) pwdEl.value = '';
      const box = document.getElementById('profile-recovery-result');
      const codeEl = document.getElementById('profile-recovery-code-text');
      if (box && codeEl && res && res.recovery_code) {
        codeEl.textContent = res.recovery_code;
        box.style.display = 'block';
      }
      this.toast(res.message || 'Kode Pemulihan baru berhasil dibuat.', 'success');
    } catch (err) {
      this.toast(err.message, 'error');
    }
  },

  async upgradeToVendor(e) {
    e.preventDefault();
    const storeName = (document.getElementById('upgrade-store-name')?.value || '').trim();
    const waNumber = (document.getElementById('upgrade-store-wa')?.value || '').trim();
    const province = (document.getElementById('upgrade-store-province')?.value || '').trim();
    const city = (document.getElementById('upgrade-store-city')?.value || '').trim();
    const specialty = (document.getElementById('upgrade-store-specialty')?.value || '').trim();
    const btn = document.getElementById('btn-submit-upgrade-vendor');

    if (storeName.length < 3) {
      this.toast('Nama toko minimal 3 karakter.', 'warning');
      return;
    }
    if (!waNumber || !province || !city) {
      this.toast('Nomor WhatsApp, Provinsi, dan Kota/Kabupaten toko wajib diisi.', 'warning');
      return;
    }

    if (btn) {
      btn.disabled = true;
      btn.textContent = 'Membuka Toko...';
    }
    try {
      const res = await this.api('api/auth.php?action=upgrade_to_vendor', 'POST', {
        store_name: storeName,
        whatsapp_number: waNumber,
        province,
        city,
        specialty
      });
      if (res && res.user) {
        this.currentUser = res.user;
      }
      this.toast(res.message || 'Toko berhasil dibuka!', 'success');
      this.renderHeader();
      this.renderUserProfileModal();
    } catch (err) {
      this.toast(err.message, 'error');
    } finally {
      if (btn) {
        btn.disabled = false;
        btn.textContent = 'Buka Toko Sekarang ->';
      }
    }
  },

  async requestProfileOtp() {
    const emailInput = document.getElementById('edit-profile-email');
    const pwdInput = document.getElementById('edit-profile-pwd');
    const otpInput = document.getElementById('edit-profile-otp');
    const statusEl = document.getElementById('profile-otp-status');
    const btn = document.getElementById('btn-send-profile-otp');

    const newEmail = emailInput ? emailInput.value.trim().toLowerCase() : '';
    const currentEmail = (this.currentUser && this.currentUser.email) ? String(this.currentUser.email).trim().toLowerCase() : '';
    const newPassword = pwdInput && pwdInput.value.trim() ? pwdInput.value.trim() : '';

    if (newEmail === currentEmail && !newPassword) {
      this.toast('Ubah email atau isi kata sandi baru terlebih dahulu sebelum meminta OTP.', 'info');
      return;
    }

    const targetEmail = (newEmail && newEmail !== currentEmail) ? newEmail : currentEmail;
    if (btn) {
      btn.disabled = true;
      btn.textContent = 'Mengirim...';
    }
    try {
      const res = await this.api('api/auth.php?action=request_profile_otp', 'POST', {
        email: targetEmail
      });
      if (statusEl) {
        statusEl.textContent = res.message || `Kode OTP dikirim ke ${targetEmail}.`;
        statusEl.style.color = 'var(--color-primary)';
      }
      this.toast(res.message || `Kode OTP dikirim ke ${targetEmail}.`, 'success');
      if (otpInput) otpInput.focus();
    } catch (err) {
      if (statusEl) {
        statusEl.textContent = err.message;
        statusEl.style.color = 'var(--color-danger)';
      }
      this.toast(err.message, 'error');
    } finally {
      if (btn) {
        btn.disabled = false;
        btn.textContent = 'Kirim Kode OTP';
      }
    }
  },

  async handleProfileAvatarSelect(e) {
    const file = e && e.target && e.target.files ? e.target.files[0] : null;
    if (!file) return;
    if (file.size > 5 * 1024 * 1024) {
      this.toast('Ukuran foto profil maksimal 5 MB.', 'warning');
      e.target.value = '';
      return;
    }
    if (!/^image\/(jpeg|jpg|png|webp)$/i.test(file.type || '')) {
      this.toast('Pilih gambar berformat JPG, PNG, atau WEBP.', 'warning');
      e.target.value = '';
      return;
    }

    try {
      const dataUrl = await new Promise((resolve, reject) => {
        const reader = new FileReader();
        reader.onload = () => {
          const img = new Image();
          img.onload = () => {
            const size = 320;
            const canvas = document.createElement('canvas');
            canvas.width = size;
            canvas.height = size;
            const ctx = canvas.getContext('2d');
            const minDim = Math.min(img.width, img.height);
            const sx = (img.width - minDim) / 2;
            const sy = (img.height - minDim) / 2;
            ctx.drawImage(img, sx, sy, minDim, minDim, 0, 0, size, size);
            resolve(canvas.toDataURL('image/jpeg', 0.88));
          };
          img.onerror = () => reject(new Error('Gagal memproses file gambar.'));
          img.src = String(reader.result || '');
        };
        reader.onerror = () => reject(new Error('Gagal membaca file gambar.'));
        reader.readAsDataURL(file);
      });

      this._pendingAvatarDataUrl = dataUrl;
      this._removeAvatar = false;

      const previewEl = document.getElementById('profile-avatar-preview');
      if (previewEl) {
        previewEl.innerHTML = this.renderAvatarContent(this.currentUser ? this.currentUser.name : 'Profil', dataUrl);
      }
      const clearBtn = document.getElementById('btn-clear-profile-avatar');
      if (clearBtn) clearBtn.style.display = '';
      const statusEl = document.getElementById('profile-avatar-status');
      if (statusEl) {
        statusEl.textContent = 'Foto baru siap disimpan. Klik "Simpan Perubahan Profil".';
        statusEl.style.color = 'var(--color-primary, #2563EB)';
      }
    } catch (err) {
      this.toast(err.message || 'Gagal memproses foto profil.', 'error');
    } finally {
      e.target.value = '';
    }
  },

  clearProfileAvatar() {
    this._pendingAvatarDataUrl = null;
    this._removeAvatar = true;
    const previewEl = document.getElementById('profile-avatar-preview');
    if (previewEl && this.currentUser) {
      previewEl.innerHTML = this.renderAvatarContent(this.currentUser.name, '');
    }
    const clearBtn = document.getElementById('btn-clear-profile-avatar');
    if (clearBtn) clearBtn.style.display = 'none';
    const statusEl = document.getElementById('profile-avatar-status');
    if (statusEl) {
      statusEl.textContent = 'Foto profil akan dihapus saat Anda menyimpan perubahan.';
      statusEl.style.color = 'var(--color-danger, #DC2626)';
    }
  },

  async updateProfile(e) {
    e.preventDefault();
    const nameInput = document.getElementById('edit-profile-name');
    const emailInput = document.getElementById('edit-profile-email');
    const phoneInput = document.getElementById('edit-profile-phone');
    const provinceInput = document.getElementById('edit-profile-province');
    const cityInput = document.getElementById('edit-profile-city');
    const addressInput = document.getElementById('edit-profile-address');
    const storeInput = document.getElementById('edit-profile-store');
    const waInput = document.getElementById('edit-profile-wa');
    const currentPwdInput = document.getElementById('edit-profile-current-pwd');
    const pwdInput = document.getElementById('edit-profile-pwd');
    const otpInput = document.getElementById('edit-profile-otp');
    const securityDetails = document.getElementById('details-profile-security');
    const saveBtn = document.getElementById('btn-save-profile');

    const newEmail = emailInput ? emailInput.value.trim().toLowerCase() : '';
    const currentEmail = (this.currentUser && this.currentUser.email) ? String(this.currentUser.email).trim().toLowerCase() : '';
    const currentPassword = currentPwdInput ? currentPwdInput.value : '';
    const newPassword = pwdInput && pwdInput.value.trim() ? pwdInput.value.trim() : '';
    const otpCode = otpInput ? otpInput.value.trim() : '';

    if (newPassword && newPassword.length < 8) {
      this.toast('Kata sandi baru minimal 8 karakter.', 'warning');
      if (securityDetails) securityDetails.open = true;
      if (pwdInput) pwdInput.focus();
      return;
    }

    if ((newEmail && newEmail !== currentEmail) || newPassword) {
      if (securityDetails) securityDetails.open = true;
      if (!currentPassword) {
        this.toast('Masukkan kata sandi saat ini untuk mengubah email atau kata sandi.', 'warning');
        if (currentPwdInput) currentPwdInput.focus();
        return;
      }
      if (!/^[0-9]{6}$/.test(otpCode)) {
        this.toast('Klik "Kirim Kode OTP" dan masukkan kode OTP 6 digit dari email untuk mengubah email atau kata sandi.', 'warning');
        if (otpInput) otpInput.focus();
        return;
      }
    }

    const payload = {
      name: nameInput ? nameInput.value.trim() : '',
      email: newEmail || undefined,
      phone: phoneInput ? phoneInput.value.trim() : undefined,
      province: (provinceInput && provinceInput.value.trim()) ? provinceInput.value.trim() : undefined,
      city: cityInput ? cityInput.value.trim() : undefined,
      shipping_address: addressInput ? addressInput.value.trim() : undefined,
      store_name: storeInput ? storeInput.value.trim() : undefined,
      whatsapp_number: waInput ? waInput.value.trim() : undefined,
      current_password: currentPassword || undefined,
      password: newPassword || undefined,
      otp_code: otpCode || undefined
    };

    if (this._pendingAvatarDataUrl) {
      payload.avatar_url = this._pendingAvatarDataUrl;
    } else if (this._removeAvatar) {
      payload.avatar_url = '';
    }

    if (saveBtn) {
      saveBtn.disabled = true;
      saveBtn.textContent = 'Menyimpan...';
    }

    try {
      const res = await this.api('api/auth.php?action=update_profile', 'POST', payload);
      this.currentUser = res.user;
      this._pendingAvatarDataUrl = null;
      this._removeAvatar = false;
      this.toast('Profil berhasil diperbarui.', 'success');
      this.closeModal('modal-user-profile');
      this.renderHeader();
      this.renderProfileDropdown();
    } catch (err) {
      this.toast(err.message, 'error');
    } finally {
      if (saveBtn) {
        saveBtn.disabled = false;
        saveBtn.textContent = 'Simpan Perubahan Profil';
      }
    }
  },

  async deleteOwnAccount(e) {
    e.preventDefault();
    const pwdInput = document.getElementById('delete-account-pwd');
    const password = pwdInput ? pwdInput.value : '';
    if (!password) {
      this.toast('Masukkan kata sandi untuk konfirmasi penghapusan akun.', 'warning');
      return;
    }
    const ok = await this.confirm(
      'Yakin ingin menghapus akun Anda secara permanen? Tindakan ini tidak dapat dibatalkan.',
      'Hapus Akun Permanen',
      'Hapus Akun',
      'Batal'
    );
    if (!ok) {
      return;
    }

    try {
      const res = await this.api('api/auth.php?action=delete_account', 'POST', { password });
      this.currentUser = null;
      this.cart = [];
      this.updateCartBadge();
      this.closeModal('modal-user-profile');
      this.renderHeader();
      this.toast(res.message || 'Akun berhasil dihapus.', 'info');
      if (this.isStandalonePage()) {
        window.location.href = 'index.html#catalog';
      } else {
        this.navigate('catalog');
      }
    } catch (err) {
      this.toast(err.message, 'error');
    }
  },

  PROOF_FILE_ACCEPT: 'image/jpeg,image/png,image/webp,image/gif,image/bmp,image/avif,.jpg,.jpeg,.jfif,.png,.webp,.gif,.bmp,.avif,.pdf,application/pdf',

  detectDataUrlMagicMime(dataUrl) {
    const m = String(dataUrl || '').match(/^data:[^;]*;base64,([A-Za-z0-9+/=\s]+)$/i);
    if (!m) return null;
    try {
      const clean = m[1].replace(/\s+/g, '');
      const sampleLen = Math.min(clean.length, 64) & ~3;
      if (sampleLen < 4) return null;
      const bin = atob(clean.slice(0, sampleLen));
      const bytes = new Uint8Array(bin.length);
      for (let i = 0; i < bin.length; i++) bytes[i] = bin.charCodeAt(i);
      if (bytes.length >= 3 && bytes[0] === 0xff && bytes[1] === 0xd8 && bytes[2] === 0xff) return 'image/jpeg';
      if (
        bytes.length >= 8 &&
        bytes[0] === 0x89 && bytes[1] === 0x50 && bytes[2] === 0x4e && bytes[3] === 0x47 &&
        bytes[4] === 0x0d && bytes[5] === 0x0a && bytes[6] === 0x1a && bytes[7] === 0x0a
      ) return 'image/png';
      if (bytes.length >= 6) {
        const gifHdr = String.fromCharCode(bytes[0], bytes[1], bytes[2], bytes[3], bytes[4], bytes[5]);
        if (gifHdr === 'GIF87a' || gifHdr === 'GIF89a') return 'image/gif';
      }
      if (bytes.length >= 12) {
        const riff = String.fromCharCode(bytes[0], bytes[1], bytes[2], bytes[3]);
        const webp = String.fromCharCode(bytes[8], bytes[9], bytes[10], bytes[11]);
        if (riff === 'RIFF' && webp === 'WEBP') return 'image/webp';
      }
      if (bytes.length >= 2 && bytes[0] === 0x42 && bytes[1] === 0x4d) return 'image/bmp';
      if (bytes.length >= 12) {
        const box = String.fromCharCode(bytes[4], bytes[5], bytes[6], bytes[7]);
        if (box === 'ftyp') {
          const brands = String.fromCharCode(...bytes.slice(8, Math.min(bytes.length, 32)));
          if (brands.includes('avif') || brands.includes('avis')) return 'image/avif';
        }
      }
      if (bytes.length >= 5) {
        let off = (bytes[0] === 0xef && bytes[1] === 0xbb && bytes[2] === 0xbf) ? 3 : 0;
        while (off < Math.min(bytes.length, 16) && (bytes[off] === 0x20 || bytes[off] === 0x09 || bytes[off] === 0x0a || bytes[off] === 0x0d)) off++;
        if (bytes.length - off >= 5) {
          const pdfHdr = String.fromCharCode(bytes[off], bytes[off + 1], bytes[off + 2], bytes[off + 3], bytes[off + 4]);
          if (pdfHdr === '%PDF-') return 'application/pdf';
        }
      }
      return null;
    } catch {
      return null;
    }
  },

  rewriteDataUrlMime(dataUrl, realMime) {
    const val = String(dataUrl || '');
    if (!realMime) return val;
    return val.replace(/^data:[^;]*;base64,/i, `data:${realMime};base64,`);
  },

  /**
   * Read an uploaded image file and resize/compress on Canvas into a DataURL
   * so uploaded CMS assets fit safely inside localStorage quotas.
   */
  compressImageFile(file, options = {}) {
    const maxWidth = options.maxWidth || 1200;
    const maxHeight = options.maxHeight || 1200;
    const quality = options.quality || 0.84;
    const mimeType = options.mimeType || 'image/jpeg';
    const maxSizeBytes = options.maxSizeBytes || (10 * 1024 * 1024);
    const nativeKeepMimes = new Set([
      'image/jpeg',
      'image/png',
      'image/webp',
      'image/gif',
      ...(Array.isArray(options.allowPassThroughFormats) ? options.allowPassThroughFormats : [])
    ]);

    return new Promise((resolve, reject) => {
      if (!file) {
        reject(new Error('File foto tidak ditemukan.'));
        return;
      }
      const isImageType = Boolean(file.type && /^image\/(jpeg|jpg|png|webp|gif|bmp|avif|heic|heif)$/i.test(file.type));
      const isImageExt = /\.(jpe?g|jfif|png|webp|gif|bmp|avif|heic|heif)$/i.test(file.name || '');
      if (!isImageType && !isImageExt) {
        reject(new Error('Format file harus berupa gambar (JPG, PNG, WEBP, GIF, BMP, atau AVIF).'));
        return;
      }
      if (file.size > maxSizeBytes) {
        reject(new Error('Ukuran file terlalu besar (maksimal 10 MB).'));
        return;
      }

      const reader = new FileReader();
      reader.onerror = () => reject(new Error('Gagal membaca file gambar.'));
      reader.onload = (ev) => {
        const rawDataUrl = ev.target && ev.target.result ? String(ev.target.result) : '';
        if (!rawDataUrl) {
          reject(new Error('File gambar kosong atau rusak.'));
          return;
        }
        const detectedMime = this.detectDataUrlMagicMime(rawDataUrl);
        if (options.keepOriginalBelowBytes && file.size <= options.keepOriginalBelowBytes && detectedMime && nativeKeepMimes.has(detectedMime)) {
          resolve(this.rewriteDataUrlMime(rawDataUrl, detectedMime));
          return;
        }

        const img = new Image();
        img.onload = () => {
          try {
            let width = img.naturalWidth || img.width || maxWidth;
            let height = img.naturalHeight || img.height || maxHeight;

            if (width > maxWidth || height > maxHeight) {
              const ratio = Math.min(maxWidth / width, maxHeight / height);
              width = Math.max(1, Math.round(width * ratio));
              height = Math.max(1, Math.round(height * ratio));
            }

            const canvas = document.createElement('canvas');
            canvas.width = width;
            canvas.height = height;
            const ctx = canvas.getContext('2d');
            if (!ctx) {
              if (detectedMime && nativeKeepMimes.has(detectedMime)) {
                resolve(this.rewriteDataUrlMime(rawDataUrl, detectedMime));
                return;
              }
              reject(new Error('Browser gagal memproses kanvas gambar.'));
              return;
            }
            if (mimeType === 'image/jpeg') {
              ctx.fillStyle = '#FFFFFF';
              ctx.fillRect(0, 0, width, height);
            }
            ctx.drawImage(img, 0, 0, width, height);
            resolve(canvas.toDataURL(mimeType, quality));
          } catch (canvasErr) {
            if (detectedMime && nativeKeepMimes.has(detectedMime)) {
              resolve(this.rewriteDataUrlMime(rawDataUrl, detectedMime));
            } else {
              reject(new Error('Format gambar tidak dapat dikonversi oleh browser.'));
            }
          }
        };
        img.onerror = () => {
          if (detectedMime && nativeKeepMimes.has(detectedMime) && file.size <= 5 * 1024 * 1024) {
            resolve(this.rewriteDataUrlMime(rawDataUrl, detectedMime));
            return;
          }
          reject(new Error('Format gambar tidak dapat dibaca browser. Gunakan JPG, PNG, WEBP, GIF, BMP, AVIF, atau PDF.'));
        };
        img.src = rawDataUrl;
      };
      reader.readAsDataURL(file);
    });
  },

  prepareProofFile(file, options = {}) {
    return new Promise((resolve, reject) => {
      if (!file) {
        reject(new Error('File bukti tidak ditemukan.'));
        return;
      }
      const isPdf = file.type === 'application/pdf' || /\.pdf$/i.test(file.name || '');
      if (isPdf) {
        const maxPdfBytes = options.maxPdfBytes || (5 * 1024 * 1024);
        if (file.size > maxPdfBytes) {
          reject(new Error('Ukuran dokumen PDF maksimal 5 MB.'));
          return;
        }
        const reader = new FileReader();
        reader.onerror = () => reject(new Error('Gagal membaca dokumen PDF.'));
        reader.onload = (ev) => {
          const rawDataUrl = ev.target && ev.target.result ? String(ev.target.result) : '';
          if (this.detectDataUrlMagicMime(rawDataUrl) !== 'application/pdf') {
            reject(new Error('File PDF tidak valid atau rusak.'));
            return;
          }
          resolve(this.rewriteDataUrlMime(rawDataUrl, 'application/pdf'));
        };
        reader.readAsDataURL(file);
        return;
      }

      const isImage = Boolean(
        (file.type && file.type.startsWith('image/')) ||
        /\.(jpe?g|jfif|png|webp|gif|bmp|avif|heic|heif)$/i.test(file.name || '')
      );
      if (!isImage) {
        reject(new Error('Format file bukti tidak didukung. Gunakan foto (JPG, PNG, WEBP, GIF, BMP, AVIF) atau dokumen PDF (maks. 5 MB).'));
        return;
      }

      this.compressImageFile(file, {
        keepOriginalBelowBytes: 1.2 * 1024 * 1024,
        maxWidth: 1200,
        maxHeight: 1600,
        quality: 0.88,
        allowPassThroughFormats: ['image/bmp', 'image/avif'],
        ...options
      }).then(resolve).catch(reject);
    });
  },

  LOGIN_MASCOT_IMAGES: [
    'assets/images/login-mascot-1.jpg',
    'assets/images/login-mascot-2.jpg',
    'assets/images/login-mascot-3.jpg'
  ],

  /**
   * Cycles cleanly through the 3 Prelovedia mascot illustrations on every visit
   * to a login view unless an Admin explicitly uploaded a custom photo.
   */
  getNextLoginShowcaseImage(configuredImage) {
    const imgs = this.LOGIN_MASCOT_IMAGES;
    if (configuredImage && configuredImage !== 'mascot:rotate' && !configuredImage.includes('photo-1526170375885-4d8ecf77b99f')) {
      return configuredImage;
    }
    let nextIdx = 0;
    try {
      const prev = parseInt(localStorage.getItem('prelovedia_login_mascot_idx') || '-1', 10);
      nextIdx = Number.isFinite(prev) ? ((prev + 1) % imgs.length) : 0;
      localStorage.setItem('prelovedia_login_mascot_idx', String(nextIdx));
    } catch (e) {
      nextIdx = Math.floor(Math.random() * imgs.length);
    }
    return imgs[nextIdx];
  },

  renderLoginView(returnTo = 'catalog') {
    const container = document.getElementById('login-view-container');
    if (!container) return;

    if (this.currentUser) {
      this.navigate(returnTo || 'catalog');
      return;
    }

    const titleText = (returnTo === 'checkout') ? 'Masuk untuk lihat keranjang Anda' : 'Masuk ke akun Prelovedia';
    const configuredShowcase = 'mascot:rotate';
    const showcaseSrc = this.getNextLoginShowcaseImage(configuredShowcase);

    container.innerHTML = `
      <div class="login-split-layout">
        <!-- Left Side: Editorial Preloved Showcase (Clean Half Page, no floating overlay icon) -->
        <div class="login-left-showcase">
          <img class="login-showcase-img" src="${this.escapeHtml(showcaseSrc)}" alt="Prelovedia Mascot Showcase">
        </div>

        <!-- Right Side: Clean Centered Sign In Form -->
        <div class="login-right-pane">
          <div class="login-glyph-mark" style="flex-direction:column; gap:6px;">
            <img src="assets/images/favicon.svg" alt="Prelovedia" width="56" height="56">
            <span style="font-family:var(--font-display); font-size:26px; font-weight:800; letter-spacing:-0.03em; line-height:1; color:var(--color-ink-brand, #1E3A8A); text-transform:lowercase;">prelove<span style="color:#FACC15;">d</span><span style="position:relative; display:inline-block;">&#305;<span aria-hidden="true" style="position:absolute; top:1px; left:50%; transform:translateX(-50%); width:5.5px; height:5.5px; border-radius:50%; background:#FACC15;"></span></span>a</span>
          </div>

          <h1 class="login-view-title">${titleText}</h1>
          <div class="login-view-subtitle">
            Atau <a href="register.html?returnTo=${encodeURIComponent(returnTo ? `index.html#${returnTo}` : 'index.html')}">buat akun baru</a>
          </div>

          <form style="width:100%;" data-return-to="${this.escapeHtml(/^[a-z0-9_-]+$/i.test(String(returnTo || '')) ? returnTo : 'catalog')}" onsubmit="App.handleInlineLogin(event, this.dataset.returnTo)">
            <input type="email" id="inline-login-email" class="login-pill-input" placeholder="Masukkan email Anda" required autocomplete="email">
            <input type="password" id="inline-login-password" class="login-pill-input" placeholder="Masukkan kata sandi" required autocomplete="current-password">
            <button type="submit" class="login-pill-submit">Lanjutkan &rarr;</button>
          </form>

          <div class="login-terms-note">
            Dengan melanjutkan, Anda menyetujui <a href="legal.html#ketentuan">Ketentuan Layanan</a> dan <a href="legal.html#privasi">Kebijakan Privasi</a> Prelovedia.
          </div>
        </div>
      </div>
    `;
  },

  getTheme() {
    try {
      return localStorage.getItem(this.THEME_STORAGE_KEY) === 'dark' ? 'dark' : 'light';
    } catch (e) {
      return 'light';
    }
  },

  applyTheme(theme) {
    const resolved = theme === 'dark' ? 'dark' : 'light';
    if (typeof document !== 'undefined' && document.documentElement) {
      document.documentElement.setAttribute('data-theme', resolved);
    }
    this.syncThemeToggleUI(resolved);
    return resolved;
  },

  toggleTheme() {
    const next = this.getTheme() === 'dark' ? 'light' : 'dark';
    try {
      localStorage.setItem(this.THEME_STORAGE_KEY, next);
    } catch (e) {}
    this.applyTheme(next);
    const dropdown = document.getElementById('shop-profile-dropdown');
    if (dropdown && dropdown.style.display === 'block') {
      this.renderProfileDropdown();
    }
  },

  getThemeKnobSvg(isDark) {
    if (isDark) {
      return '<svg viewBox="0 0 24 24" width="13" height="13" fill="currentColor" aria-hidden="true"><path d="M20.354 15.354A9 9 0 0 1 8.646 3.646 9.003 9.003 0 0 0 12 21a9.003 9.003 0 0 0 8.354-5.646z"></path></svg>';
    }
    return '<svg viewBox="0 0 24 24" width="13" height="13" fill="currentColor" stroke="currentColor" stroke-width="2" stroke-linecap="round" aria-hidden="true"><circle cx="12" cy="12" r="4.2"></circle><line x1="12" y1="2.2" x2="12" y2="4.4"></line><line x1="12" y1="19.6" x2="12" y2="21.8"></line><line x1="4.9" y1="4.9" x2="6.5" y2="6.5"></line><line x1="17.5" y1="17.5" x2="19.1" y2="19.1"></line><line x1="2.2" y1="12" x2="4.4" y2="12"></line><line x1="19.6" y1="12" x2="21.8" y2="12"></line><line x1="4.9" y1="19.1" x2="6.5" y2="17.5"></line><line x1="17.5" y1="6.5" x2="19.1" y2="4.9"></line></svg>';
  },

  syncThemeTrackEl(track, isDark) {
    if (!track) return;
    track.classList.toggle('is-dark', isDark);
    let knob = track.querySelector('.theme-pill-knob');
    if (!knob) {
      knob = document.createElement('span');
      knob.className = 'theme-pill-knob';
      knob.setAttribute('aria-hidden', 'true');
      track.appendChild(knob);
    }
    knob.innerHTML = this.getThemeKnobSvg(isDark);
  },

  syncThemeToggleUI(theme = this.getTheme()) {
    const isDark = theme === 'dark';
    const activeModeLabel = isDark ? 'Gelap' : 'Terang';
    document.querySelectorAll('.theme-switch-btn').forEach(btn => {
      btn.setAttribute('aria-pressed', String(isDark));
      const iconEl = btn.querySelector('.theme-switch-icon');
      if (iconEl) iconEl.innerHTML = '';
      const labelEl = btn.querySelector('.theme-switch-label');
      if (labelEl) labelEl.textContent = activeModeLabel;
      let track = btn.querySelector('.theme-pill-track');
      if (!track) {
        track = document.createElement('span');
        track.className = 'theme-pill-track';
        track.setAttribute('aria-hidden', 'true');
        btn.appendChild(track);
      }
      this.syncThemeTrackEl(track, isDark);
    });
    document.querySelectorAll('.theme-drawer-switch, .theme-dropdown-row').forEach(btn => {
      btn.setAttribute('aria-checked', String(isDark));
      this.syncThemeTrackEl(btn.querySelector('.theme-pill-track'), isDark);
      const labelWrap = btn.querySelector('span');
      if (labelWrap) {
        const svgEl = labelWrap.querySelector('svg');
        if (svgEl) svgEl.remove();
        const textSpan = labelWrap.querySelector('span');
        if (textSpan) {
          textSpan.textContent = activeModeLabel;
        } else if (!labelWrap.classList.contains('theme-pill-track')) {
          labelWrap.textContent = activeModeLabel;
        }
      }
    });
  },

  renderThemeSwitchRowHtml() {
    const isDark = this.getTheme() === 'dark';
    const label = isDark ? 'Gelap' : 'Terang';
    return `
      <button type="button" class="theme-dropdown-row" role="switch" aria-checked="${isDark}" onclick="App.toggleTheme()">
        <span>${label}</span>
        <span class="theme-pill-track ${isDark ? 'is-dark' : ''}" aria-hidden="true">
          <span class="theme-pill-knob">${this.getThemeKnobSvg(isDark)}</span>
        </span>
      </button>
    `;
  },

  async handleInlineLogin(e, returnTo = 'catalog') {
    e.preventDefault();
    const email = document.getElementById('inline-login-email').value;
    const pwd = document.getElementById('inline-login-password').value;
    await this.login(email, pwd);
    if (this.currentUser) {
      this.navigate(returnTo || 'catalog');
    }
  }
};

window.App = App;
App.applyTheme(App.getTheme());
