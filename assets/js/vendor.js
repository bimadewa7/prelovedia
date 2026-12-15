/**
 * Vendor CMS, Order Verification & Inventory Management
 * ShopME + ME Workspace
 * Dial: ENERGY 1 / RHYTHM 2 / MOTION 1
 */

const Vendor = {
  activeTab: 'summary',
  cropperInstance: null,
  currentProductFormImages: [],
  productsCache: [],
  productFilterSearch: '',
  _productSearchTimer: null,
  productFilterCategory: 'all',
  productFilterStatus: 'all',
  categoriesList: [],
  ordersCache: [],
  orderFilterStatus: 'all',
  _adjStocksCache: [],

  formatOrderStatusLabel(st) {
    const map = {
      menunggu_pembayaran: 'Menunggu Pembayaran',
      menunggu_konfirmasi: 'Menunggu Verifikasi',
      diproses: 'Perlu Dikirim',
      dikirim: 'Sedang Dikirim',
      mengajukan_retur: 'Pengajuan Retur',
      retur: 'Retur Disetujui',
      selesai: 'Selesai',
      dibatalkan: 'Dibatalkan'
    };
    return map[st] || String(st || '-').replace(/_/g, ' ');
  },

  formatPaymentStatusLabel(o) {
    const cancelLower = String(o && (o.cancellation_reason || o.cancel_reason) || '').toLowerCase();
    if (
      (o && o.payment_status === 'kadaluarsa') ||
      (o && o.order_status === 'dibatalkan' && (cancelLower.includes('kedaluwarsa') || cancelLower.includes('24 jam')))
    ) {
      return 'Kedaluwarsa';
    }
    if (o && o.order_status === 'dibatalkan' && (!o.escrow_status || o.escrow_status === 'unpaid')) {
      return 'Batal';
    }
    const map = {
      diterima: 'Lunas',
      menunggu_verifikasi: 'Menunggu Verifikasi',
      ditolak: 'Ditolak',
      dibatalkan: 'Batal',
      kadaluarsa: 'Kedaluwarsa',
      belum_dibayar: 'Belum Bayar'
    };
    return map[o ? o.payment_status : ''] || String((o && o.payment_status) || 'Belum Bayar').replace(/_/g, ' ');
  },

  formatProductStatusLabel(st) {
    const map = { aktif: 'Aktif', draft: 'Draft', diarsipkan: 'Diarsipkan' };
    return map[st] || String(st || '-').replace(/_/g, ' ');
  },

  formatMovementTypeLabel(t) {
    const map = {
      stok_awal: 'Stok Awal',
      penjualan: 'Penjualan',
      pembatalan: 'Pembatalan',
      penyesuaian: 'Penyesuaian',
      retur: 'Retur'
    };
    return map[t] || String(t || 'Mutasi').replace(/_/g, ' ');
  },

  getDefaultCategories() {
    return [
      { name: 'Pakaian', label: 'Pakaian Vintage', short_label: 'Pakaian', is_active: true },
      { name: 'Tas & Aksesori', label: 'Tas & Aksesori', short_label: 'Tas', is_active: true },
      { name: 'Sepatu', label: 'Sepatu & Boots', short_label: 'Sepatu', is_active: true },
      { name: 'Elektronik & Gadget', label: 'Audio & Kamera', short_label: 'Elektronik', is_active: true },
      { name: 'Hobi & Koleksi', label: 'Hobi & Koleksi', short_label: 'Hobi', is_active: true },
      { name: 'Umum', label: 'Umum', short_label: 'Umum', is_active: true }
    ];
  },

  async loadCmsCategories(force = false) {
    if (!force && Array.isArray(this.categoriesList) && this.categoriesList.length > 0) {
      return this.categoriesList;
    }
    try {
      const res = await App.api('api/banners.php?action=list_categories');
      if (res && res.success && Array.isArray(res.categories) && res.categories.length > 0) {
        this.categoriesList = res.categories;
      } else {
        this.categoriesList = this.getDefaultCategories();
      }
    } catch (e) {
      if (!this.categoriesList || this.categoriesList.length === 0) {
        this.categoriesList = this.getDefaultCategories();
      }
    }
    return this.categoriesList;
  },

  populateCategorySelects(selectedProdCat = '') {
    const activeCats = (Array.isArray(this.categoriesList) && this.categoriesList.length > 0
      ? this.categoriesList
      : this.getDefaultCategories()
    ).filter(c => c && c.is_active !== false);

    const formSel = document.getElementById('vprod-category');
    if (formSel) {
      const targetVal = selectedProdCat || formSel.value || (activeCats[0] ? activeCats[0].name : 'Umum');
      const opts = [...activeCats];
      if (selectedProdCat && !opts.some(c => c.name === selectedProdCat)) {
        opts.push({ name: selectedProdCat, label: `${selectedProdCat} (Kategori Lama)` });
      }
      formSel.innerHTML = opts.map(c =>
        `<option value="${App.escapeHtml(c.name)}">${App.escapeHtml(c.label || c.name)}</option>`
      ).join('');
      formSel.value = targetVal;
    }

    const filterSel = document.getElementById('vendor-prod-filter-cat');
    if (filterSel) {
      const prevFilter = this.productFilterCategory || 'all';
      filterSel.innerHTML = `
        <option value="all">Semua Kategori</option>
        ${activeCats.map(c => `<option value="${App.escapeHtml(c.name)}">${App.escapeHtml(c.short_label || c.name)}</option>`).join('')}
      `;
      filterSel.value = (prevFilter === 'all' || activeCats.some(c => c.name === prevFilter)) ? prevFilter : 'all';
    }
  },

  async init() {
    const gateEl = document.getElementById('vendor-auth-gate');
    const contentEl = document.getElementById('vendor-main-content');

    if (!App.currentUser || App.currentUser.role !== 'vendor') {
      window.location.href = 'login.html?returnTo=' + encodeURIComponent('vendor.html');
      return;
    }

    if (gateEl) gateEl.style.display = 'none';
    if (contentEl) contentEl.style.display = 'flex';

    // Update sidebar user metadata
    const userEl = document.getElementById('vendor-sidebar-user-name');
    const storeEl = document.getElementById('vendor-sidebar-store-name');
    if (userEl) userEl.textContent = App.currentUser.name || 'Penjual Prelovedia';
    if (storeEl) storeEl.textContent = App.currentUser.store_name || 'Toko Aktif';

    // Global keyboard listener for closing mobile drawer and modals
    if (!this._keydownBound) {
      this._keydownHandler = (e) => {
        if (e.key === 'Escape') {
          this.closeDrawer();
        }
      };
      document.addEventListener('keydown', this._keydownHandler);
      this._keydownBound = true;
    }

    this.loadCmsCategories();
    this.switchTab(this.activeTab);
  },

  toggleDrawer() {
    const layout = document.getElementById('vendor-main-content');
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
    const layout = document.getElementById('vendor-main-content');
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

    document.querySelectorAll('.workbench-nav-link, .workbench-bottom-tab').forEach(btn => {
      btn.classList.toggle('active', btn.dataset.tab === tabName);
    });

    if (window.innerWidth <= 900 && window.scrollY > 120) {
      window.scrollTo({ top: 0, behavior: 'smooth' });
    }

    document.querySelectorAll('.erp-tab-pane').forEach(pane => {
      pane.style.display = 'none';
      pane.classList.remove('pane-entering');
    });

    const targetPane = document.getElementById(`erp-pane-${tabName}`);
    if (targetPane) {
      targetPane.style.display = 'block';
      void targetPane.offsetWidth;
      targetPane.classList.add('pane-entering');
    }

    const titleEl = document.getElementById('workbench-current-title');
    const titles = {
      'summary': 'Ringkasan Operasional',
      'products': 'Katalog Produk Preloved',
      'orders': 'Pesanan Masuk Toko',
      'inventory': 'Persediaan & Mutasi Stok',
      'reviews': 'Ulasan Pembeli & Balasan',
      'settings': 'Pengaturan Toko'
    };
    if (titleEl && titles[tabName]) {
      titleEl.textContent = titles[tabName];
    }

    switch (tabName) {
      case 'summary':
        this.loadSummary();
        break;
      case 'products':
        this.loadProducts();
        break;
      case 'orders':
        this.loadOrders();
        break;
      case 'inventory':
        this.loadInventory();
        break;
      case 'reviews':
        this.renderReviewsTab();
        break;
      case 'settings':
        this.loadSettings();
        break;
    }
  },

  syncOrderBadges(orders) {
    const paymentVerifCount = (orders || []).filter(o => o.payment_status === 'menunggu_verifikasi').length;
    const pendingShipCount = (orders || []).filter(o => o.order_status === 'diproses').length;
    const returnReqCount = (orders || []).filter(o => o.order_status === 'mengajukan_retur').length;
    const urgentCount = paymentVerifCount + pendingShipCount + returnReqCount;

    const navOrderBadge = document.getElementById('nav-order-badge');
    if (navOrderBadge) {
      navOrderBadge.style.display = urgentCount > 0 ? 'inline-block' : 'none';
      navOrderBadge.textContent = urgentCount;
    }

    const bottomOrderBadge = document.getElementById('bottom-cms-order-badge');
    if (bottomOrderBadge) {
      bottomOrderBadge.style.display = urgentCount > 0 ? 'inline-flex' : 'none';
      bottomOrderBadge.textContent = urgentCount;
    }
  },

  // -------------------------------------------------------------
  // 1. Summary Tab (Prioritas Tugas Sebelum Metrik)
  // -------------------------------------------------------------
  async loadSummary() {
    const pane = document.getElementById('erp-pane-summary');
    if (!pane) return;

    pane.innerHTML = '<div style="text-align:center; padding:32px; color:var(--color-muted);">Memuat ringkasan tugas operasional toko...</div>';

    try {
      const [prodRes, orderRes, stockRes, erpStatus] = await Promise.all([
        App.api('api/products.php?action=vendor_list'),
        App.api('api/orders.php?action=list'),
        App.api('api/inventory.php?action=stocks'),
        App.api('api/notifications.php?action=workspace_badges').catch(() => null)
      ]);
      if (erpStatus && erpStatus.success) this.erpStatus = erpStatus;

      const products = prodRes.products || [];
      const orders = orderRes.orders || [];
      const stocks = stockRes.stocks || [];

      // Action queue items
      const paymentVerifOrders = orders.filter(o => o.payment_status === 'menunggu_verifikasi');
      const pendingShipmentOrders = orders.filter(o => o.order_status === 'diproses');
      const returnPendingOrders = orders.filter(o => o.order_status === 'mengajukan_retur');
      const lowStocks = stocks.filter(s => Boolean(s.low_stock_alert) && (parseInt(s.stock_quantity, 10) || 0) <= 1);

      // Update badges in sidebar & mobile bottom bar
      this.syncOrderBadges(orders);

      // Calm Secondary Metrics
      const activeProds = products.filter(p => p.status === 'aktif').length;
      const completedOrders = orders.filter(o => o.order_status === 'selesai');
      const totalRevenue = completedOrders.reduce((sum, o) => sum + parseFloat(o.subtotal), 0);
      const totalCommission = completedOrders.reduce((sum, o) => sum + parseFloat(o.commission_amount), 0);
      const netRevenue = totalRevenue - totalCommission;

      let actionQueueHtml = '';
      const hasAction = (paymentVerifOrders.length > 0 || pendingShipmentOrders.length > 0 || returnPendingOrders.length > 0 || lowStocks.length > 0);

      if (hasAction) {
        actionQueueHtml = `
          <div class="action-queue-grid">
            ${returnPendingOrders.map(o => `
              <div class="action-card alert">
                <div class="action-card-header">
                  <div>
                    <div class="action-card-title">Pengajuan Retur #${App.escapeHtml(o.order_number)}</div>
                    <div class="action-card-desc">Pembeli: <strong>${App.escapeHtml(o.buyer_name)}</strong> &bull; Total: <strong>${App.formatRupiah(o.total)}</strong>. Segera tinjau alasan dan bukti retur pembeli.</div>
                  </div>
                  <span class="action-card-badge alert">Butuh Respon</span>
                </div>
                <div class="action-card-footer">
                  <button type="button" class="btn btn-danger btn-sm" onclick="Vendor.openOrderModal(${o.id})">
                    Tinjau Retur &rarr;
                  </button>
                </div>
              </div>
            `).join('')}

            ${paymentVerifOrders.map(o => `
              <div class="action-card">
                <div class="action-card-header">
                  <div>
                    <div class="action-card-title">Menunggu Verifikasi Admin #${App.escapeHtml(o.order_number)}</div>
                    <div class="action-card-desc">Pembeli: <strong>${App.escapeHtml(o.buyer_name)}</strong> • <strong>${App.escapeHtml(o.first_item_name || 'Barang')}</strong> (${o.total_quantity || o.item_count || 1} unit) • Total: <strong>${App.formatRupiah(o.total)}</strong>. Bukti transfer Escrow sedang diperiksa Admin Platform.</div>
                  </div>
                  <span class="action-card-badge info">Escrow Admin</span>
                </div>
                <div class="action-card-footer">
                  <button type="button" class="btn btn-secondary btn-sm" onclick="Vendor.openOrderModal(${o.id})">
                    Lihat Detail &rarr;
                  </button>
                </div>
              </div>
            `).join('')}

            ${pendingShipmentOrders.map(o => `
              <div class="action-card">
                <div class="action-card-header">
                  <div>
                    <div class="action-card-title">Pesanan Siap Dikirim #${App.escapeHtml(o.order_number)}</div>
                    <div class="action-card-desc">Pembeli: <strong>${App.escapeHtml(o.buyer_name)}</strong> • <strong>${App.escapeHtml(o.first_item_name || 'Barang')}</strong> (${o.total_quantity || o.item_count || 1} unit) • Tujuan: <em>${App.escapeHtml(o.shipping_address)}</em>. Pembayaran telah diverifikasi.</div>
                  </div>
                  <span class="action-card-badge info">Siap Kirim</span>
                </div>
                <div class="action-card-footer">
                  <button type="button" class="btn btn-primary btn-sm" onclick="Vendor.openOrderModal(${o.id})">
                    Input Resi Pengiriman &rarr;
                  </button>
                </div>
              </div>
            `).join('')}

            ${lowStocks.map(s => `
              <div class="action-card alert">
                <div class="action-card-header">
                  <div>
                    <div class="action-card-title">Stok Menipis: ${App.escapeHtml(s.name)}</div>
                    <div class="action-card-desc">Sisa stok fisik: <strong>${s.stock_quantity} unit</strong>. Perbarui stok jika ada barang tambahan atau sesuaikan catatan.</div>
                  </div>
                  <span class="action-card-badge alert">Stok: ${s.stock_quantity}</span>
                </div>
                <div class="action-card-footer">
                  <button type="button" class="btn btn-secondary btn-sm" onclick="Vendor.switchTab('inventory')">
                    Sesuaikan Stok &rarr;
                  </button>
                </div>
              </div>
            `).join('')}
          </div>
        `;
      } else {
        actionQueueHtml = `
          <div class="action-queue-empty">
            <div style="width:44px; height:44px; margin:0 auto 8px; background:var(--color-primary-soft); border-radius:50%; display:flex; align-items:center; justify-content:center; color:var(--color-forest);">
              <svg viewBox="0 0 24 24" width="22" height="22" fill="none" stroke="currentColor" stroke-width="2" stroke-linecap="round" stroke-linejoin="round" aria-hidden="true"><path d="M22 11.08V12a10 10 0 1 1-5.93-9.14"></path><polyline points="22 4 12 14.01 9 11.01"></polyline></svg>
            </div>
            <div class="action-queue-empty-title">Semua Tugas Operasional Beres</div>
            <p style="font-size:13px; margin:0; color:var(--color-muted);">
              Tidak ada pembayaran yang menunggu konfirmasi, pesanan tertunda, atau peringatan stok saat ini.
            </p>
          </div>
        `;
      }

      const emptyErpWarnHtml = (this.erpStatus && this.erpStatus.accounting_empty) ? `
        <div style="display:flex; align-items:center; justify-content:space-between; gap:12px; flex-wrap:wrap; padding:14px 16px; border-radius:12px; background:var(--color-warning-bg); border:1px solid rgba(245, 158, 11, 0.45); margin-bottom:var(--space-5);">
          <div style="font-size:13px; color:var(--color-ink); line-height:1.5;">
            <strong style="color:var(--color-warning);">Pembukuan Awal Mini ERP Masih Kosong (Rp 0):</strong> Anda belum mencatat Modal Kerja / Saldo Kas Awal. Isi modal awal agar saldo Kas &amp; Neraca akurat, atau jika langsung menambah produk, sistem otomatis mencatatnya sebagai <strong>Modal Barang Pemilik (3101)</strong> agar Kas tidak minus.
          </div>
          <a href="erp.html#open_modal_awal" class="btn btn-primary btn-sm" style="white-space:nowrap;">Isi Modal Awal di Mini ERP &rarr;</a>
        </div>
      ` : '';

      pane.innerHTML = `
        ${emptyErpWarnHtml}
        <!-- Section: Prioritas Tindakan -->
        <section class="action-queue-section">
          <div class="action-queue-header">
            <div class="action-queue-title">
              <span style="display:inline-flex; align-items:center; gap:6px;">
                <svg viewBox="0 0 24 24" width="16" height="16" fill="none" stroke="currentColor" stroke-width="2" stroke-linecap="round" stroke-linejoin="round" style="color:var(--color-warning);" aria-hidden="true"><polygon points="13 2 3 14 12 14 11 22 21 10 12 10 13 2"></polygon></svg>
                <span>Perlu Tindakan Segera</span>
              </span>
              ${hasAction ? `<span class="badge badge-warning" style="font-size:11px;">${paymentVerifOrders.length + pendingShipmentOrders.length + lowStocks.length} tugas aktif</span>` : ''}
            </div>
            ${hasAction ? `<button type="button" class="btn btn-secondary btn-sm" onclick="Vendor.switchTab('orders')">Buka Daftar Pesanan</button>` : ''}
          </div>
          ${actionQueueHtml}
        </section>

        <!-- Section: Secondary Metric Strip -->
        <section style="margin-bottom: var(--space-6);">
          <div style="font-size:12px; font-weight:700; text-transform:uppercase; letter-spacing:0.04em; color:var(--color-muted); margin-bottom:8px;">
            Ringkasan Angka Operasional (Data Aktual)
          </div>
          <div class="metric-strip">
            <div class="metric-strip-card">
              <div class="metric-strip-label">Produk Aktif</div>
              <div class="metric-strip-val">${activeProds}</div>
              <div class="metric-strip-sub">dari ${products.length} total barang</div>
            </div>
            <div class="metric-strip-card">
              <div class="metric-strip-label">Total Pesanan</div>
              <div class="metric-strip-val">${orders.length}</div>
              <div class="metric-strip-sub">${completedOrders.length} pesanan selesai</div>
            </div>
            <div class="metric-strip-card">
              <div class="metric-strip-label">Pendapatan Bersih</div>
              <div class="metric-strip-val" style="color:var(--color-forest);">${App.formatRupiah(netRevenue)}</div>
              <div class="metric-strip-sub">bersih setelah potongan komisi platform</div>
            </div>
            <div class="metric-strip-card">
              <div class="metric-strip-label">Komisi Platform</div>
              <div class="metric-strip-val" style="color:var(--color-clay);">${App.formatRupiah(totalCommission)}</div>
              <div class="metric-strip-sub">potongan pada pesanan tuntas</div>
            </div>
          </div>
        </section>

        <!-- Section: Pesanan Terbaru -->
        <section class="card">
          <div class="card-header" style="display:flex; justify-content:space-between; align-items:center;">
            <div>
              <h3 class="card-title">Aktivitas Pesanan Terbaru</h3>
              <div style="font-size:12px; color:var(--color-muted);">Daftar transaksi yang baru saja tercatat di toko Anda.</div>
            </div>
            <button type="button" class="btn btn-secondary btn-sm" onclick="Vendor.switchTab('orders')">Lihat Semua Pesanan</button>
          </div>
          <div class="card-body" style="padding:0;">
            ${orders.length === 0 ? `
              <div style="padding:32px; text-align:center; color:var(--color-muted); font-size:13px;">
                Belum ada pesanan masuk. Pesanan baru akan muncul di sini setelah pembeli checkout.
              </div>
            ` : `
              <!-- Desktop Table View -->
              <div class="desktop-table-view">
                <table class="table" style="margin:0;">
                  <thead>
                    <tr>
                      <th>No. Pesanan</th>
                      <th>Tanggal</th>
                      <th>Pembeli</th>
                      <th>Barang &amp; Kuantitas</th>
                      <th class="number-cell">Total</th>
                      <th style="text-align:center;">Status Pesanan</th>
                      <th style="text-align:center;">Status Bayar</th>
                      <th style="text-align:right;">Aksi</th>
                    </tr>
                  </thead>
                  <tbody>
                    ${orders.slice(0, 5).map(o => `
                      <tr>
                        <td><strong>#${App.escapeHtml(o.order_number)}</strong></td>
                        <td>${App.formatDate(o.created_at)}</td>
                        <td>${App.escapeHtml(o.buyer_name)}</td>
                        <td>
                          <div style="font-size:13px; font-weight:600;">${App.escapeHtml(o.first_item_name || '-')}</div>
                          <div style="font-size:11px; color:var(--color-muted);">
                            <span class="badge badge-forest" style="font-size:10px; padding:1px 6px;">${o.total_quantity || o.item_count || 1} unit</span>
                            ${(o.distinct_item_count || 1) > 1 ? ` (+${(o.distinct_item_count || 1) - 1} jenis lain)` : ''}
                          </div>
                        </td>
                        <td class="number-cell">${App.formatRupiah(o.total)}</td>
                        <td style="text-align:center;"><span class="badge ${o.order_status === 'selesai' ? 'badge-success' : (o.order_status === 'diproses' || o.order_status === 'dikirim' ? 'badge-forest' : (o.order_status === 'dibatalkan' || o.order_status === 'retur' || o.order_status === 'mengajukan_retur' ? 'badge-danger' : 'badge-warning'))}">${App.escapeHtml(this.formatOrderStatusLabel(o.order_status))}</span></td>
                        <td style="text-align:center;"><span class="badge ${o.payment_status === 'diterima' ? 'badge-success' : (o.payment_status === 'menunggu_verifikasi' ? 'badge-clay' : 'badge-muted')}">${App.escapeHtml(this.formatPaymentStatusLabel(o))}</span></td>
                        <td style="text-align:right;">
                          <button type="button" class="btn btn-secondary btn-sm" onclick="Vendor.openOrderModal(${o.id})">Kelola &rarr;</button>
                        </td>
                      </tr>
                    `).join('')}
                  </tbody>
                </table>
              </div>

              <!-- Mobile Cards View -->
              <div class="mobile-cards-view" style="padding: var(--space-3);">
                ${orders.slice(0, 5).map(o => `
                  <div class="mobile-data-card">
                    <div class="mobile-data-card-header">
                      <div>
                        <div class="mobile-data-card-title">#${App.escapeHtml(o.order_number)}</div>
                        <div class="mobile-data-card-meta">${App.formatDate(o.created_at)} • ${App.escapeHtml(o.buyer_name)}</div>
                      </div>
                      <span class="badge ${o.order_status === 'selesai' ? 'badge-success' : (o.order_status === 'dibatalkan' || o.order_status === 'retur' ? 'badge-danger' : 'badge-warning')}">${App.escapeHtml(this.formatOrderStatusLabel(o.order_status))}</span>
                    </div>
                    <div class="mobile-data-card-body">
                      <div class="mobile-data-card-row">
                        <span>Barang &amp; Jumlah:</span>
                        <span><strong>${App.escapeHtml(o.first_item_name || '-')}</strong> <span class="badge badge-forest" style="font-size:10px;">${o.total_quantity || o.item_count || 1} unit</span></span>
                      </div>
                      <div class="mobile-data-card-row">
                        <span>Total Tagihan:</span>
                        <strong>${App.formatRupiah(o.total)}</strong>
                      </div>
                      <div class="mobile-data-card-row">
                        <span>Pembayaran:</span>
                        <span class="badge ${o.payment_status === 'diterima' ? 'badge-success' : 'badge-muted'}">${App.escapeHtml(this.formatPaymentStatusLabel(o))}</span>
                      </div>
                    </div>
                    <div class="mobile-data-card-actions">
                      <button type="button" class="btn btn-secondary btn-sm" onclick="Vendor.openOrderModal(${o.id})">Kelola Pesanan &rarr;</button>
                    </div>
                  </div>
                `).join('')}
              </div>
            `}
          </div>
        </section>
      `;

    } catch (err) {
      pane.innerHTML = `<div style="color:var(--color-danger); padding:24px;">Gagal memuat ringkasan toko: ${App.escapeHtml(err.message)}</div>`;
    }
  },

  // -------------------------------------------------------------
  // 2. Products Tab (Katalog Barang Preloved)
  // -------------------------------------------------------------
  async loadProducts() {
    const pane = document.getElementById('erp-pane-products');
    if (!pane) return;

    pane.innerHTML = '<div style="text-align:center; padding:32px; color:var(--color-muted);">Memuat katalog produk toko...</div>';

    try {
      const [res, erpStatus] = await Promise.all([
        App.api('api/products.php?action=vendor_list'),
        App.api('api/notifications.php?action=workspace_badges').catch(() => null),
        this.loadCmsCategories()
      ]);
      if (erpStatus && erpStatus.success) this.erpStatus = erpStatus;
      this.productsCache = res.products || [];
      this.renderProductsList();
    } catch (err) {
      pane.innerHTML = `<div style="color:var(--color-danger); padding:24px;">Gagal memuat produk: ${App.escapeHtml(err.message)}</div>`;
    }
  },

  renderProductsList() {
    const pane = document.getElementById('erp-pane-products');
    if (!pane) return;

    let listWrap = document.getElementById('vendor-products-table-wrap');
    if (!listWrap) {
      pane.innerHTML = `
        <div style="display:flex; justify-content:space-between; align-items:center; margin-bottom:var(--space-4); flex-wrap:wrap; gap:var(--space-3);">
          <div>
            <h2 style="font-size:20px; font-weight:700; color:var(--color-ink); margin:0;">Katalog Produk Preloved</h2>
            <div style="font-size:13px; color:var(--color-muted);">Kelola deskripsi, foto crop 1:1, status tayang, dan stok barang.</div>
          </div>
          <button type="button" class="btn btn-primary" onclick="Vendor.openProductForm()">
            + Tambah Produk Baru
          </button>
        </div>

        ${(this.erpStatus && this.erpStatus.accounting_empty) ? `
          <div style="display:flex; align-items:center; justify-content:space-between; gap:12px; flex-wrap:wrap; padding:12px 14px; border-radius:10px; background:var(--color-warning-bg); border:1px solid rgba(245, 158, 11, 0.45); margin-bottom:var(--space-4);">
            <div style="font-size:12.5px; color:var(--color-ink); line-height:1.5;">
              <strong style="color:var(--color-warning);">Info Akuntansi Toko Baru:</strong> Saldo Kas Mini ERP masih Rp 0. Saat menambah produk baru, sumber perolehan otomatis diarahkan ke <strong>Modal Pemilik / Barang Pribadi (3101)</strong>, atau Anda bisa isi Modal Awal terlebih dahulu.
            </div>
            <a href="erp.html#open_modal_awal" class="btn btn-secondary btn-sm" style="white-space:nowrap;">Isi Modal Awal &rarr;</a>
          </div>
        ` : ''}

        <!-- Filter Toolbar -->
        <div class="toolbar-bar">
          <div class="toolbar-filters">
            <input type="text" id="vendor-prod-search-input" class="form-control toolbar-search-input" placeholder="Cari produk..." value="${App.escapeHtml(this.productFilterSearch)}" oninput="Vendor.handleProductSearch(this.value)">
            
            <select id="vendor-prod-filter-cat" class="form-control" style="max-width:180px; min-height:38px; font-size:var(--text-sm);" onchange="Vendor.productFilterCategory = this.value; Vendor.renderProductsGridOnly();">
              <option value="all" ${this.productFilterCategory === 'all' ? 'selected' : ''}>Semua Kategori</option>
              ${(this.categoriesList && this.categoriesList.length ? this.categoriesList : this.getDefaultCategories())
                .filter(c => c && c.is_active !== false)
                .map(c => `<option value="${App.escapeHtml(c.name)}" ${this.productFilterCategory === c.name ? 'selected' : ''}>${App.escapeHtml(c.name)}</option>`)
                .join('')}
            </select>

            <select id="vendor-prod-filter-status" class="form-control" style="max-width:150px; min-height:38px; font-size:var(--text-sm);" onchange="Vendor.productFilterStatus = this.value; Vendor.renderProductsGridOnly();">
              <option value="all" ${this.productFilterStatus === 'all' ? 'selected' : ''}>Semua Status</option>
              <option value="aktif" ${this.productFilterStatus === 'aktif' ? 'selected' : ''}>Aktif</option>
              <option value="draft" ${this.productFilterStatus === 'draft' ? 'selected' : ''}>Draft</option>
              <option value="diarsipkan" ${this.productFilterStatus === 'diarsipkan' ? 'selected' : ''}>Diarsipkan</option>
            </select>
          </div>
          <div id="vendor-products-count" style="font-size:12px; color:var(--color-muted);"></div>
        </div>

        <div id="vendor-products-table-wrap"></div>
      `;
    }

    this.renderProductsGridOnly();
  },

    handleProductSearch(val) {
    this.productFilterSearch = val;
    if (this._productSearchTimer) clearTimeout(this._productSearchTimer);
    this._productSearchTimer = setTimeout(() => {
      this.renderProductsGridOnly();
    }, 200);
  },

  renderProductsGridOnly() {
    const wrap = document.getElementById('vendor-products-table-wrap');
    if (!wrap) return;

    const filtered = this.productsCache.filter(p => {
      const matchSearch = !this.productFilterSearch || 
        p.name.toLowerCase().includes(this.productFilterSearch.toLowerCase()) ||
        p.condition_desc.toLowerCase().includes(this.productFilterSearch.toLowerCase());
      const matchCategory = (this.productFilterCategory === 'all') || (p.category === this.productFilterCategory);
      const matchStatus = (this.productFilterStatus === 'all') || (p.status === this.productFilterStatus);
      return matchSearch && matchCategory && matchStatus;
    });

    const countEl = document.getElementById('vendor-products-count');
    if (countEl) {
      countEl.innerHTML = `Menampilkan <strong>${filtered.length}</strong> dari ${this.productsCache.length} barang`;
    }

    if (filtered.length === 0) {
      wrap.innerHTML = `
        <div class="empty-state card">
          <div style="width:48px; height:48px; margin:0 auto 10px; background:var(--color-paper); border-radius:50%; display:flex; align-items:center; justify-content:center; color:var(--color-muted);">
            <svg viewBox="0 0 24 24" width="24" height="24" fill="none" stroke="currentColor" stroke-width="2" stroke-linecap="round" stroke-linejoin="round" aria-hidden="true"><line x1="16.5" y1="9.4" x2="7.5" y2="4.21"></line><path d="M21 16V8a2 2 0 0 0-1-1.73l-7-4a2 2 0 0 0-2 0l-7 4A2 2 0 0 0 3 8v8a2 2 0 0 0 1 1.73l7 4a2 2 0 0 0 2 0l7-4A2 2 0 0 0 21 16z"></path><polyline points="3.27 6.96 12 12.01 20.73 6.96"></polyline><line x1="12" y1="22.08" x2="12" y2="12"></line></svg>
          </div>
          <h3 class="empty-state-title">Belum Ada Produk di Katalog</h3>
          <p class="empty-state-desc">
            ${this.productsCache.length === 0 
              ? 'Belum ada produk di katalog. Tambahkan produk pertama untuk mulai menampilkan barang di Prelovedia.' 
              : 'Tidak ditemukan produk yang cocok dengan kata kunci atau filter yang Anda pilih.'}
          </p>
          ${this.productsCache.length === 0 
            ? `<button type="button" class="btn btn-primary" onclick="Vendor.openProductForm()">Tambah Produk Pertama</button>` 
            : `<button type="button" class="btn btn-secondary" onclick="Vendor.resetProductFilters()">Reset Filter</button>`}
        </div>
      `;
      return;
    }

    wrap.innerHTML = `
      <!-- Desktop Table View -->
      <div class="desktop-table-view card">
        <table class="table" style="margin:0;">
          <thead>
            <tr>
              <th style="width:72px;">Foto</th>
              <th>Nama Produk &amp; Kondisi</th>
              <th>Kategori</th>
              <th class="number-cell">Harga</th>
              <th class="number-cell">Stok</th>
              <th>Status</th>
              <th style="width:160px; text-align:right;">Aksi</th>
            </tr>
          </thead>
          <tbody>
            ${filtered.map(p => `
              <tr>
                <td>
                  <img src="${App.escapeHtml(p.primary_image)}" alt="${App.escapeHtml(p.name)}" style="width:52px; height:52px; border-radius:6px; object-fit:cover; border:1px solid var(--color-border); background:var(--color-paper);">
                </td>
                <td>
                  <strong style="color:var(--color-ink); font-size:14px;">${App.escapeHtml(p.name)}</strong>
                  <div style="font-size:12px; color:var(--color-muted); margin-top:2px;">Kondisi: ${App.escapeHtml(p.condition_desc)}</div>
                </td>
                <td><span class="badge badge-muted">${App.escapeHtml(p.category)}</span></td>
                <td class="number-cell">${App.formatRupiah(p.price)}</td>
                <td class="number-cell">
                  <span class="badge ${p.stock_quantity > 1 ? 'badge-success' : (p.stock_quantity === 1 ? 'badge-warning' : 'badge-danger')}">
                    ${p.stock_quantity} unit
                  </span>
                </td>
                <td>
                  <span class="badge ${p.status === 'aktif' ? 'badge-success' : (p.status === 'draft' ? 'badge-muted' : 'badge-danger')}">
                    ${App.escapeHtml(this.formatProductStatusLabel(p.status))}
                  </span>
                </td>
                <td style="text-align:right;">
                  <button type="button" class="btn btn-secondary btn-sm" onclick="Vendor.openProductForm(${p.id})">Edit</button>
                  ${p.status !== 'diarsipkan' ? `
                    <button type="button" class="btn btn-danger btn-sm" style="margin-left:4px;" onclick="Vendor.archiveProduct(${p.id})">Arsip</button>
                  ` : ''}
                </td>
              </tr>
            `).join('')}
          </tbody>
        </table>
      </div>

      <!-- Mobile Cards View -->
      <div class="mobile-cards-view">
        ${filtered.map(p => `
          <div class="mobile-data-card">
            <div style="display:flex; gap:12px;">
              <img src="${App.escapeHtml(p.primary_image)}" alt="${App.escapeHtml(p.name)}" style="width:72px; height:72px; border-radius:6px; object-fit:cover; border:1px solid var(--color-border); background:var(--color-paper); flex-shrink:0;">
              <div style="flex:1; min-width:0;">
                <div class="mobile-data-card-title">${App.escapeHtml(p.name)}</div>
                <div class="mobile-data-card-meta">${App.escapeHtml(p.category)} • Kondisi: ${App.escapeHtml(p.condition_desc)}</div>
                <div style="margin-top:6px; font-weight:700; color:var(--color-forest); font-size:15px;">
                  ${App.formatRupiah(p.price)}
                </div>
              </div>
            </div>

            <div class="mobile-data-card-body">
              <div class="mobile-data-card-row">
                <span>Stok Fisik:</span>
                <span class="badge ${p.stock_quantity > 1 ? 'badge-success' : 'badge-danger'}">${p.stock_quantity} unit</span>
              </div>
              <div class="mobile-data-card-row">
                <span>Status Tayang:</span>
                <span class="badge ${p.status === 'aktif' ? 'badge-success' : 'badge-muted'}">${App.escapeHtml(this.formatProductStatusLabel(p.status))}</span>
              </div>
            </div>

            <div class="mobile-data-card-actions">
              <button type="button" class="btn btn-secondary btn-sm" onclick="Vendor.openProductForm(${p.id})">Edit Rincian</button>
              ${p.status !== 'diarsipkan' ? `
                <button type="button" class="btn btn-danger btn-sm" onclick="Vendor.archiveProduct(${p.id})">Arsip</button>
              ` : ''}
            </div>
          </div>
        `).join('')}
      </div>
    `;
  },

  resetProductFilters() {
    this.productFilterSearch = '';
    this.productFilterCategory = 'all';
    this.productFilterStatus = 'all';
    const sInput = document.getElementById('vendor-prod-search-input');
    const cInput = document.getElementById('vendor-prod-filter-cat');
    const stInput = document.getElementById('vendor-prod-filter-status');
    if (sInput) sInput.value = '';
    if (cInput) cInput.value = 'all';
    if (stInput) stInput.value = 'all';
    this.renderProductsGridOnly();
  },

  fillCondition(val) {
    const input = document.getElementById('vprod-condition');
    if (input) {
      input.value = val;
      input.focus();
    }
  },

  insertDescTemplate() {
    const textarea = document.getElementById('vprod-desc');
    if (!textarea) return;
    const template = `[Spesifikasi Barang]\n• Bahan / Material : \n• Dimensi / Ukuran : \n• Kelengkapan      : Unit barang saja / Box lengkap\n• Catatan Minus    : Pemakaian normal terawat, tidak ada sobek atau kerusakan fungsi.`;
    if (!textarea.value.trim()) {
      textarea.value = template;
    } else {
      textarea.value += `\n\n${template}`;
    }
    textarea.focus();
  },

  toggleVariantSection(isChecked) {
    const container = document.getElementById('vprod-variants-container');
    const badge = document.getElementById('vprod-variant-status-badge');
    const stockHelper = document.getElementById('vprod-stock-helper');
    const stockInput = document.getElementById('vprod-stock');

    if (container) container.style.display = isChecked ? 'block' : 'none';
    if (badge) badge.style.display = isChecked ? 'inline-flex' : 'none';
    if (stockHelper) stockHelper.style.display = isChecked ? 'block' : 'none';
    if (stockInput) stockInput.readOnly = isChecked;

    if (isChecked) {
      const tbody = document.getElementById('vprod-variant-rows-tbody');
      if (tbody && tbody.children.length === 0) {
        const basePrice = parseFloat(document.getElementById('vprod-price')?.value) || 0;
        this.addVariantRow('Model Standar', basePrice, 1);
        this.addVariantRow('Model Eksklusif', basePrice > 0 ? basePrice + 20000 : 0, 1);
      }
    }
    this.updateVariantStock();
  },

  addVariantRow(name = '', price = null, stock = 1, costPrice = '') {
    const tbody = document.getElementById('vprod-variant-rows-tbody');
    if (!tbody) return;

    const basePrice = parseFloat(document.getElementById('vprod-price')?.value) || 0;
    const initialPrice = price !== null && price !== undefined ? price : basePrice;
    const initialCost = costPrice !== null && costPrice !== undefined && costPrice !== '' ? costPrice : '';

    const tr = document.createElement('tr');
    tr.innerHTML = `
      <td data-label="Opsi Varian">
        <input type="text" class="form-control vprod-var-name" value="${App.escapeHtml(name)}" placeholder="Misal: Size L, Tipe 40mm, Warna Cokelat..." style="min-height:38px; font-size:13px;" required oninput="Vendor.updateVariantStock()">
      </td>
      <td data-label="Harga Jual (Rp)">
        <input type="number" class="form-control vprod-var-pricediff" value="${initialPrice}" min="1000" step="500" placeholder="${basePrice}" style="min-height:38px; font-size:13px; text-align:right;">
      </td>
      <td data-label="Modal Opsional (Rp)">
        <input type="number" class="form-control vprod-var-cost" value="${initialCost}" min="0" step="500" placeholder="Ikut HPP utama" style="min-height:38px; font-size:13px; text-align:right;">
      </td>
      <td data-label="Stok (Unit)">
        <input type="number" class="form-control vprod-var-stock" value="${stock !== undefined ? stock : 1}" min="0" step="1" placeholder="1" style="min-height:38px; font-size:13px; text-align:right;" required oninput="Vendor.updateVariantStock()">
      </td>
      <td data-label="Aksi" style="text-align:center;">
        <button type="button" class="btn btn-danger btn-sm" onclick="Vendor.removeVariantRow(this)" style="padding:6px 10px; font-size:12px;" title="Hapus varian ini">Hapus</button>
      </td>
    `;
    tbody.appendChild(tr);
    this.updateVariantStock();
  },

  removeVariantRow(btnEl) {
    const tr = btnEl.closest('tr');
    if (!tr) return;
    const tbody = document.getElementById('vprod-variant-rows-tbody');
    const allRows = tbody ? tbody.querySelectorAll('tr') : [];
    if (allRows.length <= 1) {
      App.toast('Minimal harus ada 1 varian jika fitur varian aktif. Anda dapat menonaktifkan centang varian jika tidak ingin menggunakan varian.', 'warning');
      return;
    }
    tr.remove();
    this.updateVariantStock();
    App.toast('Opsi varian berhasil dihapus.', 'info');
  },

  updateVariantStock() {
    const hasVariants = document.getElementById('vprod-has-variants')?.checked;
    const stockInput = document.getElementById('vprod-stock');
    if (!hasVariants || !stockInput) return;

    const stockEls = document.querySelectorAll('.vprod-var-stock');
    let totalStock = 0;
    stockEls.forEach(el => {
      totalStock += parseInt(el.value) || 0;
    });
    stockInput.value = totalStock;
  },

  async openProductForm(productId = 0) {
    this.currentProductFormImages = [];
    this._loadedProductStock = null;

    const modal = document.getElementById('modal-vendor-product-form');
    const form = document.getElementById('form-vendor-product');
    const titleEl = document.getElementById('modal-product-form-title');
    const tbody = document.getElementById('vprod-variant-rows-tbody');
    const hasVarCheckbox = document.getElementById('vprod-has-variants');
    const varNameInput = document.getElementById('vprod-variant-name');

    titleEl.textContent = productId ? 'Ubah Rincian Produk Preloved' : 'Tambah Produk Preloved Baru';
    form.reset();
    document.getElementById('vprod-id').value = productId || '';
    const origResetEl = document.getElementById('vprod-original-price');
    if (origResetEl) origResetEl.value = '';
    if (tbody) tbody.innerHTML = '';

    const erpWarnBox = document.getElementById('vprod-empty-erp-warn');
    if (erpWarnBox) erpWarnBox.style.display = 'none';
    await this.loadCmsCategories(true);
    this.populateCategorySelects();
    if (!this.erpStatus) {
      try {
        const st = await App.api('api/notifications.php?action=workspace_badges');
        if (st && st.success) this.erpStatus = st;
      } catch (e) {}
    }

    if (productId > 0) {
      try {
        const res = await App.api(`api/products.php?action=detail&id=${productId}`);
        const p = res.product;
        document.getElementById('vprod-name').value = p.name;
        this.populateCategorySelects(p.category);
        document.getElementById('vprod-category').value = p.category;
        document.getElementById('vprod-condition').value = p.condition_desc;
        document.getElementById('vprod-price').value = p.price;
        const origEl = document.getElementById('vprod-original-price');
        if (origEl) origEl.value = (p.original_price && Number(p.original_price) > Number(p.price)) ? p.original_price : '';
        const costEl = document.getElementById('vprod-cost-price');
        if (costEl) costEl.value = p.cost_price || 0;
        const loadedQty = parseInt(p.stock_quantity, 10) || 0;
        this._loadedProductStock = loadedQty;
        document.getElementById('vprod-stock').value = loadedQty;
        document.getElementById('vprod-status').value = p.status;
        document.getElementById('vprod-desc').value = p.description;
        const fundEl = document.getElementById('vprod-funding-source');
        if (fundEl) fundEl.value = 'kas';
        const autoJrnEl = document.getElementById('vprod-auto-journal');
        if (autoJrnEl) autoJrnEl.checked = true;
        const lowAlertEl = document.getElementById('vprod-low-stock-alert');
        if (lowAlertEl) lowAlertEl.checked = Boolean(p.low_stock_alert);

        const hasVar = !!p.has_variants;
        if (hasVarCheckbox) hasVarCheckbox.checked = hasVar;
        if (varNameInput) varNameInput.value = p.variant_name || 'Pilihan Model / Ukuran';
        this.toggleVariantSection(hasVar);

        if (hasVar && Array.isArray(p.variants) && p.variants.length > 0) {
          if (tbody) tbody.innerHTML = '';
          p.variants.forEach(v => {
            this.addVariantRow(
              v.name,
              v.price !== undefined ? v.price : (p.price + (parseFloat(v.price_diff) || 0)),
              v.stock,
              v.cost_price !== undefined && v.cost_price !== null ? v.cost_price : ''
            );
          });
        }

        this.currentProductFormImages = (p.images || []).map(img => ({
          path: img.image_path || img.path || '',
          is_primary: (img.is_primary === true || img.is_primary === 1 || img.is_primary === '1' || img.is_primary === 'true') ? 1 : 0
        }));
      } catch (err) {
        App.toast('Gagal memuat data produk: ' + err.message, 'error');
        return;
      }
    } else {
      // Default initial state for fast 1-page adding
      const costEl = document.getElementById('vprod-cost-price');
      if (costEl) costEl.value = 0;
      const fundEl = document.getElementById('vprod-funding-source');
      const isCashEmpty = Boolean(this.erpStatus && (this.erpStatus.accounting_empty || (parseFloat(this.erpStatus.cash_balance) || 0) <= 0));
      if (fundEl) fundEl.value = isCashEmpty ? 'modal' : 'kas';
      if (erpWarnBox && isCashEmpty) {
        erpWarnBox.innerHTML = '<strong>Pencatatan Akuntansi Otomatis Aktif:</strong> Karena Saldo Kas Mini ERP masih <strong>Rp 0</strong>, sumber perolehan stok otomatis dipilih ke <strong>Modal Pemilik / Barang Pribadi (3101)</strong> agar Kas tidak minus. Isi <em>Harga Modal / HPP</em> sesuai nilai perolehan barang agar Neraca Persediaan tercatat akurat.';
        erpWarnBox.style.display = 'block';
      }
      const autoJrnEl = document.getElementById('vprod-auto-journal');
      if (autoJrnEl) autoJrnEl.checked = true;
      const lowAlertEl = document.getElementById('vprod-low-stock-alert');
      if (lowAlertEl) lowAlertEl.checked = false;
      document.getElementById('vprod-stock').value = 1;
      document.getElementById('vprod-status').value = 'aktif';
      if (hasVarCheckbox) hasVarCheckbox.checked = false;
      if (varNameInput) varNameInput.value = 'Pilihan Model / Ukuran';
      this.toggleVariantSection(false);
    }

    this.renderFormImages();
    App.showModal('modal-vendor-product-form');
  },

  renderFormImages() {
    const wrap = document.getElementById('vprod-images-preview');
    if (!wrap) return;

    if (this.currentProductFormImages.length === 0) {
      wrap.innerHTML = `<span style="font-size:12px; color:var(--color-muted);">Belum ada foto diunggah. Unggah dan crop minimal 1 foto barang.</span>`;
      return;
    }

    wrap.innerHTML = this.currentProductFormImages.map((img, idx) => `
      <div style="position:relative; width:80px; height:80px; border-radius:6px; overflow:hidden; border:${img.is_primary ? '2px solid var(--color-forest)' : '1px solid var(--color-border)'};">
        <img src="${App.escapeHtml(img.path)}" style="width:100%; height:100%; object-fit:cover;">
        ${img.is_primary ? `<span style="position:absolute; bottom:2px; left:2px; background:var(--color-forest); color:#fff; font-size:9px; padding:1px 4px; border-radius:2px;">Utama</span>` : ''}
        <button type="button" onclick="Vendor.removeFormImage(${idx})" style="position:absolute; top:2px; right:2px; background:rgba(0,0,0,0.65); color:#fff; border:none; border-radius:999px; width:28px; height:28px; min-width:28px; min-height:28px; font-size:13px; line-height:1; cursor:pointer; display:flex; align-items:center; justify-content:center;" aria-label="Hapus Foto">&times;</button>
      </div>
    `).join('');
  },

  removeFormImage(index) {
    this.currentProductFormImages.splice(index, 1);
    if (this.currentProductFormImages.length > 0 && !this.currentProductFormImages.some(i => i.is_primary)) {
      this.currentProductFormImages[0].is_primary = 1;
    }
    this.renderFormImages();
  },

  handlePhotoFileSelect(input) {
    if (!input.files || !input.files[0]) return;
    const file = input.files[0];

    const canvas = document.getElementById('cropper-canvas');
    if (!this.cropperInstance) {
      this.cropperInstance = new ImageCropper(canvas, { cropSize: 400 });
    }

    this.cropperInstance.loadImage(file, () => {
      App.showModal('modal-image-cropper');
    });
    input.value = '';
  },

  async applyCropAndSave() {
    if (!this.cropperInstance) return;
    const base64Data = this.cropperInstance.getCroppedBase64('image/jpeg', 0.88);
    if (!base64Data) return;

    App.closeModal('modal-image-cropper');
    App.toast('Mengunggah hasil crop...', 'info');

    try {
      const res = await App.api('api/products.php?action=upload_cropped_image', 'POST', {
        image_data: base64Data
      });

      const isFirst = (this.currentProductFormImages.length === 0);
      this.currentProductFormImages.push({
        path: res.image_path,
        is_primary: isFirst ? 1 : 0
      });

      this.renderFormImages();
      App.toast('Foto berhasil di-crop persegi (1:1).', 'success');
    } catch (err) {
      App.toast('Gagal menyimpan foto crop: ' + err.message, 'error');
    }
  },

  async submitProductForm(e) {
    e.preventDefault();
    const id = document.getElementById('vprod-id').value;
    const name = document.getElementById('vprod-name').value.trim();
    const category = document.getElementById('vprod-category').value.trim();
    const condition = document.getElementById('vprod-condition').value.trim();
    const price = parseFloat(document.getElementById('vprod-price').value);
    if (!Number.isFinite(price) || price < 1000) {
      App.toast('Harga jual dasar minimal Rp 1.000.', 'warning');
      return;
    }
    const rawOriginalPrice = parseFloat(document.getElementById('vprod-original-price')?.value) || 0;
    const originalPrice = rawOriginalPrice > price ? Math.trunc(rawOriginalPrice) : null;
    const costPrice = parseFloat(document.getElementById('vprod-cost-price')?.value) || 0;
    const fundingSource = document.getElementById('vprod-funding-source')?.value || 'kas';
    const autoJournal = document.getElementById('vprod-auto-journal') ? !!document.getElementById('vprod-auto-journal').checked : true;
    let stock = parseInt(document.getElementById('vprod-stock').value) || 0;
    const lowStockAlert = !!document.getElementById('vprod-low-stock-alert')?.checked;
    const status = document.getElementById('vprod-status').value;
    const desc = document.getElementById('vprod-desc').value.trim();

    const hasVariants = !!document.getElementById('vprod-has-variants')?.checked;
    const variantName = document.getElementById('vprod-variant-name')?.value.trim() || 'Pilihan Model / Ukuran';
    const variantsList = [];

    if (hasVariants) {
      const rowEls = document.querySelectorAll('#vprod-variant-rows-tbody tr');
      let invalidVarPrice = false;
      rowEls.forEach((tr, idx) => {
        const vName = tr.querySelector('.vprod-var-name')?.value.trim();
        const vPrice = parseFloat(tr.querySelector('.vprod-var-pricediff')?.value) || 0;
        const vCostRaw = tr.querySelector('.vprod-var-cost')?.value.trim() || '';
        const vCost = vCostRaw !== '' ? Math.max(0, parseFloat(vCostRaw) || 0) : null;
        const vStock = parseInt(tr.querySelector('.vprod-var-stock')?.value) || 0;
        if (vName) {
          if (!Number.isFinite(vPrice) || vPrice < 1000) {
            invalidVarPrice = true;
          }
          const baseP = price;
          variantsList.push({
            id: idx + 1,
            name: vName,
            price: vPrice,
            price_diff: vPrice - baseP,
            cost_price: vCost,
            stock: vStock
          });
        }
      });

      if (invalidVarPrice) {
        App.toast('Harga jual setiap varian minimal Rp 1.000.', 'warning');
        return;
      }

      if (variantsList.length === 0) {
        App.toast('Harap masukkan minimal 1 opsi varian jika varian diaktifkan.', 'warning');
        return;
      }

      stock = variantsList.reduce((sum, v) => sum + v.stock, 0);
    }

    if (this.currentProductFormImages.length === 0) {
      App.toast('Silakan unggah minimal 1 foto barang preloved.', 'warning');
      return;
    }

    const payload = {
      id: id ? parseInt(id) : 0,
      name,
      category,
      condition_desc: condition,
      price,
      original_price: originalPrice,
      cost_price: costPrice,
      funding_source: fundingSource,
      auto_journal: autoJournal,
      stock_quantity: stock,
      loaded_stock_quantity: (id && this._loadedProductStock !== null) ? this._loadedProductStock : undefined,
      low_stock_alert: lowStockAlert,
      status,
      description: desc,
      has_variants: hasVariants,
      variant_name: hasVariants ? variantName : '',
      variants: hasVariants ? variantsList : [],
      images: this.currentProductFormImages.map((img, idx) => ({
        path: img.path || img.image_path || '',
        is_primary: (img.is_primary === true || img.is_primary === 1 || img.is_primary === '1' || img.is_primary === 'true' || (idx === 0 && !this.currentProductFormImages.some(x => x.is_primary))) ? 1 : 0
      }))
    };

    try {
      const res = await App.api('api/products.php?action=save', 'POST', payload);
      App.toast(res.message, 'success');
      App.closeModal('modal-vendor-product-form');
      this.loadProducts();
    } catch (err) {
      App.toast(err.message, 'error');
    }
  },

  async archiveProduct(id) {
    const ok = await App.confirm('Arsipkan produk ini dari katalog? Produk yang memiliki riwayat pesanan tidak akan dihapus permanen.', 'Arsipkan Produk', 'Arsipkan', 'Batal');
    if (!ok) return;
    try {
      const res = await App.api('api/products.php?action=archive', 'POST', { id });
      App.toast(res.message, 'success');
      this.loadProducts();
    } catch (err) {
      App.toast(err.message, 'error');
    }
  },

  // -------------------------------------------------------------
  // 3. Orders Tab (Pesanan Masuk & Verifikasi Pembayaran)
  // -------------------------------------------------------------
  async loadOrders() {
    const pane = document.getElementById('erp-pane-orders');
    if (!pane) return;

    pane.innerHTML = '<div style="text-align:center; padding:32px; color:var(--color-muted);">Memuat pesanan masuk toko...</div>';

    try {
      const res = await App.api('api/orders.php?action=list');
      this.ordersCache = res.orders || [];
      this.syncOrderBadges(this.ordersCache);
      this.renderOrdersList();
    } catch (err) {
      pane.innerHTML = `<div style="color:var(--color-danger); padding:24px;">Gagal memuat pesanan: ${App.escapeHtml(err.message)}</div>`;
    }
  },

  renderOrdersList() {
    const pane = document.getElementById('erp-pane-orders');
    if (!pane) return;

    const returnRequestCount = this.ordersCache.filter(o => o.order_status === 'mengajukan_retur').length;

    const filtered = this.ordersCache.filter(o => {
      if (this.orderFilterStatus === 'all') return true;
      if (this.orderFilterStatus === 'need_verification') return o.payment_status === 'menunggu_verifikasi';
      if (this.orderFilterStatus === 'need_shipping') return (o.order_status === 'diproses' || (o.payment_status === 'diterima' && o.order_status !== 'dikirim' && o.order_status !== 'selesai' && o.order_status !== 'dibatalkan' && o.order_status !== 'retur' && o.order_status !== 'mengajukan_retur'));
      if (this.orderFilterStatus === 'shipped') return o.order_status === 'dikirim';
      if (this.orderFilterStatus === 'return_request') return o.order_status === 'mengajukan_retur';
      if (this.orderFilterStatus === 'completed') return o.order_status === 'selesai';
      if (this.orderFilterStatus === 'cancelled') return o.order_status === 'dibatalkan' || o.order_status === 'retur';
      return true;
    });

    const getStatusBadge = (o) => {
      switch (o.order_status) {
        case 'menunggu_pembayaran':
          return '<span class="badge badge-warning">Menunggu Pembayaran</span>';
        case 'menunggu_konfirmasi':
          return '<span class="badge badge-clay">Menunggu Verifikasi</span>';
        case 'diproses':
          return '<span class="badge badge-forest">Perlu Dikirim</span>';
        case 'dikirim':
          return '<span class="badge badge-forest">Sedang Dikirim</span>';
        case 'mengajukan_retur':
          return '<span class="badge badge-danger" style="display:inline-flex; align-items:center; gap:4px;"><svg viewBox="0 0 24 24" width="12" height="12" fill="none" stroke="currentColor" stroke-width="2.2" stroke-linecap="round" stroke-linejoin="round" aria-hidden="true"><path d="M10.29 3.86L1.82 18a2 2 0 0 0 1.71 3h16.94a2 2 0 0 0 1.71-3L13.71 3.86a2 2 0 0 0-3.42 0z"></path><line x1="12" y1="9" x2="12" y2="13"></line><line x1="12" y1="17" x2="12.01" y2="17"></line></svg><span>Pengajuan Retur</span></span>';
        case 'retur':
          return '<span class="badge badge-danger">Retur Disetujui</span>';
        case 'selesai':
          return `<span class="badge badge-success">Selesai ${o.auto_completed ? '(Otomatis)' : ''}</span>`;
        case 'dibatalkan':
          return '<span class="badge badge-muted">Dibatalkan</span>';
        default:
          return `<span class="badge badge-warning">${App.escapeHtml(o.order_status.replace('_', ' '))}</span>`;
      }
    };

    const getPaymentBadge = (o) => {
      const cancelLower = String(o.cancel_reason || '').toLowerCase();
      if (
        o.payment_status === 'kedaluwarsa' ||
        (o.order_status === 'dibatalkan' && (cancelLower.includes('kedaluwarsa') || cancelLower.includes('24 jam')))
      ) {
        return '<span class="badge badge-muted">Kedaluwarsa</span>';
      }
      switch (o.payment_status) {
        case 'diterima':
          return '<span class="badge badge-success">Lunas</span>';
        case 'menunggu_verifikasi':
          return '<span class="badge badge-clay">Menunggu Verifikasi</span>';
        case 'ditolak':
          return '<span class="badge badge-danger">Ditolak</span>';
        case 'dibatalkan':
          return '<span class="badge badge-muted">Batal</span>';
        default:
          return '<span class="badge badge-warning">Belum Dibayar</span>';
      }
    };

    pane.innerHTML = `
      <div style="display:flex; justify-content:space-between; align-items:center; margin-bottom:var(--space-4); flex-wrap:wrap; gap:var(--space-3);">
        <div>
          <h2 style="font-size:20px; font-weight:700; color:var(--color-ink); margin:0;">Pesanan Masuk Toko</h2>
          <div style="font-size:13px; color:var(--color-muted);">Kelola status pesanan, verifikasi pembayaran lunas, nomor resi kurir, dan tanggapi retur pembeli.</div>
        </div>
      </div>

      <!-- Filter Buttons -->
      <div class="toolbar-bar">
        <div class="toolbar-filters">
          <button type="button" class="toolbar-filter-btn ${this.orderFilterStatus === 'all' ? 'active' : ''}" onclick="Vendor.orderFilterStatus = 'all'; Vendor.renderOrdersList();">
            Semua (${this.ordersCache.length})
          </button>
          <button type="button" class="toolbar-filter-btn ${this.orderFilterStatus === 'need_verification' ? 'active' : ''}" onclick="Vendor.orderFilterStatus = 'need_verification'; Vendor.renderOrdersList();">
            Perlu Verifikasi (${this.ordersCache.filter(o => o.payment_status === 'menunggu_verifikasi').length})
          </button>
          <button type="button" class="toolbar-filter-btn ${this.orderFilterStatus === 'need_shipping' ? 'active' : ''}" onclick="Vendor.orderFilterStatus = 'need_shipping'; Vendor.renderOrdersList();">
            Perlu Dikirim (${this.ordersCache.filter(o => o.order_status === 'diproses' || (o.payment_status === 'diterima' && o.order_status !== 'dikirim' && o.order_status !== 'selesai' && o.order_status !== 'dibatalkan' && o.order_status !== 'retur' && o.order_status !== 'mengajukan_retur')).length})
          </button>
          <button type="button" class="toolbar-filter-btn ${this.orderFilterStatus === 'shipped' ? 'active' : ''}" onclick="Vendor.orderFilterStatus = 'shipped'; Vendor.renderOrdersList();">
            Sedang Dikirim (${this.ordersCache.filter(o => o.order_status === 'dikirim').length})
          </button>
          <button type="button" class="toolbar-filter-btn ${this.orderFilterStatus === 'return_request' ? 'active' : ''}" onclick="Vendor.orderFilterStatus = 'return_request'; Vendor.renderOrdersList();" style="${returnRequestCount > 0 ? 'color:var(--color-danger); font-weight:700; border-color:var(--color-danger);' : ''}">
            Pengajuan Retur (${returnRequestCount})
          </button>
          <button type="button" class="toolbar-filter-btn ${this.orderFilterStatus === 'completed' ? 'active' : ''}" onclick="Vendor.orderFilterStatus = 'completed'; Vendor.renderOrdersList();">
            Selesai (${this.ordersCache.filter(o => o.order_status === 'selesai').length})
          </button>
          <button type="button" class="toolbar-filter-btn ${this.orderFilterStatus === 'cancelled' ? 'active' : ''}" onclick="Vendor.orderFilterStatus = 'cancelled'; Vendor.renderOrdersList();">
            Retur &amp; Batal (${this.ordersCache.filter(o => o.order_status === 'dibatalkan' || o.order_status === 'retur').length})
          </button>
        </div>
      </div>

      ${filtered.length === 0 ? `
        <div class="empty-state card">
          <div style="width:48px; height:48px; margin:0 auto 10px; background:var(--color-paper); border-radius:50%; display:flex; align-items:center; justify-content:center; color:var(--color-muted);">
            <svg viewBox="0 0 24 24" width="24" height="24" fill="none" stroke="currentColor" stroke-width="2" stroke-linecap="round" stroke-linejoin="round" aria-hidden="true"><circle cx="9" cy="21" r="1"></circle><circle cx="20" cy="21" r="1"></circle><path d="M1 1h4l2.68 13.39a2 2 0 0 0 2 1.61h9.72a2 2 0 0 0 2-1.61L23 6H6"></path></svg>
          </div>
          <h3 class="empty-state-title">Belum Ada Pesanan Masuk</h3>
          <p class="empty-state-desc">
            ${this.ordersCache.length === 0 
              ? 'Belum ada pesanan yang masuk. Pesanan baru akan muncul di sini setelah pembeli membuat order.' 
              : 'Tidak ada pesanan pada kategori filter ini.'}
          </p>
        </div>
      ` : `
        <!-- Desktop Table View -->
        <div class="desktop-table-view card">
          <table class="table" style="margin:0; width:100%;">
            <thead>
              <tr>
                <th>No. Pesanan</th>
                <th>Tanggal</th>
                <th>Pembeli</th>
                <th>Barang &amp; Kuantitas</th>
                <th class="number-cell" style="min-width:130px;">Tagihan &amp; Komisi</th>
                <th class="number-cell" style="min-width:130px;">Pendapatan Bersih</th>
                <th style="text-align:center; min-width:140px;">Status Pesanan</th>
                <th style="text-align:center; min-width:140px;">Status Bayar</th>
                <th style="text-align:right; min-width:110px;">Aksi</th>
              </tr>
            </thead>
            <tbody>
              ${filtered.map(o => {
                const isCancelledOrReturned = o.order_status === 'dibatalkan' || o.order_status === 'retur';
                return `
                <tr>
                  <td><strong>#${App.escapeHtml(o.order_number)}</strong></td>
                  <td>${App.formatDate(o.created_at)}</td>
                  <td>${App.escapeHtml(o.buyer_name)}</td>
                  <td>
                    <div style="font-size:13px; font-weight:600; max-width:200px; white-space:nowrap; overflow:hidden; text-overflow:ellipsis;" title="${App.escapeHtml(o.first_item_name || '')}">
                      ${App.escapeHtml(o.first_item_name || '-')}
                    </div>
                    <div style="font-size:11px; color:var(--color-muted); margin-top:2px;">
                      <span class="badge badge-forest" style="font-size:10px; padding:1px 6px;">${o.total_quantity || o.item_count || 1} unit</span>
                      ${(o.distinct_item_count || 1) > 1 ? ` (+${(o.distinct_item_count || 1) - 1} lainnya)` : ''}
                    </div>
                  </td>
                  <td class="number-cell">
                    <div style="font-weight:700; color:var(--color-ink); ${isCancelledOrReturned ? 'text-decoration:line-through; opacity:0.65;' : ''}">${App.formatRupiah(o.total)}</div>
                    <div style="font-size:11px; color:${isCancelledOrReturned ? 'var(--color-muted)' : 'var(--color-clay)'}; margin-top:2px;" title="Komisi platform">
                      ${isCancelledOrReturned ? 'Komisi: Rp 0 (Batal/Retur)' : `Komisi: -${App.formatRupiah(o.commission_amount)}`}
                    </div>
                  </td>
                  <td class="number-cell" style="color:${isCancelledOrReturned ? 'var(--color-muted)' : 'var(--color-forest)'}; font-weight:700;">
                    ${isCancelledOrReturned ? `<span style="text-decoration:line-through; font-weight:500;">${App.formatRupiah(o.total - o.commission_amount)}</span> <span style="font-size:11px;">(Rp 0)</span>` : App.formatRupiah(o.total - o.commission_amount)}
                  </td>
                  <td style="text-align:center;">${getStatusBadge(o)}</td>
                  <td style="text-align:center;">${getPaymentBadge(o)}</td>
                  <td style="text-align:right;">
                    <button type="button" class="btn btn-secondary btn-sm" onclick="Vendor.openOrderModal(${o.id})" style="font-weight:600;">Kelola &rarr;</button>
                  </td>
                </tr>
              `; }).join('')}
            </tbody>
          </table>
        </div>

        <!-- Mobile Cards View -->
        <div class="mobile-cards-view">
          ${filtered.map(o => `
            <div class="mobile-data-card">
              <div class="mobile-data-card-header">
                <div>
                  <div class="mobile-data-card-title">#${App.escapeHtml(o.order_number)}</div>
                  <div class="mobile-data-card-meta">${App.formatDate(o.created_at)} • ${App.escapeHtml(o.buyer_name)}</div>
                </div>
                <div>${getStatusBadge(o)}</div>
              </div>

              <div class="mobile-data-card-body">
                <div class="mobile-data-card-row">
                  <span>Barang &amp; Jumlah:</span>
                  <span><strong>${App.escapeHtml(o.first_item_name || '-')}</strong> <span class="badge badge-forest" style="font-size:10px;">${o.total_quantity || o.item_count || 1} unit</span></span>
                </div>
                <div class="mobile-data-card-row">
                  <span>Total Tagihan:</span>
                  <strong>${App.formatRupiah(o.total)}</strong>
                </div>
                <div class="mobile-data-card-row">
                  <span>Pendapatan Bersih:</span>
                  <span style="color:var(--color-forest); font-weight:700;">${App.formatRupiah(o.total - o.commission_amount)}</span>
                </div>
                <div class="mobile-data-card-row">
                  <span>Status Pembayaran:</span>
                  ${getPaymentBadge(o)}
                </div>
              </div>

              <div class="mobile-data-card-actions">
                <button type="button" class="btn btn-secondary btn-sm" onclick="Vendor.openOrderModal(${o.id})">Kelola Pesanan &rarr;</button>
              </div>
            </div>
          `).join('')}
        </div>
      `}
    `;
  },

  async openOrderModal(orderId) {
    try {
      const res = await App.api(`api/orders.php?action=detail&id=${orderId}`);
      const o = res.order;

      const modal = document.getElementById('modal-vendor-order');
      const body = document.getElementById('modal-vendor-order-body');

      const latestSub = (o.payment_submissions && o.payment_submissions[0]) || null;

      // 1. Action: Belum Dibayar (Kasus seperti pesanan #ORD-20261008-005)
      let unpaidActionHtml = '';
      if (o.order_status === 'menunggu_pembayaran') {
        unpaidActionHtml = `
          <div style="padding:16px; background:var(--color-warning-bg); border:1px solid rgba(245, 158, 11, 0.35); border-radius:10px; margin-bottom:20px;">
            <div style="display:flex; justify-content:space-between; align-items:center; margin-bottom:8px; gap:8px; flex-wrap:wrap;">
              <h4 style="color:var(--color-ink); margin:0; font-size:14px; font-weight:700;">Pesanan Belum Dibayar</h4>
              <span class="badge badge-warning">Menunggu Pembayaran</span>
            </div>
            <p style="font-size:13px; color:var(--color-ink); margin-bottom:12px;">
              Pembeli belum mengunggah bukti pembayaran ke Rekening Escrow Prelovedia. Setelah pembeli mengunggah bukti dan disetujui Admin, Anda dapat memproses pengiriman.
            </p>
            <div style="display:flex; gap:8px; flex-wrap:wrap;">
              <button type="button" class="btn btn-danger btn-sm" onclick="Vendor.promptCancelOrder(${o.id})">Batalkan Pesanan</button>
            </div>
          </div>
        `;
      }

      // 2. Action: Bukti Pembayaran (Diproses oleh Admin Escrow)
      let paymentReviewHtml = '';
      if (latestSub && latestSub.status === 'menunggu_verifikasi') {
        paymentReviewHtml = `
          <div style="padding:16px; background:var(--color-primary-soft); border:1px solid var(--color-primary-line); border-radius:10px; margin-bottom:20px;">
            <div style="display:flex; justify-content:space-between; align-items:center; margin-bottom:10px; gap:8px; flex-wrap:wrap;">
              <h4 style="color:var(--color-ink-brand); margin:0; font-size:14px; font-weight:700;">Verifikasi Pembayaran Escrow oleh Admin</h4>
              <span class="badge badge-info">Menunggu Approval Admin</span>
            </div>
            <div style="font-size:13px; color:var(--color-ink); line-height:1.5; margin-bottom:10px;">
              Pembayaran melalui Rekening Escrow Prelovedia sedang menunggu verifikasi Admin (Nominal: <strong>${App.formatRupiah(o.total)}</strong>). Anda dapat memproses pengiriman dan menginput resi setelah Admin menyetujui pembayaran.
            </div>
            <div style="display:flex; gap:8px; flex-wrap:wrap;">
              <button type="button" class="btn btn-danger btn-sm" onclick="Vendor.promptCancelOrder(${o.id})">Batalkan Pesanan</button>
            </div>
          </div>
        `;
      }

      // 3. Action: Pengiriman Barang (Status diproses)
      let shippingActionHtml = '';
      if (o.order_status === 'diproses' || (o.payment_status === 'diterima' && o.order_status !== 'dikirim' && o.order_status !== 'selesai' && o.order_status !== 'dibatalkan' && o.order_status !== 'retur' && o.order_status !== 'mengajukan_retur')) {
        shippingActionHtml = `
          <div style="padding:16px; background:var(--color-primary-soft); border:1px solid var(--color-primary-line); border-radius:10px; margin-bottom:20px;">
            <div style="display:flex; justify-content:space-between; align-items:center; margin-bottom:8px; gap:8px; flex-wrap:wrap;">
              <h4 style="color:var(--color-forest); margin:0; font-size:14px; font-weight:700;">Pengiriman Barang (Fulfillment)</h4>
              <span class="badge badge-forest">Siap Dikirim</span>
            </div>
            <form onsubmit="Vendor.submitShipment(event, ${o.id})">
              <div class="input-row input-row-2" style="margin-bottom:10px;">
                <div>
                  <label class="form-label" for="ship-courier">Nama Ekspedisi / Kurir *</label>
                  <input type="text" id="ship-courier" class="form-control" placeholder="Nama kurir..." value="${App.escapeHtml(o.courier_name || '')}" required>
                </div>
                <div>
                  <label class="form-label" for="ship-tracking">Nomor Resi Pelacakan *</label>
                  <input type="text" id="ship-tracking" class="form-control" placeholder="Nomor resi..." value="${App.escapeHtml(o.tracking_number || '')}" required>
                </div>
              </div>
              <div style="display:flex; gap:8px; flex-wrap:wrap;">
                <button type="submit" class="btn btn-primary btn-sm">Tandai Barang Telah Dikirim &rarr;</button>
                <button type="button" class="btn btn-danger btn-sm" onclick="Vendor.promptCancelOrder(${o.id})">Batalkan Pesanan</button>
              </div>
            </form>
          </div>
        `;
      }

      // 4. Action: Status Dikirim (Info Kurir & Simulasi Auto-Selesai 48 Jam)
      let shippedStatusHtml = '';
      if (o.order_status === 'dikirim') {
        const shipRef = o.shipped_at || o.created_at;
        shippedStatusHtml = `
          <div style="padding:16px; background:var(--color-primary-soft); border:1px solid var(--color-primary-line); border-radius:10px; margin-bottom:20px;">
            <div style="display:flex; justify-content:space-between; align-items:center; margin-bottom:8px; gap:8px; flex-wrap:wrap;">
              <h4 style="color:var(--color-forest); margin:0; font-size:14px; font-weight:700;">Barang Sedang Dalam Pengiriman</h4>
              <span class="badge badge-forest">Sedang Dikirim</span>
            </div>
            <div style="font-size:13px; margin-bottom:10px;">
              <div>Ekspedisi: <strong>${App.escapeHtml(o.courier_name || '-')}</strong></div>
              <div>Nomor Resi: <strong>${App.escapeHtml(o.tracking_number || '-')}</strong></div>
              <div style="color:var(--color-muted); font-size:12px; margin-top:4px;">
                Waktu Kirim: ${App.formatDateTime(shipRef)}
              </div>
            </div>
            <div style="font-size:12px; color:var(--color-ink); background:var(--color-surface); padding:10px 12px; border-radius:8px; border:1px solid var(--color-primary-line);">
              <strong>Aturan Bisnis:</strong> Konfirmasi <strong>Selesai</strong> dilakukan langsung oleh pembeli setelah paket diterima (atau melalui verifikasi resi <em>Delivered</em> oleh Admin jika pembeli lupa mengonfirmasi).
            </div>
          </div>
        `;
      }

      // 5. Action: Pengajuan Retur oleh Pembeli (Tanggapan Toko / Mediasi Admin)
      let returnReviewHtml = '';
      if (o.order_status === 'mengajukan_retur') {
        const retReq = o.return_request || {};
        const isMediation = retReq.status === 'mediasi_admin';
        const safeRetProof = App.sanitizeUrl(retReq.proof_path || '');
        returnReviewHtml = `
          <div style="padding:16px; background:var(--color-danger-bg); border:1px solid rgba(244, 63, 94, 0.35); border-radius:10px; margin-bottom:20px;">
            <div style="display:flex; justify-content:space-between; align-items:center; margin-bottom:8px; gap:8px; flex-wrap:wrap;">
              <h4 style="color:var(--color-danger); margin:0; font-size:14px; font-weight:700; display:inline-flex; align-items:center; gap:6px;">
                <svg viewBox="0 0 24 24" width="15" height="15" fill="none" stroke="currentColor" stroke-width="2" stroke-linecap="round" stroke-linejoin="round" aria-hidden="true"><path d="M10.29 3.86L1.82 18a2 2 0 0 0 1.71 3h16.94a2 2 0 0 0 1.71-3L13.71 3.86a2 2 0 0 0-3.42 0z"></path><line x1="12" y1="9" x2="12" y2="13"></line><line x1="12" y1="17" x2="12.01" y2="17"></line></svg>
                <span>${isMediation ? 'Sengketa Retur (Dalam Mediasi Admin)' : 'Pengajuan Retur / Komplain Pembeli'}</span>
              </h4>
              <span class="badge badge-danger">${isMediation ? 'Dalam Mediasi Admin' : 'Menunggu Persetujuan Penjual'}</span>
            </div>
            <div style="font-size:13px; margin-bottom:12px; background:var(--color-surface); padding:10px 12px; border-radius:8px; border:1px solid rgba(244, 63, 94, 0.35);">
              <div style="margin-bottom:4px;"><strong>Alasan Retur:</strong> ${App.escapeHtml(retReq.reason || 'Barang tidak sesuai')}</div>
              <div><strong>Keterangan Keluhan:</strong> <em>${App.escapeHtml(retReq.notes || '-')}</em></div>
              ${retReq.escalation_notes ? `<div style="margin-top:4px; color:var(--color-danger);"><strong>Catatan Mediasi Pembeli:</strong> <em>${App.escapeHtml(retReq.escalation_notes)}</em></div>` : ''}
              ${safeRetProof ? `<div style="margin-top:8px;"><a href="${App.escapeHtml(safeRetProof)}" target="_blank" rel="noopener noreferrer" class="btn btn-secondary btn-sm">Buka Foto Bukti Retur &nearr;</a></div>` : ''}
              <div style="font-size:11px; color:var(--color-muted); margin-top:6px;">Diajukan pada: ${App.formatDateTime(retReq.requested_at)}</div>
            </div>
            ${isMediation ? `
              <div style="font-size:12px; color:var(--color-ink); background:var(--color-surface); padding:10px 12px; border-radius:8px; border:1px solid var(--color-border);">
                Sengketa retur ini sedang ditinjau oleh <strong>Admin Prelovedia</strong>. Tombol persetujuan toko dinonaktifkan hingga mediasi Admin selesai.
              </div>
            ` : `
              <div style="font-size:12px; color:var(--color-ink); margin-bottom:12px;">
                Jika Anda menyetujui retur, status pesanan akan menjadi <strong>Retur</strong> dan stok barang akan otomatis dipulihkan kembali ke toko.
              </div>
              <div style="display:flex; gap:8px; flex-wrap:wrap;">
                <button type="button" class="btn btn-danger btn-sm" onclick="Vendor.reviewReturn(${o.id}, 'disetujui')">Setujui Retur &amp; Pulihkan Stok</button>
                <button type="button" class="btn btn-secondary btn-sm" onclick="Vendor.promptRejectReturn(${o.id})">Tolak Pengajuan Retur</button>
              </div>
            `}
          </div>
        `;
      }

      // 6. Action: Riwayat Retur Disetujui
      let returnCompletedHtml = '';
      if (o.order_status === 'retur') {
        const retReq = o.return_request || {};
        const safeRetProof = App.sanitizeUrl(retReq.proof_path || '');
        returnCompletedHtml = `
          <div style="padding:14px; background:var(--color-danger-bg); border:1px solid rgba(244, 63, 94, 0.35); border-radius:10px; margin-bottom:20px; font-size:13px;">
            <div style="font-weight:700; color:var(--color-danger); margin-bottom:4px;">Pesanan Telah Diretur</div>
            <div>Alasan: <strong>${App.escapeHtml(retReq.reason || 'Komplain pembeli')}</strong></div>
            <div style="color:var(--color-muted); font-size:12px; margin-top:2px;">Catatan persetujuan: <em>${App.escapeHtml(retReq.review_notes || 'Retur disetujui penjual')}</em></div>
            ${safeRetProof ? `<div style="margin-top:8px;"><a href="${App.escapeHtml(safeRetProof)}" target="_blank" rel="noopener noreferrer" class="btn btn-secondary btn-sm">Buka Foto Bukti Retur &nearr;</a></div>` : ''}
            <div style="color:var(--color-success); font-weight:600; margin-top:6px;">Stok fisik barang telah otomatis dikembalikan ke inventaris toko.</div>
          </div>
        `;
      }

      // 7. Action: Pesanan Selesai
      let completedHtml = '';
      if (o.order_status === 'selesai') {
        const hasPostedJrn = Boolean(o.has_sale_journal);
        completedHtml = `
          <div style="padding:14px; background:var(--color-success-bg); border:1px solid rgba(16, 185, 129, 0.35); border-radius:10px; margin-bottom:20px; font-size:13px;">
            <div style="font-weight:700; color:var(--color-success); margin-bottom:4px;">Pesanan Telah Selesai ${o.auto_completed ? '(Otomatis oleh Sistem)' : ''}</div>
            <div style="color:var(--color-ink);">${hasPostedJrn ? 'Transaksi ini telah selesai dan penjualan sudah tercatat otomatis di Jurnal Umum toko Anda.' : 'Transaksi ini telah selesai dan dana penjualan siap diposting ke jurnal akuntansi toko Anda.'}</div>
            ${(o.courier_name || o.tracking_number) ? `
              <div style="margin-top:8px; font-size:12px; color:var(--color-muted);">
                Ekspedisi: <strong>${App.escapeHtml(o.courier_name || '-')}</strong> &bull; No. Resi: <strong>${App.escapeHtml(o.tracking_number || '-')}</strong>
              </div>
            ` : ''}
          </div>
        `;
      }

      // 8. Action: Pesanan Dibatalkan
      let cancelledHtml = '';
      if (o.order_status === 'dibatalkan') {
        cancelledHtml = `
          <div style="padding:14px; background:var(--color-muted-surface); border:1px solid var(--color-border); border-radius:10px; margin-bottom:20px; font-size:13px;">
            <div style="font-weight:700; color:var(--color-muted); margin-bottom:4px;">Pesanan Dibatalkan</div>
            <div>Alasan Pembatalan: <em>${App.escapeHtml(o.cancellation_reason || 'Dibatalkan')}</em></div>
            <div style="color:var(--color-forest); font-weight:600; margin-top:4px;">Stok barang telah dipulihkan kembali ke inventaris.</div>
          </div>
        `;
      }

      const netAmt = o.net_vendor_amount !== undefined ? o.net_vendor_amount : (parseFloat(o.total) - (parseFloat(o.commission_amount) || 0));
      const linkedJournals = Array.isArray(o.linked_journals) ? o.linked_journals : [];
      const hasSaleJournal = Boolean(o.has_sale_journal);
      const canQuickJournal = !hasSaleJournal && o.order_status === 'selesai';
      const quickJournalHref = `erp.html?quickOrder=${encodeURIComponent(o.order_number)}&total=${encodeURIComponent(o.total)}&comm=${encodeURIComponent(o.commission_amount || 0)}&net=${encodeURIComponent(netAmt)}`;
      const viewJournalHref = `erp.html?refOrder=${encodeURIComponent(o.order_number)}`;
      const linkedBadgesHtml = linkedJournals.map(j => `<span class="badge badge-success" style="font-size:11px;">#${App.escapeHtml(j.entry_number)}</span>`).join(' ');

      body.innerHTML = `
        <div style="margin-bottom:16px; display:flex; justify-content:space-between; align-items:flex-start; flex-wrap:wrap; gap:12px;">
          <div>
            <h3 style="font-size:18px; margin:0 0 4px;">Pesanan #${App.escapeHtml(o.order_number)}</h3>
            <div style="font-size:12px; color:var(--color-muted);">
              Pembeli: <strong>${App.escapeHtml(o.buyer_name)}</strong> • ${App.formatDate(o.created_at)}
            </div>
            <div style="font-size:12px; color:var(--color-muted); margin-top:2px;">
              Alamat Kirim: <em>${App.escapeHtml(o.shipping_address)}</em>
            </div>
          </div>
          <div style="display:flex; gap:6px; flex-wrap:wrap;">
            <span class="badge ${o.order_status === 'selesai' ? 'badge-success' : (o.order_status === 'retur' || o.order_status === 'mengajukan_retur' || o.order_status === 'dibatalkan' ? 'badge-danger' : 'badge-warning')}">${App.escapeHtml(this.formatOrderStatusLabel(o.order_status))}</span>
            <span class="badge ${o.payment_status === 'diterima' ? 'badge-success' : 'badge-warning'}">Bayar: ${App.escapeHtml(this.formatPaymentStatusLabel(o))}</span>
          </div>
        </div>

        ${unpaidActionHtml}
        ${paymentReviewHtml}
        ${shippingActionHtml}
        ${shippedStatusHtml}
        ${returnReviewHtml}
        ${returnCompletedHtml}
        ${completedHtml}
        ${cancelledHtml}

        <div style="margin-bottom:16px; border:1px solid var(--color-border); border-radius:10px; padding:12px; background:var(--color-surface);">
          <div style="display:flex; justify-content:space-between; align-items:center; margin-bottom:8px; border-bottom:1px solid var(--color-border); padding-bottom:6px;">
            <h4 style="font-size:13px; font-weight:700; margin:0; text-transform:uppercase; letter-spacing:0.03em;">Daftar Barang Pesanan</h4>
            <span class="badge badge-forest" style="font-size:11px;">Total ${o.items.reduce((s, it) => s + it.quantity, 0)} unit</span>
          </div>
          ${o.items.map(it => `
            <div style="display:flex; justify-content:space-between; align-items:center; padding:8px 0; border-bottom:1px dashed var(--color-border); font-size:13px;">
              <div style="flex:1; padding-right:12px;">
                <div style="font-weight:600; color:var(--color-ink);">${App.escapeHtml(it.product_name_snapshot)}</div>
                ${it.variant_name_snapshot ? `<div style="font-size:12px; color:var(--color-clay); font-weight:600; margin:2px 0;">Varian: ${App.escapeHtml(it.variant_name_snapshot)}</div>` : ''}
                <div style="font-size:12px; color:var(--color-muted);">
                  <strong style="color:var(--color-forest);">${it.quantity} unit</strong> × ${App.formatRupiah(it.unit_price_snapshot)}
                </div>
              </div>
              <strong style="font-size:14px; color:var(--color-ink);">${App.formatRupiah(it.line_total)}</strong>
            </div>
          `).join('')}
          <div style="display:flex; justify-content:space-between; padding-top:10px; font-size:14px; font-weight:700;">
            <span>Total Transaksi</span>
            <span>${App.formatRupiah(o.total)}</span>
          </div>
          <div style="display:flex; justify-content:space-between; font-size:12px; color:var(--color-clay); margin-top:4px;">
            <span>Potongan Komisi Platform${o.commission_type === 'flat' ? ' (Flat)' : (o.commission_rate_snapshot !== undefined ? ` (${o.commission_rate_snapshot}%)` : '')}</span>
            <span>- ${App.formatRupiah(o.commission_amount)}</span>
          </div>
          <div style="display:flex; justify-content:space-between; font-size:14px; font-weight:700; color:var(--color-forest); border-top:1px solid var(--color-border); padding-top:6px; margin-top:6px;">
            <span>Pendapatan Bersih Toko</span>
            <span>${App.formatRupiah(netAmt)}</span>
          </div>
        </div>

        <div style="display:flex; justify-content:space-between; align-items:center; gap:12px; flex-wrap:wrap; font-size:12px; color:var(--color-muted); background:${hasSaleJournal ? 'var(--color-success-bg, #ECFDF5)' : 'var(--color-muted-surface, #F8FAFC)'}; padding:12px; border-radius:10px; border:1px solid var(--color-border);">
          <div style="flex:1; min-width:200px;">
            <strong style="color:var(--color-ink);">Integrasi Akuntansi UMKM (ME):</strong>
            ${hasSaleJournal
              ? `Pesanan <code>#${App.escapeHtml(o.order_number)}</code> <strong>sudah tercatat di Jurnal Umum</strong> ${linkedBadgesHtml} (pencatatan ganda dikunci otomatis).`
              : (canQuickJournal
                ? `Transaksi <code>#${App.escapeHtml(o.order_number)}</code> sudah terverifikasi dan siap dicatat ke Jurnal Umum.`
                : `Setelah pembayaran diterima, Anda dapat mencatat pesanan <code>#${App.escapeHtml(o.order_number)}</code> ke Jurnal Umum.`)}
          </div>
          ${hasSaleJournal ? `
            <a href="${viewJournalHref}" class="btn btn-secondary btn-sm" style="flex-shrink:0; border-color:var(--color-success); color:var(--color-success);">Lihat di Jurnal ME &rarr;</a>
          ` : (canQuickJournal ? `
            <a href="${quickJournalHref}" class="btn btn-primary btn-sm" style="flex-shrink:0;">Catat ke Jurnal ME &rarr;</a>
          ` : `
            <a href="erp.html" class="btn btn-secondary btn-sm" style="flex-shrink:0;">Buka Akuntansi ME</a>
          `)}
        </div>
      `;

      App.showModal('modal-vendor-order');
    } catch (err) {
      App.toast('Gagal memuat detail pesanan: ' + err.message, 'error');
    }
  },

  async promptCancelOrder(orderId) {
    const reason = await App.prompt('Masukkan alasan pembatalan pesanan agar tercatat di riwayat pembeli:', {
      title: 'Batalkan Pesanan',
      placeholder: 'Contoh: Stok fisik cacat saat pengecekan akhir...',
      confirmText: 'Batalkan Pesanan',
      cancelText: 'Kembali'
    });
    if (!reason) return;
    try {
      const res = await App.api('api/orders.php?action=update_status', 'POST', {
        id: orderId,
        order_status: 'dibatalkan',
        reason: reason.trim()
      });
      App.toast(res.message, 'success');
      App.closeModal('modal-vendor-order');
      this.loadOrders();
    } catch (err) {
      App.toast(err.message, 'error');
    }
  },

  async reviewReturn(orderId, decision, notes = '') {
    if (decision === 'disetujui') {
      const ok = await App.confirm('Setujui pengajuan retur dari pembeli? Stok barang akan otomatis dikembalikan ke inventaris toko.', 'Setujui Retur', 'Setujui Retur', 'Batal');
      if (!ok) return;
    }
    try {
      const res = await App.api('api/orders.php?action=review_return', 'POST', {
        id: orderId,
        decision: decision,
        notes: notes
      });
      App.toast(res.message, 'success');
      this.openOrderModal(orderId);
      this.loadOrders();
    } catch (err) {
      App.toast(err.message, 'error');
    }
  },

  async promptRejectReturn(orderId) {
    const reason = await App.prompt('Masukkan alasan penolakan pengajuan retur untuk pembeli:', {
      title: 'Tolak Pengajuan Retur',
      placeholder: 'Jelaskan alasan penolakan retur...',
      confirmText: 'Tolak Retur',
      cancelText: 'Batal'
    });
    if (!reason) return;
    this.reviewReturn(orderId, 'ditolak', reason.trim());
  },

  async submitShipment(e, orderId) {
    e.preventDefault();
    const courier = document.getElementById('ship-courier').value.trim();
    const tracking = document.getElementById('ship-tracking').value.trim();

    try {
      const res = await App.api('api/orders.php?action=update_status', 'POST', {
        id: orderId,
        order_status: 'dikirim',
        courier_name: courier,
        tracking_number: tracking
      });
      App.toast(res.message, 'success');
      App.closeModal('modal-vendor-order');
      this.loadOrders();
    } catch (err) {
      App.toast(err.message, 'error');
    }
  },

  // -------------------------------------------------------------
  // 4. Inventory Tab (Saldo & Mutasi Stok)
  // -------------------------------------------------------------
  inventorySubTab: 'stocks',
  inventorySearch: '',
  inventoryFilter: 'all',
  _invStocksCache: [],
  _invMovesCache: [],

  async loadInventory() {
    const pane = document.getElementById('erp-pane-inventory');
    if (!pane) return;

    pane.innerHTML = '<div style="text-align:center; padding:32px; color:var(--color-muted);">Memuat data persediaan stok toko...</div>';

    try {
      const [stockRes, moveRes] = await Promise.all([
        App.api('api/inventory.php?action=stocks'),
        App.api('api/inventory.php?action=movements')
      ]);

      this._invStocksCache = stockRes.stocks || [];
      this._invMovesCache = moveRes.movements || [];
      this.renderInventoryView();
    } catch (err) {
      pane.innerHTML = `<div style="color:var(--color-danger); padding:24px;">Gagal memuat persediaan: ${App.escapeHtml(err.message)}</div>`;
    }
  },

  switchInventorySubTab(tab) {
    this.inventorySubTab = tab === 'movements' ? 'movements' : 'stocks';
    this.renderInventoryView();
  },

  renderInventoryView() {
    const pane = document.getElementById('erp-pane-inventory');
    if (!pane) return;

    const stocks = this._invStocksCache || [];
    const movements = this._invMovesCache || [];
    const totalSku = stocks.length;
    const totalUnits = stocks.reduce((s, x) => s + (parseInt(x.stock_quantity) || 0), 0);
    const lowCount = stocks.filter(x => Boolean(x.low_stock_alert) && (parseInt(x.stock_quantity) || 0) <= 1).length;
    const totalValue = stocks.reduce((s, x) => s + ((parseFloat(x.price) || 0) * (parseInt(x.stock_quantity) || 0)), 0);

    const kw = (this.inventorySearch || '').toLowerCase().trim();
    const filteredStocks = stocks.filter(s => {
      const isLowAlerted = Boolean(s.low_stock_alert) && (parseInt(s.stock_quantity) || 0) <= 1;
      if (this.inventoryFilter === 'low' && !isLowAlerted) return false;
      if (this.inventoryFilter === 'ok' && isLowAlerted) return false;
      if (kw) {
        const hay = `${s.name || ''} ${s.category || ''} ${s.condition_desc || ''}`.toLowerCase();
        if (!hay.includes(kw)) return false;
      }
      return true;
    });

    const filteredMoves = movements.filter(m => {
      if (!kw) return true;
      return `${m.product_name || ''} ${m.reason || ''}`.toLowerCase().includes(kw);
    });

    const isStocks = this.inventorySubTab !== 'movements';
    const activeEl = document.activeElement;
    const restoreSearch = activeEl && activeEl.id === 'vendor-inv-search';
    const selStart = restoreSearch ? activeEl.selectionStart : null;
    const selEnd = restoreSearch ? activeEl.selectionEnd : null;

    pane.innerHTML = `
      <div style="display:flex; justify-content:space-between; align-items:center; margin-bottom:var(--space-4); flex-wrap:wrap; gap:var(--space-3);">
        <div>
          <h2 style="font-size:20px; font-weight:700; color:var(--color-ink); margin:0;">Persediaan &amp; Mutasi Stok</h2>
          <div style="font-size:13px; color:var(--color-muted);">Pantau saldo fisik barang, valuasi etalase, dan riwayat mutasi stok toko secara penuh tanpa terpotong.</div>
        </div>
        <button type="button" class="btn btn-primary btn-sm" onclick="Vendor.openStockAdjustmentModal()">
          + Penyesuaian Stok Manual
        </button>
      </div>

      <div class="metric-strip" style="margin-bottom:var(--space-4);">
        <div class="metric-strip-card">
          <div class="metric-strip-label">Total SKU Produk</div>
          <div class="metric-strip-val">${totalSku}</div>
          <div class="metric-strip-sub">item aktif di toko</div>
        </div>
        <div class="metric-strip-card">
          <div class="metric-strip-label">Unit Fisik Tersedia</div>
          <div class="metric-strip-val" style="color:var(--color-forest);">${totalUnits} unit</div>
          <div class="metric-strip-sub">siap dikirim ke pembeli</div>
        </div>
        <div class="metric-strip-card">
          <div class="metric-strip-label">Stok Menipis / Habis</div>
          <div class="metric-strip-val" style="color:${lowCount > 0 ? 'var(--color-danger)' : 'var(--color-success)'};">${lowCount} produk</div>
          <div class="metric-strip-sub">sisa stok &le; 1 unit</div>
        </div>
        <div class="metric-strip-card">
          <div class="metric-strip-label">Estimasi Nilai Etalase</div>
          <div class="metric-strip-val">${App.formatRupiah(totalValue)}</div>
          <div class="metric-strip-sub">harga jual &times; sisa unit</div>
        </div>
      </div>

      <div class="toolbar-bar" style="margin-bottom:16px;">
        <div style="display:flex; align-items:center; gap:8px; flex-wrap:wrap;">
          <button type="button" class="toolbar-filter-btn ${isStocks ? 'active' : ''}" onclick="Vendor.switchInventorySubTab('stocks')">
            Saldo Stok Terkini (${stocks.length})
          </button>
          <button type="button" class="toolbar-filter-btn ${!isStocks ? 'active' : ''}" onclick="Vendor.switchInventorySubTab('movements')">
            Riwayat Mutasi (${movements.length})
          </button>
        </div>
        <div style="display:flex; align-items:center; gap:8px; flex-wrap:wrap;">
          ${isStocks ? `
            <select class="form-control" style="width:auto; min-height:34px; font-size:12.5px;" onchange="Vendor.inventoryFilter = this.value; Vendor.renderInventoryView();">
              <option value="all" ${this.inventoryFilter === 'all' ? 'selected' : ''}>Semua Status Stok</option>
              <option value="ok" ${this.inventoryFilter === 'ok' ? 'selected' : ''}>Stok Aman (&gt; 1 unit)</option>
              <option value="low" ${this.inventoryFilter === 'low' ? 'selected' : ''}>Menipis / Habis (&le; 1)</option>
            </select>
          ` : ''}
          <input type="text" id="vendor-inv-search" class="form-control toolbar-search-input" style="min-width:210px;" placeholder="Cari produk atau alasan..." value="${App.escapeHtml(this.inventorySearch)}" oninput="Vendor.inventorySearch = this.value; Vendor.renderInventoryView();">
        </div>
      </div>

      ${isStocks ? `
        <div class="card">
          <div class="card-body" style="padding:0;">
            ${filteredStocks.length === 0 ? `
              <div style="padding:36px; text-align:center; color:var(--color-muted); font-size:13px;">Tidak ada produk persediaan yang sesuai filter.</div>
            ` : `
              <div class="desktop-table-view">
                <table class="table" style="margin:0;">
                  <thead>
                    <tr>
                      <th>Produk</th>
                      <th>Kategori</th>
                      <th class="number-cell">Harga Jual</th>
                      <th class="number-cell">Harga Modal (HPP)</th>
                      <th class="number-cell">Terjual</th>
                      <th class="number-cell">Sisa Stok</th>
                      <th style="text-align:right; width:130px;">Aksi</th>
                    </tr>
                  </thead>
                  <tbody>
                    ${filteredStocks.map(s => `
                      <tr>
                        <td>
                          <div style="display:flex; align-items:center; gap:10px;">
                            <img src="${App.escapeHtml(s.image_path || 'assets/images/denim-jacket.svg')}" alt="${App.escapeHtml(s.name)}" style="width:42px; height:42px; border-radius:8px; object-fit:cover; border:1px solid var(--color-border); flex-shrink:0;">
                            <div>
                              <strong>${App.escapeHtml(s.name)}</strong>
                              <div style="font-size:11.5px; color:var(--color-muted);">${App.escapeHtml(s.condition_desc || '')}</div>
                            </div>
                          </div>
                        </td>
                        <td><span class="badge badge-muted" style="font-size:11px;">${App.escapeHtml(s.category || '-')}</span></td>
                        <td class="number-cell">${App.formatRupiah(s.price || 0)}</td>
                        <td class="number-cell" style="color:var(--color-muted);">${App.formatRupiah(s.cost_price || 0)}</td>
                        <td class="number-cell">${s.total_sold ? Math.abs(s.total_sold) : 0} unit</td>
                        <td class="number-cell">
                          <span class="badge ${(s.low_stock_alert && s.stock_quantity <= 1) ? 'badge-danger' : (s.stock_quantity <= 0 ? 'badge-muted' : 'badge-success')}">${s.stock_quantity} unit</span>
                        </td>
                        <td style="text-align:right;">
                          <button type="button" class="btn btn-secondary btn-sm" onclick="Vendor.openStockAdjustmentModal(${s.id})">Sesuaikan</button>
                        </td>
                      </tr>
                    `).join('')}
                  </tbody>
                </table>
              </div>

              <div class="mobile-cards-view" style="padding:12px;">
                ${filteredStocks.map(s => `
                  <div class="mobile-data-card">
                    <div class="mobile-data-card-header">
                      <div style="min-width:0;">
                        <div class="mobile-data-card-title">${App.escapeHtml(s.name)}</div>
                        <div class="mobile-data-card-meta">${App.escapeHtml(s.category || '')} &bull; Jual: ${App.formatRupiah(s.price || 0)}</div>
                      </div>
                      <span class="badge ${(s.low_stock_alert && s.stock_quantity <= 1) ? 'badge-danger' : (s.stock_quantity <= 0 ? 'badge-muted' : 'badge-success')}">${s.stock_quantity} unit</span>
                    </div>
                    <div class="mobile-data-card-body">
                      <div class="mobile-data-card-row">
                        <span>Harga Modal (HPP):</span>
                        <span>${App.formatRupiah(s.cost_price || 0)}</span>
                      </div>
                      <div class="mobile-data-card-row">
                        <span>Terjual:</span>
                        <span>${s.total_sold ? Math.abs(s.total_sold) : 0} unit</span>
                      </div>
                    </div>
                    <div class="mobile-data-card-actions">
                      <button type="button" class="btn btn-secondary btn-sm" onclick="Vendor.openStockAdjustmentModal(${s.id})">Sesuaikan Stok</button>
                    </div>
                  </div>
                `).join('')}
              </div>
            `}
          </div>
        </div>
      ` : `
        <div class="card">
          <div class="card-body" style="padding:0;">
            ${filteredMoves.length === 0 ? `
              <div style="padding:36px; text-align:center; color:var(--color-muted); font-size:13px;">Belum ada riwayat mutasi stok.</div>
            ` : `
              <div class="desktop-table-view">
                <table class="table" style="margin:0;">
                  <thead>
                    <tr>
                      <th style="width:140px;">Waktu</th>
                      <th>Barang</th>
                      <th>Jenis</th>
                      <th class="number-cell" style="width:110px;">Perubahan</th>
                      <th>Keterangan / Alasan</th>
                    </tr>
                  </thead>
                  <tbody>
                    ${filteredMoves.map(m => `
                      <tr>
                        <td style="font-size:12px; color:var(--color-muted);">${App.formatDate(m.created_at)}</td>
                        <td style="font-weight:600;">${App.escapeHtml(m.product_name)}</td>
                        <td><span class="badge badge-muted" style="font-size:11px;">${App.escapeHtml(this.formatMovementTypeLabel(m.movement_type))}</span></td>
                        <td class="number-cell" style="font-weight:700; color:${m.quantity > 0 ? 'var(--color-success)' : 'var(--color-danger)'};">
                          ${m.quantity > 0 ? `+${m.quantity}` : m.quantity} unit
                        </td>
                        <td style="font-size:12.5px;">${App.escapeHtml(m.reason)}</td>
                      </tr>
                    `).join('')}
                  </tbody>
                </table>
              </div>

              <div class="mobile-cards-view" style="padding:12px;">
                ${filteredMoves.map(m => `
                  <div class="mobile-data-card">
                    <div class="mobile-data-card-header">
                      <div style="min-width:0;">
                        <div class="mobile-data-card-title">${App.escapeHtml(m.product_name)}</div>
                        <div class="mobile-data-card-meta">${App.formatDate(m.created_at)} &bull; ${App.escapeHtml(this.formatMovementTypeLabel(m.movement_type))}</div>
                      </div>
                      <span class="badge ${m.quantity > 0 ? 'badge-success' : 'badge-danger'}">
                        ${m.quantity > 0 ? `+${m.quantity}` : m.quantity} unit
                      </span>
                    </div>
                    <div style="font-size:12px; color:var(--color-muted); margin-top:6px;">
                      ${App.escapeHtml(m.reason)}
                    </div>
                  </div>
                `).join('')}
              </div>
            `}
          </div>
        </div>
      `}
    `;

    if (restoreSearch) {
      const inp = document.getElementById('vendor-inv-search');
      if (inp) {
        inp.focus();
        if (selStart !== null && selEnd !== null && typeof inp.setSelectionRange === 'function') {
          inp.setSelectionRange(selStart, selEnd);
        }
      }
    }
  },

  openStockAdjustmentModal(preselectPid = null) {
    App.showModal('modal-stock-adjustment');
    const fundEl = document.getElementById('adj-funding-source');
    if (fundEl) fundEl.value = 'kas';
    const autoJrnEl = document.getElementById('adj-auto-journal');
    if (autoJrnEl) autoJrnEl.checked = true;
    App.api('api/inventory.php?action=stocks').then(res => {
      this._adjStocksCache = res.stocks || [];
      const select = document.getElementById('adj-product-id');
      if (select) {
        select.innerHTML = this._adjStocksCache.map(s => `
          <option value="${s.id}" ${preselectPid && String(s.id) === String(preselectPid) ? 'selected' : ''}>${App.escapeHtml(s.name)} (Stok saat ini: ${s.stock_quantity})</option>
        `).join('');
      }
      this.updateStockAdjustVariants();
    });
  },

  updateStockAdjustVariants() {
    const pid = document.getElementById('adj-product-id')?.value;
    const varGroup = document.getElementById('adj-variant-group');
    const varSelect = document.getElementById('adj-variant-name');
    if (!varGroup || !varSelect) return;

    const prod = (this._adjStocksCache || []).find(s => String(s.id) === String(pid));
    const hasVars = Boolean(prod && prod.has_variants && Array.isArray(prod.variants) && prod.variants.length > 0);
    if (!hasVars) {
      varGroup.style.display = 'none';
      varSelect.required = false;
      varSelect.innerHTML = '';
      return;
    }

    varGroup.style.display = 'block';
    varSelect.required = true;
    varSelect.innerHTML = `<option value="">-- Pilih Varian --</option>` + prod.variants.map(v => {
      const vCost = parseFloat(v.cost_price) > 0 ? parseFloat(v.cost_price) : (parseFloat(prod.cost_price) || 0);
      return `<option value="${App.escapeHtml(v.name || '')}">${App.escapeHtml(v.name || '-')} (Stok: ${parseInt(v.stock, 10) || 0} | HPP: ${App.formatRupiah(vCost)})</option>`;
    }).join('');
  },

  async submitStockAdjustment(e) {
    e.preventDefault();
    const pid = document.getElementById('adj-product-id').value;
    const varSelect = document.getElementById('adj-variant-name');
    const variantName = (varSelect && varSelect.required) ? String(varSelect.value || '').trim() : '';
    if (varSelect && varSelect.required && !variantName) {
      App.toast('Pilih varian produk yang ingin disesuaikan stoknya.', 'warning');
      return;
    }
    const qty = parseInt(document.getElementById('adj-quantity').value, 10);
    const reason = document.getElementById('adj-reason').value.trim();
    const fundingSource = document.getElementById('adj-funding-source')?.value || 'kas';
    const autoJournal = document.getElementById('adj-auto-journal') ? !!document.getElementById('adj-auto-journal').checked : true;

    try {
      const res = await App.api('api/inventory.php?action=adjust_stock', 'POST', {
        product_id: pid,
        variant_name: variantName || undefined,
        quantity: qty,
        reason: reason,
        funding_source: fundingSource,
        auto_journal: autoJournal
      });
      App.toast(res.message, 'success');
      App.closeModal('modal-stock-adjustment');
      this.loadInventory();
    } catch (err) {
      App.toast(err.message, 'error');
    }
  },

  // -------------------------------------------------------------
  // 5. Store Settings Tab
  // -------------------------------------------------------------
  async loadSettings() {
    const pane = document.getElementById('erp-pane-settings');
    if (!pane) return;

    pane.innerHTML = '<div style="text-align:center; padding:32px; color:var(--color-muted);">Memuat pengaturan toko...</div>';

    try {
      const res = await App.api('api/vendor.php?action=profile');
      const v = res.vendor;
      const pms = res.payment_methods || [];

      pane.innerHTML = `
        <div style="margin-bottom:var(--space-4);">
          <h2 style="font-size:20px; font-weight:700; color:var(--color-ink); margin:0;">Pengaturan Toko</h2>
          <div style="font-size:13px; color:var(--color-muted);">Kelola identitas publik toko, nomor kontak WhatsApp, dan rekening pembayaran manual.</div>
        </div>

        <div class="input-row input-row-2">
          <!-- Store Profile & Status -->
          <div class="card">
            <div class="card-header">
              <h3 class="card-title">Profil &amp; Status Toko</h3>
            </div>
            <div class="card-body">
              <form onsubmit="Vendor.submitStoreProfile(event)">
                <div class="form-group">
                  <label class="form-label" for="v-store-name">Nama Toko *</label>
                  <input type="text" id="v-store-name" class="form-control" value="${App.escapeHtml(v.store_name)}" required>
                </div>

                <div class="form-group">
                  <label class="form-label" for="v-whatsapp">Nomor WhatsApp Toko (Format: 628...)</label>
                  <input type="text" id="v-whatsapp" class="form-control" value="${App.escapeHtml(v.whatsapp_number || '')}" placeholder="Nomor WhatsApp...">
                  <span class="form-hint">Digunakan untuk tombol "Chat WhatsApp" di marketplace pembeli.</span>
                </div>

                <div class="form-group">
                  <label class="form-label" for="v-status">Status Operasional Toko</label>
                  <select id="v-status" class="form-control">
                    <option value="aktif" ${v.status === 'aktif' ? 'selected' : ''}>Aktif (Buka &amp; Terima Pesanan)</option>
                    <option value="cuti" ${v.status === 'cuti' ? 'selected' : ''}>Cuti / Libur Sementara (Katalog disembunyikan)</option>
                    <option value="tutup" ${v.status === 'tutup' ? 'selected' : ''}>Tutup Permanen</option>
                  </select>
                </div>

                <div class="form-group">
                  <label class="form-label" for="v-desc">Deskripsi Toko</label>
                  <textarea id="v-desc" class="form-control">${App.escapeHtml(v.description || '')}</textarea>
                </div>

                <div class="form-group">
                  <label class="form-label" for="v-cover-file">Banner Belakang Toko (Kartu Toko Populer)</label>
                  <div style="display:flex; gap:12px; align-items:center; flex-wrap:wrap;">
                    <div style="width:120px; height:72px; border-radius:8px; overflow:hidden; border:1px solid var(--color-border); background:var(--color-paper); flex-shrink:0; display:flex; align-items:center; justify-content:center;">
                      <img id="v-cover-preview" src="${App.escapeHtml(v.cover_image_url || '')}" alt="Banner Toko" style="width:100%; height:100%; object-fit:cover; ${v.cover_image_url ? '' : 'display:none;'}">
                      <span id="v-cover-placeholder" style="font-size:11px; color:var(--color-muted); text-align:center; padding:6px; ${v.cover_image_url ? 'display:none;' : ''}">Otomatis dari produk</span>
                    </div>
                    <div style="display:flex; flex-direction:column; gap:6px; flex:1; min-width:180px;">
                      <input type="hidden" id="v-cover-data" value="${App.escapeHtml(v.cover_image_url || '')}">
                      <input type="file" id="v-cover-file" accept="image/*" style="display:none;" onchange="Vendor.handleStoreCoverUpload(this)">
                      <div style="display:flex; gap:8px; flex-wrap:wrap;">
                        <button type="button" class="btn btn-secondary btn-sm" onclick="document.getElementById('v-cover-file').click()">Upload Foto Banner</button>
                        <button type="button" class="btn btn-secondary btn-sm" onclick="Vendor.clearStoreCover()">Pakai Otomatis</button>
                      </div>
                      <span id="v-cover-file-name" class="form-hint">${v.cover_image_url ? 'Banner kustom aktif.' : 'Opsional. Jika kosong, memakai foto produk pertama toko.'}</span>
                    </div>
                  </div>
                </div>

                <button type="submit" class="btn btn-primary">Simpan Profil Toko &rarr;</button>
              </form>
            </div>
          </div>

          <!-- Payment Methods Management -->
          <div class="card">
            <div class="card-header" style="display:flex; justify-content:space-between; align-items:center;">
              <div>
                <h3 class="card-title">Metode Pembayaran Toko</h3>
                <div style="font-size:12px; color:var(--color-muted);">Rekening bank / QRIS referensi toko (pembayaran pembeli tetap diproses terpusat melalui Escrow Prelovedia)</div>
              </div>
              <button type="button" class="btn btn-secondary btn-sm" onclick="Vendor.openPaymentMethodModal()">+ Tambah Rekening</button>
            </div>
            <div class="card-body">
              ${pms.map(pm => `
                <div style="padding:12px; border:1px solid var(--color-border); border-radius:6px; margin-bottom:8px; display:flex; justify-content:space-between; align-items:center; gap:12px; background:var(--color-surface);">
                  <div style="display:flex; align-items:center; gap:12px; min-width:0;">
                    ${pm.qr_image_path ? `<img src="${App.escapeHtml(pm.qr_image_path)}" alt="${App.escapeHtml(pm.display_name)}" style="width:44px; height:44px; object-fit:cover; border-radius:6px; border:1px solid var(--color-border); flex-shrink:0; background:#fff;">` : ''}
                    <div style="min-width:0;">
                      <strong style="color:var(--color-ink);">${App.escapeHtml(pm.display_name)}</strong>
                      <div style="font-size:13px; color:var(--color-muted); margin-top:2px;">
                        ${App.escapeHtml(pm.account_number || '-')} (a/n ${App.escapeHtml(pm.account_name)})
                      </div>
                    </div>
                  </div>
                  <button type="button" class="btn btn-danger btn-sm" onclick="Vendor.deletePaymentMethod(${pm.id})">Hapus</button>
                </div>
              `).join('') || '<div style="color:var(--color-muted); padding:16px 0; font-size:13px;">Belum ada metode pembayaran manual. Tambahkan rekening agar pembeli dapat bertransaksi.</div>'}
            </div>
          </div>
        </div>

        <!-- Order Policies & Automation Card -->
        <div class="card" style="margin-top:24px;">
          <div class="card-header">
            <h3 class="card-title">Kebijakan Pesanan &amp; Perlindungan Toko</h3>
          </div>
          <div class="card-body">
            <div class="input-row input-row-2" style="font-size:13px;">
              <div style="padding:12px; background:var(--color-paper); border-radius:6px; border:1px solid var(--color-border);">
                <div style="font-weight:700; color:var(--color-forest); margin-bottom:4px; display:inline-flex; align-items:center; gap:6px;">
                  <svg viewBox="0 0 24 24" width="14" height="14" fill="none" stroke="currentColor" stroke-width="2" stroke-linecap="round" stroke-linejoin="round" aria-hidden="true"><circle cx="12" cy="12" r="10"></circle><polyline points="12 6 12 12 16 14"></polyline></svg>
                  <span>Konfirmasi Pesanan Selesai</span>
                </div>
                <div style="color:var(--color-ink);">Pesanan diselesaikan langsung oleh pembeli saat barang tiba, atau oleh <strong>Admin</strong> setelah verifikasi resi kurir berstatus <em>Delivered</em>.</div>
              </div>
              <div style="padding:12px; background:var(--color-paper); border-radius:6px; border:1px solid var(--color-border);">
                <div style="font-weight:700; color:var(--color-clay); margin-bottom:4px; display:inline-flex; align-items:center; gap:6px;">
                  <svg viewBox="0 0 24 24" width="14" height="14" fill="none" stroke="currentColor" stroke-width="2" stroke-linecap="round" stroke-linejoin="round" aria-hidden="true"><path d="M12 22s8-4 8-10V5l-8-3-8 3v7c0 6 8 10 8 10z"></path></svg>
                  <span>Batas Masa Garansi Retur Pembeli</span>
                </div>
                <div style="color:var(--color-ink);">Pembeli berhak mengajukan komplain/retur saat pesanan berstatus <strong>Dikirim</strong> (sebelum konfirmasi selesai &amp; pelepasan Escrow), maksimal dalam <strong>${res.order_rules?.return_window_days || 2} hari</strong> setelah batas estimasi pengiriman, dan diproses melalui persetujuan Anda atau mediasi Admin.</div>
              </div>
            </div>
          </div>
        </div>
        </div>
      `;

    } catch (err) {
      pane.innerHTML = `<div style="color:var(--color-danger); padding:24px;">Gagal memuat pengaturan: ${App.escapeHtml(err.message)}</div>`;
    }
  },

  async handleStoreCoverUpload(input) {
    const file = input && input.files ? input.files[0] : null;
    if (!file) return;
    try {
      const dataUrl = await App.compressImageFile(file, {
        keepOriginalBelowBytes: 1.5 * 1024 * 1024,
        maxSizeBytes: 12 * 1024 * 1024,
        maxWidth: 1600,
        maxHeight: 900,
        quality: 0.9,
        mimeType: file.type === 'image/png' ? 'image/png' : 'image/jpeg'
      });
      const hidden = document.getElementById('v-cover-data');
      const preview = document.getElementById('v-cover-preview');
      const placeholder = document.getElementById('v-cover-placeholder');
      const nameEl = document.getElementById('v-cover-file-name');
      if (hidden) hidden.value = dataUrl;
      if (preview) { preview.src = dataUrl; preview.style.display = 'block'; }
      if (placeholder) placeholder.style.display = 'none';
      if (nameEl) nameEl.textContent = `File siap disimpan: ${file.name}`;
    } catch (err) {
      App.toast(err.message, 'error');
      input.value = '';
    }
  },

  clearStoreCover() {
    const hidden = document.getElementById('v-cover-data');
    const fileInput = document.getElementById('v-cover-file');
    const preview = document.getElementById('v-cover-preview');
    const placeholder = document.getElementById('v-cover-placeholder');
    const nameEl = document.getElementById('v-cover-file-name');
    if (hidden) hidden.value = '';
    if (fileInput) fileInput.value = '';
    if (preview) { preview.src = ''; preview.style.display = 'none'; }
    if (placeholder) placeholder.style.display = 'block';
    if (nameEl) nameEl.textContent = 'Akan memakai foto produk pertama toko setelah disimpan.';
  },

  async submitStoreProfile(e) {
    e.preventDefault();
    const storeName = document.getElementById('v-store-name').value.trim();
    const whatsapp = document.getElementById('v-whatsapp').value.trim();
    const status = document.getElementById('v-status').value;
    const desc = document.getElementById('v-desc').value.trim();
    const coverImageUrl = (document.getElementById('v-cover-data')?.value || '').trim();

    try {
      const res = await App.api('api/vendor.php?action=update_profile', 'POST', {
        store_name: storeName,
        whatsapp_number: whatsapp,
        status: status,
        description: desc,
        cover_image_url: coverImageUrl
      });
      App.toast(res.message, 'success');
      App.checkAuth();
    } catch (err) {
      App.toast(err.message, 'error');
    }
  },

  openPaymentMethodModal() {
    const qrData = document.getElementById('pm-qr-data');
    const qrFile = document.getElementById('pm-qr-file');
    const qrPreview = document.getElementById('pm-qr-preview');
    const qrPlaceholder = document.getElementById('pm-qr-placeholder');
    const qrFileName = document.getElementById('pm-qr-file-name');
    if (qrData) qrData.value = '';
    if (qrFile) qrFile.value = '';
    if (qrPreview) { qrPreview.src = ''; qrPreview.style.display = 'none'; }
    if (qrPlaceholder) qrPlaceholder.style.display = 'block';
    if (qrFileName) qrFileName.textContent = 'Belum ada gambar QRIS dipilih';
    App.showModal('modal-payment-method');
  },

  async handlePaymentQrUpload(input) {
    const file = input && input.files ? input.files[0] : null;
    if (!file) return;
    try {
      const dataUrl = await App.compressImageFile(file, {
        maxWidth: 640,
        maxHeight: 640,
        quality: 0.9,
        mimeType: 'image/png'
      });
      const qrData = document.getElementById('pm-qr-data');
      const qrPreview = document.getElementById('pm-qr-preview');
      const qrPlaceholder = document.getElementById('pm-qr-placeholder');
      const qrFileName = document.getElementById('pm-qr-file-name');
      if (qrData) qrData.value = dataUrl;
      if (qrPreview) { qrPreview.src = dataUrl; qrPreview.style.display = 'block'; }
      if (qrPlaceholder) qrPlaceholder.style.display = 'none';
      if (qrFileName) qrFileName.textContent = file.name;
    } catch (err) {
      App.toast(err.message, 'error');
      input.value = '';
    }
  },

  async submitPaymentMethod(e) {
    e.preventDefault();
    const type = document.getElementById('pm-type').value;
    const displayName = document.getElementById('pm-display-name').value.trim();
    const accountName = document.getElementById('pm-account-name').value.trim();
    const accountNumber = document.getElementById('pm-account-number').value.trim();
    const instructions = document.getElementById('pm-instructions').value.trim();
    const qrImagePath = document.getElementById('pm-qr-data')?.value.trim() || null;

    if (type === 'qris' && !qrImagePath) {
      App.toast('Untuk metode QRIS, silakan upload foto barcode QRIS.', 'warning');
      return;
    }

    try {
      const res = await App.api('api/vendor.php?action=save_payment_method', 'POST', {
        type,
        display_name: displayName,
        account_name: accountName,
        account_number: accountNumber,
        instructions,
        qr_image_path: qrImagePath
      });
      App.toast(res.message, 'success');
      App.closeModal('modal-payment-method');
      this.loadSettings();
    } catch (err) {
      App.toast(err.message, 'error');
    }
  },

  async deletePaymentMethod(id) {
    const ok = await App.confirm('Hapus metode pembayaran toko ini?', 'Hapus Rekening Pembayaran', 'Hapus', 'Batal');
    if (!ok) return;
    try {
      const res = await App.api('api/vendor.php?action=delete_payment_method', 'POST', { id });
      App.toast(res.message, 'success');
      this.loadSettings();
    } catch (err) {
      App.toast(err.message, 'error');
    }
  },

  async renderReviewsTab() {
    const pane = document.getElementById('erp-pane-reviews');
    if (!pane) return;
    pane.innerHTML = '<div style="text-align:center; padding:32px; color:var(--color-muted);">Memuat ulasan toko...</div>';

    try {
      const res = await App.api('api/reviews.php?action=vendor_list');
      const sum = (res && res.summary) || { total: 0, avg_rating: 0, unreplied: 0 };
      const reviews = (res && Array.isArray(res.reviews)) ? res.reviews : [];

      pane.innerHTML = `
        <div class="kpi-grid" style="margin-bottom:24px;">
          <div class="kpi-card">
            <div class="kpi-label">Rating Rata-Rata Toko</div>
            <div class="kpi-value" style="color:var(--color-warning, #D97706);">${sum.avg_rating ? Number(sum.avg_rating).toFixed(1) + ' &#9733;' : 'Belum Ada'}</div>
          </div>
          <div class="kpi-card">
            <div class="kpi-label">Total Ulasan Masuk</div>
            <div class="kpi-value">${Number(sum.total || 0)}</div>
          </div>
          <div class="kpi-card">
            <div class="kpi-label">Perlu Dibalas</div>
            <div class="kpi-value" style="color:${Number(sum.unreplied || 0) > 0 ? 'var(--color-primary, #2563EB)' : 'var(--color-ink)'};">${Number(sum.unreplied || 0)}</div>
          </div>
        </div>

        <div class="card">
          <div class="card-header">
            <h3 class="card-title">Daftar Ulasan Pembeli</h3>
            <div style="font-size:12px; color:var(--color-muted);">Berikan balasan sopan dan informatif untuk membangun kepercayaan calon pembeli.</div>
          </div>
          <div class="card-body" style="display:flex; flex-direction:column; gap:14px;">
            ${reviews.length > 0 ? reviews.map(r => `
              <div style="padding:14px; border:1px solid var(--color-border); border-radius:12px; background:var(--color-paper);">
                <div style="display:flex; justify-content:space-between; align-items:flex-start; gap:10px; flex-wrap:wrap; margin-bottom:6px;">
                  <div>
                    <strong style="font-size:14px; color:var(--color-ink);">${App.escapeHtml(r.product_name)}</strong>
                    <div style="font-size:12px; color:var(--color-muted);">${App.escapeHtml(r.buyer_name || 'Pembeli')} ${r.order_number ? '&bull; #' + App.escapeHtml(r.order_number) : ''} &bull; ${App.formatDate(r.created_at)}</div>
                  </div>
                  <div style="display:flex; align-items:center; gap:6px;">
                    <span class="badge badge-warning">${Number(r.rating || 5)}/5 &#9733;</span>
                    ${r.moderation_status !== 'disetujui' ? '<span class="badge badge-danger">Disembunyikan Admin</span>' : ''}
                  </div>
                </div>
                <p style="margin:6px 0 10px; font-size:13.5px; color:var(--color-ink); line-height:1.5;">${App.escapeHtml(r.comment || '')}</p>
                ${r.vendor_reply ? `
                  <div class="review-vendor-reply" style="margin-bottom:10px;">
                    <div class="review-vendor-reply-head">Balasan Anda ${r.vendor_replied_at ? '&bull; ' + App.formatDate(r.vendor_replied_at) : ''}</div>
                    <div>${App.escapeHtml(r.vendor_reply)}</div>
                  </div>
                ` : ''}
                <form onsubmit="Vendor.submitReviewReply(event, ${r.id})" style="display:flex; gap:8px; flex-wrap:wrap; align-items:center;">
                  <input type="text" id="vrev-reply-${r.id}" class="form-control" minlength="3" maxlength="600" value="${App.escapeHtml(r.vendor_reply || '')}" placeholder="Tulis balasan toko (3-600 karakter)..." required style="flex:1; min-width:220px; font-size:13px;">
                  <button type="submit" id="vrev-reply-btn-${r.id}" class="btn btn-primary btn-sm">${r.vendor_reply ? 'Perbarui Balasan' : 'Kirim Balasan'}</button>
                </form>
              </div>
            `).join('') : `<div style="text-align:center; padding:28px; color:var(--color-muted);">Belum ada ulasan pembeli untuk produk toko Anda.</div>`}
          </div>
        </div>
      `;
    } catch (err) {
      pane.innerHTML = `<div style="color:var(--color-danger); padding:24px;">Gagal memuat ulasan toko: ${App.escapeHtml(err.message)}</div>`;
    }
  },

  async submitReviewReply(e, reviewId) {
    e.preventDefault();
    const inputEl = document.getElementById(`vrev-reply-${reviewId}`);
    const btnEl = document.getElementById(`vrev-reply-btn-${reviewId}`);
    const reply = inputEl ? inputEl.value.trim() : '';
    if (reply.length < 3 || reply.length > 600) {
      App.toast('Balasan ulasan harus 3 sampai 600 karakter.', 'warning');
      return;
    }
    if (btnEl) {
      btnEl.disabled = true;
      btnEl.textContent = 'Menyimpan...';
    }
    try {
      const res = await App.api('api/reviews.php?action=vendor_reply', 'POST', {
        review_id: reviewId,
        reply
      });
      App.toast((res && res.message) || 'Balasan ulasan tersimpan.', 'success');
      await this.renderReviewsTab();
    } catch (err) {
      App.toast(err.message, 'error');
      if (btnEl) {
        btnEl.disabled = false;
        btnEl.textContent = 'Kirim Balasan';
      }
    }
  }
};

window.Vendor = Vendor;
