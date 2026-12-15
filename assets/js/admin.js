/**
 * Marketplace Operational Admin Script
 * Platform Metrics, Vendor Management, Commission Settings
 */

const Admin = {
  activeTab: 'overview',
  _data: null,
  orderFilterStart: '',
  orderFilterEnd: '',
  orderFilterVendorId: 'all',
  orderFilterStatus: 'all',
  orderFilterSearch: '',
  _websiteSubTab: 'banners',
  _bannerFilter: 'all',
  _reviewFilter: 'all',
  userSearchQuery: '',
  userRoleFilter: 'all',

  formatOrderStatusLabel(st) {
    const map = {
      menunggu_pembayaran: 'Menunggu Pembayaran',
      menunggu_konfirmasi: 'Menunggu Konfirmasi',
      diproses: 'Diproses',
      dikirim: 'Dikirim',
      mengajukan_retur: 'Mengajukan Retur',
      retur: 'Retur',
      selesai: 'Selesai',
      dibatalkan: 'Dibatalkan'
    };
    return map[st] || String(st || '-').replace(/_/g, ' ');
  },

  formatEscrowStatusLabel(o) {
    const needsApprove = o && (o.payment_status === 'menunggu_verifikasi' || o.escrow_status === 'waiting_approval');
    const needsRefund = o && o.escrow_status === 'held' && (o.order_status === 'dibatalkan' || o.order_status === 'retur');
    if (needsRefund) return 'Menunggu Refund';
    if (needsApprove) return 'Menunggu Verifikasi';
    const map = {
      held: 'Ditahan Escrow',
      released: 'Cair ke Vendor',
      refunded: 'Sudah Direfund',
      unpaid: 'Belum Bayar'
    };
    return map[o ? o.escrow_status : ''] || 'Belum Bayar';
  },

  formatProofStatusLabel(st) {
    const map = {
      menunggu_verifikasi: 'Menunggu Verifikasi',
      diterima: 'Diterima',
      ditolak: 'Ditolak'
    };
    return map[st] || String(st || '-').replace(/_/g, ' ');
  },

  formatOutboxTypeLabel(t) {
    const map = {
      register_otp: 'OTP Pendaftaran',
      forgot_otp: 'OTP Lupa Sandi',
      profile_otp: 'OTP Keamanan Profil',
      order_receipt: 'Bukti Transaksi',
      payment_proof_admin: 'Notif Bukti Bayar',
      order_created: 'Pesanan Baru',
      order_cancelled: 'Pesanan Batal',
      order_cancelled_buyer: 'Pembatalan Pembeli',
      payment_approved_buyer: 'Pembayaran Disetujui',
      warn_accounting: 'Peringatan Akuntansi'
    };
    return map[t] || String(t || '-').replace(/_/g, ' ');
  },

  formatOutboxStatusLabel(st) {
    const map = { queued: 'Antre', sent: 'Terkirim', failed: 'Gagal' };
    return map[st] || String(st || 'Antre');
  },

  formatVendorStatusLabel(st) {
    const map = { aktif: 'Aktif', cuti: 'Cuti', tutup: 'Tutup', ditangguhkan: 'Ditangguhkan' };
    return map[st] || String(st || '-').replace(/_/g, ' ');
  },

  getDefaultSitePages() {
    return {
      announcement: {
        enabled: false,
        text: 'Gratis Ongkir Kurasi Mingguan & Perlindungan Rekening Escrow Aman',
        action: 'deals'
      },
      home: {
        show_quick_cats: true,
        show_hero: true,
        show_trending_stores: true,
        show_featured_products: true,
        trending_title: 'Toko Populer',
        featured_title: 'Produk Unggulan',
        catalog_title: 'Semua Pilihan Kurasi',
        quick_buttons: null
      },
      explore: {
        page_title: 'Jelajahi',
        show_editorial: true,
        show_categories: true,
        show_stores: true,
        categories_title: 'Telusuri Kategori',
        stores_title: 'Toko Pilihan'
      },
      deals: {
        section_title: 'Promo Kurasi Eksklusif',
        stock_badge: 'Stok Terbatas (1-3 Unit)'
      },
      footer: {
        brand_desc: 'Marketplace barang preloved UMKM terkurasi dengan kondisi transparan dan transaksi aman.',
        copyright_text: '© 2026 Prelovedia. Marketplace Preloved Terkurasi.'
      }
    };
  },

  buildTargetActionOptions(selectedVal = '', options = {}) {
    const { includeNone = false, includeAllCat = false, bareCategoryValues = false, includeQuickTargets = false } = options;
    const rawCats = (this._data && Array.isArray(this._data.categories) && this._data.categories.length > 0)
      ? this._data.categories
          .filter(c => c && c.name && c.is_active !== false)
          .sort((a, b) => (Number(a.sort_order) || 0) - (Number(b.sort_order) || 0))
          .map(c => c.name)
      : ['Pakaian', 'Tas & Aksesori', 'Elektronik & Gadget', 'Sepatu', 'Hobi & Koleksi'];
    const vendors = (this._data && Array.isArray(this._data.vendors))
      ? this._data.vendors.filter(v => v.status === 'aktif')
      : [];

    const opts = [];
    if (includeNone) {
      opts.push({ value: '', label: 'Tanpa Tautan (Info Saja)' });
    }
    if (includeQuickTargets) {
      opts.push({ value: 'explore', label: 'Jelajahi Semua Produk' });
      opts.push({ value: 'deals', label: 'Halaman Promo (Deals)' });
      opts.push({ value: 'filter:like_new', label: 'Filter: Kondisi Seperti Baru' });
    }
    if (includeAllCat) {
      opts.push({ value: 'Semua', label: 'Semua Kategori (Jelajahi)' });
    }
    rawCats.forEach(c => {
      const val = bareCategoryValues ? c : `category:${c}`;
      opts.push({ value: val, label: `Kategori: ${c}` });
    });
    if (!includeQuickTargets) {
      opts.push({ value: 'deals', label: 'Halaman Promo (Deals)' });
      if (!bareCategoryValues) {
        opts.push({ value: 'explore', label: 'Halaman Jelajahi' });
        opts.push({ value: 'catalog', label: 'Beranda Katalog' });
      }
    }
    vendors.forEach(v => {
      opts.push({ value: `store:${v.id}`, label: `${includeQuickTargets ? 'Toko' : 'Halaman Toko'}: ${v.store_name}` });
    });
    if (includeQuickTargets) {
      opts.push({ value: 'search:', label: 'Pencarian Kata Kunci...' });
      opts.push({ value: 'favorites', label: 'Halaman Favorit' });
      opts.push({ value: 'catalog', label: 'Katalog Beranda' });
    }

    const rawCur = String(selectedVal || '');
    const cur = (includeQuickTargets && rawCur.startsWith('search:')) ? 'search:' : rawCur;
    if (cur && !opts.some(o => o.value === cur)) {
      opts.push({ value: cur, label: `Kustom: ${cur}` });
    }

    return opts.map(o => `<option value="${App.escapeHtml(o.value)}" ${o.value === cur ? 'selected' : ''}>${App.escapeHtml(o.label)}</option>`).join('');
  },

  getDefaultQuickButtonsFromCategories() {
    const rawCats = (this._data && Array.isArray(this._data.categories) && this._data.categories.length > 0)
      ? this._data.categories
          .filter(c => c && c.name && c.is_active !== false && c.show_quick_bar !== false)
          .sort((a, b) => (Number(a.sort_order) || 0) - (Number(b.sort_order) || 0))
      : [
          { name: 'Pakaian', short_label: 'Pakaian' },
          { name: 'Sepatu', short_label: 'Sepatu' },
          { name: 'Tas & Aksesori', short_label: 'Tas' },
          { name: 'Elektronik & Gadget', short_label: 'Elektronik' }
        ];
    return [
      { label: 'Jelajahi Semua', action: 'explore', is_primary: true },
      ...rawCats.map(c => ({
        label: c.short_label || c.label || c.name,
        action: `category:${c.name}`,
        is_primary: false
      })),
      { label: 'Promo', action: 'deals', is_primary: false }
    ];
  },

  getEffectiveHomeQuickButtons() {
    const saved = this._data?.sitePages?.home?.quick_buttons;
    if (Array.isArray(saved)) {
      return saved;
    }
    return this.getDefaultQuickButtonsFromCategories();
  },

  renderQuickButtonRowHtml(btn = {}) {
    const label = String(btn.label || '');
    const actionVal = String(btn.action || 'explore');
    const isSearch = actionVal.startsWith('search:');
    const searchKw = isSearch ? actionVal.slice(7) : '';
    const isPrimary = Boolean(btn.is_primary);
    return `
      <div class="cms-qb-row" data-qb-row style="display:flex; flex-wrap:wrap; align-items:center; gap:8px; padding:10px 12px; background:var(--color-canvas-subtle, #F8FAFC); border:1px solid var(--color-border, #E2E8F0); border-radius:10px;">
        <div style="display:inline-flex; gap:6px; flex-shrink:0;">
          <button type="button" class="btn btn-secondary btn-sm" style="min-width:44px; min-height:44px; padding:6px 10px;" onclick="Admin.moveQuickButtonRow(this, -1)" title="Geser naik" aria-label="Geser naik">&uarr;</button>
          <button type="button" class="btn btn-secondary btn-sm" style="min-width:44px; min-height:44px; padding:6px 10px;" onclick="Admin.moveQuickButtonRow(this, 1)" title="Geser turun" aria-label="Geser turun">&darr;</button>
        </div>
        <div style="flex:1 1 160px; min-width:140px;">
          <input type="text" class="form-control cms-qb-label" maxlength="40" value="${App.escapeHtml(label)}" placeholder="Teks tombol, mis: Tas Kulit" required oninput="Admin.markQuickButtonsCustom()">
        </div>
        <div style="flex:1.2 1 200px; min-width:165px;">
          <select class="form-control cms-qb-action" onchange="Admin.onQuickButtonActionChange(this); Admin.markQuickButtonsCustom();">
            ${this.buildTargetActionOptions(isSearch ? 'search:' : actionVal, { includeQuickTargets: true })}
          </select>
        </div>
        <div class="cms-qb-search-wrap" style="flex:1 1 160px; min-width:140px; display:${isSearch ? 'block' : 'none'};">
          <input type="text" class="form-control cms-qb-search-kw" maxlength="60" value="${App.escapeHtml(searchKw)}" placeholder="Kata kunci, mis: vintage" oninput="Admin.markQuickButtonsCustom()">
        </div>
        <label style="display:inline-flex; align-items:center; gap:6px; min-height:44px; font-size:12.5px; font-weight:600; color:var(--color-ink); cursor:pointer; padding:4px 8px; margin:0; white-space:nowrap;">
          <input type="checkbox" class="cms-qb-primary" ${isPrimary ? 'checked' : ''} onchange="Admin.markQuickButtonsCustom()">
          <span>Sorotan Biru</span>
        </label>
        <button type="button" class="btn btn-danger btn-sm" style="min-width:44px; min-height:44px; padding:6px 10px;" onclick="Admin.removeQuickButtonRow(this)" title="Hapus tombol" aria-label="Hapus tombol">&times;</button>
      </div>
    `;
  },

  switchWebsiteSubTab(subTab) {
    this._websiteSubTab = subTab || 'banners';
    this.renderWorkbenchTab('website');
  },

  setBannerFilter(filterVal) {
    this._bannerFilter = filterVal || 'all';
    this.renderWorkbenchTab('website');
  },

  isWorkbenchMode() {
    return Boolean(document.getElementById('admin-main-content'));
  },

  async init() {
    if (this.isWorkbenchMode()) {
      return this.initWorkbench();
    }
    if (!App.currentUser || App.currentUser.role !== 'admin') {
      App.toast('Akses ditolak. Halaman ini khusus untuk administrator operasional.', 'error');
      App.navigate('catalog');
      return;
    }

    await this.loadDashboard();
  },

  async initWorkbench() {
    const gate = document.getElementById('admin-auth-gate');
    const main = document.getElementById('admin-main-content');
    if (!App.currentUser || App.currentUser.role !== 'admin') {
      if (gate) gate.style.display = 'flex';
      if (main) main.style.display = 'none';
      return;
    }
    if (gate) gate.style.display = 'none';
    if (main) main.style.display = 'flex';

    const userEl = document.getElementById('admin-sidebar-user-name');
    if (userEl) userEl.textContent = App.currentUser.name || 'Administrator';

    await this.loadWorkbenchData();
    this.switchTab(this.activeTab || 'overview');
  },

  toggleDrawer() {
    const layout = document.getElementById('admin-main-content');
    const sidebar = document.getElementById('workbench-sidebar');
    const backdrop = document.getElementById('workbench-backdrop');
    const toggleBtn = document.getElementById('btn-toggle-drawer');
    if (!sidebar) return;
    if (window.innerWidth > 900 && layout) {
      const collapsed = layout.classList.toggle('sidebar-collapsed');
      if (toggleBtn) toggleBtn.setAttribute('aria-expanded', collapsed ? 'false' : 'true');
      return;
    }
    const isOpen = sidebar.classList.toggle('drawer-open');
    if (backdrop) backdrop.classList.toggle('open', isOpen);
    if (toggleBtn) toggleBtn.setAttribute('aria-expanded', isOpen ? 'true' : 'false');
  },

  closeDrawer() {
    const layout = document.getElementById('admin-main-content');
    const sidebar = document.getElementById('workbench-sidebar');
    const backdrop = document.getElementById('workbench-backdrop');
    const toggleBtn = document.getElementById('btn-toggle-drawer');
    if (window.innerWidth > 900 && layout) {
      layout.classList.add('sidebar-collapsed');
      if (toggleBtn) toggleBtn.setAttribute('aria-expanded', 'false');
      return;
    }
    if (sidebar) sidebar.classList.remove('drawer-open');
    if (backdrop) backdrop.classList.remove('open');
    if (toggleBtn) toggleBtn.setAttribute('aria-expanded', 'false');
  },

  switchTab(tabName) {
    this.activeTab = tabName;
    if (window.innerWidth <= 900) this.closeDrawer();

    document.querySelectorAll('.workbench-nav-link[data-tab], .workbench-bottom-tab[data-tab]').forEach(btn => {
      btn.classList.toggle('active', btn.dataset.tab === tabName);
    });
    document.querySelectorAll('.erp-tab-pane').forEach(p => {
      p.style.display = 'none';
    });
    const activePane = document.getElementById(`admin-pane-${tabName}`);
    if (activePane) activePane.style.display = 'block';

    const titles = {
      overview: 'Ringkasan Platform',
      orders: 'Cek Transaksi & Escrow',
      withdrawals: 'Withdraw Vendor',
      website: 'Pengaturan Website & Escrow',
      users: 'Toko & Akun Pengguna'
    };
    const titleEl = document.getElementById('admin-current-title');
    if (titleEl) titleEl.textContent = titles[tabName] || 'CMS Admin';

    this.renderWorkbenchTab(tabName);
  },

  async loadWorkbenchData() {
    const activePane = document.getElementById(`admin-pane-${this.activeTab || 'overview'}`);
    if (activePane && !this._data) {
      activePane.innerHTML = '<div style="text-align:center; padding:32px;">Memuat data CMS Admin...</div>';
    }
    try {
      const [ovRes, venRes, usrRes, banRes, expBanRes, pagesRes, catRes, revRes, ordRes, escSetRes, escOrdRes, escWdRes, emailSetRes] = await Promise.all([
        App.api('api/admin.php?action=overview'),
        App.api('api/admin.php?action=vendors'),
        App.api('api/admin.php?action=users'),
        App.api('api/banners.php?action=list'),
        App.api('api/banners.php?action=list_explore').catch(() => null),
        App.api('api/banners.php?action=get_pages').catch(() => null),
        App.api('api/banners.php?action=list_categories').catch(() => null),
        App.api('api/reviews.php?action=admin_list').catch(() => null),
        App.api('api/orders.php?action=list&limit=200'),
        App.api('api/escrow.php?action=get_platform_settings').catch(() => null),
        App.api('api/escrow.php?action=admin_list_orders').catch(() => null),
        App.api('api/escrow.php?action=admin_list_withdrawals').catch(() => null),
        App.api('api/admin.php?action=get_email_settings').catch(() => null)
      ]);
      const kpi = ovRes.kpi || {};
      const defaultExploreBanners = [
        { slot: 1, badge: 'Pilihan Kurator', title: 'Gaya Kasual Vintage Pilihan', subtitle: 'Kurasi jaket denim & kemeja linen terawat.', image_url: 'assets/images/denim-jacket.svg', target_category: 'Pakaian' },
        { slot: 2, badge: 'Pilihan Kurator', title: 'Kamera & Audio Analog Klasik', subtitle: 'Kamera Canonet QL17 & Walkman klasik.', image_url: 'assets/images/canon-camera.svg', target_category: 'Elektronik & Gadget' },
        { slot: 3, badge: 'Sorotan Koleksi', title: 'Kulit Patina & Jam Mekanik', subtitle: 'Tas kulit asli & jam tangan Seiko otomatis.', image_url: 'assets/images/vintage-watch.svg', target_category: 'Tas & Aksesori' }
      ];
      const exploreBanners = (expBanRes && expBanRes.success && Array.isArray(expBanRes.cards) && expBanRes.cards.length > 0)
        ? expBanRes.cards
        : defaultExploreBanners;
      const escrowOrders = (escOrdRes && escOrdRes.success && Array.isArray(escOrdRes.orders)) ? escOrdRes.orders : [];
      const baseOrders = ordRes.orders || [];
      const escrowMap = new Map(escrowOrders.map(e => [Number(e.id), e]));
      const mergedOrders = baseOrders.map(o => {
        const eo = escrowMap.get(Number(o.id));
        return eo ? { ...o, ...eo } : o;
      });
      escrowOrders.forEach(eo => {
        if (!mergedOrders.some(o => Number(o.id) === Number(eo.id))) {
          mergedOrders.push(eo);
        }
      });

      this._trendingMode = kpi.trending_stores_mode || 'random';
      this._trendingLimit = parseInt(kpi.trending_stores_limit, 10) || 4;
      const defaultPages = this.getDefaultSitePages();
      const rawPages = (pagesRes && pagesRes.success && pagesRes.pages) ? pagesRes.pages : {};
      const sitePages = {
        announcement: { ...defaultPages.announcement, ...(rawPages.announcement || {}) },
        home: { ...defaultPages.home, ...(rawPages.home || {}) },
        explore: { ...defaultPages.explore, ...(rawPages.explore || {}) },
        deals: { ...defaultPages.deals, ...(rawPages.deals || {}) },
        footer: { ...defaultPages.footer, ...(rawPages.footer || {}) }
      };
      this._data = {
        kpi,
        vendors: venRes.vendors || [],
        users: usrRes.users || [],
        banners: banRes.banners || [],
        exploreBanners,
        sitePages,
        categories: (catRes && catRes.success && Array.isArray(catRes.categories)) ? catRes.categories : [],
        reviews: (revRes && revRes.success && Array.isArray(revRes.reviews)) ? revRes.reviews : [],
        orders: mergedOrders,
        escrowOrders,
        escrowSettings: (escSetRes && escSetRes.settings) ? escSetRes.settings : {},
        withdrawals: (escWdRes && escWdRes.success && Array.isArray(escWdRes.withdrawals)) ? escWdRes.withdrawals : [],
        emailSettings: (emailSetRes && emailSetRes.success) ? emailSetRes : null
      };

      const pendingApprovals = mergedOrders.filter(o => o.payment_status === 'menunggu_verifikasi').length;
      const pendingRefunds = mergedOrders.filter(o => o.escrow_status === 'held' && (o.order_status === 'dibatalkan' || o.order_status === 'retur')).length;
      const ordBadgeEl = document.getElementById('admin-nav-orders-badge');
      if (ordBadgeEl) {
        const totalOrdAct = pendingApprovals + pendingRefunds;
        ordBadgeEl.textContent = String(totalOrdAct);
        ordBadgeEl.style.display = totalOrdAct > 0 ? 'inline-flex' : 'none';
      }
      const pendingWd = this._data.withdrawals.filter(w => w.status === 'pending').length;
      const wdBadgeEl = document.getElementById('admin-nav-wd-badge');
      if (wdBadgeEl) {
        wdBadgeEl.textContent = String(pendingWd);
        wdBadgeEl.style.display = pendingWd > 0 ? 'inline-flex' : 'none';
      }

      this.renderWorkbenchTab(this.activeTab || 'overview');
    } catch (err) {
      if (activePane) {
        activePane.innerHTML = `<div style="color:var(--color-danger); padding:24px;">Gagal memuat data admin: ${App.escapeHtml(err.message)}</div>`;
      }
    }
  },

  renderWorkbenchTab(tabName) {
    if (!this._data) return;
    const { kpi, vendors, users, banners, orders, withdrawals = [], escrowSettings = {} } = this._data;
    const shippedOrders = orders.filter(o => o.order_status === 'dikirim');
    const waitingApprovalOrders = orders.filter(o => o.payment_status === 'menunggu_verifikasi');
    const pendingRefundOrders = orders.filter(o => o.escrow_status === 'held' && (o.order_status === 'dibatalkan' || o.order_status === 'retur'));
    const pendingWithdrawals = withdrawals.filter(w => w.status === 'pending');

    if (tabName === 'overview') {
      const pane = document.getElementById('admin-pane-overview');
      if (!pane) return;
      pane.innerHTML = `
        <div style="display:flex; justify-content:space-between; align-items:center; flex-wrap:wrap; gap:12px; margin-bottom:20px;">
          <div>
            <h2 style="font-size:20px; font-weight:700; color:var(--color-ink); margin:0;">Ringkasan Platform Prelovedia</h2>
            <div style="font-size:13px; color:var(--color-muted);">Pantau metrik utama marketplace, antrean verifikasi Escrow, refund, withdraw vendor, dan pengiriman aktif.</div>
          </div>
          <div style="display:flex; gap:8px; flex-wrap:wrap;">
            <button type="button" class="btn btn-secondary btn-sm" onclick="Admin.downloadDatabaseBackup()">Backup JSON</button>
          </div>
        </div>

        ${(waitingApprovalOrders.length > 0 || pendingRefundOrders.length > 0 || pendingWithdrawals.length > 0) ? `
          <div class="input-row input-row-3" style="margin-bottom:20px;">
            <div class="card" style="border-color:${waitingApprovalOrders.length > 0 ? 'var(--color-warning)' : 'var(--color-border)'};">
              <div class="card-body" style="padding:14px; display:flex; justify-content:space-between; align-items:center; gap:10px;">
                <div>
                  <div style="font-size:11px; font-weight:700; color:var(--color-muted); text-transform:uppercase;">Perlu Approve Bayar</div>
                  <div style="font-size:20px; font-weight:800; color:var(--color-warning);">${waitingApprovalOrders.length} Order</div>
                </div>
                <button type="button" class="btn btn-primary btn-sm" onclick="Admin.orderFilterStatus='menunggu_approval'; Admin.switchTab('orders');">Periksa</button>
              </div>
            </div>
            <div class="card" style="border-color:${pendingRefundOrders.length > 0 ? 'var(--color-danger)' : 'var(--color-border)'};">
              <div class="card-body" style="padding:14px; display:flex; justify-content:space-between; align-items:center; gap:10px;">
                <div>
                  <div style="font-size:11px; font-weight:700; color:var(--color-muted); text-transform:uppercase;">Menunggu Refund</div>
                  <div style="font-size:20px; font-weight:800; color:var(--color-danger);">${pendingRefundOrders.length} Order</div>
                </div>
                <button type="button" class="btn btn-secondary btn-sm" onclick="Admin.orderFilterStatus='menunggu_refund'; Admin.switchTab('orders');">Periksa</button>
              </div>
            </div>
            <div class="card" style="border-color:${pendingWithdrawals.length > 0 ? 'var(--color-primary)' : 'var(--color-border)'};">
              <div class="card-body" style="padding:14px; display:flex; justify-content:space-between; align-items:center; gap:10px;">
                <div>
                  <div style="font-size:11px; font-weight:700; color:var(--color-muted); text-transform:uppercase;">Antrean Withdraw</div>
                  <div style="font-size:20px; font-weight:800; color:var(--color-primary);">${pendingWithdrawals.length} Ajuan</div>
                </div>
                <button type="button" class="btn btn-primary btn-sm" onclick="Admin.switchTab('withdrawals');">Proses</button>
              </div>
            </div>
          </div>
        ` : ''}

        <div class="kpi-grid" style="margin-bottom:24px;">
          <div class="kpi-card">
            <div class="kpi-label">Total Pembeli</div>
            <div class="kpi-value">${kpi.total_buyers || 0}</div>
          </div>
          <div class="kpi-card">
            <div class="kpi-label">Toko Aktif</div>
            <div class="kpi-value">${kpi.total_vendors || 0}</div>
          </div>
          <div class="kpi-card">
            <div class="kpi-label">Produk Aktif</div>
            <div class="kpi-value">${kpi.active_products || 0}</div>
          </div>
          <div class="kpi-card">
            <div class="kpi-label">Total Transaksi</div>
            <div class="kpi-value">${kpi.total_orders || 0}</div>
          </div>
          <div class="kpi-card">
            <div class="kpi-label">Total GMV</div>
            <div class="kpi-value" style="font-size:20px; color:var(--color-forest);">${App.formatRupiah(kpi.total_gmv || 0)}</div>
          </div>
          <div class="kpi-card">
            <div class="kpi-label">Komisi Platform (Tiered / ${kpi.commission_rate ?? 5}%)</div>
            <div class="kpi-value" style="font-size:20px; color:var(--color-clay);">${App.formatRupiah(kpi.total_commission || 0)}</div>
          </div>
        </div>

        <div class="card">
          <div class="card-header" style="display:flex; justify-content:space-between; align-items:center; flex-wrap:wrap; gap:8px;">
            <div>
              <h3 class="card-title">Pengawasan Pengiriman &amp; Penyelesaian Pesanan (Cadangan Admin)</h3>
              <div style="font-size:12px; color:var(--color-muted); margin-top:2px;">Jika pembeli lupa konfirmasi selesai padahal resi sudah Delivered, Admin dapat menyelesaikan pesanan di sini.</div>
            </div>
            <span class="badge ${shippedOrders.length > 0 ? 'badge-warning' : 'badge-success'}">${shippedOrders.length} Sedang Dikirim</span>
          </div>
          <div class="card-body" style="padding:0; overflow-x:auto;">
            ${shippedOrders.length === 0 ? `
              <div style="padding:20px; text-align:center; font-size:13px; color:var(--color-muted);">Tidak ada pesanan yang sedang dikirim saat ini.</div>
            ` : `
              <div class="desktop-table-view">
                <table class="table" style="margin:0;">
                  <thead>
                    <tr><th>No. Pesanan</th><th>Pembeli &amp; Toko</th><th>Ekspedisi &amp; Resi</th><th>Waktu Kirim</th><th class="number-cell">Total</th><th style="text-align:right;">Aksi</th></tr>
                  </thead>
                  <tbody>
                    ${shippedOrders.map(o => `
                      <tr>
                        <td><strong>#${App.escapeHtml(o.order_number)}</strong></td>
                        <td><div>${App.escapeHtml(o.buyer_name || '-')}</div><div style="font-size:11px; color:var(--color-muted);">Toko: ${App.escapeHtml(o.store_name || '-')}</div></td>
                        <td><div><strong>${App.escapeHtml(o.courier_name || '-')}</strong></div><div style="font-size:11px; color:var(--color-muted);">Resi: ${App.escapeHtml(o.tracking_number || '-')}</div></td>
                        <td style="font-size:12px;">${App.formatDateTime(o.shipped_at || o.created_at)}</td>
                        <td class="number-cell"><strong>${App.formatRupiah(o.total)}</strong></td>
                        <td style="text-align:right;">
                          <button type="button" class="btn btn-primary btn-sm" data-order-number="${App.escapeHtml(o.order_number)}" onclick="Admin.completeDeliveredOrder(${o.id}, this.dataset.orderNumber)">Selesaikan (Delivered)</button>
                        </td>
                      </tr>
                    `).join('')}
                  </tbody>
                </table>
              </div>
              <div class="mobile-cards-view" style="padding:12px;">
                ${shippedOrders.map(o => `
                  <div class="mobile-data-card">
                    <div class="mobile-data-card-header">
                      <div>
                        <div class="mobile-data-card-title">#${App.escapeHtml(o.order_number)}</div>
                        <div class="mobile-data-card-meta">${App.escapeHtml(o.buyer_name || '-')} &bull; ${App.escapeHtml(o.store_name || '-')}</div>
                      </div>
                      <strong>${App.formatRupiah(o.total)}</strong>
                    </div>
                    <div class="mobile-data-card-body">
                      <div class="mobile-data-card-row">
                        <span style="color:var(--color-muted);">Ekspedisi</span>
                        <strong>${App.escapeHtml(o.courier_name || '-')} (${App.escapeHtml(o.tracking_number || '-')})</strong>
                      </div>
                      <div class="mobile-data-card-row">
                        <span style="color:var(--color-muted);">Waktu Kirim</span>
                        <span>${App.formatDateTime(o.shipped_at || o.created_at)}</span>
                      </div>
                    </div>
                    <div class="mobile-data-card-actions">
                      <button type="button" class="btn btn-primary btn-sm" data-order-number="${App.escapeHtml(o.order_number)}" onclick="Admin.completeDeliveredOrder(${o.id}, this.dataset.orderNumber)">Selesaikan (Delivered)</button>
                    </div>
                  </div>
                `).join('')}
              </div>
            `}
          </div>
        </div>
      `;
      return;
    }

    if (tabName === 'orders') {
      this.renderOrdersTab();
      return;
    }

    if (tabName === 'withdrawals') {
      this.renderWithdrawalsTab();
      return;
    }

    if (tabName === 'website') {
      const pane = document.getElementById('admin-pane-website');
      if (!pane) return;
      const esc = escrowSettings || {};
      const subTab = this._websiteSubTab || 'banners';
      const bannerFilter = this._bannerFilter || 'all';
      const filteredBanners = bannerFilter === 'all'
        ? banners
        : banners.filter(b => (b.placement || 'home') === bannerFilter);
      const expCards = Array.isArray(this._data.exploreBanners) ? this._data.exploreBanners : [];
      const pagesCfg = this._data.sitePages || this.getDefaultSitePages();
      const ann = pagesCfg.announcement || {};
      const homePg = pagesCfg.home || {};
      const expPg = pagesCfg.explore || {};
      const dealsPg = pagesCfg.deals || {};
      const footPg = pagesCfg.footer || {};

      const bannersSectionHtml = `
        <div class="card" style="margin-bottom:24px;">
          <div class="card-header" style="display:flex; justify-content:space-between; align-items:center; flex-wrap:wrap; gap:12px;">
            <div>
              <h3 class="card-title">Banner Promosi Beranda &amp; Deals</h3>
              <div style="font-size:12px; color:var(--color-muted);">Kelola foto banner, target halaman/kategori/toko, dan penempatan Beranda atau Deals.</div>
            </div>
            <div style="display:flex; align-items:center; gap:8px; flex-wrap:wrap;">
              <div class="cms-filter-pills" role="group" aria-label="Filter penempatan banner">
                <button type="button" class="cms-filter-pill ${bannerFilter === 'all' ? 'active' : ''}" onclick="Admin.setBannerFilter('all')">Semua (${banners.length})</button>
                <button type="button" class="cms-filter-pill ${bannerFilter === 'home' ? 'active' : ''}" onclick="Admin.setBannerFilter('home')">Beranda (${banners.filter(b => (b.placement || 'home') === 'home').length})</button>
                <button type="button" class="cms-filter-pill ${bannerFilter === 'deals' ? 'active' : ''}" onclick="Admin.setBannerFilter('deals')">Deals (${banners.filter(b => b.placement === 'deals').length})</button>
              </div>
              <button type="button" class="btn btn-primary btn-sm" onclick="Admin.showBannerForm()">+ Tambah Banner</button>
            </div>
          </div>
          <div class="card-body" style="padding:0; overflow-x:auto;">
            <div class="desktop-table-view">
              <table class="table" style="margin:0;">
                <thead><tr><th>Banner</th><th>Penempatan</th><th>Target</th><th>Status</th><th style="text-align:right;">Aksi</th></tr></thead>
                <tbody>
                  ${filteredBanners.length > 0 ? filteredBanners.map(b => `
                    <tr>
                      <td>
                        <div style="display:flex; align-items:center; gap:10px;">
                          <img src="${App.escapeHtml(b.image_url)}" alt="${App.escapeHtml(b.title)}" style="width:68px; height:40px; object-fit:cover; border-radius:6px;">
                          <div><strong>${App.escapeHtml(b.title)}</strong><div style="font-size:11px; color:var(--color-muted);">${App.escapeHtml(b.subtitle || '-')}</div></div>
                        </div>
                      </td>
                      <td><span class="badge badge-secondary">${b.placement === 'deals' ? 'Deals' : 'Beranda'}</span></td>
                      <td style="font-size:12px; color:var(--color-muted);">${App.escapeHtml(b.target_action || '-')}</td>
                      <td><span class="badge ${b.is_active ? 'badge-success' : 'badge-danger'}">${b.is_active ? 'Aktif' : 'Nonaktif'}</span></td>
                      <td style="text-align:right; white-space:nowrap;">
                        <button type="button" class="btn btn-secondary btn-sm" onclick="Admin.editBanner(${b.id})">Edit / Ganti Foto</button>
                        <button type="button" class="btn btn-secondary btn-sm" onclick="Admin.toggleBanner(${b.id})">${b.is_active ? 'Nonaktifkan' : 'Aktifkan'}</button>
                        <button type="button" class="btn btn-danger btn-sm" onclick="Admin.deleteBanner(${b.id})">Hapus</button>
                      </td>
                    </tr>
                  `).join('') : `<tr><td colspan="5" style="text-align:center; padding:24px; color:var(--color-muted);">Belum ada banner di filter ini.</td></tr>`}
                </tbody>
              </table>
            </div>
            <div class="mobile-cards-view" style="padding:12px;">
              ${filteredBanners.map(b => `
                <div class="mobile-data-card">
                  <div class="mobile-data-card-header">
                    <div style="display:flex; align-items:center; gap:10px; min-width:0;">
                      <img src="${App.escapeHtml(b.image_url)}" alt="${App.escapeHtml(b.title)}" style="width:56px; height:36px; object-fit:cover; border-radius:6px; flex-shrink:0;">
                      <div style="min-width:0;">
                        <div class="mobile-data-card-title">${App.escapeHtml(b.title)}</div>
                        <div class="mobile-data-card-meta">${App.escapeHtml(b.subtitle || '-')}</div>
                      </div>
                    </div>
                    <span class="badge ${b.is_active ? 'badge-success' : 'badge-danger'}">${b.is_active ? 'Aktif' : 'Nonaktif'}</span>
                  </div>
                  <div class="mobile-data-card-body">
                    <div class="mobile-data-card-row">
                      <span style="color:var(--color-muted);">Penempatan</span>
                      <span class="badge badge-secondary">${b.placement === 'deals' ? 'Deals' : 'Beranda'}</span>
                    </div>
                  </div>
                  <div class="mobile-data-card-actions">
                    <button type="button" class="btn btn-secondary btn-sm" onclick="Admin.editBanner(${b.id})">Edit</button>
                    <button type="button" class="btn btn-secondary btn-sm" onclick="Admin.toggleBanner(${b.id})">${b.is_active ? 'Nonaktifkan' : 'Aktifkan'}</button>
                    <button type="button" class="btn btn-danger btn-sm" onclick="Admin.deleteBanner(${b.id})">Hapus</button>
                  </div>
                </div>
              `).join('')}
            </div>
          </div>
          <div id="admin-banner-form-wrap" style="display:none; padding:20px; border-top:1px solid var(--color-border); background:var(--color-paper);">
            <h4 id="ban-form-title" style="font-size:15px; font-weight:700; margin:0 0 12px;">Tambah Banner Baru</h4>
            <form onsubmit="Admin.saveBanner(event)">
              <input type="hidden" id="ban-id" value="">
              <div class="input-row input-row-2" style="margin-bottom:12px;">
                <div class="form-group"><label class="form-label" for="ban-title">Judul *</label><input type="text" id="ban-title" class="form-control" required></div>
                <div class="form-group"><label class="form-label" for="ban-sub">Subjudul</label><input type="text" id="ban-sub" class="form-control"></div>
              </div>
              <div class="input-row input-row-3" style="margin-bottom:12px;">
                <div class="form-group"><label class="form-label" for="ban-cta">Teks Tombol</label><input type="text" id="ban-cta" class="form-control" value="Jelajahi Sekarang"></div>
                <div class="form-group">
                  <label class="form-label" for="ban-placement">Penempatan</label>
                  <select id="ban-placement" class="form-control"><option value="home">Beranda</option><option value="deals">Deals</option></select>
                </div>
                <div class="form-group">
                  <label class="form-label" for="ban-target">Target Aksi</label>
                  <select id="ban-target" class="form-control">
                    ${this.buildTargetActionOptions('category:Pakaian')}
                  </select>
                </div>
              </div>
              <div class="form-group" style="margin-bottom:12px;">
                <input type="hidden" id="ban-img-data" value="">
                <input type="file" id="ban-img-file" accept="image/*" style="display:none;" onchange="Admin.handleBannerImageUpload(this)">
                <div style="display:flex; gap:12px; align-items:flex-start; flex-wrap:wrap;">
                  <img id="ban-img-preview" src="" alt="" style="display:none; width:140px; height:76px; object-fit:cover; border-radius:8px; border:1px solid var(--color-border);">
                  <span id="ban-img-placeholder" style="display:none;"></span>
                  <div style="flex:1; min-width:220px;">
                    <div style="display:flex; gap:8px; align-items:center; flex-wrap:wrap; margin-bottom:8px;">
                      <button type="button" class="btn btn-secondary btn-sm" onclick="document.getElementById('ban-img-file')?.click()">Upload Foto Banner</button>
                      <span id="ban-img-file-name" style="font-size:12px; color:var(--color-muted);">Belum ada foto dipilih</span>
                    </div>
                    <input type="text" id="ban-img-url" class="form-control" placeholder="Atau tempel URL foto (https://... atau assets/images/...)" oninput="Admin.setBannerImageUrl(this.value)">
                  </div>
                </div>
              </div>
              <div style="display:flex; gap:8px;">
                <button type="submit" class="btn btn-primary btn-sm">Simpan Banner</button>
                <button type="button" class="btn btn-secondary btn-sm" onclick="Admin.hideBannerForm()">Batal</button>
              </div>
            </form>
          </div>
        </div>

        <div class="card" style="margin-bottom:24px;">
          <div class="card-header" style="display:flex; justify-content:space-between; align-items:center; flex-wrap:wrap; gap:12px;">
            <div>
              <h3 class="card-title">Kartu Editorial Halaman Jelajahi (${expCards.length}/6 Kartu)</h3>
              <div style="font-size:12px; color:var(--color-muted);">Atur jumlah kartu (1-6), urutan tampil, foto (upload atau URL), judul, subjudul, dan tujuan klik di <strong>Jelajahi (#explore)</strong>.</div>
            </div>
            ${expCards.length < 6 ? `<button type="button" class="btn btn-secondary btn-sm" onclick="Admin.addExploreBannerCard()">+ Tambah Kartu</button>` : ''}
          </div>
          <div class="card-body">
            <form onsubmit="Admin.saveExploreBanners(event)">
              <div style="display:grid; grid-template-columns:repeat(auto-fit, minmax(260px, 1fr)); gap:16px; margin-bottom:16px;">
                ${expCards.map((card, idx) => `
                  <div style="padding:14px; border-radius:12px; border:1px solid var(--color-border); background:var(--color-paper); display:flex; flex-direction:column; gap:10px;">
                    <div style="display:flex; justify-content:space-between; align-items:center; gap:6px; flex-wrap:wrap;">
                      <strong style="font-size:13px; color:var(--color-ink);">Kartu Editorial #${idx + 1}</strong>
                      <div style="display:flex; align-items:center; gap:4px;">
                        ${idx > 0 ? `<button type="button" class="btn btn-secondary btn-sm" style="font-size:11px; padding:3px 7px;" onclick="Admin.moveExploreBannerCard(${idx}, -1)" title="Geser ke kiri" aria-label="Geser kartu ${idx + 1} ke kiri">&larr;</button>` : ''}
                        ${idx < expCards.length - 1 ? `<button type="button" class="btn btn-secondary btn-sm" style="font-size:11px; padding:3px 7px;" onclick="Admin.moveExploreBannerCard(${idx}, 1)" title="Geser ke kanan" aria-label="Geser kartu ${idx + 1} ke kanan">&rarr;</button>` : ''}
                        <button type="button" class="btn btn-secondary btn-sm" style="font-size:11px; padding:3px 8px;" onclick="Admin.resetExploreBannerPhoto(${idx})">Reset</button>
                        ${expCards.length > 1 ? `<button type="button" class="btn btn-danger btn-sm" style="font-size:11px; padding:3px 8px;" onclick="Admin.removeExploreBannerCard(${idx})">Hapus</button>` : ''}
                      </div>
                    </div>
                    <div style="position:relative; width:100%; aspect-ratio:16/9; border-radius:10px; overflow:hidden; border:1px solid var(--color-border); background:#1E293B;">
                      <img id="exp-ban-preview-${idx}" src="${App.escapeHtml(card.image_url || '')}" alt="Preview Kartu ${idx + 1}" style="width:100%; height:100%; object-fit:cover;">
                    </div>
                    <input type="hidden" id="exp-ban-img-${idx}" value="${App.escapeHtml(card.image_url || '')}">
                    <input type="hidden" id="exp-ban-badge-${idx}" value="${App.escapeHtml(card.badge || 'Pilihan Kurator')}">
                    <input type="file" id="exp-ban-file-${idx}" accept="image/*" style="display:none;" onchange="Admin.handleExploreBannerUpload(${idx}, this)">
                    <div style="display:flex; align-items:center; gap:8px; flex-wrap:wrap;">
                      <button type="button" class="btn btn-secondary btn-sm" onclick="document.getElementById('exp-ban-file-${idx}')?.click()">Upload Foto</button>
                      <span id="exp-ban-fname-${idx}" style="font-size:11px; color:var(--color-muted); overflow:hidden; text-overflow:ellipsis; white-space:nowrap; max-width:140px;">Foto aktif</span>
                    </div>
                    <div class="form-group" style="margin:0;">
                      <label class="form-label" for="exp-ban-url-${idx}" style="font-size:11.5px;">URL Foto Langsung</label>
                      <input type="text" id="exp-ban-url-${idx}" class="form-control" value="${App.escapeHtml((card.image_url && !card.image_url.startsWith('data:')) ? card.image_url : '')}" placeholder="https://... atau assets/images/..." oninput="Admin.setExploreBannerUrl(${idx}, this.value)">
                    </div>
                    <div class="form-group" style="margin:0;">
                      <label class="form-label" for="exp-ban-title-${idx}" style="font-size:11.5px;">Judul Kartu *</label>
                      <input type="text" id="exp-ban-title-${idx}" class="form-control" value="${App.escapeHtml(card.title || '')}" maxlength="90" required>
                    </div>
                    <div class="form-group" style="margin:0;">
                      <label class="form-label" for="exp-ban-sub-${idx}" style="font-size:11.5px;">Subjudul</label>
                      <input type="text" id="exp-ban-sub-${idx}" class="form-control" value="${App.escapeHtml(card.subtitle || '')}" maxlength="140">
                    </div>
                    <div class="form-group" style="margin:0;">
                      <label class="form-label" for="exp-ban-cat-${idx}" style="font-size:11.5px;">Target Tujuan</label>
                      <select id="exp-ban-cat-${idx}" class="form-control">
                        ${this.buildTargetActionOptions(card.target_category || 'Pakaian', { includeAllCat: true, bareCategoryValues: true })}
                      </select>
                    </div>
                  </div>
                `).join('')}
              </div>
              <button type="submit" id="btn-save-explore-banners" class="btn btn-primary btn-sm">Simpan Banner Jelajahi</button>
            </form>
          </div>
        </div>

        <div class="card" style="margin-bottom:24px;">
          <div class="card-header"><h3 class="card-title">Pengaturan Foto Showcase Halaman Login (login.html)</h3></div>
          <div class="card-body">
            <form onsubmit="Admin.updateLoginShowcase(event)" style="display:flex; flex-wrap:wrap; gap:16px; align-items:center;">
              <img id="adm-login-preview" src="${App.escapeHtml(!kpi.login_showcase_image || kpi.login_showcase_image === 'mascot:rotate' ? 'assets/images/login-mascot-1.jpg' : kpi.login_showcase_image)}" alt="Preview" style="width:84px; height:84px; object-fit:cover; border-radius:14px; border:1px solid var(--color-border);">
              <div style="flex:1; min-width:220px;">
                <input type="hidden" id="adm-login-img-data" value="${App.escapeHtml(kpi.login_showcase_image || 'mascot:rotate')}">
                <input type="file" id="adm-login-img-file" accept="image/*" style="display:none;" onchange="Admin.handleLoginImageUpload(this)">
                <div style="display:flex; gap:8px; flex-wrap:wrap; margin-bottom:6px;">
                  <button type="button" class="btn btn-secondary btn-sm" onclick="document.getElementById('adm-login-img-file')?.click()">Upload Foto</button>
                  <button type="button" class="btn btn-secondary btn-sm" onclick="Admin.setLoginPreset('mascot:rotate', 'Rotasi 3 Maskot')">Rotasi Maskot</button>
                  <button type="submit" class="btn btn-primary btn-sm">Simpan Foto Login</button>
                </div>
                <span id="adm-login-file-name" style="font-size:12px; color:var(--color-muted);">${!kpi.login_showcase_image || kpi.login_showcase_image === 'mascot:rotate' ? 'Rotasi 3 maskot aktif' : 'Foto kustom aktif'}</span>
              </div>
            </form>
          </div>
        </div>
      `;

      const pagesSectionHtml = `
        <form onsubmit="Admin.saveSitePages(event)">
          <div class="card" style="margin-bottom:20px;">
            <div class="card-header" style="display:flex; justify-content:space-between; align-items:center; flex-wrap:wrap; gap:12px;">
              <div>
                <h3 class="card-title">Announcement Bar (Beranda Atas)</h3>
                <div style="font-size:12px; color:var(--color-muted);">Tampilkan pita pengumuman atau promo singkat di bagian atas beranda marketplace.</div>
              </div>
              <label style="display:inline-flex; align-items:center; gap:8px; font-size:13px; font-weight:600; cursor:pointer;">
                <input type="checkbox" id="pg-ann-enabled" ${ann.enabled ? 'checked' : ''}>
                <span>Aktifkan Bar</span>
              </label>
            </div>
            <div class="card-body">
              <div class="input-row input-row-2">
                <div class="form-group">
                  <label class="form-label" for="pg-ann-text">Teks Pengumuman</label>
                  <input type="text" id="pg-ann-text" class="form-control" maxlength="180" value="${App.escapeHtml(ann.text || '')}" placeholder="Contoh: Gratis Ongkir Kurasi Mingguan...">
                </div>
                <div class="form-group">
                  <label class="form-label" for="pg-ann-action">Target Klik</label>
                  <select id="pg-ann-action" class="form-control">
                    ${this.buildTargetActionOptions(ann.action || '', { includeNone: true })}
                  </select>
                </div>
              </div>
            </div>
          </div>

          <div class="card" style="margin-bottom:20px;">
            <div class="card-header"><h3 class="card-title">Tata Letak &amp; Judul Halaman Beranda (#catalog)</h3></div>
            <div class="card-body">
              <div style="display:grid; grid-template-columns:repeat(auto-fit, minmax(210px, 1fr)); gap:10px; margin-bottom:16px;">
                <label class="cms-check-card"><input type="checkbox" id="pg-home-quick-cats" ${homePg.show_quick_cats !== false ? 'checked' : ''}><span>Tampilkan Strip Kategori Cepat</span></label>
                <label class="cms-check-card"><input type="checkbox" id="pg-home-hero" ${homePg.show_hero !== false ? 'checked' : ''}><span>Tampilkan Hero Banner Utama</span></label>
                <label class="cms-check-card"><input type="checkbox" id="pg-home-trending" ${homePg.show_trending_stores !== false ? 'checked' : ''}><span>Tampilkan Toko Populer</span></label>
                <label class="cms-check-card"><input type="checkbox" id="pg-home-featured" ${homePg.show_featured_products !== false ? 'checked' : ''}><span>Tampilkan Produk Unggulan</span></label>
              </div>
              <div class="input-row input-row-3">
                <div class="form-group">
                  <label class="form-label" for="pg-home-trending-title">Judul Bagian Toko Populer</label>
                  <input type="text" id="pg-home-trending-title" class="form-control" maxlength="80" value="${App.escapeHtml(homePg.trending_title || 'Toko Populer')}" required>
                </div>
                <div class="form-group">
                  <label class="form-label" for="pg-home-featured-title">Judul Bagian Produk Unggulan</label>
                  <input type="text" id="pg-home-featured-title" class="form-control" maxlength="80" value="${App.escapeHtml(homePg.featured_title || 'Produk Unggulan')}" required>
                </div>
                <div class="form-group">
                  <label class="form-label" for="pg-home-catalog-title">Judul Rak Semua Pilihan</label>
                  <input type="text" id="pg-home-catalog-title" class="form-control" maxlength="80" value="${App.escapeHtml(homePg.catalog_title || 'Semua Pilihan Kurasi')}" required>
                </div>
              </div>
            </div>
          </div>

          <div class="card" style="margin-bottom:20px;">
            <div class="card-header" style="display:flex; justify-content:space-between; align-items:center; gap:10px; flex-wrap:wrap;">
              <div>
                <h3 class="card-title" style="margin:0;">Tombol Cepat Atas Banner (Homepage)</h3>
                <div style="font-size:12px; color:var(--color-muted); margin-top:2px;">Tambah, hapus, urutkan, atau pilih tujuan tiap tombol kapsul di atas hero banner homepage (maks. 16 tombol).</div>
              </div>
              <div style="display:flex; gap:8px; flex-wrap:wrap;">
                <button type="button" class="btn btn-secondary btn-sm" onclick="Admin.syncQuickButtonsFromCategories()">Sinkron dari Kategori</button>
                <button type="button" class="btn btn-primary btn-sm" onclick="Admin.addQuickButtonRow()">+ Tambah Tombol</button>
              </div>
            </div>
            <div class="card-body">
              <label class="cms-toggle-row" style="margin:0 0 12px; font-size:12.5px; font-weight:600; color:var(--color-ink);">
                <input type="checkbox" id="pg-home-qb-custom" ${Array.isArray(homePg.quick_buttons) ? 'checked' : ''} onchange="Admin.onQuickButtonsCustomToggle(this)">
                <span>Gunakan daftar tombol kustom (matikan agar otomatis mengikuti tab Kategori CMS)</span>
              </label>
              <div id="cms-quick-buttons-list" style="display:flex; flex-direction:column; gap:10px;">
                ${(() => {
                  const qbs = this.getEffectiveHomeQuickButtons();
                  if (!qbs.length) {
                    return '<div class="cms-qb-empty" style="font-size:12.5px; color:var(--color-muted); padding:10px 4px;">Belum ada tombol cepat. Klik + Tambah Tombol atau simpan untuk menyembunyikan baris tombol.</div>';
                  }
                  return qbs.map(b => this.renderQuickButtonRowHtml(b)).join('');
                })()}
              </div>
            </div>
          </div>

          <div class="card" style="margin-bottom:20px;">
            <div class="card-header"><h3 class="card-title">Tata Letak &amp; Judul Halaman Jelajahi (#explore)</h3></div>
            <div class="card-body">
              <div style="display:grid; grid-template-columns:repeat(auto-fit, minmax(210px, 1fr)); gap:10px; margin-bottom:16px;">
                <label class="cms-check-card"><input type="checkbox" id="pg-exp-editorial" ${expPg.show_editorial !== false ? 'checked' : ''}><span>Tampilkan Kartu Editorial</span></label>
                <label class="cms-check-card"><input type="checkbox" id="pg-exp-categories" ${expPg.show_categories !== false ? 'checked' : ''}><span>Tampilkan Grid Kategori</span></label>
                <label class="cms-check-card"><input type="checkbox" id="pg-exp-stores" ${expPg.show_stores !== false ? 'checked' : ''}><span>Tampilkan Carousel Toko</span></label>
              </div>
              <div class="input-row input-row-3">
                <div class="form-group">
                  <label class="form-label" for="pg-exp-title">Judul Halaman Jelajahi</label>
                  <input type="text" id="pg-exp-title" class="form-control" maxlength="60" value="${App.escapeHtml(expPg.page_title || 'Jelajahi')}" required>
                </div>
                <div class="form-group">
                  <label class="form-label" for="pg-exp-cat-title">Judul Bagian Kategori</label>
                  <input type="text" id="pg-exp-cat-title" class="form-control" maxlength="80" value="${App.escapeHtml(expPg.categories_title || 'Telusuri Kategori')}" required>
                </div>
                <div class="form-group">
                  <label class="form-label" for="pg-exp-stores-title">Judul Bagian Toko</label>
                  <input type="text" id="pg-exp-stores-title" class="form-control" maxlength="80" value="${App.escapeHtml(expPg.stores_title || 'Toko Pilihan')}" required>
                </div>
              </div>
            </div>
          </div>

          <div class="card" style="margin-bottom:20px;">
            <div class="card-header"><h3 class="card-title">Halaman Promo (#deals) &amp; Footer Website</h3></div>
            <div class="card-body">
              <div class="input-row input-row-2" style="margin-bottom:12px;">
                <div class="form-group">
                  <label class="form-label" for="pg-deals-title">Judul Bagian Promo (Deals)</label>
                  <input type="text" id="pg-deals-title" class="form-control" maxlength="80" value="${App.escapeHtml(dealsPg.section_title || 'Promo Kurasi Eksklusif')}" required>
                </div>
                <div class="form-group">
                  <label class="form-label" for="pg-deals-badge">Teks Badge Stok Deals</label>
                  <input type="text" id="pg-deals-badge" class="form-control" maxlength="60" value="${App.escapeHtml(dealsPg.stock_badge || 'Stok Terbatas (1-3 Unit)')}" required>
                </div>
              </div>
              <div class="input-row input-row-2">
                <div class="form-group">
                  <label class="form-label" for="pg-footer-desc">Deskripsi Brand Footer</label>
                  <input type="text" id="pg-footer-desc" class="form-control" maxlength="260" value="${App.escapeHtml(footPg.brand_desc || '')}" required>
                </div>
                <div class="form-group">
                  <label class="form-label" for="pg-footer-copy">Teks Copyright Footer</label>
                  <input type="text" id="pg-footer-copy" class="form-control" maxlength="120" value="${App.escapeHtml(footPg.copyright_text || '')}" required>
                </div>
              </div>
            </div>
          </div>

          <div style="display:flex; gap:10px; flex-wrap:wrap; margin-bottom:24px;">
            <button type="submit" id="btn-save-site-pages" class="btn btn-primary">Simpan Pengaturan Halaman</button>
            <button type="button" class="btn btn-secondary" onclick="Admin.resetSitePages()">Reset ke Default</button>
          </div>
        </form>
      `;

      const systemSectionHtml = `
        <div class="card" style="margin-bottom:24px;">
          <div class="card-header"><h3 class="card-title">Skema Komisi Berjenjang + Cap &amp; Rekening Escrow Resmi</h3></div>
          <div class="card-body">
            <form onsubmit="Admin.saveEscrowSettings(event)">
              <div class="input-row input-row-3" style="margin-bottom:12px;">
                <div class="form-group">
                  <label class="form-label" for="esc-threshold">Batas Nominal Flat vs Persen (Rp)</label>
                  <input type="number" id="esc-threshold" class="form-control" value="${esc.commission_threshold ?? 100000}" min="0" step="1000" required>
                </div>
                <div class="form-group">
                  <label class="form-label" for="esc-flat-fee">Komisi Flat (&lt; Batas Nominal) (Rp)</label>
                  <input type="number" id="esc-flat-fee" class="form-control" value="${esc.commission_flat_fee ?? 3000}" min="0" step="500" required>
                </div>
                <div class="form-group">
                  <label class="form-label" for="esc-rate">Komisi Persen (&ge; Batas) (%)</label>
                  <input type="number" id="esc-rate" class="form-control" value="${esc.commission_rate ?? kpi.commission_rate ?? 5}" min="0" max="50" step="0.5" required>
                </div>
              </div>
              <div class="input-row input-row-2" style="margin-bottom:14px;">
                <div class="form-group">
                  <label class="form-label" for="esc-cap">Batas Maksimal / Cap Komisi per Order (Rp)</label>
                  <input type="number" id="esc-cap" class="form-control" value="${esc.commission_cap ?? 50000}" min="0" step="1000" required>
                </div>
                <div class="form-group">
                  <label class="form-label" for="esc-min-wd">Minimal Nominal Withdraw Vendor (Rp)</label>
                  <input type="number" id="esc-min-wd" class="form-control" value="${esc.min_withdraw_amount ?? 20000}" min="0" step="1000" required>
                </div>
              </div>

              <div style="border-top:1px dashed var(--color-border); padding-top:14px; margin-bottom:12px;">
                <div style="font-size:13px; font-weight:700; color:var(--color-ink); margin-bottom:10px;">Rekening Bersama (Escrow) Tujuan Transfer Pembeli</div>
                <div class="input-row input-row-2" style="margin-bottom:10px;">
                  <div class="form-group">
                    <label class="form-label" for="esc-bank-name">Nama Bank / E-Wallet Escrow</label>
                    <input type="text" id="esc-bank-name" class="form-control" value="${App.escapeHtml(esc.escrow_bank_name || '')}" placeholder="Bank BCA (Escrow Prelovedia)" required>
                  </div>
                  <div class="form-group">
                    <label class="form-label" for="esc-acc-number">Nomor Rekening Escrow</label>
                    <input type="text" id="esc-acc-number" class="form-control" value="${App.escapeHtml(esc.escrow_account_number || '')}" placeholder="1234567890" required>
                  </div>
                </div>
                <div class="input-row input-row-2" style="margin-bottom:10px;">
                  <div class="form-group">
                    <label class="form-label" for="esc-acc-holder">Atas Nama Pemilik Rekening</label>
                    <input type="text" id="esc-acc-holder" class="form-control" value="${App.escapeHtml(esc.escrow_account_holder || '')}" placeholder="PT Prelovedia Escrow Indonesia" required>
                  </div>
                  <div class="form-group">
                    <label class="form-label" for="esc-admin-wa">Nomor WhatsApp Admin Escrow (untuk Buyer kirim bukti)</label>
                    <input type="text" id="esc-admin-wa" class="form-control" value="${App.escapeHtml(esc.escrow_admin_whatsapp || '')}" placeholder="6281234567890" required>
                  </div>
                </div>
                <div class="form-group">
                  <label class="form-label" for="esc-instructions">Instruksi Pembayaran untuk Pembeli</label>
                  <textarea id="esc-instructions" class="form-control" rows="2">${App.escapeHtml(esc.escrow_instructions || '')}</textarea>
                </div>
              </div>
              <button type="submit" class="btn btn-primary">Simpan Pengaturan Komisi &amp; Escrow</button>
            </form>
          </div>
        </div>

        <div class="card" style="margin-bottom:24px;">
          <div class="card-header"><h3 class="card-title">Kebijakan Otomatisasi &amp; Garansi Retur</h3></div>
          <div class="card-body">
            <form onsubmit="Admin.updateOrderRules(event)" style="display:flex; gap:12px; align-items:flex-end; flex-wrap:wrap;">
              <div style="flex:1; min-width:200px;">
                <label class="form-label" for="adm-return-days-escrow">Masa Garansi Retur (Hari)</label>
                <input type="number" id="adm-return-days-escrow" name="return_window_days" class="form-control" value="${kpi.return_window_days || 2}" min="1" max="14" required>
              </div>
              <div style="flex:1; min-width:220px;">
                <label class="form-label" for="adm-auto-complete-days">Batas Selesai Otomatis Tambahan (Hari)</label>
                <input type="number" id="adm-auto-complete-days" name="auto_complete_days" class="form-control" value="${kpi.auto_complete_days || 2}" min="1" max="30" required>
              </div>
              <button type="submit" class="btn btn-primary">Simpan Aturan</button>
            </form>
            <div style="font-size:11.5px; color:var(--color-muted); margin-top:8px;">
              Batas selesai otomatis = 12 hari estimasi pengiriman + batas tambahan (harus &ge; Masa Garansi Retur), khusus pesanan Dikirim tanpa sengketa retur.
            </div>
          </div>
        </div>

        <div class="card" style="margin-bottom:20px;">
          <div class="card-header"><h3 class="card-title">Layanan OTP Gmail (Lupa Kata Sandi)</h3></div>
          <div class="card-body">
            <form onsubmit="Admin.saveOtpWebhook(event)" style="display:flex; gap:10px; flex-wrap:wrap; align-items:flex-end;">
              <div style="flex:2; min-width:220px;">
                <label class="form-label" for="adm-otp-webhook-url" style="font-size:12px;">URL Webhook Google Apps Script</label>
                <input type="url" id="adm-otp-webhook-url" class="form-control" value="${App.escapeHtml(kpi.otp_webhook_url || '')}" placeholder="https://script.google.com/macros/s/.../exec">
              </div>
              <div style="flex:1; min-width:160px;">
                <label class="form-label" for="adm-otp-webhook-secret" style="font-size:12px;">Webhook Secret</label>
                <input type="password" id="adm-otp-webhook-secret" class="form-control" placeholder="Kosongkan jika tetap">
              </div>
              <button type="submit" class="btn btn-primary btn-sm">Simpan Webhook</button>
            </form>
          </div>
        </div>

        <div class="card">
          <div class="card-header" style="display:flex; justify-content:space-between; align-items:center; flex-wrap:wrap; gap:8px;">
            <div>
              <h3 class="card-title" style="margin:0;">Otomatisasi Email (OTP Register &amp; Bukti Transaksi)</h3>
              <div style="font-size:12px; color:var(--color-muted); margin-top:2px;">Menggunakan webhook Gmail yang terpasang di atas.</div>
            </div>
            <span class="badge ${(this._data.emailSettings && this._data.emailSettings.otp_ready) ? 'badge-success' : 'badge-warning'}">${(this._data.emailSettings && this._data.emailSettings.otp_ready) ? 'Webhook Aktif' : 'Webhook Belum Diisi'}</span>
          </div>
          <div class="card-body">
            <form onsubmit="Admin.saveEmailSettings(event)" style="display:flex; flex-direction:column; gap:12px; margin-bottom:16px;">
              <label class="cms-toggle-row" style="margin:0; font-size:13px;">
                <input type="checkbox" id="adm-req-register-otp" ${(!this._data.emailSettings || this._data.emailSettings.require_register_otp !== false) ? 'checked' : ''}>
                <span>Wajibkan Verifikasi OTP Email 6 Digit saat Pendaftaran Akun Baru (aktif otomatis saat webhook terisi)</span>
              </label>
              <label class="cms-toggle-row" style="margin:0; font-size:13px;">
                <input type="checkbox" id="adm-auto-email-receipt" ${(!this._data.emailSettings || this._data.emailSettings.auto_email_receipt !== false) ? 'checked' : ''}>
                <span>Kirim Bukti Transaksi (Invoice Escrow &amp; Lunas) Otomatis ke Email Pembeli</span>
              </label>
              <div>
                <button type="submit" id="btn-save-email-settings" class="btn btn-primary btn-sm">Simpan Pengaturan Email</button>
              </div>
            </form>
            ${(() => {
              const logs = (this._data.emailSettings && Array.isArray(this._data.emailSettings.recent_logs)) ? this._data.emailSettings.recent_logs : [];
              if (!logs.length) {
                return '<div style="font-size:12px; color:var(--color-muted);">Belum ada riwayat pengiriman email otomatis.</div>';
              }
              return `
                <div style="font-size:12px; font-weight:700; margin-bottom:8px; color:var(--color-ink);">Riwayat Outbox Email Terbaru</div>
                <div style="overflow-x:auto;">
                  <table class="table" style="margin:0; font-size:12px;">
                    <thead><tr><th>Penerima</th><th>Jenis</th><th>Status</th><th>Waktu</th></tr></thead>
                    <tbody>
                      ${logs.slice(0, 8).map(l => `
                        <tr>
                          <td>${App.escapeHtml(l.recipient_email || '-')}</td>
                          <td>${App.escapeHtml(this.formatOutboxTypeLabel(l.email_type))}</td>
                          <td><span class="badge ${l.status === 'sent' ? 'badge-success' : (l.status === 'failed' ? 'badge-danger' : 'badge-warning')}">${App.escapeHtml(this.formatOutboxStatusLabel(l.status))}</span>${l.last_error ? `<div style="font-size:11px; color:var(--color-danger); margin-top:2px;">${App.escapeHtml(l.last_error)}</div>` : ''}</td>
                          <td>${App.formatDateTime(l.created_at)}</td>
                        </tr>
                      `).join('')}
                    </tbody>
                  </table>
                </div>
              `;
            })()}
          </div>
        </div>
      `;

      const allReviews = Array.isArray(this._data.reviews) ? this._data.reviews : [];
      const revFilter = this._reviewFilter || 'all';
      const filteredReviews = revFilter === 'all'
        ? allReviews
        : allReviews.filter(r => r.moderation_status === revFilter);

      const reviewsSectionHtml = `
        <div class="card">
          <div class="card-header" style="display:flex; justify-content:space-between; align-items:center; flex-wrap:wrap; gap:12px;">
            <div>
              <h3 class="card-title">Moderasi Ulasan Pembeli (${allReviews.length})</h3>
              <div style="font-size:12px; color:var(--color-muted);">Tinjau seluruh ulasan masuk lintas toko, sembunyikan ulasan spam/kasar, atau tampilkan kembali ke publik.</div>
            </div>
            <div class="cms-filter-pills" role="group" aria-label="Filter status ulasan">
              <button type="button" class="cms-filter-pill ${revFilter === 'all' ? 'active' : ''}" onclick="Admin.setReviewFilter('all')">Semua (${allReviews.length})</button>
              <button type="button" class="cms-filter-pill ${revFilter === 'disetujui' ? 'active' : ''}" onclick="Admin.setReviewFilter('disetujui')">Tayang (${allReviews.filter(r => r.moderation_status === 'disetujui').length})</button>
              <button type="button" class="cms-filter-pill ${revFilter === 'ditolak' ? 'active' : ''}" onclick="Admin.setReviewFilter('ditolak')">Disembunyikan (${allReviews.filter(r => r.moderation_status === 'ditolak').length})</button>
            </div>
          </div>
          <div class="card-body" style="padding:0; overflow-x:auto;">
            <div class="desktop-table-view">
              <table class="table" style="margin:0;">
                <thead>
                  <tr><th>Produk &amp; Toko</th><th>Pembeli</th><th>Rating &amp; Ulasan</th><th>Status</th><th style="text-align:right;">Aksi</th></tr>
                </thead>
                <tbody>
                  ${filteredReviews.length > 0 ? filteredReviews.map(r => `
                    <tr>
                      <td>
                        <strong>${App.escapeHtml(r.product_name)}</strong>
                        <div style="font-size:11.5px; color:var(--color-muted);">${App.escapeHtml(r.store_name)} ${r.order_number ? '&bull; #' + App.escapeHtml(r.order_number) : ''}</div>
                      </td>
                      <td>
                        <div style="font-weight:600;">${App.escapeHtml(r.buyer_name || 'Pembeli')}</div>
                        ${r.is_anonymous ? '<span class="badge badge-secondary" style="font-size:10px;">Anonim</span>' : ''}
                      </td>
                      <td style="max-width:340px;">
                        <div style="color:var(--color-warning); font-weight:700; font-size:12px; margin-bottom:2px;">${Number(r.rating || 5)}/5 &#9733;</div>
                        <div style="font-size:12.5px; color:var(--color-ink); line-height:1.45;">${App.escapeHtml(r.comment || '')}</div>
                        ${r.vendor_reply ? `<div style="margin-top:6px; font-size:11.5px; color:var(--color-muted);"><strong>Balasan Toko:</strong> ${App.escapeHtml(r.vendor_reply)}</div>` : ''}
                        ${r.moderation_note ? `<div style="margin-top:4px; font-size:11px; color:var(--color-danger);">Catatan Admin: ${App.escapeHtml(r.moderation_note)}</div>` : ''}
                      </td>
                      <td><span class="badge ${r.moderation_status === 'disetujui' ? 'badge-success' : 'badge-danger'}">${r.moderation_status === 'disetujui' ? 'Tayang' : 'Disembunyikan'}</span></td>
                      <td style="text-align:right; white-space:nowrap;">
                        ${r.moderation_status === 'disetujui'
                          ? `<button type="button" class="btn btn-danger btn-sm" onclick="Admin.moderateReview(${r.id}, 'ditolak')">Sembunyikan</button>`
                          : `<button type="button" class="btn btn-primary btn-sm" onclick="Admin.moderateReview(${r.id}, 'disetujui')">Tampilkan</button>`}
                      </td>
                    </tr>
                  `).join('') : `<tr><td colspan="5" style="text-align:center; padding:24px; color:var(--color-muted);">Belum ada ulasan di filter ini.</td></tr>`}
                </tbody>
              </table>
            </div>
            <div class="mobile-cards-view" style="padding:12px;">
              ${filteredReviews.length > 0 ? filteredReviews.map(r => `
                <div class="mobile-data-card">
                  <div class="mobile-data-card-header">
                    <div>
                      <div class="mobile-data-card-title">${App.escapeHtml(r.product_name)}</div>
                      <div class="mobile-data-card-meta">${App.escapeHtml(r.store_name)} &bull; ${App.escapeHtml(r.buyer_name || 'Pembeli')}${r.is_anonymous ? ' (Anonim)' : ''}</div>
                    </div>
                    <span class="badge ${r.moderation_status === 'disetujui' ? 'badge-success' : 'badge-danger'}">${r.moderation_status === 'disetujui' ? 'Tayang' : 'Disembunyikan'}</span>
                  </div>
                  <div class="mobile-data-card-body">
                    <div style="color:var(--color-warning); font-weight:700; font-size:12px; margin-bottom:4px;">${Number(r.rating || 5)}/5 &#9733;</div>
                    <div style="font-size:12.5px; color:var(--color-ink); line-height:1.45;">${App.escapeHtml(r.comment || '')}</div>
                    ${r.vendor_reply ? `<div style="margin-top:6px; font-size:11.5px; color:var(--color-muted);"><strong>Balasan Toko:</strong> ${App.escapeHtml(r.vendor_reply)}</div>` : ''}
                  </div>
                  <div class="mobile-data-card-actions">
                    ${r.moderation_status === 'disetujui'
                      ? `<button type="button" class="btn btn-danger btn-sm" onclick="Admin.moderateReview(${r.id}, 'ditolak')">Sembunyikan</button>`
                      : `<button type="button" class="btn btn-primary btn-sm" onclick="Admin.moderateReview(${r.id}, 'disetujui')">Tampilkan</button>`}
                  </div>
                </div>
              `).join('') : `<div style="text-align:center; padding:20px; color:var(--color-muted);">Belum ada ulasan di filter ini.</div>`}
            </div>
          </div>
        </div>
      `;

      const allCategories = Array.isArray(this._data.categories) ? this._data.categories : [];
      const iconOptions = [
        { value: 'shirt', label: 'Pakaian' },
        { value: 'bag', label: 'Tas' },
        { value: 'shoe', label: 'Sepatu' },
        { value: 'camera', label: 'Elektronik / Kamera' },
        { value: 'sparkle', label: 'Hobi / Koleksi' },
        { value: 'watch', label: 'Jam / Aksesori' },
        { value: 'home', label: 'Rumah Tangga' },
        { value: 'book', label: 'Buku / Alat Tulis' },
        { value: 'music', label: 'Musik / Audio' },
        { value: 'gift', label: 'Kado / Hampers' },
        { value: 'star', label: 'Pilihan Khusus' },
        { value: 'tag', label: 'Lainnya / Umum' }
      ];

      const categoriesSectionHtml = `
        <div class="card" style="margin-bottom:24px;">
          <div class="card-header">
            <div>
              <h3 class="card-title">+ Tambah Kategori Baru</h3>
              <div style="font-size:12px; color:var(--color-muted); margin-top:2px;">Kategori baru otomatis muncul di pilihan barang penjual (CMS Penjual) dan di tombol/kartu etalase pembeli sesuai pengaturan di bawah.</div>
            </div>
          </div>
          <div class="card-body">
            <form onsubmit="Admin.addCmsCategory(event)">
              <div class="input-row input-row-3" style="margin-bottom:12px;">
                <div class="form-group">
                  <label class="form-label" for="adm-new-cat-name">Nama Kategori (Sistem) *</label>
                  <input type="text" id="adm-new-cat-name" class="form-control" placeholder="Contoh: Olahraga &amp; Outdoor" minlength="2" maxlength="50" required>
                </div>
                <div class="form-group">
                  <label class="form-label" for="adm-new-cat-label">Label Kartu Beranda</label>
                  <input type="text" id="adm-new-cat-label" class="form-control" placeholder="Contoh: Perlengkapan Outdoor" maxlength="60">
                </div>
                <div class="form-group">
                  <label class="form-label" for="adm-new-cat-short">Label Tombol Cepat</label>
                  <input type="text" id="adm-new-cat-short" class="form-control" placeholder="Contoh: Outdoor" maxlength="24">
                </div>
              </div>
              <div class="input-row input-row-2" style="margin-bottom:14px; align-items:end;">
                <div class="form-group" style="margin-bottom:0;">
                  <label class="form-label" for="adm-new-cat-icon">Ikon Kategori</label>
                  <select id="adm-new-cat-icon" class="form-control">
                    ${iconOptions.map(opt => `<option value="${opt.value}">${opt.label}</option>`).join('')}
                  </select>
                </div>
                <div style="display:flex; flex-wrap:wrap; gap:12px; align-items:center; min-height:42px;">
                  <label class="cms-toggle-row" style="margin:0; font-size:12.5px;"><input type="checkbox" id="adm-new-cat-quick" checked><span>Tombol Cepat Atas</span></label>
                  <label class="cms-toggle-row" style="margin:0; font-size:12.5px;"><input type="checkbox" id="adm-new-cat-home" checked><span>Kartu Beranda</span></label>
                  <label class="cms-toggle-row" style="margin:0; font-size:12.5px;"><input type="checkbox" id="adm-new-cat-explore" checked><span>Halaman Jelajahi</span></label>
                </div>
              </div>
              <button type="submit" id="btn-add-cms-cat" class="btn btn-primary btn-sm">+ Tambah Kategori &amp; Terapkan</button>
            </form>
          </div>
        </div>

        <div class="card">
          <div class="card-header" style="display:flex; justify-content:space-between; align-items:center; flex-wrap:wrap; gap:10px;">
            <div>
              <h3 class="card-title">Daftar Kategori Toko (${allCategories.length})</h3>
              <div style="font-size:12px; color:var(--color-muted);">Atur urutan, label tampilan, ikon, serta di mana saja tombol kategori tampil otomatis di website.</div>
            </div>
          </div>
          <div class="card-body">
            <form onsubmit="Admin.saveCmsCategories(event)">
              <div id="cms-categories-list" style="display:flex; flex-direction:column; gap:12px; margin-bottom:16px;">
                ${allCategories.map((cat, idx) => `
                  <div class="card" style="padding:14px; border:1px solid var(--color-border); background:var(--color-bg);" data-cat-row="${idx}" data-orig-name="${App.escapeHtml(cat.name)}">
                    <div class="input-row input-row-4" style="margin-bottom:10px;">
                      <div class="form-group" style="margin-bottom:0;">
                        <label class="form-label" style="font-size:11.5px;">Nama Kategori *</label>
                        <input type="text" class="form-control cms-cat-name" value="${App.escapeHtml(cat.name)}" minlength="2" maxlength="50" required>
                      </div>
                      <div class="form-group" style="margin-bottom:0;">
                        <label class="form-label" style="font-size:11.5px;">Label Kartu Beranda</label>
                        <input type="text" class="form-control cms-cat-label" value="${App.escapeHtml(cat.label || cat.name)}" maxlength="60">
                      </div>
                      <div class="form-group" style="margin-bottom:0;">
                        <label class="form-label" style="font-size:11.5px;">Label Tombol Cepat</label>
                        <input type="text" class="form-control cms-cat-short" value="${App.escapeHtml(cat.short_label || cat.name)}" maxlength="24">
                      </div>
                      <div class="form-group" style="margin-bottom:0;">
                        <label class="form-label" style="font-size:11.5px;">Ikon</label>
                        <select class="form-control cms-cat-icon">
                          ${iconOptions.map(opt => `<option value="${opt.value}" ${(cat.icon || 'tag') === opt.value ? 'selected' : ''}>${opt.label}</option>`).join('')}
                        </select>
                      </div>
                    </div>
                    <div style="display:flex; justify-content:space-between; align-items:center; flex-wrap:wrap; gap:10px; padding-top:8px; border-top:1px dashed var(--color-border);">
                      <div style="display:flex; flex-wrap:wrap; gap:12px; align-items:center;">
                        <label class="cms-toggle-row" style="margin:0; font-size:12px;"><input type="checkbox" class="cms-cat-active" ${cat.is_active !== false ? 'checked' : ''}><span>Aktif</span></label>
                        <label class="cms-toggle-row" style="margin:0; font-size:12px;"><input type="checkbox" class="cms-cat-quick" ${cat.show_quick_bar !== false ? 'checked' : ''}><span>Tombol Cepat</span></label>
                        <label class="cms-toggle-row" style="margin:0; font-size:12px;"><input type="checkbox" class="cms-cat-home" ${cat.show_home_card !== false ? 'checked' : ''}><span>Kartu Beranda</span></label>
                        <label class="cms-toggle-row" style="margin:0; font-size:12px;"><input type="checkbox" class="cms-cat-explore" ${cat.show_explore !== false ? 'checked' : ''}><span>Halaman Jelajahi</span></label>
                      </div>
                      <div style="display:flex; gap:6px; align-items:center;">
                        <button type="button" class="btn btn-secondary btn-sm cms-cat-up-btn" style="min-width:44px; min-height:44px;" ${idx === 0 ? 'disabled' : ''} onclick="Admin.moveCmsCategory(this, -1)" title="Geser naik" aria-label="Geser naik">&uarr;</button>
                        <button type="button" class="btn btn-secondary btn-sm cms-cat-down-btn" style="min-width:44px; min-height:44px;" ${idx === allCategories.length - 1 ? 'disabled' : ''} onclick="Admin.moveCmsCategory(this, 1)" title="Geser turun" aria-label="Geser turun">&darr;</button>
                        ${allCategories.length > 1 ? `<button type="button" class="btn btn-danger btn-sm" style="min-height:44px;" onclick="Admin.removeCmsCategory(${idx})">Hapus</button>` : ''}
                      </div>
                    </div>
                  </div>
                `).join('')}
              </div>
              <button type="submit" id="btn-save-cms-cats" class="btn btn-primary">Simpan Perubahan Kategori</button>
            </form>
          </div>
        </div>
      `;

      pane.innerHTML = `
        <div style="margin-bottom:16px;">
          <h2 style="font-size:20px; font-weight:700; color:var(--color-ink); margin:0;">CMS Website, Banner &amp; Escrow</h2>
          <div style="font-size:13px; color:var(--color-muted);">Kelola foto banner, pengaturan tiap halaman toko online, kategori produk, moderasi ulasan, dan kebijakan rekening Escrow.</div>
        </div>

        <div class="cms-subtabs" role="tablist" aria-label="Submenu Pengaturan Website">
          <button type="button" class="cms-subtab-btn ${subTab === 'banners' ? 'active' : ''}" onclick="Admin.switchWebsiteSubTab('banners')">Banner &amp; Foto</button>
          <button type="button" class="cms-subtab-btn ${subTab === 'pages' ? 'active' : ''}" onclick="Admin.switchWebsiteSubTab('pages')">Pengaturan Halaman</button>
          <button type="button" class="cms-subtab-btn ${subTab === 'categories' ? 'active' : ''}" onclick="Admin.switchWebsiteSubTab('categories')">Kategori (${allCategories.length})</button>
          <button type="button" class="cms-subtab-btn ${subTab === 'reviews' ? 'active' : ''}" onclick="Admin.switchWebsiteSubTab('reviews')">Moderasi Ulasan (${allReviews.length})</button>
          <button type="button" class="cms-subtab-btn ${subTab === 'system' ? 'active' : ''}" onclick="Admin.switchWebsiteSubTab('system')">Komisi, Escrow &amp; Sistem</button>
        </div>

        ${subTab === 'pages' ? pagesSectionHtml : (subTab === 'categories' ? categoriesSectionHtml : (subTab === 'reviews' ? reviewsSectionHtml : (subTab === 'system' ? systemSectionHtml : bannersSectionHtml)))}
      `;
      return;
    }

    if (tabName === 'users') {
      const pane = document.getElementById('admin-pane-users');
      if (!pane) return;
      pane.innerHTML = `
        <div style="margin-bottom:16px;">
          <h2 style="font-size:20px; font-weight:700; color:var(--color-ink); margin:0;">Toko Vendor, Kurasi Toko Populer &amp; Pengguna</h2>
          <div style="font-size:13px; color:var(--color-muted);">Atur mode tampil Toko Populer, upload banner toko, atau kelola akses akun pengguna.</div>
        </div>

        <div class="card" style="margin-bottom:24px;">
          <div class="card-header" style="display:flex; justify-content:space-between; align-items:center; flex-wrap:wrap; gap:12px;">
            <h3 class="card-title">Manajemen Toko (Vendor) &amp; Toko Populer</h3>
            <form onsubmit="Admin.saveTrendingConfig(event)" style="display:flex; align-items:center; gap:8px; flex-wrap:wrap;">
              <select id="adm-trending-mode" aria-label="Mode kurasi toko populer" class="form-control" style="width:auto; padding:6px 10px;">
                <option value="random" ${(kpi.trending_stores_mode || 'random') === 'random' ? 'selected' : ''}>Toko Populer: Acak Otomatis (Random)</option>
                <option value="manual" ${kpi.trending_stores_mode === 'manual' ? 'selected' : ''}>Toko Populer: Pilihan Manual Admin</option>
              </select>
              <input type="number" id="adm-trending-limit" aria-label="Jumlah toko populer ditampilkan" class="form-control" min="1" max="12" value="${kpi.trending_stores_limit || 4}" style="width:68px; padding:6px 8px;">
              <button type="submit" class="btn btn-primary btn-sm">Simpan Mode</button>
            </form>
          </div>
          <div class="card-body" style="padding:0; overflow-x:auto;">
            <div style="display:none;" aria-hidden="true">
              ${vendors.map(v => `<input type="file" id="adm-vcover-file-${v.id}" accept="image/*" onchange="Admin.uploadVendorBanner(${v.id}, this)">`).join('')}
            </div>
            <div class="desktop-table-view">
              <table class="table" style="margin:0;">
                <thead>
                  <tr><th>Nama Toko &amp; Pemilik</th><th>Banner Toko Populer</th><th>Kurasi Manual</th><th class="number-cell">Barang / Order</th><th>Status</th><th style="text-align:right;">Aksi</th></tr>
                </thead>
                <tbody>
                  ${vendors.map(v => `
                    <tr>
                      <td><strong>${App.escapeHtml(v.store_name)}</strong><div style="font-size:12px; color:var(--color-muted);">${App.escapeHtml(v.owner_name)}</div></td>
                      <td>
                        <div style="display:flex; align-items:center; gap:8px;">
                          <div style="width:64px; height:40px; border-radius:6px; overflow:hidden; border:1px solid var(--color-border); background:var(--color-paper); display:flex; align-items:center; justify-content:center;">
                            ${v.cover_image_url ? `<img src="${App.escapeHtml(v.cover_image_url)}" alt="" style="width:100%; height:100%; object-fit:cover;">` : `<span style="font-size:10px; color:var(--color-muted);">Otomatis</span>`}
                          </div>
                          <div style="display:flex; flex-direction:column; gap:4px;">
                            <button type="button" class="btn btn-secondary btn-sm" style="font-size:11px; padding:4px 8px;" onclick="document.getElementById('adm-vcover-file-${v.id}').click()">Upload Foto</button>
                            ${v.cover_image_url ? `<button type="button" class="btn btn-secondary btn-sm" style="font-size:11px; padding:3px 8px; color:var(--color-danger);" onclick="Admin.clearVendorBanner(${v.id})">Reset</button>` : ''}
                          </div>
                        </div>
                      </td>
                      <td>
                        <label style="display:inline-flex; align-items:center; gap:6px; font-size:12px; cursor:pointer;">
                          <input type="checkbox" ${v.is_featured ? 'checked' : ''} onchange="Admin.toggleVendorFeatured(${v.id}, this.checked)">
                          <span>Tampilkan</span>
                        </label>
                        <div style="display:flex; align-items:center; gap:4px; margin-top:4px;">
                          <span style="font-size:11px; color:var(--color-muted);">Urutan:</span>
                          <input type="number" min="0" max="99" value="${v.featured_order || 0}" aria-label="Urutan kurasi ${App.escapeHtml(v.store_name)}" style="width:52px; font-size:11px; padding:2px 6px; border:1px solid var(--color-border); border-radius:4px; background:var(--color-surface); color:var(--color-ink);" onchange="Admin.updateVendorOrder(${v.id}, this.value)">
                        </div>
                      </td>
                      <td class="number-cell">${v.total_products} produk<br><span style="font-size:11px; color:var(--color-muted);">${v.total_orders} order</span></td>
                      <td><span class="badge ${v.status === 'aktif' ? 'badge-success' : 'badge-danger'}">${App.escapeHtml(this.formatVendorStatusLabel(v.status))}</span></td>
                      <td style="text-align:right;">
                        ${v.status === 'ditangguhkan'
                          ? `<button class="btn btn-primary btn-sm" onclick="Admin.setVendorStatus(${v.id}, 'aktif')">Aktifkan</button>`
                          : `<button class="btn btn-danger btn-sm" onclick="Admin.setVendorStatus(${v.id}, 'ditangguhkan')">Tangguhkan</button>`}
                      </td>
                    </tr>
                  `).join('')}
                </tbody>
              </table>
            </div>
            <div class="mobile-cards-view" style="padding:12px;">
              ${vendors.map(v => `
                <div class="mobile-data-card">
                  <div class="mobile-data-card-header">
                    <div>
                      <div class="mobile-data-card-title">${App.escapeHtml(v.store_name)}</div>
                      <div class="mobile-data-card-meta">${App.escapeHtml(v.owner_name)}</div>
                    </div>
                    <span class="badge ${v.status === 'aktif' ? 'badge-success' : 'badge-danger'}">${App.escapeHtml(this.formatVendorStatusLabel(v.status))}</span>
                  </div>
                  <div class="mobile-data-card-body">
                    <div class="mobile-data-card-row">
                      <span style="color:var(--color-muted);">Produk / Order</span>
                      <strong>${v.total_products} produk &bull; ${v.total_orders} order</strong>
                    </div>
                    <div class="mobile-data-card-row">
                      <span style="color:var(--color-muted);">Kurasi Manual</span>
                      <div style="display:flex; align-items:center; gap:8px;">
                        <label style="display:inline-flex; align-items:center; gap:5px; font-size:12px; cursor:pointer;">
                          <input type="checkbox" ${v.is_featured ? 'checked' : ''} onchange="Admin.toggleVendorFeatured(${v.id}, this.checked)">
                          <span>Tampilkan</span>
                        </label>
                        <input type="number" min="0" max="99" value="${v.featured_order || 0}" aria-label="Urutan kurasi ${App.escapeHtml(v.store_name)}" style="width:52px; font-size:12px; padding:3px 6px; border:1px solid var(--color-border); border-radius:4px; background:var(--color-surface); color:var(--color-ink);" onchange="Admin.updateVendorOrder(${v.id}, this.value)">
                      </div>
                    </div>
                  </div>
                  <div class="mobile-data-card-actions">
                    <button type="button" class="btn btn-secondary btn-sm" onclick="document.getElementById('adm-vcover-file-${v.id}').click()">Upload Banner</button>
                    ${v.cover_image_url ? `<button type="button" class="btn btn-secondary btn-sm" style="color:var(--color-danger);" onclick="Admin.clearVendorBanner(${v.id})">Reset Banner</button>` : ''}
                    ${v.status === 'ditangguhkan'
                      ? `<button class="btn btn-primary btn-sm" onclick="Admin.setVendorStatus(${v.id}, 'aktif')">Aktifkan</button>`
                      : `<button class="btn btn-danger btn-sm" onclick="Admin.setVendorStatus(${v.id}, 'ditangguhkan')">Tangguhkan</button>`}
                  </div>
                </div>
              `).join('')}
            </div>
          </div>
        </div>

        <div class="card">
          <div class="card-header" style="display:flex; justify-content:space-between; align-items:flex-start; flex-wrap:wrap; gap:10px;">
            <div>
              <h3 class="card-title">Manajemen &amp; Bantuan Akun Pengguna</h3>
              <div style="font-size:12px; color:var(--color-muted); margin-top:2px;">Cek data nama, email, no. HP, atau toko pengguna untuk membantu pemulihan akun jika lupa.</div>
            </div>
            <span id="admin-users-count" class="badge badge-secondary" style="font-size:11.5px;">${users.length} Akun</span>
          </div>
          <div class="admin-users-toolbar">
            <div class="admin-users-search-wrap">
              <svg class="admin-users-search-icon" viewBox="0 0 24 24" width="15" height="15" fill="none" stroke="currentColor" stroke-width="2" stroke-linecap="round" stroke-linejoin="round" aria-hidden="true"><circle cx="11" cy="11" r="8"></circle><line x1="21" y1="21" x2="16.65" y2="16.65"></line></svg>
              <input type="search" id="admin-user-search" class="form-control admin-users-search-input" value="${App.escapeHtml(this.userSearchQuery || '')}" placeholder="Cari nama, email, no. HP, nama toko, kota, atau ID..." oninput="Admin.setUserSearch(this.value)">
            </div>
            <div class="admin-users-filters" role="group" aria-label="Filter peran pengguna">
              <button type="button" class="btn btn-sm ${(this.userRoleFilter || 'all') === 'all' ? 'btn-primary' : 'btn-secondary'}" onclick="Admin.setUserRoleFilter('all', this)">Semua</button>
              <button type="button" class="btn btn-sm ${this.userRoleFilter === 'buyer' ? 'btn-primary' : 'btn-secondary'}" onclick="Admin.setUserRoleFilter('buyer', this)">Pembeli</button>
              <button type="button" class="btn btn-sm ${this.userRoleFilter === 'vendor' ? 'btn-primary' : 'btn-secondary'}" onclick="Admin.setUserRoleFilter('vendor', this)">Penjual</button>
            </div>
          </div>
          <div class="card-body" style="padding:0; overflow-x:auto;" id="admin-users-list-wrap">
          </div>
        </div>
      `;
      this.renderUsersDirectory();
    }
  },

  setUserSearch(q) {
    this.userSearchQuery = String(q || '');
    this.renderUsersDirectory();
  },

  setUserRoleFilter(role, btnEl) {
    this.userRoleFilter = role || 'all';
    if (btnEl && btnEl.parentElement) {
      Array.from(btnEl.parentElement.querySelectorAll('button')).forEach((b, idx) => {
        const target = ['all', 'buyer', 'vendor'][idx];
        b.classList.toggle('btn-primary', target === this.userRoleFilter);
        b.classList.toggle('btn-secondary', target !== this.userRoleFilter);
      });
    }
    this.renderUsersDirectory();
  },

  renderUsersDirectory() {
    const wrap = document.getElementById('admin-users-list-wrap');
    const countEl = document.getElementById('admin-users-count');
    if (!wrap || !this._data) return;

    const allUsers = this._data.users || [];
    const q = String(this.userSearchQuery || '').trim().toLowerCase();
    const roleFilter = this.userRoleFilter || 'all';

    const filtered = allUsers.filter(u => {
      if (roleFilter !== 'all' && u.role !== roleFilter) return false;
      if (!q) return true;
      const haystack = [
        String(u.id || ''),
        u.name || '',
        u.email || '',
        u.phone || '',
        u.whatsapp_number || '',
        u.store_name || '',
        u.city || ''
      ].join(' ').toLowerCase();
      return haystack.includes(q);
    });

    if (countEl) {
      countEl.textContent = q || roleFilter !== 'all'
        ? `${filtered.length} dari ${allUsers.length} Akun`
        : `${allUsers.length} Akun`;
    }

    if (!filtered.length) {
      wrap.innerHTML = `
        <div style="padding:32px 16px; text-align:center; color:var(--color-muted); font-size:13px;">
          Tidak ada akun pengguna yang cocok dengan pencarian Anda.
        </div>
      `;
      return;
    }

    wrap.innerHTML = `
      <div class="desktop-table-view">
        <table class="table" style="margin:0;">
          <thead><tr><th>Nama &amp; Email</th><th>Kontak</th><th>Peran</th><th>Toko / Kota</th><th class="number-cell">Transaksi</th><th>Status</th><th style="text-align:right;">Aksi</th></tr></thead>
          <tbody>
            ${filtered.map(u => `
              <tr>
                <td>
                  <div class="admin-user-cell">
                    <div class="admin-user-avatar">${App.renderAvatarContent(u.name, u.avatar_url)}</div>
                    <div style="min-width:0;">
                      <div style="font-weight:700; color:var(--color-ink);">${App.escapeHtml(u.name)} <span style="font-size:11px; font-weight:500; color:var(--color-muted);">#${u.id}</span></div>
                      <div style="font-size:12px; color:var(--color-muted); display:flex; align-items:center; flex-wrap:wrap; gap:2px;">
                        <span>${App.escapeHtml(u.email)}</span>
                        <button type="button" class="admin-copy-chip" data-copy-val="${App.escapeHtml(u.email)}" onclick="App.copyTextValue(this.dataset.copyVal, 'Email pengguna disalin.')" title="Salin email">Salin</button>
                      </div>
                    </div>
                  </div>
                </td>
                <td style="font-size:12px; white-space:nowrap;">${App.escapeHtml(u.phone || u.whatsapp_number || '-')}</td>
                <td><span class="badge ${u.role === 'vendor' ? 'badge-warning' : 'badge-forest'}">${u.role === 'vendor' ? 'Penjual' : 'Pembeli'}</span></td>
                <td>${App.escapeHtml(u.store_name || u.city || '-')}</td>
                <td class="number-cell">${u.total_orders || 0}</td>
                <td><span class="badge ${u.status === 'active' ? 'badge-success' : 'badge-danger'}">${u.status === 'active' ? 'Aktif' : 'Ditangguhkan'}</span></td>
                <td style="text-align:right; white-space:nowrap;">
                  <button type="button" class="btn btn-secondary btn-sm" onclick="Admin.openUserDetailModal(${u.id})" style="margin-right:4px;">Cek Akun</button>
                  <button type="button" class="btn btn-secondary btn-sm" data-user-id="${u.id}" data-user-name="${App.escapeHtml(u.name)}" onclick="Admin.resetUserPassword(Number(this.dataset.userId), this.dataset.userName)" style="margin-right:4px;">Reset Sandi</button>
                  ${u.status === 'active'
                    ? `<button type="button" class="btn btn-danger btn-sm" data-user-id="${u.id}" data-user-name="${App.escapeHtml(u.name)}" onclick="Admin.setUserStatus(Number(this.dataset.userId), 'suspended', this.dataset.userName)">Ban</button>`
                    : `<button type="button" class="btn btn-primary btn-sm" data-user-id="${u.id}" data-user-name="${App.escapeHtml(u.name)}" onclick="Admin.setUserStatus(Number(this.dataset.userId), 'active', this.dataset.userName)">Aktifkan</button>`}
                </td>
              </tr>
            `).join('')}
          </tbody>
        </table>
      </div>
      <div class="mobile-cards-view" style="padding:12px;">
        ${filtered.map(u => `
          <div class="mobile-data-card">
            <div class="mobile-data-card-header">
              <div style="display:flex; align-items:center; gap:10px; min-width:0;">
                <div class="admin-user-avatar">${App.renderAvatarContent(u.name, u.avatar_url)}</div>
                <div style="min-width:0;">
                  <div class="mobile-data-card-title">${App.escapeHtml(u.name)} <span style="font-size:11px; color:var(--color-muted);">#${u.id}</span></div>
                  <div class="mobile-data-card-meta" style="word-break:break-all;">${App.escapeHtml(u.email)}</div>
                </div>
              </div>
              <span class="badge ${u.status === 'active' ? 'badge-success' : 'badge-danger'}">${u.status === 'active' ? 'Aktif' : 'Ditangguhkan'}</span>
            </div>
            <div class="mobile-data-card-body">
              <div class="mobile-data-card-row">
                <span style="color:var(--color-muted);">Peran</span>
                <strong>${u.role === 'vendor' ? 'Penjual' : 'Pembeli'}</strong>
              </div>
              <div class="mobile-data-card-row">
                <span style="color:var(--color-muted);">No. HP</span>
                <span>${App.escapeHtml(u.phone || u.whatsapp_number || '-')}</span>
              </div>
              <div class="mobile-data-card-row">
                <span style="color:var(--color-muted);">Toko / Kota</span>
                <span>${App.escapeHtml(u.store_name || u.city || '-')}</span>
              </div>
              <div class="mobile-data-card-row">
                <span style="color:var(--color-muted);">Transaksi</span>
                <strong>${u.total_orders || 0}</strong>
              </div>
            </div>
            <div class="mobile-data-card-actions">
              <button type="button" class="btn btn-secondary btn-sm" onclick="Admin.openUserDetailModal(${u.id})">Cek Akun</button>
              <button type="button" class="btn btn-secondary btn-sm" data-copy-val="${App.escapeHtml(u.email)}" onclick="App.copyTextValue(this.dataset.copyVal, 'Email pengguna disalin.')">Salin Email</button>
              <button type="button" class="btn btn-secondary btn-sm" data-user-id="${u.id}" data-user-name="${App.escapeHtml(u.name)}" onclick="Admin.resetUserPassword(Number(this.dataset.userId), this.dataset.userName)">Reset Sandi</button>
              ${u.status === 'active'
                ? `<button type="button" class="btn btn-danger btn-sm" data-user-id="${u.id}" data-user-name="${App.escapeHtml(u.name)}" onclick="Admin.setUserStatus(Number(this.dataset.userId), 'suspended', this.dataset.userName)">Ban</button>`
                : `<button type="button" class="btn btn-primary btn-sm" data-user-id="${u.id}" data-user-name="${App.escapeHtml(u.name)}" onclick="Admin.setUserStatus(Number(this.dataset.userId), 'active', this.dataset.userName)">Aktifkan</button>`}
            </div>
          </div>
        `).join('')}
      </div>
    `;
  },

  renderOrdersTab() {
    const pane = document.getElementById('admin-pane-orders');
    if (!pane || !this._data) return;
    const { orders, vendors } = this._data;

    const toLocalYmd = (iso) => {
      if (!iso) return '';
      const d = new Date(iso);
      if (Number.isNaN(d.getTime())) return String(iso).slice(0, 10);
      return `${d.getFullYear()}-${String(d.getMonth() + 1).padStart(2, '0')}-${String(d.getDate()).padStart(2, '0')}`;
    };
    const kw = (this.orderFilterSearch || '').trim().toLowerCase();
    const filtered = orders.filter(o => {
      const dateStr = toLocalYmd(o.created_at);
      if (this.orderFilterStart && dateStr < this.orderFilterStart) return false;
      if (this.orderFilterEnd && dateStr > this.orderFilterEnd) return false;
      if (this.orderFilterVendorId !== 'all' && String(o.vendor_id) !== String(this.orderFilterVendorId)) return false;
      if (this.orderFilterStatus === 'menunggu_approval') {
        if (o.payment_status !== 'menunggu_verifikasi') return false;
      } else if (this.orderFilterStatus === 'menunggu_refund') {
        if (!(o.escrow_status === 'held' && (o.order_status === 'dibatalkan' || o.order_status === 'retur'))) return false;
      } else if (this.orderFilterStatus !== 'all' && o.order_status !== this.orderFilterStatus) {
        return false;
      }
      if (kw) {
        const hay = `${o.order_number} ${o.buyer_name || ''} ${o.store_name || ''}`.toLowerCase();
        if (!hay.includes(kw)) return false;
      }
      return true;
    });

    const filteredGmv = filtered.filter(o => o.payment_status === 'diterima' && o.order_status !== 'dibatalkan' && o.order_status !== 'retur').reduce((s, o) => s + (parseFloat(o.total) || 0), 0);
    const filteredComm = filtered.filter(o => o.order_status === 'selesai').reduce((s, o) => s + (parseFloat(o.commission_amount) || 0), 0);

    const activeEl = document.activeElement;
    const restoreSearch = activeEl && activeEl.id === 'admin-order-search';
    const selStart = restoreSearch ? activeEl.selectionStart : null;
    const selEnd = restoreSearch ? activeEl.selectionEnd : null;

    pane.innerHTML = `
      <div style="margin-bottom:16px;">
        <h2 style="font-size:20px; font-weight:700; color:var(--color-ink); margin:0;">Cek Transaksi Marketplace</h2>
        <div style="font-size:13px; color:var(--color-muted);">Pantau seluruh transaksi yang terjadi dan filter berdasarkan rentang tanggal, toko, atau status pesanan.</div>
      </div>

      <div class="card" style="margin-bottom:16px;">
        <div class="card-body" style="padding:14px;">
          <div style="display:grid; grid-template-columns:repeat(auto-fit, minmax(160px, 1fr)); gap:10px; align-items:end;">
            <div>
              <label class="form-label" for="admin-order-start" style="font-size:11px;">Dari Tanggal</label>
              <input type="date" id="admin-order-start" class="form-control" style="font-size:12px;" value="${this.orderFilterStart}" onchange="Admin.orderFilterStart=this.value; Admin.renderOrdersTab();">
            </div>
            <div>
              <label class="form-label" for="admin-order-end" style="font-size:11px;">Sampai Tanggal</label>
              <input type="date" id="admin-order-end" class="form-control" style="font-size:12px;" value="${this.orderFilterEnd}" onchange="Admin.orderFilterEnd=this.value; Admin.renderOrdersTab();">
            </div>
            <div>
              <label class="form-label" for="admin-order-vendor" style="font-size:11px;">Filter Toko</label>
              <select id="admin-order-vendor" class="form-control" style="font-size:12px;" onchange="Admin.orderFilterVendorId=this.value; Admin.renderOrdersTab();">
                <option value="all" ${this.orderFilterVendorId === 'all' ? 'selected' : ''}>Semua Toko</option>
                ${vendors.map(v => `<option value="${v.id}" ${String(this.orderFilterVendorId) === String(v.id) ? 'selected' : ''}>${App.escapeHtml(v.store_name)}</option>`).join('')}
              </select>
            </div>
            <div>
              <label class="form-label" for="admin-order-status" style="font-size:11px;">Status Pesanan</label>
              <select id="admin-order-status" class="form-control" style="font-size:12px;" onchange="Admin.orderFilterStatus=this.value; Admin.renderOrdersTab();">
                <option value="all" ${this.orderFilterStatus === 'all' ? 'selected' : ''}>Semua Status</option>
                <option value="menunggu_approval" ${this.orderFilterStatus === 'menunggu_approval' ? 'selected' : ''}>Perlu Approve Pembayaran (Escrow)</option>
                <option value="menunggu_refund" ${this.orderFilterStatus === 'menunggu_refund' ? 'selected' : ''}>Menunggu Refund Admin</option>
                <option value="menunggu_pembayaran" ${this.orderFilterStatus === 'menunggu_pembayaran' ? 'selected' : ''}>Menunggu Pembayaran</option>
                <option value="menunggu_konfirmasi" ${this.orderFilterStatus === 'menunggu_konfirmasi' ? 'selected' : ''}>Menunggu Konfirmasi</option>
                <option value="diproses" ${this.orderFilterStatus === 'diproses' ? 'selected' : ''}>Diproses</option>
                <option value="dikirim" ${this.orderFilterStatus === 'dikirim' ? 'selected' : ''}>Dikirim</option>
                <option value="selesai" ${this.orderFilterStatus === 'selesai' ? 'selected' : ''}>Selesai</option>
                <option value="mengajukan_retur" ${this.orderFilterStatus === 'mengajukan_retur' ? 'selected' : ''}>Mengajukan Retur</option>
                <option value="retur" ${this.orderFilterStatus === 'retur' ? 'selected' : ''}>Retur</option>
                <option value="dibatalkan" ${this.orderFilterStatus === 'dibatalkan' ? 'selected' : ''}>Dibatalkan</option>
              </select>
            </div>
            <div>
              <label class="form-label" for="admin-order-search" style="font-size:11px;">Cari Order / Pembeli</label>
              <input type="text" id="admin-order-search" class="form-control" style="font-size:12px;" placeholder="#ORD / nama..." value="${App.escapeHtml(this.orderFilterSearch)}" oninput="Admin.orderFilterSearch=this.value; Admin.renderOrdersTab();">
            </div>
            <div>
              <button type="button" class="btn btn-secondary btn-sm btn-block" onclick="Admin.resetOrderFilters()">Reset Filter</button>
            </div>
          </div>
        </div>
      </div>

      <div class="metric-strip" style="margin-bottom:16px;">
        <div class="metric-strip-item">
          <div class="metric-strip-label">Transaksi Ditemukan</div>
          <div class="metric-strip-value">${filtered.length} Order</div>
        </div>
        <div class="metric-strip-item">
          <div class="metric-strip-label">Total GMV Terfilter</div>
          <div class="metric-strip-value">${App.formatRupiah(filteredGmv)}</div>
        </div>
        <div class="metric-strip-item">
          <div class="metric-strip-label">Komisi Terverifikasi</div>
          <div class="metric-strip-value">${App.formatRupiah(filteredComm)}</div>
        </div>
      </div>

      <div class="card">
        <div class="card-body" style="padding:0; overflow-x:auto;">
          ${filtered.length === 0 ? `
            <div style="padding:32px; text-align:center; color:var(--color-muted); font-size:13px;">Tidak ada transaksi yang cocok dengan filter ini.</div>
          ` : `
            <div class="desktop-table-view">
              <table class="table" style="margin:0;">
                <thead>
                  <tr>
                    <th>No. Order &amp; Tanggal</th>
                    <th>Pembeli</th>
                    <th>Toko Penjual</th>
                    <th>Status &amp; Escrow</th>
                    <th class="number-cell">Total</th>
                    <th class="number-cell">Komisi &amp; Hak Vendor</th>
                    <th style="text-align:right;">Aksi</th>
                  </tr>
                </thead>
                <tbody>
                  ${filtered.map(o => {
                    const needsApprove = o.payment_status === 'menunggu_verifikasi';
                    const needsRefund = o.escrow_status === 'held' && (o.order_status === 'dibatalkan' || o.order_status === 'retur');
                    const escStatus = o.escrow_status || 'unpaid';
                    const isCancelledOrReturned = o.order_status === 'dibatalkan' || o.order_status === 'retur';
                    const escLabel = needsRefund ? 'Menunggu Refund' : ((needsApprove || escStatus === 'waiting_approval') ? 'Menunggu Verifikasi' : (escStatus === 'held' ? 'Ditahan Escrow' : (escStatus === 'released' ? 'Cair ke Vendor' : (escStatus === 'refunded' ? 'Sudah Direfund' : 'Belum Bayar'))));
                    const escBadge = needsRefund ? 'badge-danger' : ((needsApprove || escStatus === 'waiting_approval') ? 'badge-warning' : (escStatus === 'held' ? 'badge-info' : (escStatus === 'released' ? 'badge-success' : 'badge-muted')));
                    const vendorNet = o.vendor_net_amount !== undefined ? o.vendor_net_amount : Math.max(0, (parseFloat(o.total) || 0) - (parseFloat(o.commission_amount) || 0));
                    return `
                    <tr>
                      <td>
                        <strong>#${App.escapeHtml(o.order_number)}</strong>
                        <div style="font-size:11px; color:var(--color-muted);">${App.formatDateTime(o.created_at)}</div>
                      </td>
                      <td>${App.escapeHtml(o.buyer_name || '-')}</td>
                      <td>${App.escapeHtml(o.store_name || '-')}</td>
                      <td>
                        <div style="display:flex; flex-direction:column; gap:3px; align-items:flex-start;">
                          <span class="badge ${o.order_status === 'selesai' ? 'badge-success' : (o.order_status === 'dibatalkan' || o.order_status === 'retur' ? 'badge-danger' : 'badge-warning')}">${App.escapeHtml(this.formatOrderStatusLabel(o.order_status))}</span>
                          <span class="badge ${escBadge}" style="font-size:10px;">${escLabel}</span>
                        </div>
                      </td>
                      <td class="number-cell"><strong>${App.formatRupiah(o.total)}</strong></td>
                      <td class="number-cell">
                        ${isCancelledOrReturned ? `
                          <div style="color:var(--color-muted);"><span style="text-decoration:line-through;">${App.formatRupiah(o.commission_amount || 0)}</span> <span style="font-size:11px;">(Rp 0)</span></div>
                          <div style="font-size:11px; color:var(--color-muted);">Batal/Retur (Hak: Rp 0)</div>
                        ` : `
                          <div>${App.formatRupiah(o.commission_amount || 0)}</div>
                          <div style="font-size:11px; color:var(--color-muted);">Hak: ${App.formatRupiah(vendorNet)}</div>
                        `}
                      </td>
                      <td style="text-align:right; white-space:nowrap;">
                        ${needsApprove ? `<button type="button" class="btn btn-primary btn-sm" onclick="Admin.openOrderModal(${o.id})">Approve Bayar</button>` : ''}
                        ${o.order_status === 'mengajukan_retur' ? `<button type="button" class="btn btn-danger btn-sm" onclick="Admin.openOrderModal(${o.id})">Tinjau Retur</button>` : ''}
                        ${needsRefund ? `<button type="button" class="btn btn-danger btn-sm" data-order-number="${App.escapeHtml(o.order_number)}" onclick="Admin.confirmOrderRefund(${o.id}, this.dataset.orderNumber)">Konfirmasi Refund</button>` : ''}
                        <button type="button" class="btn btn-secondary btn-sm" onclick="Admin.openOrderModal(${o.id})">Detail</button>
                        ${o.order_status === 'dikirim' ? `<button type="button" class="btn btn-primary btn-sm" data-order-number="${App.escapeHtml(o.order_number)}" onclick="Admin.completeDeliveredOrder(${o.id}, this.dataset.orderNumber)">Selesaikan</button>` : ''}
                      </td>
                    </tr>
                  `; }).join('')}
                </tbody>
              </table>
            </div>
            <div class="mobile-cards-view" style="padding:12px;">
              ${filtered.map(o => {
                const needsApprove = o.payment_status === 'menunggu_verifikasi';
                const needsRefund = o.escrow_status === 'held' && (o.order_status === 'dibatalkan' || o.order_status === 'retur');
                const escStatus = o.escrow_status || 'unpaid';
                const isCancelledOrReturned = o.order_status === 'dibatalkan' || o.order_status === 'retur';
                const escLabel = needsRefund ? 'Menunggu Refund' : ((needsApprove || escStatus === 'waiting_approval') ? 'Menunggu Verifikasi' : (escStatus === 'held' ? 'Ditahan Escrow' : (escStatus === 'released' ? 'Cair ke Vendor' : (escStatus === 'refunded' ? 'Sudah Direfund' : 'Belum Bayar'))));
                const escBadge = needsRefund ? 'badge-danger' : ((needsApprove || escStatus === 'waiting_approval') ? 'badge-warning' : (escStatus === 'held' ? 'badge-info' : (escStatus === 'released' ? 'badge-success' : 'badge-muted')));
                const vendorNet = o.vendor_net_amount !== undefined ? o.vendor_net_amount : Math.max(0, (parseFloat(o.total) || 0) - (parseFloat(o.commission_amount) || 0));
                return `
                  <div class="mobile-data-card">
                    <div class="mobile-data-card-header">
                      <div>
                        <div class="mobile-data-card-title">#${App.escapeHtml(o.order_number)}</div>
                        <div class="mobile-data-card-meta">${App.formatDateTime(o.created_at)}</div>
                      </div>
                      <span class="badge ${o.order_status === 'selesai' ? 'badge-success' : (o.order_status === 'dibatalkan' || o.order_status === 'retur' ? 'badge-danger' : 'badge-warning')}">${App.escapeHtml(this.formatOrderStatusLabel(o.order_status))}</span>
                    </div>
                    <div class="mobile-data-card-body">
                      <div class="mobile-data-card-row">
                        <span style="color:var(--color-muted);">Pembeli</span>
                        <strong>${App.escapeHtml(o.buyer_name || '-')}</strong>
                      </div>
                      <div class="mobile-data-card-row">
                        <span style="color:var(--color-muted);">Toko Penjual</span>
                        <span>${App.escapeHtml(o.store_name || '-')}</span>
                      </div>
                      <div class="mobile-data-card-row">
                        <span style="color:var(--color-muted);">Total</span>
                        <strong>${App.formatRupiah(o.total)}</strong>
                      </div>
                      <div class="mobile-data-card-row">
                        <span style="color:var(--color-muted);">Escrow</span>
                        <span class="badge ${escBadge}" style="font-size:10px;">${escLabel}</span>
                      </div>
                      <div class="mobile-data-card-row">
                        <span style="color:var(--color-muted);">Komisi / Hak Vendor</span>
                        <span>${isCancelledOrReturned ? 'Rp 0 / Rp 0 (Batal/Retur)' : `${App.formatRupiah(o.commission_amount || 0)} / ${App.formatRupiah(vendorNet)}`}</span>
                      </div>
                    </div>
                    <div class="mobile-data-card-actions">
                      ${needsApprove ? `<button type="button" class="btn btn-primary btn-sm" onclick="Admin.openOrderModal(${o.id})">Approve Bayar</button>` : ''}
                      ${o.order_status === 'mengajukan_retur' ? `<button type="button" class="btn btn-danger btn-sm" onclick="Admin.openOrderModal(${o.id})">Tinjau Retur</button>` : ''}
                      ${needsRefund ? `<button type="button" class="btn btn-danger btn-sm" data-order-number="${App.escapeHtml(o.order_number)}" onclick="Admin.confirmOrderRefund(${o.id}, this.dataset.orderNumber)">Konfirmasi Refund</button>` : ''}
                      <button type="button" class="btn btn-secondary btn-sm" onclick="Admin.openOrderModal(${o.id})">Detail</button>
                      ${o.order_status === 'dikirim' ? `<button type="button" class="btn btn-primary btn-sm" data-order-number="${App.escapeHtml(o.order_number)}" onclick="Admin.completeDeliveredOrder(${o.id}, this.dataset.orderNumber)">Selesaikan</button>` : ''}
                    </div>
                  </div>
                `;
              }).join('')}
            </div>
          `}
        </div>
      </div>
    `;

    if (restoreSearch) {
      const inp = document.getElementById('admin-order-search');
      if (inp) {
        inp.focus();
        if (selStart !== null && selEnd !== null && typeof inp.setSelectionRange === 'function') {
          inp.setSelectionRange(selStart, selEnd);
        }
      }
    }
  },

  resetOrderFilters() {
    this.orderFilterStart = '';
    this.orderFilterEnd = '';
    this.orderFilterVendorId = 'all';
    this.orderFilterStatus = 'all';
    this.orderFilterSearch = '';
    this.renderOrdersTab();
  },

  async openOrderModal(orderId) {
    const body = document.getElementById('modal-admin-order-body');
    if (!body) return;
    const modalTitle = document.querySelector('#modal-admin-order .modal-title');
    if (modalTitle) modalTitle.textContent = 'Detail Transaksi Marketplace';
    body.innerHTML = '<div style="padding:24px; text-align:center;">Memuat detail transaksi...</div>';
    App.showModal('modal-admin-order');
    try {
      const res = await App.api(`api/orders.php?action=detail&id=${orderId}`);
      const baseO = res.order;
      const cachedEsc = (this._data && Array.isArray(this._data.escrowOrders))
        ? this._data.escrowOrders.find(x => Number(x.id) === Number(orderId))
        : null;
      const o = cachedEsc ? { ...cachedEsc, ...baseO } : baseO;
      const latestSub = (Array.isArray(o.payment_submissions) && o.payment_submissions[0]) || o.payment_proof || null;
      const needsApprove = o.payment_status === 'menunggu_verifikasi' || (latestSub && latestSub.status === 'menunggu_verifikasi');
      const needsRefund = o.escrow_status === 'held' && (o.order_status === 'dibatalkan' || o.order_status === 'retur');
      const vendorNet = o.vendor_net_amount !== undefined ? o.vendor_net_amount : Math.max(0, (parseFloat(o.total) || 0) - (parseFloat(o.commission_amount) || 0));

      body.innerHTML = `
        <div style="display:flex; justify-content:space-between; flex-wrap:wrap; gap:10px; margin-bottom:14px;">
          <div>
            <h4 style="margin:0; font-size:18px;">#${App.escapeHtml(o.order_number)}</h4>
            <div style="font-size:12px; color:var(--color-muted);">Pembeli: <strong>${App.escapeHtml(o.buyer_name)}</strong> &bull; Toko: <strong>${App.escapeHtml(o.store_name)}</strong></div>
          </div>
          <div style="display:flex; gap:6px; flex-wrap:wrap; align-items:center;">
            <span class="badge ${o.escrow_status === 'released' ? 'badge-success' : (o.escrow_status === 'held' ? 'badge-info' : (o.escrow_status === 'refunded' ? 'badge-danger' : (o.escrow_status === 'waiting_approval' ? 'badge-warning' : 'badge-muted')))}">Escrow: ${App.escapeHtml(this.formatEscrowStatusLabel(o))}</span>
            <span class="badge ${o.order_status === 'selesai' ? 'badge-success' : (o.order_status === 'dibatalkan' || o.order_status === 'retur' ? 'badge-danger' : 'badge-warning')}">${App.escapeHtml(this.formatOrderStatusLabel(o.order_status))}</span>
          </div>
        </div>
        <div style="font-size:13px; margin-bottom:14px; padding:12px; background:var(--color-paper); border-radius:8px; border:1px solid var(--color-border);">
          <div><strong>Alamat:</strong> ${App.escapeHtml(o.shipping_address || '-')}</div>
          <div><strong>Ekspedisi / Resi:</strong> ${App.escapeHtml(o.courier_name || '-')} / ${App.escapeHtml(o.tracking_number || '-')}</div>
          <div><strong>Waktu Kirim:</strong> ${o.shipped_at ? App.formatDateTime(o.shipped_at) : '-'}</div>
        </div>

        ${latestSub ? `
          <div style="padding:12px; margin-bottom:14px; border-radius:10px; background:var(--color-primary-soft, #EFF6FF); border:1px solid var(--color-primary-line, #BFDBFE);">
            <div style="font-size:12px; font-weight:700; color:var(--color-ink-brand, #1E3A8A); margin-bottom:8px;">Bukti Transfer Pembeli</div>
            <div style="display:flex; gap:12px; flex-wrap:wrap; align-items:flex-start;">
              ${App.renderProofPreviewLink(latestSub.proof_path, {
                alt: 'Bukti Transfer',
                pdfLabel: 'Bukti Transfer (PDF)',
                width: '120px',
                height: '120px'
              })}
              <div style="flex:1; font-size:12.5px;">
                <div><strong>Metode:</strong> ${App.escapeHtml(latestSub.method_snapshot || '-')}</div>
                <div><strong>Catatan:</strong> ${App.escapeHtml(latestSub.notes || '-')}</div>
                <div><strong>Status Bukti:</strong> ${App.escapeHtml(this.formatProofStatusLabel(latestSub.status))}</div>
                <div><strong>Diunggah:</strong> ${latestSub.created_at ? App.formatDateTime(latestSub.created_at) : '-'}</div>
              </div>
            </div>
          </div>
        ` : ''}

        <div style="margin-bottom:14px;">
          ${(o.items || []).map(it => `
            <div style="display:flex; justify-content:space-between; padding:6px 0; border-bottom:1px dashed var(--color-border); font-size:13px;">
              <span>${App.escapeHtml(it.product_name_snapshot || it.product_name || 'Produk')} (${it.quantity}x)</span>
              <strong>${App.formatRupiah(it.line_total)}</strong>
            </div>
          `).join('')}
          <div style="display:flex; justify-content:space-between; padding-top:8px; font-weight:700;">
            <span>Total Transaksi</span><span>${App.formatRupiah(o.total)}</span>
          </div>
          <div style="display:flex; justify-content:space-between; font-size:12px; color:var(--color-muted);">
            <span>Komisi Platform</span><span>${App.formatRupiah(o.commission_amount || 0)}</span>
          </div>
          <div style="display:flex; justify-content:space-between; font-size:12.5px; font-weight:700; color:var(--color-success);">
            <span>Hak Bersih Penjual (Dompet)</span><span>${App.formatRupiah(vendorNet)}</span>
          </div>
        </div>

        ${(o.order_status === 'mengajukan_retur' || o.order_status === 'retur' || (o.return_request && o.return_request.status === 'mediasi_admin')) ? `
          <div style="padding:12px; margin-bottom:14px; border-radius:10px; background:var(--color-danger-bg, #FEF2F2); border:1px solid var(--color-danger-border, #FECACA);">
            <div style="display:flex; justify-content:space-between; align-items:center; gap:8px; flex-wrap:wrap; margin-bottom:6px;">
              <div style="font-size:12px; font-weight:700; color:var(--color-danger, #B91C1C);">Mediasi Pengajuan Retur Pembeli</div>
              ${(o.return_request && o.return_request.status === 'mediasi_admin') ? '<span class="badge badge-danger">ESKALASI MEDIASI ADMIN</span>' : ''}
            </div>
            <div style="font-size:13px; color:var(--color-ink); margin-bottom:4px;">
              <strong>Alasan Retur:</strong> ${App.escapeHtml((o.return_request && o.return_request.reason) || o.return_reason || '-')}
            </div>
            ${(o.return_request && o.return_request.notes) ? `<div style="font-size:12px; color:var(--color-muted);"><strong>Catatan:</strong> ${App.escapeHtml(o.return_request.notes)}</div>` : ''}
            ${(o.return_request && o.return_request.escalation_notes) ? `<div style="font-size:12px; color:var(--color-danger); margin-top:4px;"><strong>Alasan Eskalasi Pembeli:</strong> ${App.escapeHtml(o.return_request.escalation_notes)}</div>` : ''}
            ${(() => {
              const rp = o.return_request && o.return_request.proof_path;
              const previewHtml = App.renderProofPreviewLink(rp || '', {
                alt: 'Bukti Retur',
                pdfLabel: 'Bukti Retur (PDF)',
                width: '96px',
                height: '96px',
                extraStyle: 'margin-top:8px;'
              });
              if (!previewHtml) return '';
              const safeHref = App.sanitizeUrl(rp || '');
              return `
                <div style="margin-top:6px;">
                  ${previewHtml}
                  ${(!App.isPdfUrl(rp) && safeHref) ? `<div><a href="${App.escapeHtml(safeHref)}" target="_blank" rel="noopener noreferrer" style="font-size:11.5px; display:inline-block; margin-top:4px;">Buka Bukti Retur &nearr;</a></div>` : ''}
                </div>
              `;
            })()}
          </div>
        ` : ''}

        <div style="display:flex; gap:8px; flex-wrap:wrap; justify-content:flex-end;">
          ${(o.order_status === 'mengajukan_retur' || (o.return_request && o.return_request.status === 'mediasi_admin')) ? `
            <button type="button" class="btn btn-primary btn-sm" onclick="Admin.reviewReturnOrder(${o.id}, 'disetujui')">Setujui Retur</button>
            <button type="button" class="btn btn-danger btn-sm" onclick="Admin.reviewReturnOrder(${o.id}, 'ditolak')">Tolak Retur</button>
          ` : ''}
          ${needsApprove ? `
            <button type="button" class="btn btn-primary btn-sm" onclick="Admin.processOrderPayment(${o.id}, 'approve')">Approve Pembayaran Escrow</button>
            <button type="button" class="btn btn-danger btn-sm" onclick="Admin.processOrderPayment(${o.id}, 'reject')">Tolak Pembayaran</button>
          ` : ''}
          ${needsRefund ? `
            <button type="button" class="btn btn-danger btn-sm" data-order-id="${o.id}" data-order-number="${App.escapeHtml(o.order_number)}" onclick="Admin.confirmOrderRefund(Number(this.dataset.orderId), this.dataset.orderNumber)">Konfirmasi Refund ke Pembeli</button>
          ` : ''}
          ${o.order_status === 'dikirim' ? `
            <button type="button" class="btn btn-primary btn-sm" data-order-id="${o.id}" data-order-number="${App.escapeHtml(o.order_number)}" onclick="App.closeModal('modal-admin-order'); Admin.completeDeliveredOrder(Number(this.dataset.orderId), this.dataset.orderNumber)">Selesaikan Pesanan (Resi Delivered)</button>
          ` : ''}
        </div>
      `;
    } catch (err) {
      body.innerHTML = `<div style="color:var(--color-danger); padding:16px;">${App.escapeHtml(err.message)}</div>`;
    }
  },

  renderWithdrawalsTab() {
    const pane = document.getElementById('admin-pane-withdrawals');
    if (!pane || !this._data) return;
    const withdrawals = this._data.withdrawals || [];
    const pendingList = withdrawals.filter(w => w.status === 'pending');
    const pendingTotal = pendingList.reduce((s, w) => s + (parseFloat(w.amount) || 0), 0);
    const paidTotal = withdrawals.filter(w => w.status === 'paid').reduce((s, w) => s + (parseFloat(w.amount) || 0), 0);

    pane.innerHTML = `
      <div style="margin-bottom:16px;">
        <h2 style="font-size:20px; font-weight:700; color:var(--color-ink); margin:0;">Antrean Pencairan Dana Vendor (Withdraw)</h2>
        <div style="font-size:13px; color:var(--color-muted);">Verifikasi permintaan penarikan saldo dari dompet penjual dan catat nomor referensi transfer bank agar otomatis masuk ke Mini ERP Admin &amp; Vendor.</div>
      </div>

      <div class="metric-strip" style="margin-bottom:16px;">
        <div class="metric-strip-item">
          <div class="metric-strip-label">Menunggu Transfer</div>
          <div class="metric-strip-value">${pendingList.length} Ajuan</div>
        </div>
        <div class="metric-strip-item">
          <div class="metric-strip-label">Nominal Pending</div>
          <div class="metric-strip-value">${App.formatRupiah(pendingTotal)}</div>
        </div>
        <div class="metric-strip-item">
          <div class="metric-strip-label">Total Sudah Ditransfer</div>
          <div class="metric-strip-value">${App.formatRupiah(paidTotal)}</div>
        </div>
      </div>

      <div class="card">
        <div class="card-body" style="padding:0; overflow-x:auto;">
          ${withdrawals.length === 0 ? `
            <div style="padding:32px; text-align:center; color:var(--color-muted); font-size:13px;">Belum ada pengajuan withdraw dari vendor.</div>
          ` : `
            <div class="desktop-table-view">
              <table class="table" style="margin:0;">
                <thead>
                  <tr>
                    <th>Tanggal Ajuan</th>
                    <th>Toko &amp; Pemilik</th>
                    <th>Rekening Tujuan</th>
                    <th class="number-cell">Nominal</th>
                    <th>Status</th>
                    <th style="text-align:right;">Aksi</th>
                  </tr>
                </thead>
                <tbody>
                  ${withdrawals.map(w => {
                    const badge = w.status === 'paid' ? 'badge-success' : (w.status === 'rejected' ? 'badge-danger' : 'badge-warning');
                    const label = w.status === 'paid' ? 'Sudah Ditransfer' : (w.status === 'rejected' ? 'Ditolak' : 'Pending');
                    const mLabel = (w.payout_method_type || 'bank').toUpperCase();
                    let waDigits = String(w.vendor_whatsapp || '').replace(/[^0-9]/g, '');
                    if (waDigits.startsWith('0')) waDigits = '62' + waDigits.slice(1);
                    const waText = encodeURIComponent(`Halo ${w.store_name}, terkait pengajuan withdraw Anda sebesar ${App.formatRupiah(w.amount)} di Prelovedia.`);
                    const waUrl = waDigits ? `https://wa.me/${waDigits}?text=${waText}` : '';
                    return `
                      <tr>
                        <td style="font-size:12px;">${App.formatDateTime(w.requested_at)}</td>
                        <td>
                          <strong>${App.escapeHtml(w.store_name)}</strong>
                          <div style="font-size:11px; color:var(--color-muted);">${App.escapeHtml(w.owner_name || '-')}</div>
                        </td>
                        <td style="font-size:12px;">
                          <span class="badge badge-secondary" style="font-size:10px; margin-bottom:2px;">${App.escapeHtml(mLabel)}</span><br>
                          ${w.payout_method_type === 'qris' ? `
                            <strong>QRIS a/n ${App.escapeHtml(w.account_holder)}</strong>
                            ${(() => {
                              const safeQrisHref = App.sanitizeUrl(w.qris_image_url);
                              return safeQrisHref ? `
                              <div style="margin-top:4px;">
                                <a href="${App.escapeHtml(safeQrisHref)}" target="_blank" rel="noopener noreferrer" style="font-size:11px; font-weight:600;">Lihat / Scan QRIS &rarr;</a>
                              </div>` : '';
                            })()}
                          ` : `
                            <strong>${App.escapeHtml(w.bank_name)}</strong><br>
                            <span>${App.escapeHtml(w.account_number)} (a/n ${App.escapeHtml(w.account_holder)})</span>
                          `}
                        </td>
                        <td class="number-cell"><strong>${App.formatRupiah(w.amount)}</strong></td>
                        <td>
                          <span class="badge ${badge}">${label}</span>
                          ${w.transfer_ref ? `<div style="font-size:11px; color:var(--color-success); margin-top:2px;">Ref: ${App.escapeHtml(w.transfer_ref)}</div>` : ''}
                          ${(() => {
                            const safeProofHref = App.sanitizeUrl(w.transfer_proof_url);
                            return safeProofHref ? `<div><a href="${App.escapeHtml(safeProofHref)}" target="_blank" rel="noopener noreferrer" style="font-size:11px; font-weight:600;">Lihat Bukti Transfer &rarr;</a></div>` : '';
                          })()}
                          ${w.admin_note ? `<div style="font-size:11px; color:var(--color-muted);">${App.escapeHtml(w.admin_note)}</div>` : ''}
                        </td>
                        <td style="text-align:right; white-space:nowrap;">
                          ${waUrl ? `<a href="${waUrl}" target="_blank" rel="noopener noreferrer" class="btn btn-secondary btn-sm" style="border-color:var(--color-success); color:var(--color-success);">Chat WA</a>` : ''}
                          ${w.status === 'pending' ? `
                            <button type="button" class="btn btn-primary btn-sm" onclick="Admin.openWithdrawProcessModal(${w.id})">Proses &amp; Kirim Bukti</button>
                            <button type="button" class="btn btn-danger btn-sm" onclick="Admin.processWithdrawal(${w.id}, 'reject')">Tolak</button>
                          ` : ''}
                        </td>
                      </tr>
                    `;
                  }).join('')}
                </tbody>
              </table>
            </div>
            <div class="mobile-cards-view" style="padding:12px;">
              ${withdrawals.map(w => {
                const badge = w.status === 'paid' ? 'badge-success' : (w.status === 'rejected' ? 'badge-danger' : 'badge-warning');
                const label = w.status === 'paid' ? 'Sudah Ditransfer' : (w.status === 'rejected' ? 'Ditolak' : 'Pending');
                const mLabel = (w.payout_method_type || 'bank').toUpperCase();
                let waDigits = String(w.vendor_whatsapp || '').replace(/[^0-9]/g, '');
                if (waDigits.startsWith('0')) waDigits = '62' + waDigits.slice(1);
                const waText = encodeURIComponent(`Halo ${w.store_name}, terkait pengajuan withdraw Anda sebesar ${App.formatRupiah(w.amount)} di Prelovedia.`);
                const waUrl = waDigits ? `https://wa.me/${waDigits}?text=${waText}` : '';
                const safeQrisHref = App.sanitizeUrl(w.qris_image_url);
                const safeProofHref = App.sanitizeUrl(w.transfer_proof_url);
                return `
                  <div class="mobile-data-card">
                    <div class="mobile-data-card-header">
                      <div>
                        <div class="mobile-data-card-title">${App.escapeHtml(w.store_name)}</div>
                        <div class="mobile-data-card-meta">${App.formatDateTime(w.requested_at)} &bull; ${App.escapeHtml(w.owner_name || '-')}</div>
                      </div>
                      <span class="badge ${badge}">${label}</span>
                    </div>
                    <div class="mobile-data-card-body">
                      <div class="mobile-data-card-row">
                        <span style="color:var(--color-muted);">Nominal</span>
                        <strong>${App.formatRupiah(w.amount)}</strong>
                      </div>
                      <div class="mobile-data-card-row">
                        <span style="color:var(--color-muted);">Tujuan (${App.escapeHtml(mLabel)})</span>
                        <span>${w.payout_method_type === 'qris' ? `QRIS a/n ${App.escapeHtml(w.account_holder)}` : `${App.escapeHtml(w.bank_name)} &bull; ${App.escapeHtml(w.account_number)}`}</span>
                      </div>
                    </div>
                    <div class="mobile-data-card-actions">
                      ${safeQrisHref ? `<a href="${App.escapeHtml(safeQrisHref)}" target="_blank" rel="noopener noreferrer" class="btn btn-secondary btn-sm">QRIS</a>` : ''}
                      ${safeProofHref ? `<a href="${App.escapeHtml(safeProofHref)}" target="_blank" rel="noopener noreferrer" class="btn btn-secondary btn-sm">Bukti</a>` : ''}
                      ${waUrl ? `<a href="${waUrl}" target="_blank" rel="noopener noreferrer" class="btn btn-secondary btn-sm" style="border-color:var(--color-success); color:var(--color-success);">Chat WA</a>` : ''}
                      ${w.status === 'pending' ? `
                        <button type="button" class="btn btn-primary btn-sm" onclick="Admin.openWithdrawProcessModal(${w.id})">Proses &amp; Kirim Bukti</button>
                        <button type="button" class="btn btn-danger btn-sm" onclick="Admin.processWithdrawal(${w.id}, 'reject')">Tolak</button>
                      ` : ''}
                    </div>
                  </div>
                `;
              }).join('')}
            </div>
          `}
        </div>
      </div>
    `;
  },

  async saveEscrowSettings(e) {
    e.preventDefault();
    const payload = {
      commission_threshold: parseFloat(document.getElementById('esc-threshold')?.value || 100000),
      commission_flat_fee: parseFloat(document.getElementById('esc-flat-fee')?.value || 3000),
      commission_rate: parseFloat(document.getElementById('esc-rate')?.value || 5),
      commission_cap: parseFloat(document.getElementById('esc-cap')?.value || 50000),
      min_withdraw_amount: parseFloat(document.getElementById('esc-min-wd')?.value || 20000),
      escrow_bank_name: (document.getElementById('esc-bank-name')?.value || '').trim(),
      escrow_account_number: (document.getElementById('esc-acc-number')?.value || '').trim(),
      escrow_account_holder: (document.getElementById('esc-acc-holder')?.value || '').trim(),
      escrow_admin_whatsapp: (document.getElementById('esc-admin-wa')?.value || '').trim(),
      escrow_instructions: (document.getElementById('esc-instructions')?.value || '').trim()
    };
    try {
      const res = await App.api('api/escrow.php?action=admin_update_platform_settings', 'POST', payload);
      if (!res || res.success === false) throw new Error((res && res.message) || 'Gagal menyimpan pengaturan.');
      App.toast(res.message || 'Pengaturan komisi & Escrow disimpan.', 'success');
      await this.loadWorkbenchData();
    } catch (err) {
      App.toast(err.message, 'error');
    }
  },

  async processOrderPayment(orderId, decision) {
    let reason = '';
    if (decision === 'reject') {
      const inputReason = await App.prompt('Masukkan alasan penolakan bukti transfer:', {
        title: 'Tolak Bukti Pembayaran',
        placeholder: 'Contoh: Nominal transfer tidak sesuai atau bukti buram.',
        confirmText: 'Tolak Bukti'
      });
      if (inputReason === null) return;
      reason = String(inputReason || '').trim();
      if (!reason) {
        App.toast('Alasan penolakan wajib diisi.', 'warning');
        return;
      }
    }
    try {
      const res = await App.api('api/escrow.php?action=admin_approve_payment', 'POST', {
        order_id: orderId,
        decision,
        reason: reason.trim()
      });
      if (!res || res.success === false) throw new Error((res && res.message) || 'Gagal memproses pembayaran.');
      App.toast(res.message, 'success');
      App.closeModal('modal-admin-order');
      await this.loadWorkbenchData();
    } catch (err) {
      App.toast(err.message, 'error');
    }
  },

  async confirmOrderRefund(orderId, orderNumber) {
    const refInput = await App.prompt(`Pastikan penjual sudah mengonfirmasi penerimaan barang retur (jika refund akibat retur) sebelum mencairkan dana ke pembeli.\n\nMasukkan referensi transfer refund untuk pesanan #${orderNumber || orderId} (opsional):`, {
      title: 'Konfirmasi Refund Pembeli',
      placeholder: 'Contoh: TRF-REF-12345 (boleh dikosongkan)',
      confirmText: 'Konfirmasi Refund',
      allowEmpty: true
    });
    if (refInput === null) return;
    const ref = String(refInput || '').trim();
    try {
      const res = await App.api('api/escrow.php?action=admin_confirm_refund', 'POST', {
        order_id: orderId,
        refund_reference: ref,
        refund_note: 'Refund disetujui & ditransfer oleh Admin Escrow'
      });
      if (!res || res.success === false) throw new Error((res && res.message) || 'Gagal mengonfirmasi refund.');
      App.toast(res.message, 'success');
      App.closeModal('modal-admin-order');
      await this.loadWorkbenchData();
    } catch (err) {
      App.toast(err.message, 'error');
    }
  },

  async reviewReturnOrder(orderId, decision) {
    const isApprove = decision === 'disetujui' || decision === 'approve';
    const note = await App.prompt(
      isApprove ? 'Masukkan catatan mediasi persetujuan retur (opsional):' : 'Masukkan alasan penolakan retur:',
      {
        title: isApprove ? 'Setujui Retur Pembeli' : 'Tolak Pengajuan Retur',
        placeholder: isApprove ? 'Contoh: Barang terbukti cacat sesuai foto.' : 'Contoh: Kondisi sesuai deskripsi.',
        confirmText: isApprove ? 'Setujui Retur' : 'Tolak Retur',
        defaultValue: isApprove ? 'Disetujui Admin melalui mediasi' : ''
      }
    );
    if (note === null) return;
    if (!isApprove && !String(note).trim()) {
      App.toast('Alasan penolakan retur wajib diisi.', 'warning');
      return;
    }
    try {
      const res = await App.api('api/orders.php?action=review_return', 'POST', {
        order_id: orderId,
        decision: isApprove ? 'disetujui' : 'ditolak',
        notes: String(note || '').trim()
      });
      if (!res || res.success === false) throw new Error((res && res.message) || 'Gagal memproses mediasi retur.');
      App.toast(res.message, 'success');
      App.closeModal('modal-admin-order');
      await this.loadWorkbenchData();
    } catch (err) {
      App.toast(err.message, 'error');
    }
  },

  openWithdrawProcessModal(withdrawalId) {
    const w = (this._data && Array.isArray(this._data.withdrawals))
      ? this._data.withdrawals.find(x => Number(x.id) === Number(withdrawalId))
      : null;
    const body = document.getElementById('modal-admin-order-body');
    if (!w || !body) return;
    const modalTitle = document.querySelector('#modal-admin-order .modal-title');
    if (modalTitle) modalTitle.textContent = 'Proses Transfer Withdraw Vendor';

    let waDigits = String(w.vendor_whatsapp || '').replace(/[^0-9]/g, '');
    if (waDigits.startsWith('0')) waDigits = '62' + waDigits.slice(1);
    const waText = encodeURIComponent(`Halo ${w.store_name}, dana withdraw sebesar ${App.formatRupiah(w.amount)} sedang diproses oleh Admin Prelovedia.`);
    const waUrl = waDigits ? `https://wa.me/${waDigits}?text=${waText}` : '';

    body.innerHTML = `
      <div style="margin-bottom:14px;">
        <h4 style="margin:0 0 4px; font-size:17px;">Proses Transfer Withdraw Vendor</h4>
        <div style="font-size:12.5px; color:var(--color-muted);">Toko: <strong>${App.escapeHtml(w.store_name)}</strong> (${App.escapeHtml(w.owner_name || '-')})</div>
      </div>

      <div style="padding:12px 14px; border-radius:10px; background:var(--color-paper); border:1px solid var(--color-border); margin-bottom:14px; font-size:13px;">
        <div style="display:flex; justify-content:space-between; align-items:center; margin-bottom:8px;">
          <span>Nominal Harus Ditransfer:</span>
          <strong style="font-size:18px; color:var(--color-primary);">${App.formatRupiah(w.amount)}</strong>
        </div>
        <div><strong>Metode:</strong> ${App.escapeHtml((w.payout_method_type || 'bank').toUpperCase())}</div>
        ${w.payout_method_type === 'qris' ? `
          <div><strong>Atas Nama:</strong> ${App.escapeHtml(w.account_holder)}</div>
          ${(() => {
            const safeQrisHref = App.sanitizeUrl(w.qris_image_url);
            const safeQrisImg = App.sanitizeUrl(w.qris_image_url, { allowDataImage: true });
            if (!safeQrisImg) return '';
            const imgEl = `<img src="${App.escapeHtml(safeQrisImg)}" alt="QRIS Toko" style="width:150px; height:150px; object-fit:contain; border-radius:8px; border:1px solid var(--color-border); background:#FFFFFF;">`;
            return `<div style="margin-top:8px;">
              ${safeQrisHref ? `<a href="${App.escapeHtml(safeQrisHref)}" target="_blank" rel="noopener noreferrer">${imgEl}</a>` : imgEl}
              <div style="font-size:11px; color:var(--color-muted); margin-top:2px;">Klik gambar QRIS untuk memperbesar &amp; scan.</div>
            </div>`;
          })()}
        ` : `
          <div><strong>Bank / E-Wallet:</strong> ${App.escapeHtml(w.bank_name)}</div>
          <div><strong>Nomor Rekening / HP:</strong> ${App.escapeHtml(w.account_number)} (a/n ${App.escapeHtml(w.account_holder)})</div>
        `}
        ${waUrl ? `
          <div style="margin-top:10px;">
            <a href="${waUrl}" target="_blank" rel="noopener noreferrer" class="btn btn-secondary btn-sm" style="border-color:var(--color-success); color:var(--color-success);">Chat WA Vendor (Kirim Bukti via WA) &rarr;</a>
          </div>
        ` : ''}
      </div>

      <form onsubmit="Admin.submitWithdrawTransfer(event, ${w.id})">
        <div class="form-group" style="margin-bottom:10px;">
          <label class="form-label" for="adm-wd-ref" style="font-size:12px;">Nomor Referensi Transfer (Opsional jika upload bukti / WA)</label>
          <input type="text" id="adm-wd-ref" class="form-control" placeholder="Contoh: TRF-BCA-998877">
        </div>
        <div class="form-group" style="margin-bottom:10px;">
          <label class="form-label" for="adm-wd-proof-file" style="font-size:12px;">Upload Bukti Transfer Admin (Foto atau PDF, Opsional)</label>
          <input type="hidden" id="adm-wd-proof-data" value="">
          <input type="file" id="adm-wd-proof-file" class="form-control" accept="${App.PROOF_FILE_ACCEPT}" onchange="Admin.handleWithdrawProofUpload(this)" style="font-size:12px;">
          <img id="adm-wd-proof-preview" src="" alt="Preview Bukti Transfer" style="display:none; width:140px; height:140px; object-fit:contain; border-radius:8px; border:1px solid var(--color-border); margin-top:8px;">
          <div id="adm-wd-proof-pdf" style="display:none; padding:10px 12px; border-radius:8px; border:1px solid var(--color-border); background:var(--color-paper); font-size:12px; font-weight:600; margin-top:8px;"></div>
        </div>
        <div class="form-group" style="margin-bottom:14px;">
          <label class="form-label" for="adm-wd-note" style="font-size:12px;">Catatan Admin (Opsional)</label>
          <input type="text" id="adm-wd-note" class="form-control" placeholder="Contoh: Sudah ditransfer via BCA / bukti dikirim lewat WA">
        </div>
        <div style="display:flex; gap:8px; justify-content:flex-end;">
          <button type="button" class="btn btn-secondary btn-sm" onclick="App.closeModal('modal-admin-order')">Batal</button>
          <button type="submit" id="btn-submit-wd-paid" class="btn btn-primary btn-sm">Konfirmasi Sudah Ditransfer</button>
        </div>
      </form>
    `;
    App.showModal('modal-admin-order');
  },

  async handleWithdrawProofUpload(input) {
    if (!input || !input.files || !input.files[0]) return;
    const file = input.files[0];
    try {
      const dataUrl = await App.prepareProofFile(file);
      const hidden = document.getElementById('adm-wd-proof-data');
      const preview = document.getElementById('adm-wd-proof-preview');
      const pdfPreview = document.getElementById('adm-wd-proof-pdf');
      if (hidden) hidden.value = dataUrl;
      if (App.isPdfUrl(dataUrl)) {
        if (preview) {
          preview.style.display = 'none';
          preview.removeAttribute('src');
        }
        if (pdfPreview) {
          const sizeKb = Math.max(1, Math.round(file.size / 1024));
          pdfPreview.textContent = `Dokumen PDF siap diunggah: ${file.name} (${sizeKb} KB)`;
          pdfPreview.style.display = 'block';
        }
      } else {
        if (pdfPreview) {
          pdfPreview.style.display = 'none';
          pdfPreview.textContent = '';
        }
        if (preview) {
          preview.onerror = () => {
            preview.style.display = 'none';
            if (pdfPreview) {
              pdfPreview.textContent = `Berkas siap diunggah: ${file.name}`;
              pdfPreview.style.display = 'block';
            }
          };
          preview.src = dataUrl;
          preview.style.display = 'block';
        }
      }
    } catch (err) {
      App.toast('Gagal memproses berkas bukti: ' + err.message, 'error');
    }
  },

  async submitWithdrawTransfer(e, withdrawalId) {
    e.preventDefault();
    const transferRef = (document.getElementById('adm-wd-ref')?.value || '').trim();
    const transferProofUrl = (document.getElementById('adm-wd-proof-data')?.value || '').trim();
    const adminNote = (document.getElementById('adm-wd-note')?.value || '').trim();
    const btn = document.getElementById('btn-submit-wd-paid');
    if (btn) btn.disabled = true;

    try {
      const res = await App.api('api/escrow.php?action=admin_process_withdraw', 'POST', {
        withdrawal_id: withdrawalId,
        decision: 'paid',
        transfer_ref: transferRef,
        transfer_proof_url: transferProofUrl,
        admin_note: adminNote || (transferProofUrl ? 'Bukti transfer diunggah di sistem' : 'Dikonfirmasi Admin')
      });
      if (!res || res.success === false) throw new Error((res && res.message) || 'Gagal memproses withdraw.');
      App.toast(res.message, 'success');
      App.closeModal('modal-admin-order');
      await this.loadWorkbenchData();
    } catch (err) {
      App.toast(err.message, 'error');
      if (btn) btn.disabled = false;
    }
  },

  async processWithdrawal(withdrawalId, decision) {
    let transferRef = '';
    let adminNote = '';
    if (decision === 'paid') {
      const refInput = await App.prompt('Masukkan nomor referensi transfer bank ke vendor (contoh: TRF-BCA-12345):', {
        title: 'Konfirmasi Transfer Withdraw',
        placeholder: 'Contoh: TRF-BCA-12345',
        confirmText: 'Konfirmasi Transfer'
      });
      if (refInput === null) return;
      transferRef = String(refInput || '').trim();
      if (!transferRef) {
        App.toast('Referensi transfer wajib diisi saat menandai sudah ditransfer.', 'warning');
        return;
      }
    } else {
      const noteInput = await App.prompt('Masukkan alasan penolakan withdraw:', {
        title: 'Tolak Pengajuan Withdraw',
        placeholder: 'Contoh: Nomor rekening tidak sesuai nama pemilik toko.',
        confirmText: 'Tolak Withdraw'
      });
      if (noteInput === null) return;
      adminNote = String(noteInput || '').trim();
      if (!adminNote) {
        App.toast('Alasan penolakan wajib diisi.', 'warning');
        return;
      }
    }
    try {
      const res = await App.api('api/escrow.php?action=admin_process_withdraw', 'POST', {
        withdrawal_id: withdrawalId,
        decision,
        transfer_ref: transferRef.trim(),
        admin_note: adminNote.trim()
      });
      if (!res || res.success === false) throw new Error((res && res.message) || 'Gagal memproses withdraw.');
      App.toast(res.message, 'success');
      await this.loadWorkbenchData();
    } catch (err) {
      App.toast(err.message, 'error');
    }
  },

  async loadDashboard() {
    if (this.isWorkbenchMode()) {
      return this.loadWorkbenchData();
    }
    const pane = document.getElementById('view-admin');
    if (!pane) return;

    pane.innerHTML = '<div style="text-align:center; padding:32px;">Memuat dashboard operasional admin...</div>';

    try {
      const [ovRes, venRes, usrRes, banRes, ordRes] = await Promise.all([
        App.api('api/admin.php?action=overview'),
        App.api('api/admin.php?action=vendors'),
        App.api('api/admin.php?action=users'),
        App.api('api/banners.php?action=list'),
        App.api('api/orders.php?action=list')
      ]);

      const kpi = ovRes.kpi || {};
      this._trendingMode = kpi.trending_stores_mode || 'random';
      this._trendingLimit = parseInt(kpi.trending_stores_limit, 10) || 4;
      const vendors = venRes.vendors || [];
      const users = usrRes.users || [];
      const banners = banRes.banners || [];
      const shippedOrders = (ordRes.orders || []).filter(o => o.order_status === 'dikirim');

      pane.innerHTML = `
        <div class="container" style="padding-top:24px; padding-bottom:48px;">
          <div style="display:flex; justify-content:space-between; align-items:center; flex-wrap:wrap; gap:12px; margin-bottom:24px;">
            <div>
              <span class="badge badge-warning" style="font-size:12px;">Hak Akses: Administrator</span>
              <h2 style="font-size:26px; color:var(--color-ink); margin-top:4px;">Dashboard Operasional Marketplace</h2>
              <div style="font-size:13px; color:var(--color-muted);">Pengelolaan akun platform, status vendor, dan pengaturan komisi transaksi.</div>
            </div>
            <div style="display:flex; align-items:center; gap:8px; flex-wrap:wrap;">
              <a href="admin.html" class="btn btn-primary btn-sm">Buka CMS Admin Penuh &rarr;</a>
              <a href="admin-erp.html" class="btn btn-secondary btn-sm">Mini ERP Admin &rarr;</a>
              <button type="button" class="btn btn-secondary btn-sm" onclick="Admin.downloadDatabaseBackup()">Backup JSON</button>
              <button type="button" class="btn btn-secondary btn-sm" onclick="App.navigate('catalog')">&larr; Katalog</button>
            </div>
          </div>

          <!-- KPI Cards -->
          <div class="kpi-grid">
            <div class="kpi-card">
              <div class="kpi-label">Total Pembeli Terdaftar</div>
              <div class="kpi-value">${kpi.total_buyers}</div>
              <div class="kpi-sub">Pengguna aktif</div>
            </div>
            <div class="kpi-card">
              <div class="kpi-label">Total Toko / Penjual</div>
              <div class="kpi-value">${kpi.total_vendors}</div>
              <div class="kpi-sub">UMKM terdaftar</div>
            </div>
            <div class="kpi-card">
              <div class="kpi-label">Barang Preloved Aktif</div>
              <div class="kpi-value">${kpi.active_products}</div>
              <div class="kpi-sub">Tayang di katalog</div>
            </div>
            <div class="kpi-card">
              <div class="kpi-label">Total Komisi Platform Terkumpul</div>
              <div class="kpi-value" style="color:var(--color-clay);">${App.formatRupiah(kpi.total_commission)}</div>
              <div class="kpi-sub">Dari total GMV ${App.formatRupiah(kpi.total_gmv)}</div>
            </div>
          </div>

          <!-- Commission Rate & Order Policies Config Cards -->
          <div class="input-row input-row-2" style="margin-bottom:32px;">
            <div class="card">
              <div class="card-header">
                <h3 class="card-title">Pengaturan Tarif Komisi Marketplace</h3>
              </div>
              <div class="card-body">
                <form onsubmit="Admin.updateCommission(event)" style="display:flex; align-items:center; gap:16px;">
                  <div style="flex:1;">
                    <label class="form-label" for="adm-commission">Persentase Komisi (%)</label>
                    <input type="number" id="adm-commission" class="form-control" value="${kpi.commission_rate}" min="0" max="50" step="0.5" required>
                  </div>
                  <div style="align-self:flex-end;">
                    <button type="submit" class="btn btn-primary">Simpan Tarif</button>
                  </div>
                </form>
                <div style="font-size:12px; color:var(--color-muted); margin-top:8px;">
                  Perubahan tarif komisi hanya berlaku untuk pesanan baru dan tidak mengubah riwayat snapshot pesanan terdahulu.
                </div>
              </div>
            </div>

            <div class="card">
              <div class="card-header">
                <h3 class="card-title">Kebijakan Garansi Retur &amp; Penyelesaian Pesanan</h3>
              </div>
              <div class="card-body">
                <form onsubmit="Admin.updateOrderRules(event)">
                  <div style="margin-bottom:12px;">
                    <label class="form-label" for="adm-return-days-legacy" style="font-size:12px;">Masa Garansi Retur (Hari)</label>
                    <input type="number" id="adm-return-days-legacy" name="return_window_days" class="form-control" value="${kpi.return_window_days || 2}" min="1" max="14" required>
                    <span style="font-size:11px; color:var(--color-muted);">Batas waktu pembeli mengajukan retur sejak barang dikirim (status Dikirim)</span>
                  </div>
                  <button type="submit" class="btn btn-primary btn-sm">Simpan Masa Retur &rarr;</button>
                </form>
                <div style="font-size:12px; color:var(--color-muted); margin-top:8px;">
                  Selesai otomatis dinonaktifkan. Pesanan selesai saat dikonfirmasi Pembeli atau diselesaikan manual oleh Admin di panel bawah setelah resi terbukti terkirim.
                </div>
              </div>
            </div>
          </div>

          <!-- Admin Fallback: Complete Delivered Orders -->
          <div class="card" style="margin-bottom:24px;">
            <div class="card-header" style="display:flex; justify-content:space-between; align-items:center; flex-wrap:wrap; gap:8px;">
              <div>
                <h3 class="card-title">Pengawasan Pengiriman &amp; Penyelesaian Pesanan (Cadangan Admin)</h3>
                <div style="font-size:12px; color:var(--color-muted); margin-top:2px;">Jika pembeli lupa konfirmasi selesai padahal resi sudah berstatus Delivered/Terkirim, Admin dapat menyelesaikan pesanan di sini.</div>
              </div>
              <span class="badge ${shippedOrders.length > 0 ? 'badge-warning' : 'badge-success'}">${shippedOrders.length} Sedang Dikirim</span>
            </div>
            <div class="card-body" style="padding:0; overflow-x:auto;">
              ${shippedOrders.length === 0 ? `
                <div style="padding:20px; text-align:center; font-size:13px; color:var(--color-muted);">Tidak ada pesanan yang sedang dalam pengiriman saat ini.</div>
              ` : `
                <table class="table" style="margin:0;">
                  <thead>
                    <tr>
                      <th>No. Pesanan</th>
                      <th>Pembeli &amp; Toko</th>
                      <th>Ekspedisi &amp; Resi</th>
                      <th>Waktu Kirim</th>
                      <th class="number-cell">Total</th>
                      <th style="text-align:right;">Aksi Cadangan</th>
                    </tr>
                  </thead>
                  <tbody>
                    ${shippedOrders.map(o => `
                      <tr>
                        <td><strong>#${App.escapeHtml(o.order_number)}</strong></td>
                        <td>
                          <div>${App.escapeHtml(o.buyer_name || '-')}</div>
                          <div style="font-size:11px; color:var(--color-muted);">Toko: ${App.escapeHtml(o.store_name || '-')}</div>
                        </td>
                        <td>
                          <div><strong>${App.escapeHtml(o.courier_name || '-')}</strong></div>
                          <div style="font-size:11px; color:var(--color-muted);">Resi: ${App.escapeHtml(o.tracking_number || '-')}</div>
                        </td>
                        <td style="font-size:12px;">${App.formatDateTime(o.shipped_at || o.created_at)}</td>
                        <td class="number-cell"><strong>${App.formatRupiah(o.total)}</strong></td>
                        <td style="text-align:right;">
                          <button type="button" class="btn btn-primary btn-sm" data-order-number="${App.escapeHtml(o.order_number)}" onclick="Admin.completeDeliveredOrder(${o.id}, this.dataset.orderNumber)">Selesaikan (Resi Delivered)</button>
                        </td>
                      </tr>
                    `).join('')}
                  </tbody>
                </table>
              `}
            </div>
          </div>

          <!-- Login Showcase Image Configuration (login.html) -->
          <div class="card" style="margin-bottom:24px;">
            <div class="card-header">
              <div>
                <h3 class="card-title">Pengaturan Foto Showcase Halaman Login (login.html)</h3>
                <div style="font-size:12px; color:var(--color-muted); margin-top:2px;">Atur gambar kurasi yang tampil di sisi kiri halaman masuk mandiri login.html.</div>
              </div>
            </div>
            <div class="card-body">
              <form onsubmit="Admin.updateLoginShowcase(event)" style="display:flex; flex-wrap:wrap; gap:20px; align-items:center;">
                <div style="width:100px; height:100px; border-radius:18px; overflow:hidden; border:1px solid var(--color-border); flex-shrink:0; background:var(--color-primary-soft); box-shadow:0 2px 6px rgba(0,0,0,0.06);">
                  <img id="adm-login-preview" src="${App.escapeHtml(!kpi.login_showcase_image || kpi.login_showcase_image === 'mascot:rotate' ? 'assets/images/login-mascot-1.jpg' : kpi.login_showcase_image)}" alt="Preview Login Showcase" style="width:100%; height:100%; object-fit:cover;">
                </div>
                <div style="flex:1; min-width:260px;">
                  <label class="form-label" for="adm-login-img-file" style="font-size:12px;">Upload Foto Showcase Login (Kualitas HD Asli Tanpa Kompresi &le; 2,2 MB)</label>
                  <input type="hidden" id="adm-login-img-data" value="${App.escapeHtml(kpi.login_showcase_image || 'mascot:rotate')}">
                  <input type="file" id="adm-login-img-file" accept="image/*" style="display:none;" onchange="Admin.handleLoginImageUpload(this)">
                  <div style="display:flex; flex-wrap:wrap; gap:10px; align-items:center; margin-bottom:10px;">
                    <button type="button" class="btn btn-secondary btn-sm" onclick="document.getElementById('adm-login-img-file')?.click()" style="display:inline-flex; align-items:center; gap:6px;">
                      <svg viewBox="0 0 24 24" width="14" height="14" fill="none" stroke="currentColor" stroke-width="2" stroke-linecap="round" stroke-linejoin="round" aria-hidden="true"><path d="M21 15v4a2 2 0 0 1-2 2H5a2 2 0 0 1-2-2v-4"></path><polyline points="17 8 12 3 7 8"></polyline><line x1="12" y1="3" x2="12" y2="15"></line></svg>
                      <span>Upload Foto dari Perangkat</span>
                    </button>
                    <span id="adm-login-file-name" style="font-size:12px; color:var(--color-muted);">${!kpi.login_showcase_image || kpi.login_showcase_image === 'mascot:rotate' ? 'Rotasi otomatis 3 maskot Prelovedia aktif' : 'Foto kustom aktif saat ini digunakan (JPG/PNG/WEBP)'}</span>
                  </div>
                  <div style="display:flex; flex-wrap:wrap; gap:6px; align-items:center;">
                    <span style="font-size:11px; color:var(--color-muted);">Atau Pilih Preset Maskot:</span>
                    <button type="button" class="btn-demo-chip" style="font-size:11px; padding:2px 8px;" onclick="Admin.setLoginPreset('mascot:rotate', 'Rotasi Otomatis 3 Maskot')">Rotasi 3 Maskot</button>
                    <button type="button" class="btn-demo-chip" style="font-size:11px; padding:2px 8px;" onclick="Admin.setLoginPreset('assets/images/login-mascot-1.jpg', 'Maskot Belanja')">Maskot Belanja</button>
                    <button type="button" class="btn-demo-chip" style="font-size:11px; padding:2px 8px;" onclick="Admin.setLoginPreset('assets/images/login-mascot-2.jpg', 'Maskot Paket')">Maskot Paket</button>
                    <button type="button" class="btn-demo-chip" style="font-size:11px; padding:2px 8px;" onclick="Admin.setLoginPreset('assets/images/login-mascot-3.jpg', 'Maskot Jempol')">Maskot Jempol</button>
                  </div>
                </div>
                <div>
                  <button type="submit" class="btn btn-primary" style="padding:10px 20px;">Simpan Foto Login</button>
                </div>
              </form>
            </div>
          </div>

          <!-- Free Gmail OTP Webhook Config (Google Apps Script) -->
          <div class="card" style="margin-bottom:32px;">
            <div class="card-header" style="display:flex; justify-content:space-between; align-items:center; flex-wrap:wrap; gap:8px;">
              <div>
                <h3 class="card-title">Konfigurasi OTP Gmail Gratis (Google Apps Script)</h3>
                <div style="font-size:12px; color:var(--color-muted); margin-top:2px;">Opsional: sambungkan URL Web App Google Apps Script untuk mengirim OTP 6 digit ke inbox @gmail.com saat Lupa Kata Sandi.</div>
              </div>
              <span class="badge ${kpi.otp_webhook_configured ? 'badge-success' : 'badge-warning'}">${kpi.otp_webhook_configured ? 'Aktif' : 'Mode Cadangan (Kode Pemulihan)'}</span>
            </div>
            <div class="card-body">
              <form onsubmit="Admin.saveOtpWebhook(event)" class="input-row input-row-2" style="align-items:end; gap:12px;">
                <div>
                  <label class="form-label" for="adm-otp-webhook-url" style="font-size:12px;">URL Web App Google Apps Script</label>
                  <input type="url" id="adm-otp-webhook-url" class="form-control" value="${App.escapeHtml(kpi.otp_webhook_url || '')}" placeholder="https://script.google.com/macros/s/.../exec">
                </div>
                <div>
                  <label class="form-label" for="adm-otp-webhook-secret" style="font-size:12px;">OTP Webhook Secret (Opsional)</label>
                  <input type="password" id="adm-otp-webhook-secret" class="form-control" placeholder="Kosongkan jika tidak diubah">
                </div>
                <div style="grid-column: 1 / -1; display:flex; justify-content:space-between; align-items:center; flex-wrap:wrap; gap:10px; margin-top:4px;">
                  <span style="font-size:12px; color:var(--color-muted);">Jika dikosongkan, sistem otomatis berjalan dengan Kode Pemulihan 8 karakter &amp; Reset oleh Admin tanpa error.</span>
                  <button type="submit" class="btn btn-primary btn-sm">Simpan Konfigurasi OTP</button>
                </div>
              </form>
            </div>
          </div>

          <!-- Promotional Banners CMS Management (Image 2 Requirement) -->
          <div class="card" style="margin-bottom:32px;">
            <div class="card-header" style="display:flex; justify-content:space-between; align-items:center;">
              <div>
                <h3 class="card-title">Manajemen Banner Promosi &amp; Diskon Beranda</h3>
                <div style="font-size:12px; color:var(--color-muted); margin-top:2px;">Atur banner kurasi, promo diskon, dan kampanye produk yang tampil di hero beranda Prelovedia.</div>
              </div>
              <button type="button" class="btn btn-primary btn-sm" onclick="Admin.showBannerForm()">+ Tambah Banner Baru</button>
            </div>
            <div class="card-body" style="padding:0; overflow-x:auto;">
              <div class="desktop-table-view">
                <table class="table" style="margin:0;">
                  <thead>
                    <tr>
                      <th style="width:100px;">Gambar</th>
                      <th>Judul &amp; Deskripsi Promo</th>
                      <th>Penempatan</th>
                      <th>Tombol CTA</th>
                      <th>Target Aksi</th>
                      <th>Status</th>
                      <th style="text-align:right;">Aksi</th>
                    </tr>
                  </thead>
                  <tbody>
                    ${banners.map(b => `
                      <tr>
                        <td>
                          <img src="${App.escapeHtml(b.image_url)}" alt="Banner" style="width:80px; height:45px; object-fit:cover; border-radius:6px; border:1px solid var(--color-border);">
                        </td>
                        <td>
                          <strong>${App.escapeHtml(b.title)}</strong>
                          <div style="font-size:12px; color:var(--color-muted);">${App.escapeHtml(b.subtitle)}</div>
                        </td>
                        <td>
                          <span class="badge ${b.placement === 'deals' ? 'badge-forest' : 'badge-secondary'}">
                            ${b.placement === 'deals' ? 'Halaman Deals' : 'Beranda (Home)'}
                          </span>
                        </td>
                        <td><span class="badge badge-secondary">${App.escapeHtml(b.cta_text || 'Explore')}</span></td>
                        <td><code>${App.escapeHtml(b.target_action || 'category:Pakaian')}</code></td>
                        <td>
                          <span class="badge ${b.is_active ? 'badge-success' : 'badge-muted'}">
                            ${b.is_active ? 'Tayang' : 'Nonaktif'}
                          </span>
                        </td>
                        <td style="text-align:right;">
                          <button class="btn btn-secondary btn-sm" onclick="Admin.toggleBanner(${b.id})" style="padding:4px 8px; font-size:11px;">
                            ${b.is_active ? 'Sembunyikan' : 'Aktifkan'}
                          </button>
                          <button class="btn btn-danger btn-sm" onclick="Admin.deleteBanner(${b.id})" style="padding:4px 8px; font-size:11px; margin-left:4px;">
                            Hapus
                          </button>
                        </td>
                      </tr>
                    `).join('')}
                  </tbody>
                </table>
              </div>
              <div class="mobile-cards-view" style="padding:12px;">
                ${banners.map(b => `
                  <div class="mobile-data-card">
                    <div class="mobile-data-card-header">
                      <div>
                        <div class="mobile-data-card-title">${App.escapeHtml(b.title)}</div>
                        <div class="mobile-data-card-meta">${App.escapeHtml(b.subtitle)}</div>
                      </div>
                      <span class="badge ${b.is_active ? 'badge-success' : 'badge-muted'}">${b.is_active ? 'Tayang' : 'Nonaktif'}</span>
                    </div>
                    <div class="mobile-data-card-body">
                      <div class="mobile-data-card-row">
                        <span style="color:var(--color-muted);">Penempatan</span>
                        <span>${b.placement === 'deals' ? 'Halaman Deals' : 'Beranda (Home)'}</span>
                      </div>
                      <div class="mobile-data-card-row">
                        <span style="color:var(--color-muted);">Target Aksi</span>
                        <code>${App.escapeHtml(b.target_action || 'category:Pakaian')}</code>
                      </div>
                    </div>
                    <div class="mobile-data-card-actions">
                      <button class="btn btn-secondary btn-sm" onclick="Admin.toggleBanner(${b.id})">${b.is_active ? 'Sembunyikan' : 'Aktifkan'}</button>
                      <button class="btn btn-danger btn-sm" onclick="Admin.deleteBanner(${b.id})">Hapus</button>
                    </div>
                  </div>
                `).join('')}
              </div>

              <!-- Collapsible Add/Edit Banner Form -->
              <div id="admin-banner-form-wrap" style="display:none; padding:20px; background:var(--color-muted-surface); border-top:1px solid var(--color-border);">
                <h4 style="font-size:15px; font-weight:700; margin-bottom:12px;">Tambah / Edit Banner Promosi</h4>
                <form onsubmit="Admin.saveBanner(event)">
                  <div class="input-row input-row-2" style="margin-bottom:12px;">
                    <div>
                      <label class="form-label" for="ban-title" style="font-size:12px;">Judul Banner *</label>
                      <input type="text" id="ban-title" class="form-control" placeholder="Contoh: The Vintage & Preloved Edit" required style="font-size:13px;">
                    </div>
                    <div>
                      <label class="form-label" for="ban-cta" style="font-size:12px;">Teks Tombol Aksi (CTA) *</label>
                      <input type="text" id="ban-cta" class="form-control" placeholder="Contoh: Jelajahi Koleksi" required style="font-size:13px;">
                    </div>
                  </div>
                  <div class="form-group" style="margin-bottom:12px;">
                    <label class="form-label" for="ban-sub" style="font-size:12px;">Deskripsi Singkat *</label>
                    <input type="text" id="ban-sub" class="form-control" placeholder="Deskripsi kampanye promo atau kurasi..." required style="font-size:13px;">
                  </div>
                  <div class="input-row input-row-3" style="margin-bottom:16px;">
                    <div>
                      <label class="form-label" for="ban-img-file" style="font-size:12px;">Upload Foto Banner *</label>
                      <input type="hidden" id="ban-img-data" value="">
                      <input type="file" id="ban-img-file" accept="image/*" style="display:none;" onchange="Admin.handleBannerImageUpload(this)">
                      <div style="display:flex; align-items:center; gap:10px; padding:8px 10px; border:1px dashed var(--color-primary-line); border-radius:10px; background:var(--color-primary-soft);">
                        <div style="width:68px; height:40px; border-radius:6px; background:var(--color-surface); border:1px solid var(--color-border); overflow:hidden; display:flex; align-items:center; justify-content:center; flex-shrink:0;">
                          <img id="ban-img-preview" src="" alt="Preview Banner" style="display:none; width:100%; height:100%; object-fit:cover;">
                          <svg id="ban-img-placeholder" viewBox="0 0 24 24" width="18" height="18" fill="none" stroke="#64748B" stroke-width="1.8" stroke-linecap="round" stroke-linejoin="round" aria-hidden="true"><rect x="3" y="3" width="18" height="18" rx="2" ry="2"></rect><circle cx="8.5" cy="8.5" r="1.5"></circle><polyline points="21 15 16 10 5 21"></polyline></svg>
                        </div>
                        <div style="flex:1; min-width:0;">
                          <button type="button" class="btn btn-secondary btn-sm" onclick="document.getElementById('ban-img-file')?.click()" style="font-size:11px; padding:5px 10px;">Pilih Foto</button>
                          <div id="ban-img-file-name" style="font-size:11px; color:var(--color-muted); margin-top:3px; white-space:nowrap; overflow:hidden; text-overflow:ellipsis;">Belum ada foto dipilih</div>
                        </div>
                      </div>
                    </div>
                    <div>
                      <label class="form-label" for="ban-placement" style="font-size:12px;">Penempatan Banner *</label>
                      <select id="ban-placement" class="form-control" style="font-size:13px;">
                        <option value="home">Beranda (Home Hero)</option>
                        <option value="deals">Halaman Penawaran (Deals Hero)</option>
                      </select>
                    </div>
                    <div>
                      <label class="form-label" for="ban-action" style="font-size:12px;">Target Aksi Saat Diklik *</label>
                      <select id="ban-action" class="form-control" style="font-size:13px;">
                        <option value="category:Pakaian">Kategori: Pakaian Vintage</option>
                        <option value="category:Tas & Aksesori">Kategori: Tas &amp; Aksesori</option>
                        <option value="category:Elektronik & Gadget">Kategori: Audio &amp; Kamera</option>
                        <option value="category:Sepatu">Kategori: Sepatu &amp; Boots</option>
                        <option value="category:Hobi & Koleksi">Kategori: Hobi &amp; Koleksi</option>
                        <option value="deals">Halaman Promo Diskon</option>
                        <option value="explore">Halaman Explore</option>
                      </select>
                    </div>
                  </div>
                  <div style="display:flex; justify-content:flex-end; gap:8px;">
                    <button type="button" class="btn btn-secondary btn-sm" onclick="Admin.hideBannerForm()">Batal</button>
                    <button type="submit" class="btn btn-primary btn-sm">Simpan Banner &rarr;</button>
                  </div>
                </form>
              </div>
            </div>
          </div>

          <!-- Vendor Oversight Table -->
          <div class="card">
            <div class="card-header" style="display:flex; justify-content:space-between; align-items:center; flex-wrap:wrap; gap:12px;">
              <div>
                <h3 class="card-title">Manajemen Operasional Toko (Vendor) &amp; Toko Populer</h3>
                <div style="font-size:12px; color:var(--color-muted); margin-top:2px;">Atur mode kurasi Toko Populer di beranda, upload banner belakang toko, atau tangguhkan toko.</div>
              </div>
              <form onsubmit="Admin.saveTrendingConfig(event)" style="display:flex; align-items:center; gap:8px; flex-wrap:wrap;">
                <select id="adm-trending-mode" class="form-control" style="font-size:12px; width:auto; padding:6px 10px;" aria-label="Mode Tampil Toko Populer">
                  <option value="random" ${(kpi.trending_stores_mode || 'random') === 'random' ? 'selected' : ''}>Toko Populer: Acak Otomatis (Random)</option>
                  <option value="manual" ${kpi.trending_stores_mode === 'manual' ? 'selected' : ''}>Toko Populer: Pilihan Manual Admin</option>
                </select>
                <input type="number" id="adm-trending-limit" class="form-control" min="1" max="12" value="${kpi.trending_stores_limit || 4}" style="width:68px; font-size:12px; padding:6px 8px;" title="Maksimal toko tampil" aria-label="Maksimal toko tampil">
                <button type="submit" class="btn btn-primary btn-sm">Simpan Mode</button>
              </form>
            </div>
            <div class="card-body" style="padding:0; overflow-x:auto;">
              <table class="table" style="margin:0;">
                <thead>
                  <tr>
                    <th>Nama Toko &amp; Pemilik</th>
                    <th>Banner Toko Populer</th>
                    <th>Kurasi Manual</th>
                    <th class="number-cell">Barang / Order</th>
                    <th>Status Toko</th>
                    <th style="text-align:right;">Aksi Operasional</th>
                  </tr>
                </thead>
                <tbody>
                  ${vendors.map(v => `
                    <tr>
                      <td>
                        <strong>${App.escapeHtml(v.store_name)}</strong>
                        <div style="font-size:12px; color:var(--color-muted);">${App.escapeHtml(v.owner_name)} (${App.escapeHtml(v.owner_email)})</div>
                        <div style="font-size:11px; color:var(--color-subtle);">WA: ${App.escapeHtml(v.whatsapp_number || '-')}</div>
                      </td>
                      <td>
                        <div style="display:flex; align-items:center; gap:8px;">
                          <div style="width:64px; height:40px; border-radius:6px; overflow:hidden; border:1px solid var(--color-border); background:var(--color-paper); flex-shrink:0; display:flex; align-items:center; justify-content:center;">
                            ${v.cover_image_url
                              ? `<img src="${App.escapeHtml(v.cover_image_url)}" alt="Banner ${App.escapeHtml(v.store_name)}" style="width:100%; height:100%; object-fit:cover;">`
                              : `<span style="font-size:10px; color:var(--color-muted); text-align:center;">Otomatis</span>`}
                          </div>
                          <div style="display:flex; flex-direction:column; gap:4px;">
                            <input type="file" id="adm-vcover-file-${v.id}" accept="image/*" style="display:none;" onchange="Admin.uploadVendorBanner(${v.id}, this)">
                            <button type="button" class="btn btn-secondary btn-sm" style="font-size:11px; padding:4px 8px;" onclick="document.getElementById('adm-vcover-file-${v.id}').click()">Upload Foto</button>
                            ${v.cover_image_url ? `<button type="button" class="btn btn-secondary btn-sm" style="font-size:11px; padding:3px 8px; color:var(--color-danger);" onclick="Admin.clearVendorBanner(${v.id})">Reset</button>` : ''}
                          </div>
                        </div>
                      </td>
                      <td>
                        <label style="display:inline-flex; align-items:center; gap:6px; font-size:12px; cursor:pointer;">
                          <input type="checkbox" ${v.is_featured ? 'checked' : ''} onchange="Admin.toggleVendorFeatured(${v.id}, this.checked)">
                          <span>Tampilkan</span>
                        </label>
                        <div style="display:flex; align-items:center; gap:4px; margin-top:4px;">
                          <span style="font-size:11px; color:var(--color-muted);">Urutan:</span>
                          <input type="number" min="0" max="99" value="${v.featured_order || 0}" style="width:52px; font-size:11px; padding:2px 6px; border:1px solid var(--color-border); border-radius:4px;" onchange="Admin.updateVendorOrder(${v.id}, this.value)">
                        </div>
                      </td>
                      <td class="number-cell">${v.total_products} produk<br><span style="font-size:11px; color:var(--color-muted);">${v.total_orders} order</span></td>
                      <td>
                        <span class="badge ${v.status === 'aktif' ? 'badge-success' : (v.status === 'ditangguhkan' ? 'badge-danger' : 'badge-warning')}">
                          ${v.status}
                        </span>
                      </td>
                      <td style="text-align:right;">
                        ${v.status === 'ditangguhkan' ? `
                          <button class="btn btn-primary btn-sm" onclick="Admin.setVendorStatus(${v.id}, 'aktif')">Aktifkan Kembali</button>
                        ` : `
                          <button class="btn btn-danger btn-sm" onclick="Admin.setVendorStatus(${v.id}, 'ditangguhkan')">Tangguhkan Toko</button>
                        `}
                      </td>
                    </tr>
                  `).join('')}
                </tbody>
              </table>
            </div>
          </div>

          <!-- User Account Oversight & Ban Management -->
          <div class="card" style="margin-top:24px;">
            <div class="card-header">
              <div>
                <h3 class="card-title">Manajemen Akun Pengguna (Pembeli &amp; Penjual)</h3>
                <div style="font-size:12px; color:var(--color-muted); margin-top:2px;">Tangguhkan (ban) akun pelanggar aturan untuk memutus akses login dan sesi aktifnya.</div>
              </div>
            </div>
            <div class="card-body" style="padding:0; overflow-x:auto;">
              <table class="table" style="margin:0;">
                <thead>
                  <tr>
                    <th>Nama &amp; Kontak</th>
                    <th>Peran</th>
                    <th>Toko / Kota</th>
                    <th class="number-cell">Transaksi</th>
                    <th>Status Akun</th>
                    <th style="text-align:right;">Aksi</th>
                  </tr>
                </thead>
                <tbody>
                  ${users.map(u => `
                    <tr>
                      <td>
                        <strong>${App.escapeHtml(u.name)}</strong>
                        <div style="font-size:12px; color:var(--color-muted);">${App.escapeHtml(u.email)}${u.phone ? ` &bull; ${App.escapeHtml(u.phone)}` : ''}</div>
                      </td>
                      <td>
                        <span class="badge ${u.role === 'vendor' ? 'badge-warning' : 'badge-forest'}">
                          ${u.role === 'vendor' ? 'Penjual' : 'Pembeli'}
                        </span>
                      </td>
                      <td>${App.escapeHtml(u.store_name || u.city || '-')}</td>
                      <td class="number-cell">${u.total_orders || 0} order</td>
                      <td>
                        <span class="badge ${u.status === 'active' ? 'badge-success' : 'badge-danger'}">
                          ${u.status === 'active' ? 'Aktif' : 'Ditangguhkan'}
                        </span>
                        ${u.status === 'suspended' && u.ban_reason ? `<div style="font-size:11px; color:var(--color-danger); margin-top:4px; max-width:220px;">${App.escapeHtml(u.ban_reason)}</div>` : ''}
                      </td>
                      <td style="text-align:right; white-space:nowrap;">
                        <button type="button" class="btn btn-secondary btn-sm" data-user-id="${u.id}" data-user-name="${App.escapeHtml(u.name)}" onclick="Admin.resetUserPassword(Number(this.dataset.userId), this.dataset.userName)" style="margin-right:4px;">Reset Sandi</button>
                        ${u.status === 'suspended' ? `
                          <button type="button" class="btn btn-primary btn-sm" data-user-id="${u.id}" data-user-name="${App.escapeHtml(u.name)}" onclick="Admin.setUserStatus(Number(this.dataset.userId), 'active', this.dataset.userName)">Aktifkan Akun</button>
                        ` : `
                          <button type="button" class="btn btn-danger btn-sm" data-user-id="${u.id}" data-user-name="${App.escapeHtml(u.name)}" onclick="Admin.setUserStatus(Number(this.dataset.userId), 'suspended', this.dataset.userName)">Ban Akun</button>
                        `}
                      </td>
                    </tr>
                  `).join('')}
                </tbody>
              </table>
            </div>
          </div>

          <!-- Privacy Boundary Note -->
          <div style="margin-top:24px; padding:16px; background:var(--color-muted-surface); border:1px solid var(--color-border); border-radius:8px; font-size:13px; color:var(--color-ink);">
            <strong>Kebijakan Isolasi Data Finansial (Privacy Gate):</strong> Sesuai arsitektur Prelovedia &amp; ME, administrator platform bertugas menjaga operasional marketplace dan komisi, namun secara tegas dibatasi di level backend dari akses buku besar, jurnal, dan laporan keuangan privat milik vendor.
          </div>
        </div>
      `;

    } catch (err) {
      pane.innerHTML = `<div style="color:var(--color-danger); padding:24px;">Gagal memuat dashboard admin: ${App.escapeHtml(err.message)}</div>`;
    }
  },

  async updateCommission(e) {
    e.preventDefault();
    const val = parseFloat(document.getElementById('adm-commission').value);

    try {
      const res = await App.api('api/admin.php?action=update_commission', 'POST', {
        commission_value: val
      });
      App.toast(res.message, 'success');
      this.loadDashboard();
    } catch (err) {
      App.toast(err.message, 'error');
    }
  },

  async updateOrderRules(e) {
    e.preventDefault();
    const inputEl = e.target ? e.target.querySelector('[name="return_window_days"]') : null;
    const autoEl = e.target ? e.target.querySelector('[name="auto_complete_days"]') : null;
    const rawDays = parseInt((inputEl && inputEl.value) || '2', 10) || 2;
    const returnDays = Math.min(14, Math.max(1, rawDays));
    const rawAuto = parseInt((autoEl && autoEl.value) || (this._data && this._data.kpi && this._data.kpi.auto_complete_days) || '2', 10) || 2;
    const autoDays = Math.min(30, Math.max(returnDays, rawAuto));

    try {
      const res = await App.api('api/admin.php?action=update_order_rules', 'POST', {
        auto_complete_days: autoDays,
        return_window_days: returnDays
      });
      App.toast((res && res.message) || `Kebijakan disimpan (Garansi Retur ${returnDays} hari, Selesai Otomatis +${autoDays} hari).`, 'success');
      this.loadDashboard();
    } catch (err) {
      App.toast(err.message, 'error');
    }
  },

  async completeDeliveredOrder(orderId, orderNumber) {
    const ok = await App.confirm(
      `Pastikan resi pesanan #${orderNumber} sudah berstatus Delivered/Terkirim dan tidak ada komplain pembeli. Tandai pesanan ini Selesai sekarang?`,
      'Selesaikan Pesanan (Admin)',
      'Ya, Tandai Selesai',
      'Batal'
    );
    if (!ok) return;

    try {
      const res = await App.api('api/orders.php?action=update_status', 'POST', {
        id: orderId,
        order_status: 'selesai'
      });
      App.toast(res.message || `Pesanan #${orderNumber} diselesaikan.`, 'success');
      this.loadDashboard();
    } catch (err) {
      App.toast(err.message, 'error');
    }
  },

  async setVendorStatus(vendorId, newStatus) {
    const ok = await App.confirm(
      `Ubah status toko ini menjadi "${newStatus}"?`,
      'Ubah Status Toko',
      'Ya, Ubah',
      'Batal'
    );
    if (!ok) return;

    try {
      const res = await App.api('api/admin.php?action=update_vendor_status', 'POST', {
        vendor_id: vendorId,
        status: newStatus
      });
      App.toast(res.message, 'success');
      this.loadDashboard();
    } catch (err) {
      App.toast(err.message, 'error');
    }
  },

  async setUserStatus(userId, newStatus, userName = '') {
    let reason = '';
    if (newStatus === 'suspended') {
      const inputReason = await App.prompt(`Masukkan alasan penangguhan (ban) untuk akun "${userName || 'Pengguna'}":`, {
        title: 'Tangguhkan Akun Pengguna',
        placeholder: 'Alasan penangguhan...',
        confirmText: 'Tangguhkan Akun',
        defaultValue: 'Melanggar ketentuan layanan platform.'
      });
      if (inputReason === null) return;
      reason = inputReason.trim() || 'Ditangguhkan oleh administrator.';
    } else {
      const ok = await App.confirm(
        `Aktifkan kembali akun "${userName || 'Pengguna'}"?`,
        'Aktifkan Akun',
        'Ya, Aktifkan',
        'Batal'
      );
      if (!ok) return;
    }

    try {
      const res = await App.api('api/admin.php?action=update_user_status', 'POST', {
        user_id: userId,
        status: newStatus,
        reason
      });
      App.toast(res.message, 'success');
      this.loadDashboard();
    } catch (err) {
      App.toast(err.message, 'error');
    }
  },

  async resetUserPassword(userId, userName = '') {
    const suggested = 'Plv' + Math.floor(10000 + Math.random() * 90000);
    const input = await App.prompt(
      `Masukkan kata sandi baru (minimal 8 karakter) untuk akun "${userName || 'Pengguna'}":`,
      {
        title: 'Reset Kata Sandi Pengguna',
        placeholder: 'Minimal 8 karakter...',
        confirmText: 'Reset Sandi',
        defaultValue: suggested
      }
    );
    if (input === null) return;
    const newPassword = input.trim();
    if (newPassword.length < 8) {
      App.toast('Kata sandi baru minimal 8 karakter.', 'warning');
      return;
    }

    try {
      const res = await App.api('api/admin.php?action=reset_user_password', 'POST', {
        user_id: userId,
        new_password: newPassword
      });
      App.toast(res.message, 'success');
      await App.copyTextValue(newPassword, `Sandi sementara (${newPassword}) disalin untuk diberikan ke pengguna.`);
      this.loadDashboard();
    } catch (err) {
      App.toast(err.message, 'error');
    }
  },

  openUserDetailModal(userId) {
    const users = (this._data && this._data.users) || [];
    const u = users.find(item => Number(item.id) === Number(userId));
    const body = document.getElementById('modal-admin-user-body');
    if (!u || !body) {
      App.toast('Data pengguna tidak ditemukan.', 'warning');
      return;
    }

    const roleText = u.role === 'vendor' ? 'Penjual' : 'Pembeli';
    const joinedAt = u.created_at ? App.formatDate(u.created_at) : '-';
    const locationText = [u.city, u.province].filter(Boolean).join(', ') || '-';
    const summaryText = `Nama: ${u.name} | Email: ${u.email}${u.phone ? ` | No. HP: ${u.phone}` : ''} | Peran: ${roleText}${u.store_name ? ` (${u.store_name})` : ''}`;

    body.innerHTML = `
      <div class="profile-hero-card" style="margin-bottom:14px;">
        <div class="profile-avatar-circle" style="width:56px; height:56px; font-size:20px;">
          ${App.renderAvatarContent(u.name, u.avatar_url)}
        </div>
        <div style="flex:1; min-width:0;">
          <div style="font-size:16px; font-weight:700; color:var(--color-ink);">${App.escapeHtml(u.name)} <span style="font-size:12px; font-weight:500; color:var(--color-muted);">#${u.id}</span></div>
          <div style="font-size:12.5px; color:var(--color-muted); word-break:break-all;">${App.escapeHtml(u.email)}</div>
          <div style="display:flex; flex-wrap:wrap; gap:6px; margin-top:6px;">
            <span class="badge ${u.role === 'vendor' ? 'badge-warning' : 'badge-forest'}">${roleText}</span>
            <span class="badge ${u.status === 'active' ? 'badge-success' : 'badge-danger'}">${u.status === 'active' ? 'Aktif' : 'Ditangguhkan'}</span>
          </div>
        </div>
      </div>

      <div class="admin-user-detail-grid">
        <div class="admin-user-detail-item">
          <div class="admin-user-detail-label">Nama Lengkap</div>
          <div class="admin-user-detail-value">${App.escapeHtml(u.name)}</div>
        </div>
        <div class="admin-user-detail-item">
          <div class="admin-user-detail-label">Email Login</div>
          <div class="admin-user-detail-value">
            ${App.escapeHtml(u.email)}
            <button type="button" class="admin-copy-chip" data-copy-val="${App.escapeHtml(u.email)}" onclick="App.copyTextValue(this.dataset.copyVal, 'Email pengguna disalin.')">Salin</button>
          </div>
        </div>
        <div class="admin-user-detail-item">
          <div class="admin-user-detail-label">No. Handphone</div>
          <div class="admin-user-detail-value">
            ${u.phone ? `${App.escapeHtml(u.phone)} <button type="button" class="admin-copy-chip" data-copy-val="${App.escapeHtml(u.phone)}" onclick="App.copyTextValue(this.dataset.copyVal, 'No. HP pengguna disalin.')">Salin</button>` : '-'}
          </div>
        </div>
        <div class="admin-user-detail-item">
          <div class="admin-user-detail-label">${u.role === 'vendor' ? 'Toko &amp; WhatsApp' : 'Kota / Lokasi'}</div>
          <div class="admin-user-detail-value">
            ${u.role === 'vendor'
              ? `${App.escapeHtml(u.store_name || '-')} (${App.escapeHtml(u.whatsapp_number || u.phone || '-')})`
              : App.escapeHtml(locationText)}
          </div>
        </div>
        <div class="admin-user-detail-item">
          <div class="admin-user-detail-label">Verifikasi Email &amp; Pemulihan</div>
          <div class="admin-user-detail-value">
            ${u.email_verified ? 'Email Terverifikasi' : 'Belum Verifikasi OTP'} &bull; ${u.has_recovery_code ? 'Kode Pemulihan Aktif' : 'Belum Ada Kode'}
          </div>
        </div>
        <div class="admin-user-detail-item">
          <div class="admin-user-detail-label">Terdaftar &amp; Transaksi</div>
          <div class="admin-user-detail-value">${App.escapeHtml(joinedAt)} &bull; ${u.total_orders || 0} transaksi</div>
        </div>
      </div>

      ${u.status === 'suspended' && u.ban_reason ? `
        <div style="margin-top:12px; padding:10px 12px; border-radius:10px; background:rgba(220,38,38,0.08); border:1px solid rgba(220,38,38,0.25); font-size:12.5px; color:var(--color-danger);">
          <strong>Alasan Penangguhan:</strong> ${App.escapeHtml(u.ban_reason)}
        </div>
      ` : ''}

      <div style="display:flex; flex-wrap:wrap; gap:8px; justify-content:flex-end; margin-top:18px; padding-top:14px; border-top:1px solid var(--color-border);">
        <button type="button" class="btn btn-secondary btn-sm" data-copy-val="${App.escapeHtml(u.email)}" onclick="App.copyTextValue(this.dataset.copyVal, 'Email pengguna disalin.')">Salin Email</button>
        <button type="button" class="btn btn-secondary btn-sm" data-copy-val="${App.escapeHtml(summaryText)}" onclick="App.copyTextValue(this.dataset.copyVal, 'Ringkasan data akun disalin.')">Salin Ringkasan Akun</button>
        <button type="button" class="btn btn-primary btn-sm" data-user-id="${u.id}" data-user-name="${App.escapeHtml(u.name)}" onclick="App.closeModal('modal-admin-user'); Admin.resetUserPassword(Number(this.dataset.userId), this.dataset.userName);">Reset Sandi</button>
      </div>
    `;

    App.showModal('modal-admin-user');
  },

  async saveOtpWebhook(e) {
    e.preventDefault();
    const webhookUrl = (document.getElementById('adm-otp-webhook-url')?.value || '').trim();
    const webhookSecret = (document.getElementById('adm-otp-webhook-secret')?.value || '').trim();

    try {
      const res = await App.api('api/admin.php?action=update_otp_webhook', 'POST', {
        webhook_url: webhookUrl,
        webhook_secret: webhookSecret
      });
      App.toast(res.message, 'success');
      this.loadDashboard();
    } catch (err) {
      App.toast(err.message, 'error');
    }
  },

  async saveEmailSettings(e) {
    e.preventDefault();
    const reqOtp = Boolean(document.getElementById('adm-req-register-otp')?.checked);
    const autoRec = Boolean(document.getElementById('adm-auto-email-receipt')?.checked);
    const btn = document.getElementById('btn-save-email-settings');
    if (btn) { btn.disabled = true; btn.textContent = 'Menyimpan...'; }
    try {
      const res = await App.api('api/admin.php?action=save_email_settings', 'POST', {
        require_register_otp: reqOtp,
        auto_email_receipt: autoRec
      });
      if (this._data && this._data.emailSettings) {
        this._data.emailSettings.require_register_otp = Boolean(res.require_register_otp);
        this._data.emailSettings.auto_email_receipt = Boolean(res.auto_email_receipt);
      }
      App.toast((res && res.message) || 'Pengaturan otomatisasi email berhasil disimpan.', 'success');
    } catch (err) {
      App.toast(err.message, 'error');
    } finally {
      if (btn) { btn.disabled = false; btn.textContent = 'Simpan Pengaturan Email'; }
    }
  },

  async handleLoginImageUpload(input) {
    const file = input && input.files ? input.files[0] : null;
    if (!file) return;
    try {
      const dataUrl = await App.compressImageFile(file, {
        keepOriginalBelowBytes: 2.2 * 1024 * 1024,
        maxSizeBytes: 15 * 1024 * 1024,
        maxWidth: 2048,
        maxHeight: 2400,
        quality: 0.94,
        mimeType: file.type === 'image/png' ? 'image/png' : 'image/jpeg'
      });
      const hidden = document.getElementById('adm-login-img-data');
      const preview = document.getElementById('adm-login-preview');
      const nameLabel = document.getElementById('adm-login-file-name');
      if (hidden) hidden.value = dataUrl;
      if (preview) preview.src = dataUrl;
      const isLossless = file.size <= 2.2 * 1024 * 1024;
      if (nameLabel) nameLabel.textContent = `File HD siap disimpan${isLossless ? ' (tanpa kompresi)' : ''}: ${file.name}`;
    } catch (err) {
      App.toast(err.message, 'error');
      input.value = '';
    }
  },

  setLoginPreset(url, label) {
    const hidden = document.getElementById('adm-login-img-data');
    const preview = document.getElementById('adm-login-preview');
    const fileInput = document.getElementById('adm-login-img-file');
    const nameLabel = document.getElementById('adm-login-file-name');
    if (hidden) hidden.value = url;
    if (preview) preview.src = (url === 'mascot:rotate') ? 'assets/images/login-mascot-1.jpg' : url;
    if (fileInput) fileInput.value = '';
    if (nameLabel) nameLabel.textContent = label ? `Preset dipilih: ${label}` : 'Preset foto siap disimpan';
  },

  async updateLoginShowcase(e) {
    e.preventDefault();
    const hidden = document.getElementById('adm-login-img-data');
    const url = hidden ? hidden.value.trim() : '';
    if (!url) {
      App.toast('Silakan upload foto showcase atau pilih preset terlebih dahulu.', 'warning');
      return;
    }

    try {
      const res = await App.api('api/admin.php?action=update_login_image', 'POST', {
        login_showcase_image: url
      });
      App.toast(res.message, 'success');
      this.loadDashboard();
    } catch (err) {
      App.toast(err.message, 'error');
    }
  },

  resetBannerImageField() {
    const dataInput = document.getElementById('ban-img-data');
    const urlInput = document.getElementById('ban-img-url');
    const fileInput = document.getElementById('ban-img-file');
    const preview = document.getElementById('ban-img-preview');
    const placeholder = document.getElementById('ban-img-placeholder');
    const fileName = document.getElementById('ban-img-file-name');
    if (dataInput) dataInput.value = '';
    if (urlInput) urlInput.value = '';
    if (fileInput) fileInput.value = '';
    if (preview) { preview.src = ''; preview.style.display = 'none'; }
    if (placeholder) placeholder.style.display = 'block';
    if (fileName) fileName.textContent = 'Belum ada foto dipilih';
  },

  setBannerImageUrl(val) {
    const clean = String(val || '').trim();
    const dataInput = document.getElementById('ban-img-data');
    const fileInput = document.getElementById('ban-img-file');
    const preview = document.getElementById('ban-img-preview');
    const placeholder = document.getElementById('ban-img-placeholder');
    const fileName = document.getElementById('ban-img-file-name');
    if (dataInput) dataInput.value = clean;
    if (fileInput) fileInput.value = '';
    if (preview) {
      preview.src = clean;
      preview.style.display = clean ? 'block' : 'none';
    }
    if (placeholder) placeholder.style.display = clean ? 'none' : 'block';
    if (fileName) fileName.textContent = clean ? 'Menggunakan URL langsung' : 'Belum ada foto dipilih';
  },

  async handleBannerImageUpload(input) {
    const file = input && input.files ? input.files[0] : null;
    if (!file) return;
    try {
      const dataUrl = await App.compressImageFile(file, {
        keepOriginalBelowBytes: 1.8 * 1024 * 1024,
        maxSizeBytes: 15 * 1024 * 1024,
        maxWidth: 1920,
        maxHeight: 1080,
        quality: 0.92,
        mimeType: file.type === 'image/png' ? 'image/png' : 'image/jpeg'
      });
      const dataInput = document.getElementById('ban-img-data');
      const urlInput = document.getElementById('ban-img-url');
      const preview = document.getElementById('ban-img-preview');
      const placeholder = document.getElementById('ban-img-placeholder');
      const fileName = document.getElementById('ban-img-file-name');
      if (dataInput) dataInput.value = dataUrl;
      if (urlInput) urlInput.value = '';
      if (preview) { preview.src = dataUrl; preview.style.display = 'block'; }
      if (placeholder) placeholder.style.display = 'none';
      if (fileName) fileName.textContent = file.name;
    } catch (err) {
      App.toast(err.message, 'error');
      input.value = '';
    }
  },

  showBannerForm() {
    this.resetBannerImageField();
    const idEl = document.getElementById('ban-id');
    const titleHead = document.getElementById('ban-form-title');
    if (idEl) idEl.value = '';
    if (titleHead) titleHead.textContent = 'Tambah Banner Baru';
    const titleIn = document.getElementById('ban-title');
    const subIn = document.getElementById('ban-sub');
    const ctaIn = document.getElementById('ban-cta');
    if (titleIn) titleIn.value = '';
    if (subIn) subIn.value = '';
    if (ctaIn) ctaIn.value = 'Jelajahi Sekarang';
    const wrap = document.getElementById('admin-banner-form-wrap');
    if (wrap) {
      wrap.style.display = 'block';
      wrap.scrollIntoView({ behavior: 'smooth' });
    }
  },

  editBanner(id) {
    const list = (this._data && Array.isArray(this._data.banners)) ? this._data.banners : [];
    const b = list.find(x => Number(x.id) === Number(id));
    if (!b) return;
    this.resetBannerImageField();
    const idEl = document.getElementById('ban-id');
    const titleHead = document.getElementById('ban-form-title');
    if (idEl) idEl.value = String(b.id);
    if (titleHead) titleHead.textContent = `Edit Banner #${b.id}`;
    const titleIn = document.getElementById('ban-title');
    const subIn = document.getElementById('ban-sub');
    const ctaIn = document.getElementById('ban-cta');
    const placeIn = document.getElementById('ban-placement');
    const targetIn = document.getElementById('ban-target');
    const dataIn = document.getElementById('ban-img-data');
    const urlIn = document.getElementById('ban-img-url');
    const preview = document.getElementById('ban-img-preview');
    const fileName = document.getElementById('ban-img-file-name');
    if (titleIn) titleIn.value = b.title || '';
    if (subIn) subIn.value = b.subtitle || '';
    if (ctaIn) ctaIn.value = b.cta_text || 'Jelajahi Sekarang';
    if (placeIn) placeIn.value = b.placement || 'home';
    if (targetIn) {
      targetIn.innerHTML = this.buildTargetActionOptions(b.target_action || 'category:Pakaian');
      if (b.target_action) targetIn.value = b.target_action;
    }
    if (dataIn) dataIn.value = b.image_url || '';
    if (urlIn) urlIn.value = (b.image_url && !String(b.image_url).startsWith('data:')) ? b.image_url : '';
    if (preview && b.image_url) {
      preview.src = b.image_url;
      preview.style.display = 'block';
    }
    if (fileName) fileName.textContent = 'Foto saat ini (klik tombol untuk mengganti)';
    const wrap = document.getElementById('admin-banner-form-wrap');
    if (wrap) {
      wrap.style.display = 'block';
      wrap.scrollIntoView({ behavior: 'smooth' });
    }
  },

  hideBannerForm() {
    this.resetBannerImageField();
    const idEl = document.getElementById('ban-id');
    if (idEl) idEl.value = '';
    const wrap = document.getElementById('admin-banner-form-wrap');
    if (wrap) wrap.style.display = 'none';
  },

  async saveBanner(e) {
    e.preventDefault();
    const idVal = parseInt(document.getElementById('ban-id')?.value || '0', 10) || 0;
    const title = document.getElementById('ban-title').value.trim();
    const sub = document.getElementById('ban-sub').value.trim();
    const cta = document.getElementById('ban-cta').value.trim();
    const img = (document.getElementById('ban-img-data')?.value || '').trim();
    const placement = document.getElementById('ban-placement').value;
    const action = document.getElementById('ban-target').value;

    if (!img) {
      App.toast('Silakan upload foto banner terlebih dahulu.', 'warning');
      return;
    }

    try {
      const payload = {
        title,
        subtitle: sub,
        cta_text: cta,
        image_url: img,
        placement: placement,
        target_action: action
      };
      if (idVal > 0) payload.id = idVal;
      const res = await App.api('api/banners.php?action=save', 'POST', payload);
      App.toast(res.message, 'success');
      this.hideBannerForm();
      this.loadDashboard();
    } catch (err) {
      App.toast(err.message, 'error');
    }
  },

  async handleExploreBannerUpload(idx, input) {
    const file = input && input.files ? input.files[0] : null;
    if (!file) return;
    try {
      const dataUrl = await App.compressImageFile(file, {
        keepOriginalBelowBytes: 1.8 * 1024 * 1024,
        maxSizeBytes: 15 * 1024 * 1024,
        maxWidth: 1600,
        maxHeight: 1000,
        quality: 0.9,
        mimeType: file.type === 'image/png' ? 'image/png' : 'image/jpeg'
      });
      const hidden = document.getElementById(`exp-ban-img-${idx}`);
      const urlIn = document.getElementById(`exp-ban-url-${idx}`);
      const preview = document.getElementById(`exp-ban-preview-${idx}`);
      const fname = document.getElementById(`exp-ban-fname-${idx}`);
      if (hidden) hidden.value = dataUrl;
      if (urlIn) urlIn.value = '';
      if (preview) preview.src = dataUrl;
      if (fname) fname.textContent = file.name;
    } catch (err) {
      App.toast(err.message, 'error');
      input.value = '';
    }
  },

  setExploreBannerUrl(idx, val) {
    const clean = String(val || '').trim();
    const hidden = document.getElementById(`exp-ban-img-${idx}`);
    const preview = document.getElementById(`exp-ban-preview-${idx}`);
    const fname = document.getElementById(`exp-ban-fname-${idx}`);
    const fileIn = document.getElementById(`exp-ban-file-${idx}`);
    if (hidden) hidden.value = clean;
    if (preview && clean) preview.src = clean;
    if (fname) fname.textContent = clean ? 'URL langsung' : 'Belum diisi';
    if (fileIn) fileIn.value = '';
  },

  syncExploreDraftFromDom() {
    if (!this._data || !Array.isArray(this._data.exploreBanners)) return;
    this._data.exploreBanners = this._data.exploreBanners.map((card, i) => ({
      slot: i + 1,
      badge: (document.getElementById(`exp-ban-badge-${i}`)?.value || card.badge || 'Pilihan Kurator').trim(),
      title: document.getElementById(`exp-ban-title-${i}`)?.value ?? (card.title || ''),
      subtitle: document.getElementById(`exp-ban-sub-${i}`)?.value ?? (card.subtitle || ''),
      target_category: document.getElementById(`exp-ban-cat-${i}`)?.value ?? (card.target_category || 'Pakaian'),
      image_url: document.getElementById(`exp-ban-img-${i}`)?.value ?? (card.image_url || 'assets/images/banner-editorial.svg')
    }));
  },

  addExploreBannerCard() {
    if (!this._data) return;
    this.syncExploreDraftFromDom();
    const list = Array.isArray(this._data.exploreBanners) ? this._data.exploreBanners : [];
    if (list.length >= 6) {
      App.toast('Maksimal 6 kartu editorial Jelajahi.', 'warning');
      return;
    }
    list.push({
      slot: list.length + 1,
      badge: 'Pilihan Kurator',
      title: `Koleksi Sorotan #${list.length + 1}`,
      subtitle: 'Kurasi produk preloved pilihan minggu ini.',
      target_category: 'Semua',
      image_url: 'assets/images/banner-editorial.svg'
    });
    this._data.exploreBanners = list;
    this.renderWorkbenchTab('website');
  },

  removeExploreBannerCard(idx) {
    if (!this._data) return;
    this.syncExploreDraftFromDom();
    const list = Array.isArray(this._data.exploreBanners) ? this._data.exploreBanners : [];
    if (list.length <= 1) {
      App.toast('Minimal harus tersisa 1 kartu editorial.', 'warning');
      return;
    }
    list.splice(idx, 1);
    this._data.exploreBanners = list.map((c, i) => ({ ...c, slot: i + 1 }));
    this.renderWorkbenchTab('website');
  },

  moveExploreBannerCard(idx, delta) {
    if (!this._data) return;
    this.syncExploreDraftFromDom();
    const list = Array.isArray(this._data.exploreBanners) ? this._data.exploreBanners : [];
    const targetIdx = idx + delta;
    if (targetIdx < 0 || targetIdx >= list.length) return;
    const temp = list[idx];
    list[idx] = list[targetIdx];
    list[targetIdx] = temp;
    this._data.exploreBanners = list.map((c, i) => ({ ...c, slot: i + 1 }));
    this.renderWorkbenchTab('website');
  },

  resetExploreBannerPhoto(idx) {
    const defaults = [
      'assets/images/denim-jacket.svg',
      'assets/images/canon-camera.svg',
      'assets/images/vintage-watch.svg'
    ];
    const fallbackUrl = defaults[idx] || 'assets/images/banner-editorial.svg';
    const hidden = document.getElementById(`exp-ban-img-${idx}`);
    const urlIn = document.getElementById(`exp-ban-url-${idx}`);
    const preview = document.getElementById(`exp-ban-preview-${idx}`);
    const fname = document.getElementById(`exp-ban-fname-${idx}`);
    const fileIn = document.getElementById(`exp-ban-file-${idx}`);
    if (hidden) hidden.value = fallbackUrl;
    if (urlIn) urlIn.value = fallbackUrl;
    if (preview) preview.src = fallbackUrl;
    if (fname) fname.textContent = 'Foto default';
    if (fileIn) fileIn.value = '';
  },

  async saveExploreBanners(e) {
    e.preventDefault();
    const count = (this._data && Array.isArray(this._data.exploreBanners) && this._data.exploreBanners.length) || 3;
    const cards = [];
    for (let i = 0; i < count; i++) {
      const title = (document.getElementById(`exp-ban-title-${i}`)?.value || '').trim();
      const subtitle = (document.getElementById(`exp-ban-sub-${i}`)?.value || '').trim();
      const badge = (document.getElementById(`exp-ban-badge-${i}`)?.value || '').trim() || 'Pilihan Kurator';
      const target_category = (document.getElementById(`exp-ban-cat-${i}`)?.value || 'Pakaian').trim();
      const image_url = (document.getElementById(`exp-ban-img-${i}`)?.value || '').trim();
      if (!title || !image_url) {
        App.toast(`Judul dan foto Kartu Editorial #${i + 1} wajib diisi.`, 'warning');
        return;
      }
      cards.push({ slot: i + 1, badge, title, subtitle, target_category, image_url });
    }

    const btn = document.getElementById('btn-save-explore-banners');
    if (btn) {
      btn.disabled = true;
      btn.textContent = 'Menyimpan...';
    }
    try {
      const res = await App.api('api/banners.php?action=save_explore', 'POST', { cards });
      App.toast((res && res.message) || 'Banner editorial Jelajahi berhasil disimpan.', 'success');
      await this.loadWorkbenchData();
    } catch (err) {
      App.toast(err.message, 'error');
    } finally {
      if (btn) {
        btn.disabled = false;
        btn.textContent = 'Simpan Banner Jelajahi';
      }
    }
  },

  async saveSitePages(e) {
    e.preventDefault();
    const useCustomQb = Boolean(document.getElementById('pg-home-qb-custom')?.checked);
    let quickButtonsVal = null;
    if (useCustomQb) {
      quickButtonsVal = this.collectQuickButtonsFromDom();
      if (quickButtonsVal === false) return;
    }
    const pages = {
      announcement: {
        enabled: Boolean(document.getElementById('pg-ann-enabled')?.checked),
        text: (document.getElementById('pg-ann-text')?.value || '').trim(),
        action: (document.getElementById('pg-ann-action')?.value || '').trim()
      },
      home: {
        show_quick_cats: Boolean(document.getElementById('pg-home-quick-cats')?.checked),
        show_hero: Boolean(document.getElementById('pg-home-hero')?.checked),
        show_trending_stores: Boolean(document.getElementById('pg-home-trending')?.checked),
        show_featured_products: Boolean(document.getElementById('pg-home-featured')?.checked),
        trending_title: (document.getElementById('pg-home-trending-title')?.value || 'Toko Populer').trim(),
        featured_title: (document.getElementById('pg-home-featured-title')?.value || 'Produk Unggulan').trim(),
        catalog_title: (document.getElementById('pg-home-catalog-title')?.value || 'Semua Pilihan Kurasi').trim(),
        quick_buttons: quickButtonsVal
      },
      explore: {
        page_title: (document.getElementById('pg-exp-title')?.value || 'Jelajahi').trim(),
        show_editorial: Boolean(document.getElementById('pg-exp-editorial')?.checked),
        show_categories: Boolean(document.getElementById('pg-exp-categories')?.checked),
        show_stores: Boolean(document.getElementById('pg-exp-stores')?.checked),
        categories_title: (document.getElementById('pg-exp-cat-title')?.value || 'Telusuri Kategori').trim(),
        stores_title: (document.getElementById('pg-exp-stores-title')?.value || 'Toko Pilihan').trim()
      },
      deals: {
        section_title: (document.getElementById('pg-deals-title')?.value || 'Promo Kurasi Eksklusif').trim(),
        stock_badge: (document.getElementById('pg-deals-badge')?.value || 'Stok Terbatas (1-3 Unit)').trim()
      },
      footer: {
        brand_desc: (document.getElementById('pg-footer-desc')?.value || '').trim(),
        copyright_text: (document.getElementById('pg-footer-copy')?.value || '').trim()
      }
    };

    const btn = document.getElementById('btn-save-site-pages');
    if (btn) {
      btn.disabled = true;
      btn.textContent = 'Menyimpan...';
    }
    try {
      const res = await App.api('api/banners.php?action=save_pages', 'POST', { pages });
      if (this._data && res && res.pages) {
        this._data.sitePages = res.pages;
      }
      App.toast('Pengaturan halaman website berhasil disimpan.', 'success');
      await this.loadWorkbenchData();
    } catch (err) {
      App.toast(err.message, 'error');
    } finally {
      if (btn) {
        btn.disabled = false;
        btn.textContent = 'Simpan Pengaturan Halaman';
      }
    }
  },

  async resetSitePages() {
    const ok = await App.confirm(
      'Kembalikan semua visibilitas bagian, judul halaman, dan footer ke pengaturan bawaan?',
      'Reset Pengaturan Halaman',
      'Reset Default',
      'Batal'
    );
    if (!ok) return;
    try {
      const defaults = this.getDefaultSitePages();
      await App.api('api/banners.php?action=save_pages', 'POST', { pages: defaults });
      App.toast('Pengaturan halaman dikembalikan ke default.', 'success');
      await this.loadWorkbenchData();
    } catch (err) {
      App.toast(err.message, 'error');
    }
  },

  markQuickButtonsCustom() {
    const cb = document.getElementById('pg-home-qb-custom');
    if (cb && !cb.checked) cb.checked = true;
  },

  onQuickButtonsCustomToggle(cb) {
    if (!cb || cb.checked) return;
    const listEl = document.getElementById('cms-quick-buttons-list');
    if (listEl) {
      const defaults = this.getDefaultQuickButtonsFromCategories();
      listEl.innerHTML = defaults.map(b => this.renderQuickButtonRowHtml(b)).join('');
    }
    App.toast('Mode otomatis aktif: tombol cepat akan mengikuti tab Kategori CMS. Klik Simpan Pengaturan Halaman.', 'info');
  },

  onQuickButtonActionChange(selectEl) {
    const row = selectEl?.closest('[data-qb-row]');
    if (!row) return;
    const wrap = row.querySelector('.cms-qb-search-wrap');
    if (wrap) {
      wrap.style.display = selectEl.value === 'search:' ? 'block' : 'none';
    }
  },

  addQuickButtonRow() {
    const listEl = document.getElementById('cms-quick-buttons-list');
    if (!listEl) return;
    const rows = listEl.querySelectorAll('[data-qb-row]');
    if (rows.length >= 16) {
      App.toast('Maksimal 16 tombol cepat pada beranda.', 'warning');
      return;
    }
    const emptyEl = listEl.querySelector('.cms-qb-empty');
    if (emptyEl) emptyEl.remove();
    listEl.insertAdjacentHTML('beforeend', this.renderQuickButtonRowHtml({ label: '', action: 'explore', is_primary: false }));
    this.markQuickButtonsCustom();
    const inserted = listEl.querySelector('[data-qb-row]:last-child .cms-qb-label');
    if (inserted) inserted.focus();
  },

  removeQuickButtonRow(btnEl) {
    const row = btnEl?.closest('[data-qb-row]');
    const listEl = document.getElementById('cms-quick-buttons-list');
    if (row) row.remove();
    this.markQuickButtonsCustom();
    if (listEl && listEl.querySelectorAll('[data-qb-row]').length === 0) {
      listEl.innerHTML = '<div class="cms-qb-empty" style="font-size:12.5px; color:var(--color-muted); padding:10px 4px;">Belum ada tombol cepat. Klik + Tambah Tombol atau simpan untuk menyembunyikan baris tombol.</div>';
    }
  },

  moveQuickButtonRow(btnEl, dir) {
    const row = btnEl?.closest('[data-qb-row]');
    if (!row || !row.parentNode) return;
    if (dir < 0 && row.previousElementSibling) {
      row.parentNode.insertBefore(row, row.previousElementSibling);
      this.markQuickButtonsCustom();
    } else if (dir > 0 && row.nextElementSibling) {
      row.parentNode.insertBefore(row.nextElementSibling, row);
      this.markQuickButtonsCustom();
    }
  },

  syncQuickButtonsFromCategories() {
    const listEl = document.getElementById('cms-quick-buttons-list');
    if (!listEl) return;
    const defaults = this.getDefaultQuickButtonsFromCategories();
    listEl.innerHTML = defaults.map(b => this.renderQuickButtonRowHtml(b)).join('');
    this.markQuickButtonsCustom();
    App.toast('Daftar tombol disinkronkan dari kategori aktif. Klik Simpan Pengaturan Halaman untuk menerapkan.', 'info');
  },

  collectQuickButtonsFromDom() {
    const listEl = document.getElementById('cms-quick-buttons-list');
    if (!listEl) return this._data?.sitePages?.home?.quick_buttons ?? null;
    const rows = Array.from(listEl.querySelectorAll('[data-qb-row]'));
    const out = [];
    for (const row of rows) {
      const label = (row.querySelector('.cms-qb-label')?.value || '').trim();
      if (!label) continue;
      let action = (row.querySelector('.cms-qb-action')?.value || 'explore').trim();
      if (action === 'search:') {
        const kwInput = row.querySelector('.cms-qb-search-kw');
        const kw = (kwInput?.value || '').trim();
        if (!kw) {
          App.toast(`Isi kata kunci pencarian untuk tombol "${label}".`, 'warning');
          if (kwInput) kwInput.focus();
          return false;
        }
        action = `search:${kw}`;
      }
      const isPrimary = Boolean(row.querySelector('.cms-qb-primary')?.checked);
      out.push({ label, action: action || 'explore', is_primary: isPrimary });
    }
    return out;
  },

  collectCategoriesFromDom() {
    const rows = Array.from(document.querySelectorAll('[data-cat-row]'));
    const renames = [];
    const categories = rows.map((row, idx) => {
      const origName = (row.dataset.origName || '').trim();
      const name = (row.querySelector('.cms-cat-name')?.value || '').trim();
      if (origName && name && origName !== name) {
        renames.push({ from: origName, to: name });
      }
      return {
        name,
        label: (row.querySelector('.cms-cat-label')?.value || '').trim() || name,
        short_label: (row.querySelector('.cms-cat-short')?.value || '').trim() || name,
        icon: row.querySelector('.cms-cat-icon')?.value || 'tag',
        is_active: Boolean(row.querySelector('.cms-cat-active')?.checked),
        show_quick_bar: Boolean(row.querySelector('.cms-cat-quick')?.checked),
        show_home_card: Boolean(row.querySelector('.cms-cat-home')?.checked),
        show_explore: Boolean(row.querySelector('.cms-cat-explore')?.checked),
        sort_order: idx + 1
      };
    });
    return { categories, renames };
  },

  async addCmsCategory(e) {
    e.preventDefault();
    const btn = document.getElementById('btn-add-cms-cat');
    const name = (document.getElementById('adm-new-cat-name')?.value || '').trim();
    const label = (document.getElementById('adm-new-cat-label')?.value || '').trim() || name;
    const shortLabel = (document.getElementById('adm-new-cat-short')?.value || '').trim() || name;
    const icon = document.getElementById('adm-new-cat-icon')?.value || 'tag';
    const showQuick = Boolean(document.getElementById('adm-new-cat-quick')?.checked);
    const showHome = Boolean(document.getElementById('adm-new-cat-home')?.checked);
    const showExplore = Boolean(document.getElementById('adm-new-cat-explore')?.checked);

    if (name.length < 2) {
      App.toast('Nama kategori minimal 2 karakter.', 'warning');
      return;
    }
    const existing = Array.isArray(this._data?.categories) ? [...this._data.categories] : [];
    if (existing.some(c => String(c.name || '').toLowerCase() === name.toLowerCase())) {
      App.toast('Nama kategori sudah ada.', 'warning');
      return;
    }

    const updated = [
      ...existing,
      {
        name,
        label,
        short_label: shortLabel,
        icon,
        show_quick_bar: showQuick,
        show_home_card: showHome,
        show_explore: showExplore,
        is_active: true,
        sort_order: existing.length + 1
      }
    ];

    if (btn) { btn.disabled = true; btn.textContent = 'Menambahkan...'; }
    try {
      const res = await App.api('api/banners.php?action=save_categories', 'POST', { categories: updated });
      if (this._data && Array.isArray(res.categories)) {
        this._data.categories = res.categories;
      }
      App.toast(`Kategori "${name}" berhasil ditambahkan dan aktif di seluruh website.`, 'success');
      this.renderWorkbenchTab('website');
    } catch (err) {
      App.toast(err.message, 'error');
    } finally {
      if (btn) { btn.disabled = false; btn.textContent = '+ Tambah Kategori & Terapkan'; }
    }
  },

  async saveCmsCategories(e) {
    e.preventDefault();
    const btn = document.getElementById('btn-save-cms-cats');
    const { categories, renames } = this.collectCategoriesFromDom();
    if (categories.length === 0) {
      App.toast('Minimal harus ada 1 kategori.', 'warning');
      return;
    }
    if (btn) { btn.disabled = true; btn.textContent = 'Menyimpan...'; }
    try {
      const res = await App.api('api/banners.php?action=save_categories', 'POST', { categories, renames });
      if (this._data && Array.isArray(res.categories)) {
        this._data.categories = res.categories;
      }
      App.toast('Pengaturan kategori berhasil disimpan.', 'success');
      this.renderWorkbenchTab('website');
    } catch (err) {
      App.toast(err.message, 'error');
    } finally {
      if (btn) { btn.disabled = false; btn.textContent = 'Simpan Perubahan Kategori'; }
    }
  },

  moveCmsCategory(btnEl, dir) {
    const row = (btnEl && typeof btnEl === 'object' && btnEl.closest)
      ? btnEl.closest('[data-cat-row]')
      : document.querySelector(`[data-cat-row="${btnEl}"]`);
    if (!row || !row.parentNode) return;
    if (dir < 0 && row.previousElementSibling) {
      row.parentNode.insertBefore(row, row.previousElementSibling);
    } else if (dir > 0 && row.nextElementSibling) {
      row.parentNode.insertBefore(row.nextElementSibling, row);
    } else {
      return;
    }
    const rows = Array.from(row.parentNode.querySelectorAll('[data-cat-row]'));
    rows.forEach((r, i) => {
      const upBtn = r.querySelector('.cms-cat-up-btn');
      const downBtn = r.querySelector('.cms-cat-down-btn');
      if (upBtn) upBtn.disabled = i === 0;
      if (downBtn) downBtn.disabled = i === rows.length - 1;
    });
  },

  async removeCmsCategory(idx) {
    const list = Array.isArray(this._data?.categories) ? [...this._data.categories] : [];
    if (list.length <= 1 || idx < 0 || idx >= list.length) return;
    const target = list[idx];
    const ok = await App.confirm(
      `Hapus kategori "${target.name}" dari daftar CMS? Produk yang sudah memakai kategori ini tetap tersimpan dan dapat diubah penjual kapan saja.`,
      'Hapus Kategori',
      'Hapus',
      'Batal'
    );
    if (!ok) return;
    list.splice(idx, 1);
    try {
      const res = await App.api('api/banners.php?action=save_categories', 'POST', { categories: list });
      this._data.categories = res.categories || list;
      App.toast('Kategori berhasil dihapus.', 'success');
      this.renderWorkbenchTab('website');
    } catch (err) {
      App.toast(err.message, 'error');
    }
  },

  async toggleBanner(id) {
    try {
      const res = await App.api('api/banners.php?action=toggle', 'POST', { id });
      App.toast(res.message, 'success');
      this.loadDashboard();
    } catch (err) {
      App.toast(err.message, 'error');
    }
  },

  async deleteBanner(id) {
    const ok = await App.confirm(
      'Hapus banner promosi ini secara permanen?',
      'Hapus Banner Promosi',
      'Hapus Permanen',
      'Batal'
    );
    if (!ok) return;
    try {
      const res = await App.api('api/banners.php?action=delete', 'POST', { id });
      App.toast(res.message, 'success');
      this.loadDashboard();
    } catch (err) {
      App.toast(err.message, 'error');
    }
  },

  async saveTrendingConfig(e) {
    e.preventDefault();
    const mode = document.getElementById('adm-trending-mode')?.value || 'random';
    const limit = parseInt(document.getElementById('adm-trending-limit')?.value || '4', 10) || 4;
    try {
      const res = await App.api('api/admin.php?action=update_trending_stores_config', 'POST', {
        trending_stores_mode: mode,
        trending_stores_limit: limit
      });
      App.toast(res.message, 'success');
      this.loadDashboard();
    } catch (err) {
      App.toast(err.message, 'error');
    }
  },

  async toggleVendorFeatured(vendorId, isFeatured) {
    try {
      const res = await App.api('api/admin.php?action=update_vendor_trending', 'POST', {
        vendor_id: vendorId,
        is_featured: !!isFeatured
      });
      if (this._trendingMode !== 'manual') {
        await App.api('api/admin.php?action=update_trending_stores_config', 'POST', {
          trending_stores_mode: 'manual',
          trending_stores_limit: this._trendingLimit || 4
        });
        this._trendingMode = 'manual';
        App.toast('Kurasi disimpan & mode Toko Populer otomatis diaktifkan ke Pilihan Manual Admin.', 'success');
      } else {
        App.toast(res.message, 'success');
      }
      await this.loadDashboard();
    } catch (err) {
      App.toast(err.message, 'error');
      this.loadDashboard();
    }
  },

  async updateVendorOrder(vendorId, orderVal) {
    try {
      const parsedOrder = Math.max(0, parseInt(orderVal, 10) || 0);
      const res = await App.api('api/admin.php?action=update_vendor_trending', 'POST', {
        vendor_id: vendorId,
        featured_order: parsedOrder
      });
      if (this._trendingMode !== 'manual') {
        await App.api('api/admin.php?action=update_trending_stores_config', 'POST', {
          trending_stores_mode: 'manual',
          trending_stores_limit: this._trendingLimit || 4
        });
        this._trendingMode = 'manual';
        App.toast(`Urutan #${parsedOrder} disimpan & mode otomatis diaktifkan ke Pilihan Manual Admin.`, 'success');
      } else {
        App.toast(`Urutan toko diperbarui ke #${parsedOrder}.`, 'success');
      }
      await this.loadDashboard();
    } catch (err) {
      App.toast(err.message, 'error');
      this.loadDashboard();
    }
  },

  async uploadVendorBanner(vendorId, input) {
    const file = input && input.files ? input.files[0] : null;
    if (!file) return;
    try {
      App.toast('Mengunggah banner toko...', 'info');
      const dataUrl = await App.compressImageFile(file, {
        keepOriginalBelowBytes: 1.5 * 1024 * 1024,
        maxSizeBytes: 12 * 1024 * 1024,
        maxWidth: 1600,
        maxHeight: 900,
        quality: 0.9,
        mimeType: file.type === 'image/png' ? 'image/png' : 'image/jpeg'
      });
      const res = await App.api('api/admin.php?action=update_vendor_trending', 'POST', {
        vendor_id: vendorId,
        cover_image_url: dataUrl
      });
      App.toast(res.message, 'success');
      this.loadDashboard();
    } catch (err) {
      App.toast(err.message, 'error');
      input.value = '';
    }
  },

  async clearVendorBanner(vendorId) {
    try {
      const res = await App.api('api/admin.php?action=update_vendor_trending', 'POST', {
        vendor_id: vendorId,
        cover_image_url: ''
      });
      App.toast('Banner toko dikembalikan ke foto produk otomatis.', 'success');
      this.loadDashboard();
    } catch (err) {
      App.toast(err.message, 'error');
    }
  },

  setReviewFilter(filterVal) {
    this._reviewFilter = filterVal || 'all';
    this.renderWorkbenchTab('website');
  },

  async moderateReview(reviewId, newStatus) {
    let note = '';
    if (newStatus === 'ditolak') {
      const reason = await App.prompt(
        'Masukkan alasan menyembunyikan ulasan ini (opsional):',
        {
          title: 'Sembunyikan Ulasan',
          placeholder: 'Contoh: Mengandung kata kasar / spam',
          confirmText: 'Sembunyikan',
          allowEmpty: true
        }
      );
      if (reason === null) return;
      note = String(reason || '').trim();
    }
    try {
      const res = await App.api('api/reviews.php?action=admin_moderate', 'POST', {
        review_id: reviewId,
        moderation_status: newStatus,
        moderation_note: note
      });
      App.toast((res && res.message) || 'Status ulasan diperbarui.', 'success');
      await this.loadWorkbenchData();
    } catch (err) {
      App.toast(err.message, 'error');
    }
  },

  async downloadDatabaseBackup() {
    App.toast('Menyiapkan backup database lengkap...', 'info');
    try {
      const res = await App.api('api/admin.php?action=backup_export');
      const tables = res.tables || {};
      const jsonText = JSON.stringify(res, null, 2);
      const blob = new Blob([jsonText], { type: 'application/json;charset=utf-8;' });
      const url = URL.createObjectURL(blob);
      const now = new Date();
      const pad = n => String(n).padStart(2, '0');
      const stamp = `${now.getFullYear()}${pad(now.getMonth() + 1)}${pad(now.getDate())}-${pad(now.getHours())}${pad(now.getMinutes())}`;
      const a = document.createElement('a');
      a.href = url;
      a.download = `prelovedia-backup-${stamp}.json`;
      document.body.appendChild(a);
      a.click();
      document.body.removeChild(a);
      URL.revokeObjectURL(url);

      const uCnt = (tables.users || []).length;
      const pCnt = (tables.products || []).length;
      const oCnt = (tables.orders || []).length;
      const pjCnt = (tables.platform_journal_entries || []).length;
      const audCnt = (tables.admin_audit_logs || []).length;
      App.toast(`Backup JSON berhasil diunduh (${uCnt} akun, ${pCnt} produk, ${oCnt} pesanan, ${pjCnt} jurnal platform, ${audCnt} log audit).`, 'success');
    } catch (err) {
      App.toast('Gagal membuat backup database: ' + err.message, 'error');
    }
  }
};

window.Admin = Admin;
