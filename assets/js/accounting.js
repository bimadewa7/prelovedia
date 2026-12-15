/**
 * ME Accounting Core Script
 * Private Ledger, Live-Balanced Journals, COA, General Ledger,
 * Trial Balance, Financial Reports & CSV Export
 * Dial: ENERGY 1 / RHYTHM 2 / MOTION 1
 */

const Accounting = {
  activeTab: 'dashboard',
  accounts: [],
  journalLinesDraft: [],
  coaFilterType: 'all',
  journalSearchKeyword: '',
  _journalSearchTimer: null,
  _ledgerSearchTimer: null,
  periodMode: 'all', // 'all' | 'day' | 'month' | 'year' | 'custom'
  getLocalDateStr(d = new Date()) {
    return `${d.getFullYear()}-${String(d.getMonth() + 1).padStart(2, '0')}-${String(d.getDate()).padStart(2, '0')}`;
  },
  periodDay: ((d) => `${d.getFullYear()}-${String(d.getMonth() + 1).padStart(2, '0')}-${String(d.getDate()).padStart(2, '0')}`)(new Date()),
  periodMonth: ((d) => `${d.getFullYear()}-${String(d.getMonth() + 1).padStart(2, '0')}`)(new Date()),
  periodYear: String(new Date().getFullYear()),
  periodCustomStart: '',
  periodCustomEnd: '',
  ledgerDetailAccountId: null,
  inventorySubTab: 'stocks',
  inventorySearch: '',
  inventoryFilter: 'all',
  _erpInvStocks: [],
  _erpInvMoves: [],
  _erpInvAccountBalance: 0,

  getPeriodRange() {
    const mode = this.periodMode || 'all';
    if (mode === 'day' && this.periodDay) {
      return {
        startDate: this.periodDay,
        endDate: this.periodDay,
        label: `Harian: ${App.formatDate(this.periodDay)}`
      };
    }
    if (mode === 'month' && this.periodMonth) {
      const [yStr, mStr] = this.periodMonth.split('-');
      const y = parseInt(yStr, 10);
      const m = parseInt(mStr, 10);
      if (y && m) {
        const lastDay = new Date(y, m, 0).getDate();
        const startDate = `${yStr}-${mStr}-01`;
        const endDate = `${yStr}-${mStr}-${String(lastDay).padStart(2, '0')}`;
        const monthNames = ['Januari', 'Februari', 'Maret', 'April', 'Mei', 'Juni', 'Juli', 'Agustus', 'September', 'Oktober', 'November', 'Desember'];
        return {
          startDate,
          endDate,
          label: `Bulan: ${monthNames[m - 1] || mStr} ${yStr}`
        };
      }
    }
    if (mode === 'year' && this.periodYear) {
      return {
        startDate: `${this.periodYear}-01-01`,
        endDate: `${this.periodYear}-12-31`,
        label: `Tahun: ${this.periodYear}`
      };
    }
    if (mode === 'custom') {
      const s = this.periodCustomStart || '';
      const e = this.periodCustomEnd || '';
      return {
        startDate: s,
        endDate: e,
        label: (s && e) ? `${App.formatDate(s)} s/d ${App.formatDate(e)}` : (s ? `Mulai ${App.formatDate(s)}` : (e ? `Sampai ${App.formatDate(e)}` : 'Rentang Kustom'))
      };
    }
    return {
      startDate: '',
      endDate: '',
      label: 'Semua Periode (Kumulatif)'
    };
  },

  buildAccountingUrl(action, extra = {}) {
    const params = new URLSearchParams({ action });
    const { startDate, endDate } = this.getPeriodRange();
    if (startDate) params.append('start_date', startDate);
    if (endDate) params.append('end_date', endDate);
    Object.entries(extra).forEach(([k, v]) => {
      if (v !== undefined && v !== null && v !== '') params.append(k, String(v));
    });
    return `api/accounting.php?${params.toString()}`;
  },

  setPeriodMode(mode) {
    this.periodMode = mode || 'all';
    this.reloadActivePeriodView();
  },

  updatePeriodField(field, value) {
    this[field] = value;
    if (this.periodMode !== 'custom') {
      this.reloadActivePeriodView();
    }
  },

  reloadActivePeriodView() {
    switch (this.activeTab) {
      case 'dashboard':
        this.loadDashboard();
        break;
      case 'journal':
        this.loadJournals();
        break;
      case 'ledger':
        if (this.ledgerDetailAccountId && document.getElementById('ledger-detail-select')) {
          this.viewLedgerDetail(this.ledgerDetailAccountId);
        } else {
          this.loadLedger();
        }
        break;
      case 'trial_balance':
        this.loadTrialBalance();
        break;
      case 'reports':
        this.loadReports();
        break;
    }
  },

  renderPeriodBar() {
    const mode = this.periodMode || 'all';
    const { label } = this.getPeriodRange();
    const curYear = new Date().getFullYear();
    const years = [curYear + 1, curYear, curYear - 1, curYear - 2];

    let pickerHtml = '';
    if (mode === 'day') {
      pickerHtml = `<input type="date" class="form-control" style="width:auto; min-height:34px; font-size:12.5px;" value="${App.escapeHtml(this.periodDay)}" onchange="Accounting.updatePeriodField('periodDay', this.value)" aria-label="Pilih tanggal harian">`;
    } else if (mode === 'month') {
      pickerHtml = `<input type="month" class="form-control" style="width:auto; min-height:34px; font-size:12.5px;" value="${App.escapeHtml(this.periodMonth)}" onchange="Accounting.updatePeriodField('periodMonth', this.value)" aria-label="Pilih bulan">`;
    } else if (mode === 'year') {
      pickerHtml = `
        <select class="form-control" style="width:auto; min-height:34px; font-size:12.5px;" onchange="Accounting.updatePeriodField('periodYear', this.value)" aria-label="Pilih tahun">
          ${years.map(y => `<option value="${y}" ${String(this.periodYear) === String(y) ? 'selected' : ''}>Tahun ${y}</option>`).join('')}
        </select>
      `;
    } else if (mode === 'custom') {
      pickerHtml = `
        <div style="display:flex; align-items:center; gap:6px; flex-wrap:wrap;">
          <input type="date" class="form-control" style="width:auto; min-height:34px; font-size:12px;" value="${App.escapeHtml(this.periodCustomStart)}" onchange="Accounting.periodCustomStart = this.value" aria-label="Tanggal mulai">
          <span style="font-size:12px; color:var(--color-muted);">s/d</span>
          <input type="date" class="form-control" style="width:auto; min-height:34px; font-size:12px;" value="${App.escapeHtml(this.periodCustomEnd)}" onchange="Accounting.periodCustomEnd = this.value" aria-label="Tanggal akhir">
          <button type="button" class="btn btn-primary btn-sm" onclick="Accounting.reloadActivePeriodView()">Terapkan</button>
        </div>
      `;
    }

    return `
      <div class="card no-print" style="padding:10px 14px; display:flex; align-items:center; justify-content:space-between; gap:12px; flex-wrap:wrap; background:var(--color-muted-surface);">
        <div style="display:flex; align-items:center; gap:6px; flex-wrap:wrap;">
          <span style="font-size:12px; font-weight:700; color:var(--color-ink); margin-right:4px;">Periode:</span>
          <button type="button" class="toolbar-filter-btn ${mode === 'all' ? 'active' : ''}" onclick="Accounting.setPeriodMode('all')">Semua</button>
          <button type="button" class="toolbar-filter-btn ${mode === 'day' ? 'active' : ''}" onclick="Accounting.setPeriodMode('day')">Per Hari</button>
          <button type="button" class="toolbar-filter-btn ${mode === 'month' ? 'active' : ''}" onclick="Accounting.setPeriodMode('month')">Per Bulan</button>
          <button type="button" class="toolbar-filter-btn ${mode === 'year' ? 'active' : ''}" onclick="Accounting.setPeriodMode('year')">Per Tahun</button>
          <button type="button" class="toolbar-filter-btn ${mode === 'custom' ? 'active' : ''}" onclick="Accounting.setPeriodMode('custom')">Rentang</button>
          ${pickerHtml}
        </div>
        <span class="badge badge-forest" style="font-size:11.5px;">${App.escapeHtml(label)}</span>
      </div>
    `;
  },

  async init() {
    const gateEl = document.getElementById('erp-auth-gate');
    const contentEl = document.getElementById('erp-main-content');

    if (!App.currentUser || App.currentUser.role !== 'vendor') {
      window.location.href = 'login.html?returnTo=' + encodeURIComponent('erp.html');
      return;
    }

    if (gateEl) gateEl.style.display = 'none';
    if (contentEl) contentEl.style.display = 'flex';

    // Update sidebar user metadata
    const userEl = document.getElementById('erp-sidebar-user-name');
    const storeEl = document.getElementById('erp-sidebar-store-name');
    if (userEl) userEl.textContent = App.currentUser.name || 'Penjual Prelovedia';
    if (storeEl) storeEl.textContent = (App.currentUser.store_name ? App.currentUser.store_name + ' (Privat)' : 'Pembukuan Privat');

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

    await this.fetchAccounts();
    this.switchTab(this.activeTab);
    this.handleQuickOrderFromUrl();
    if (window.location.hash === '#open_modal_awal') {
      try { history.replaceState(null, '', window.location.pathname + window.location.search); } catch (e) {}
      this.openNewJournalModal();
      this.applyJournalPreset('capital');
    }
  },

  async handleQuickOrderFromUrl() {
    const params = new URLSearchParams(window.location.search);
    const refOrder = params.get('refOrder');
    if (refOrder) {
      if (window.history && window.history.replaceState) {
        window.history.replaceState(null, '', window.location.pathname);
      }
      this.journalSearchKeyword = refOrder;
      this.switchTab('journal');
      App.toast(`Menampilkan jurnal terkait pesanan #${refOrder}.`, 'info');
      return;
    }

    const quickOrder = params.get('quickOrder');
    if (!quickOrder) return;

    const total = parseFloat(params.get('total')) || 0;
    const comm = parseFloat(params.get('comm')) || 0;
    const net = parseFloat(params.get('net')) || Math.max(0, total - comm);

    if (window.history && window.history.replaceState) {
      window.history.replaceState(null, '', window.location.pathname);
    }

    try {
      const checkRes = await App.api(this.buildAccountingUrl('journal_entries'));
      const entries = checkRes.entries || [];
      this.journalsCache = entries;
      const normRef = quickOrder.replace(/^#+/, '').trim().toUpperCase();
      const existing = entries.find(e =>
        (e.order_reference_number || '').replace(/^#+/, '').trim().toUpperCase() === normRef
        && e.status === 'posted'
        && !/^Pembalikan|^Pengakuan HPP/i.test(e.description || '')
      );
      if (existing) {
        this.journalSearchKeyword = normRef;
        this.switchTab('journal');
        App.toast(`Pesanan #${normRef} sudah tercatat pada jurnal #${existing.entry_number}. Pencatatan ganda dicegah.`, 'warning');
        return;
      }
    } catch (err) {
      // Fallback: backend trigger will still block duplicates on submit
    }

    const cashId = this.findAccountId(['1102'], ['aset']) || this.findAccountId(['1101'], ['aset']);
    const commExpenseId = this.findAccountId(['6101'], ['beban']);
    const revId = this.findAccountId(['4101'], ['pendapatan']);

    const lines = [
      { account_id: cashId, debit: net > 0 ? net : total, credit: '' }
    ];
    if (comm > 0 && net > 0 && Math.abs((net + comm) - total) < 1) {
      lines.push({ account_id: commExpenseId, debit: comm, credit: '' });
    }
    lines.push({ account_id: revId, debit: '', credit: total > 0 ? total : '' });

    this.journalLinesDraft = lines;
    this._lastPresetDesc = '';

    document.querySelectorAll('.journal-preset-chip').forEach(btn => btn.classList.remove('active'));

    const dateEl = document.getElementById('jrn-date');
    const descEl = document.getElementById('jrn-desc');
    const refEl = document.getElementById('jrn-ref-order');
    if (dateEl) dateEl.value = new Date().toISOString().split('T')[0];
    if (descEl) descEl.value = `Penerimaan penjualan pesanan #${quickOrder}`;
    if (refEl) refEl.value = quickOrder;

    this.renderJournalLinesTable();
    App.showModal('modal-create-journal');
    App.toast(`Ayat jurnal untuk pesanan #${quickOrder} telah disiapkan otomatis.`, 'info');
  },

  findAccountId(codes = [], fallbackTypes = []) {
    const activeAccs = (this.accounts || []).filter(a => a.is_active);
    for (const code of codes) {
      const exact = activeAccs.find(a => a.code === code);
      if (exact) return exact.id;
      const prefix = activeAccs.find(a => a.code && a.code.startsWith(code));
      if (prefix) return prefix.id;
    }
    for (const t of fallbackTypes) {
      const byType = activeAccs.find(a => a.account_type === t);
      if (byType) return byType.id;
    }
    return activeAccs[0]?.id || '';
  },

  toggleDrawer() {
    const layout = document.getElementById('erp-main-content');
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
    const layout = document.getElementById('erp-main-content');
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

    document.querySelectorAll('.me-tab, .workbench-nav-link, .workbench-bottom-tab').forEach(btn => {
      btn.classList.toggle('active', btn.dataset.tab === tabName);
    });

    if (window.innerWidth <= 900 && window.scrollY > 120) {
      window.scrollTo({ top: 0, behavior: 'smooth' });
    }

    document.querySelectorAll('.me-tab-pane').forEach(pane => {
      pane.style.display = 'none';
      pane.classList.remove('pane-entering');
    });

    const targetPane = document.getElementById(`me-pane-${tabName}`);
    if (targetPane) {
      targetPane.style.display = 'block';
      void targetPane.offsetWidth;
      targetPane.classList.add('pane-entering');
    }

    const titleEl = document.getElementById('me-current-title');
    const titles = {
      'dashboard': 'Ringkasan Keuangan (Mini ERP)',
      'journal': 'Jurnal Transaksi (Manual ME)',
      'coa': 'Daftar Akun (Chart of Accounts)',
      'ledger': 'Buku Besar (General Ledger)',
      'inventory': 'Persediaan & Valuasi Stok (SAK EMKM)',
      'trial_balance': 'Neraca Saldo (Cek Keseimbangan)',
      'reports': 'Laporan Keuangan (Laba Rugi & Neraca)'
    };
    if (titleEl && titles[tabName]) {
      titleEl.textContent = titles[tabName];
    }

    switch (tabName) {
      case 'dashboard':
        this.loadDashboard();
        break;
      case 'coa':
        this.renderCOA();
        break;
      case 'journal':
        this.loadJournals();
        break;
      case 'ledger':
        this.loadLedger();
        break;
      case 'inventory':
        this.loadInventory();
        break;
      case 'trial_balance':
        this.loadTrialBalance();
        break;
      case 'reports':
        this.loadReports();
        break;
    }
  },

  async fetchAccounts() {
    try {
      const res = await App.api('api/accounting.php?action=accounts');
      this.accounts = res.accounts || [];
    } catch (err) {
      console.error('Fetch accounts error:', err);
    }
  },

  // -------------------------------------------------------------
  // 0. Dashboard Ringkasan Keuangan Toko (Mini ERP Overview)
  // -------------------------------------------------------------
  async loadDashboard() {
    const pane = document.getElementById('me-pane-dashboard');
    if (!pane) return;

    pane.innerHTML = '<div style="text-align:center; padding:32px; color:var(--color-muted);">Memuat ringkasan keuangan toko...</div>';

    try {
      const [plRes, bsRes, tbRes, jrnRes, stockRes] = await Promise.all([
        App.api(this.buildAccountingUrl('income_statement')),
        App.api(this.buildAccountingUrl('balance_sheet')),
        App.api(this.buildAccountingUrl('trial_balance')),
        App.api(this.buildAccountingUrl('journal_entries')),
        App.api('api/inventory.php?action=stocks').catch(() => ({ stocks: [] }))
      ]);

      const assets = bsRes.assets || [];
      const sumAssets = (prefix, kw) => assets
        .filter(a => String(a.code || '').startsWith(prefix) || (kw && (a.name || '').toLowerCase().includes(kw)))
        .reduce((s, a) => s + (parseFloat(a.amount) || 0), 0);

      const cashBalance = sumAssets('1101', 'kas');
      const receivableBalance = sumAssets('1102', 'piutang');
      const inventoryBalance = sumAssets('1103', 'persediaan');
      const stocks = stockRes.stocks || [];
      const totalUnits = stocks.reduce((s, item) => s + (parseInt(item.stock_quantity, 10) || 0), 0);

      const totalRevenue = parseFloat(plRes.total_revenue) || 0;
      const totalCogs = parseFloat(plRes.total_cogs) || (plRes.cogs || []).reduce((s, c) => s + (parseFloat(c.amount) || 0), 0);
      const totalExpense = parseFloat(plRes.total_expense) || 0;
      const grossProfit = (plRes.gross_profit !== undefined) ? (parseFloat(plRes.gross_profit) || 0) : (totalRevenue - totalCogs);
      const netIncome = parseFloat(plRes.net_income) || 0;

      const totalAssets = parseFloat(bsRes.total_assets) || 0;
      const totalLiabilities = parseFloat(bsRes.total_liabilities) || 0;
      const totalEquity = parseFloat(bsRes.total_equity) || 0;
      const totalLiabEquity = parseFloat(bsRes.total_liab_equity) || 0;

      const tbDiff = Math.abs((parseFloat(tbRes.grand_debit) || 0) - (parseFloat(tbRes.grand_credit) || 0));
      const bsDiff = Math.abs(totalAssets - totalLiabEquity);
      const isBalanced = Boolean(tbRes.is_balanced) && bsDiff < 1;

      const entries = (jrnRes.entries || []).slice();
      this.journalsCache = entries;
      const recentEntries = entries.slice(0, 5);
      const needsCapitalPrompt = totalAssets === 0 && entries.length === 0;

      const maxPerf = Math.max(1, totalRevenue, totalCogs, totalExpense, Math.abs(netIncome));
      const pct = (val) => Math.max(0, Math.min(100, Math.round((Math.abs(val) / maxPerf) * 100)));
      const netMargin = totalRevenue > 0 ? Math.round((netIncome / totalRevenue) * 100) : 0;
      const { label: periodLabel } = this.getPeriodRange();

      const trendData = window.ErpCharts
        ? ErpCharts.aggregateByTime(entries, (entry) => {
          let rev = 0;
          let exp = 0;
          (entry.lines || []).forEach((l) => {
            const c = String(l.code || '');
            const deb = parseFloat(l.debit) || 0;
            const crd = parseFloat(l.credit) || 0;
            if (c.startsWith('4')) rev += (crd - deb);
            else if (c.startsWith('5') || c.startsWith('6')) exp += (deb - crd);
          });
          return { a: Math.max(0, rev), b: Math.max(0, exp) };
        })
        : { modeLabel: 'Per Tanggal', buckets: [] };

      const otherAssets = assets
        .filter((a) => {
          const c = String(a.code || '');
          const n = (a.name || '').toLowerCase();
          return !c.startsWith('1101') && !c.startsWith('1102') && !c.startsWith('1103') && !n.includes('kas') && !n.includes('piutang') && !n.includes('persediaan');
        })
        .reduce((s, a) => s + Math.max(0, parseFloat(a.amount) || 0), 0);

      const assetSegments = [
        { label: 'Kas (1101)', amount: Math.max(0, cashBalance), color: '#2563EB' },
        { label: 'Persediaan Barang (1103)', amount: Math.max(0, inventoryBalance), color: '#EAB308' },
        { label: 'Piutang Usaha (1102)', amount: Math.max(0, receivableBalance), color: '#60A5FA' },
        { label: 'Aset Lainnya', amount: otherAssets, color: '#1E3A8A' }
      ];

      const chartsHtml = window.ErpCharts ? `
        <div class="erp-charts-grid">
          <div class="card">
            <div class="card-header" style="display:flex; justify-content:space-between; align-items:center; gap:8px;">
              <h3 class="card-title">Tren Pendapatan vs Pengeluaran</h3>
              <span class="badge badge-muted" style="font-size:11px;">${App.escapeHtml(trendData.modeLabel)}</span>
            </div>
            <div class="card-body">
              ${ErpCharts.renderGroupedBarChart({
                buckets: trendData.buckets,
                seriesA: { label: 'Pendapatan', color: '#2563EB' },
                seriesB: { label: 'HPP & Beban', color: '#EAB308' },
                emptyText: 'Belum ada transaksi pendapatan atau beban pada periode ini.'
              })}
            </div>
          </div>
          <div class="card">
            <div class="card-header" style="display:flex; justify-content:space-between; align-items:center; gap:8px;">
              <h3 class="card-title">Komposisi Aset Toko</h3>
              <span class="badge badge-muted" style="font-size:11px;">Neraca</span>
            </div>
            <div class="card-body">
              ${ErpCharts.renderDonutChart({
                centerLabel: 'TOTAL ASET',
                centerValue: `Rp ${ErpCharts.formatCompactRupiah(totalAssets)}`,
                segments: assetSegments,
                emptyText: 'Belum ada saldo aset tercatat.'
              })}
            </div>
          </div>
        </div>
      ` : '';

      pane.innerHTML = `
        <div class="erp-dash-header">
          <div>
            <h2 class="erp-dash-title">Ringkasan Keuangan Toko</h2>
            <div class="erp-dash-subtitle">Pantau kas usaha, persediaan, laba bersih, dan validitas neraca pada periode: <strong>${App.escapeHtml(periodLabel)}</strong>.</div>
          </div>
          <div class="erp-dash-actions no-print">
            <button type="button" class="btn btn-secondary btn-sm" onclick="Accounting.switchTab('reports')">Laporan Keuangan</button>
            <button type="button" class="btn btn-primary btn-sm" onclick="Accounting.openNewJournalModal()">+ Catat Transaksi</button>
          </div>
        </div>

        <div style="margin-bottom:var(--space-4);">
          ${this.renderPeriodBar()}
        </div>

        ${needsCapitalPrompt ? `
          <div class="erp-health-banner is-warn no-print">
            <div class="erp-health-meta">
              <div class="erp-health-title">
                <span class="badge badge-warning">Modal Awal Rp 0</span>
                <span>Pembukuan Awal Belum Terisi</span>
              </div>
              <div class="erp-health-desc">Catat saldo Kas atau Modal Pemilik (3101) agar posisi Kas &amp; Neraca toko langsung terbaca akurat sejak transaksi pertama.</div>
            </div>
            <button type="button" class="btn btn-primary btn-sm" onclick="Accounting.openNewJournalModal(); Accounting.applyJournalPreset('capital');">Isi Modal Awal &rarr;</button>
          </div>
        ` : ''}

        <div class="erp-health-banner ${isBalanced ? 'is-ok' : 'is-danger'}">
          <div class="erp-health-meta">
            <div class="erp-health-title">
              <span class="badge ${isBalanced ? 'badge-success' : 'badge-danger'}">${isBalanced ? 'Neraca Seimbang' : 'Perlu Cek Selisih'}</span>
              <span>${isBalanced ? 'Pembukuan Double-Entry Valid &amp; Seimbang' : 'Ditemukan Selisih Antara Debit &amp; Kredit'}</span>
            </div>
            <div class="erp-health-desc">
              ${isBalanced
                ? `Total Debit &amp; Kredit sama (${App.formatRupiah(tbRes.grand_debit || 0)}) per ${App.formatDate(tbRes.as_of_date || this.getLocalDateStr())}.`
                : `Selisih Neraca Saldo: ${App.formatRupiah(tbDiff)} &bull; Selisih Neraca: ${App.formatRupiah(bsDiff)}.`}
            </div>
          </div>
          <button type="button" class="btn btn-secondary btn-sm no-print" onclick="Accounting.switchTab('trial_balance')">Cek Neraca Saldo</button>
        </div>

        <div class="metric-strip" style="margin-bottom:var(--space-5);">
          <div class="metric-strip-card">
            <div class="metric-strip-label">Saldo Kas (1101)</div>
            <div class="metric-strip-val" style="color:var(--color-primary);">${App.formatRupiah(cashBalance)}</div>
            <div class="metric-strip-sub">${receivableBalance > 0 ? `Piutang (1102): ${App.formatRupiah(receivableBalance)}` : 'Kas tersedia di pembukuan'}</div>
          </div>
          <div class="metric-strip-card">
            <div class="metric-strip-label">Nilai Persediaan (1103)</div>
            <div class="metric-strip-val">${App.formatRupiah(inventoryBalance)}</div>
            <div class="metric-strip-sub">${totalUnits} unit stok fisik aktif</div>
          </div>
          <div class="metric-strip-card">
            <div class="metric-strip-label">Pendapatan Usaha</div>
            <div class="metric-strip-val">${App.formatRupiah(totalRevenue)}</div>
            <div class="metric-strip-sub">Laba Kotor: ${App.formatRupiah(grossProfit)}</div>
          </div>
          <div class="metric-strip-card">
            <div class="metric-strip-label">Laba Bersih</div>
            <div class="metric-strip-val" style="color:${netIncome >= 0 ? 'var(--color-forest)' : 'var(--color-danger)'};">${App.formatRupiah(netIncome)}</div>
            <div class="metric-strip-sub">${totalRevenue > 0 ? `Margin bersih ${netMargin}%` : 'Belum ada penjualan periode ini'}</div>
          </div>
        </div>

        ${chartsHtml}

        <div class="erp-dash-grid">
          <div class="card">
            <div class="card-header" style="display:flex; justify-content:space-between; align-items:center; gap:8px;">
              <h3 class="card-title">Komposisi Kinerja &amp; Posisi Neraca</h3>
              <span class="badge badge-muted" style="font-size:11px;">SAK EMKM</span>
            </div>
            <div class="card-body">
              <div class="erp-bar-list">
                <div class="erp-bar-item">
                  <div class="erp-bar-head">
                    <span>Pendapatan Usaha</span>
                    <strong style="color:var(--color-primary);">${App.formatRupiah(totalRevenue)}</strong>
                  </div>
                  <div class="erp-bar-track"><div class="erp-bar-fill is-primary" style="width:${pct(totalRevenue)}%;"></div></div>
                </div>
                <div class="erp-bar-item">
                  <div class="erp-bar-head">
                    <span>Harga Pokok Penjualan (HPP)</span>
                    <strong>${App.formatRupiah(totalCogs)}</strong>
                  </div>
                  <div class="erp-bar-track"><div class="erp-bar-fill is-warning" style="width:${pct(totalCogs)}%;"></div></div>
                </div>
                <div class="erp-bar-item">
                  <div class="erp-bar-head">
                    <span>Beban Operasional &amp; Komisi</span>
                    <strong style="color:var(--color-danger);">${App.formatRupiah(totalExpense)}</strong>
                  </div>
                  <div class="erp-bar-track"><div class="erp-bar-fill is-danger" style="width:${pct(totalExpense)}%;"></div></div>
                </div>
                <div class="erp-bar-item">
                  <div class="erp-bar-head">
                    <span>Laba Bersih Periode Berjalan</span>
                    <strong style="color:${netIncome >= 0 ? 'var(--color-forest)' : 'var(--color-danger)'};">${App.formatRupiah(netIncome)}</strong>
                  </div>
                  <div class="erp-bar-track"><div class="erp-bar-fill ${netIncome >= 0 ? 'is-forest' : 'is-danger'}" style="width:${pct(netIncome)}%;"></div></div>
                </div>
              </div>

              <div class="erp-mini-summary">
                <div class="erp-mini-summary-item">
                  <div class="erp-mini-summary-label">Total Aset</div>
                  <div class="erp-mini-summary-val">${App.formatRupiah(totalAssets)}</div>
                </div>
                <div class="erp-mini-summary-item">
                  <div class="erp-mini-summary-label">Total Liabilitas</div>
                  <div class="erp-mini-summary-val">${App.formatRupiah(totalLiabilities)}</div>
                </div>
                <div class="erp-mini-summary-item">
                  <div class="erp-mini-summary-label">Total Ekuitas</div>
                  <div class="erp-mini-summary-val">${App.formatRupiah(totalEquity)}</div>
                </div>
              </div>

              <div class="erp-quick-links no-print">
                <button type="button" class="btn btn-secondary btn-sm" onclick="Accounting.switchTab('coa')">Daftar Akun (COA)</button>
                <button type="button" class="btn btn-secondary btn-sm" onclick="Accounting.switchTab('ledger')">Buku Besar</button>
                <button type="button" class="btn btn-secondary btn-sm" onclick="Accounting.switchTab('inventory')">Persediaan</button>
                <button type="button" class="btn btn-secondary btn-sm" onclick="Accounting.switchTab('trial_balance')">Neraca Saldo</button>
              </div>
            </div>
          </div>

          <div class="card">
            <div class="card-header" style="display:flex; justify-content:space-between; align-items:center; gap:8px;">
              <h3 class="card-title">5 Jurnal Terbaru</h3>
              <button type="button" class="btn btn-secondary btn-sm no-print" onclick="Accounting.switchTab('journal')">Lihat Semua &rarr;</button>
            </div>
            <div class="card-body" style="padding:0;">
              ${recentEntries.length === 0 ? `
                <div style="padding:28px 20px; text-align:center;">
                  <div style="font-size:13.5px; font-weight:600; color:var(--color-ink); margin-bottom:4px;">Belum ada entri jurnal pada periode ini</div>
                  <div style="font-size:12.5px; color:var(--color-muted); margin-bottom:14px;">Mulai catat modal awal, pembelian stok, atau beban toko secara double-entry.</div>
                  <button type="button" class="btn btn-primary btn-sm" onclick="Accounting.openNewJournalModal()">+ Catat Transaksi Pertama</button>
                </div>
              ` : `
                <div class="erp-recent-list">
                  ${recentEntries.map(j => {
                    const entryAmt = parseFloat(j.total_amount) || (j.lines || []).reduce((s, l) => s + (parseFloat(l.debit) || 0), 0);
                    return `
                      <div class="erp-recent-item">
                        <div class="erp-recent-meta">
                          <div class="erp-recent-num">
                            <span>${App.escapeHtml(j.entry_number || '-')}</span>
                            <span class="erp-recent-date">${App.formatDate(j.entry_date)}</span>
                            ${j.order_reference_number ? `<span class="badge badge-muted" style="font-size:10.5px;">#${App.escapeHtml(j.order_reference_number)}</span>` : ''}
                          </div>
                          <div class="erp-recent-desc">${App.escapeHtml(j.description || '-')}</div>
                        </div>
                        <div class="erp-recent-amount">${App.formatRupiah(entryAmt)}</div>
                      </div>
                    `;
                  }).join('')}
                </div>
              `}
            </div>
          </div>
        </div>
      `;
    } catch (err) {
      pane.innerHTML = `<div style="color:var(--color-danger); padding:24px;">Gagal memuat ringkasan keuangan: ${App.escapeHtml(err.message)}</div>`;
    }
  },

  // -------------------------------------------------------------
  // 1. Chart of Accounts (COA / Daftar Akun)
  // -------------------------------------------------------------
  async renderCOA() {
    const pane = document.getElementById('me-pane-coa');
    if (!pane) return;

    await this.fetchAccounts();

    const typeLabels = {
      'aset': 'Aset (Harta / Kas / Bank)',
      'liabilitas': 'Liabilitas (Hutang)',
      'ekuitas': 'Ekuitas (Modal Pemilik)',
      'pendapatan': 'Pendapatan (Penjualan)',
      'hpp': 'Harga Pokok Penjualan (HPP)',
      'beban': 'Beban (Biaya Operasional)'
    };

    const typeBadgeClasses = {
      'aset': 'badge-coa-aset',
      'kewajiban': 'badge-coa-liabilitas',
      'liabilitas': 'badge-coa-liabilitas',
      'ekuitas': 'badge-coa-ekuitas',
      'pendapatan': 'badge-coa-pendapatan',
      'hpp': 'badge-coa-beban',
      'beban': 'badge-coa-beban'
    };

    const filtered = this.accounts.filter(a => {
      if (this.coaFilterType === 'all') return true;
      return a.account_type === this.coaFilterType;
    });

    pane.innerHTML = `
      <div style="display:flex; justify-content:space-between; align-items:center; margin-bottom:var(--space-4); flex-wrap:wrap; gap:var(--space-3);">
        <div>
          <h2 style="font-size:20px; font-weight:700; color:var(--color-ink); margin:0;">Daftar Akun (Chart of Accounts)</h2>
          <div style="font-size:13px; color:var(--color-muted);">Struktur kode dan klasifikasi akun standar pembukuan SAK EMKM toko Anda.</div>
        </div>
        <button type="button" class="btn btn-primary" onclick="Accounting.openAddAccountModal()">
          + Tambah Akun Baru
        </button>
      </div>

      <!-- Filter Classification Toolbar -->
      <div class="toolbar-bar">
        <div class="toolbar-filters">
          <button type="button" class="toolbar-filter-btn ${this.coaFilterType === 'all' ? 'active' : ''}" onclick="Accounting.coaFilterType = 'all'; Accounting.renderCOA();">
            Semua (${this.accounts.length})
          </button>
          <button type="button" class="toolbar-filter-btn ${this.coaFilterType === 'aset' ? 'active' : ''}" onclick="Accounting.coaFilterType = 'aset'; Accounting.renderCOA();">
            Aset
          </button>
          <button type="button" class="toolbar-filter-btn ${this.coaFilterType === 'liabilitas' ? 'active' : ''}" onclick="Accounting.coaFilterType = 'liabilitas'; Accounting.renderCOA();">
            Liabilitas
          </button>
          <button type="button" class="toolbar-filter-btn ${this.coaFilterType === 'ekuitas' ? 'active' : ''}" onclick="Accounting.coaFilterType = 'ekuitas'; Accounting.renderCOA();">
            Ekuitas
          </button>
          <button type="button" class="toolbar-filter-btn ${this.coaFilterType === 'pendapatan' ? 'active' : ''}" onclick="Accounting.coaFilterType = 'pendapatan'; Accounting.renderCOA();">
            Pendapatan
          </button>
          <button type="button" class="toolbar-filter-btn ${this.coaFilterType === 'hpp' ? 'active' : ''}" onclick="Accounting.coaFilterType = 'hpp'; Accounting.renderCOA();">
            HPP
          </button>
          <button type="button" class="toolbar-filter-btn ${this.coaFilterType === 'beban' ? 'active' : ''}" onclick="Accounting.coaFilterType = 'beban'; Accounting.renderCOA();">
            Beban
          </button>
        </div>
        <div style="font-size:12px; color:var(--color-muted);">
          Menampilkan <strong>${filtered.length}</strong> akun
        </div>
      </div>

      <!-- Desktop Table View -->
      <div class="desktop-table-view card">
        <table class="table" style="margin:0;">
          <thead>
            <tr>
              <th style="width:130px;">Kode Akun</th>
              <th>Nama Akun</th>
              <th>Klasifikasi Akun</th>
              <th class="number-cell">Frekuensi Transaksi</th>
              <th>Status</th>
              <th style="text-align:right;">Aksi</th>
            </tr>
          </thead>
          <tbody>
            ${filtered.map(a => `
              <tr>
                <td><strong style="font-family:monospace; font-size:14px;">${App.escapeHtml(a.code)}</strong></td>
                <td><strong style="color:var(--color-ink);">${App.escapeHtml(a.name)}</strong></td>
                <td><span class="badge ${typeBadgeClasses[a.account_type] || 'badge-muted'}">${App.escapeHtml(typeLabels[a.account_type] || a.account_type)}</span></td>
                <td class="number-cell">${a.transaction_count} mutasi</td>
                <td>
                  <span class="badge ${a.is_active ? 'badge-success' : 'badge-danger'}">
                    ${a.is_active ? 'Aktif' : 'Nonaktif'}
                  </span>
                </td>
                <td style="text-align:right;">
                  ${['1101', '1102', '1103', '3101', '4101', '5101', '6101'].includes(String(a.code)) ? `
                    <span class="badge badge-muted" title="Akun inti pembukuan otomatis tidak dapat dinonaktifkan">Akun Inti</span>
                  ` : `
                    <button type="button" class="btn btn-secondary btn-sm" onclick="Accounting.toggleAccountStatus(${a.id})">
                      ${a.is_active ? 'Nonaktifkan' : 'Aktifkan'}
                    </button>
                  `}
                </td>
              </tr>
            `).join('')}
          </tbody>
        </table>
      </div>

      <!-- Mobile Cards View -->
      <div class="mobile-cards-view">
        ${filtered.map(a => `
          <div class="mobile-data-card">
            <div class="mobile-data-card-header">
              <div>
                <div class="mobile-data-card-title">${App.escapeHtml(a.name)}</div>
                <div class="mobile-data-card-meta"><code style="font-weight:700;">${App.escapeHtml(a.code)}</code> • <span class="badge ${typeBadgeClasses[a.account_type] || 'badge-muted'}" style="font-size:11px; padding:2px 7px;">${App.escapeHtml(typeLabels[a.account_type] || a.account_type)}</span></div>
              </div>
              <span class="badge ${a.is_active ? 'badge-success' : 'badge-danger'}">${a.is_active ? 'Aktif' : 'Nonaktif'}</span>
            </div>
            <div class="mobile-data-card-body">
              <div class="mobile-data-card-row">
                <span>Total Mutasi:</span>
                <span>${a.transaction_count} transaksi</span>
              </div>
            </div>
            <div class="mobile-data-card-actions">
              ${['1101', '1102', '1103', '3101', '4101', '5101', '6101'].includes(String(a.code)) ? `
                <span class="badge badge-muted">Akun Inti (Terkunci)</span>
              ` : `
                <button type="button" class="btn btn-secondary btn-sm" onclick="Accounting.toggleAccountStatus(${a.id})">
                  ${a.is_active ? 'Nonaktifkan Akun' : 'Aktifkan Akun'}
                </button>
              `}
            </div>
          </div>
        `).join('')}
      </div>
    `;
  },

  openAddAccountModal() {
    App.showModal('modal-add-account');
  },

  async submitNewAccount(e) {
    e.preventDefault();
    const code = document.getElementById('acc-code').value.trim();
    const name = document.getElementById('acc-name').value.trim();
    const type = document.getElementById('acc-type').value;

    try {
      const res = await App.api('api/accounting.php?action=save_account', 'POST', {
        code,
        name,
        account_type: type
      });
      App.toast(res.message, 'success');
      App.closeModal('modal-add-account');
      this.renderCOA();
    } catch (err) {
      App.toast(err.message, 'error');
    }
  },

  async toggleAccountStatus(id) {
    try {
      const res = await App.api('api/accounting.php?action=toggle_account_status', 'POST', { id });
      App.toast(res.message, 'success');
      this.renderCOA();
    } catch (err) {
      App.toast(err.message, 'error');
    }
  },

  // -------------------------------------------------------------
  // 2. Journal Entries (Catat Transaksi / Jurnal Manual)
  // -------------------------------------------------------------
  async loadJournals() {
    const pane = document.getElementById('me-pane-journal');
    if (!pane) return;

    try {
      const [res, plRes, bsRes] = await Promise.all([
        App.api(this.buildAccountingUrl('journal_entries')),
        App.api(this.buildAccountingUrl('income_statement')),
        App.api(this.buildAccountingUrl('balance_sheet'))
      ]);
      this.journalsCache = res.entries || [];

      let listWrap = document.getElementById('journal-table-wrap');
      if (!listWrap) {
        pane.innerHTML = `
          <div style="display:flex; justify-content:space-between; align-items:center; margin-bottom:var(--space-4); flex-wrap:wrap; gap:var(--space-3);">
            <div>
              <h2 style="font-size:20px; font-weight:700; color:var(--color-ink); margin:0;">Jurnal Transaksi (ME)</h2>
              <div style="font-size:13px; color:var(--color-muted);">Buku catatan harian berimbang seketika (Debit = Kredit) untuk mencatat penjualan dan biaya usaha.</div>
            </div>
            <button type="button" class="btn btn-primary" onclick="Accounting.openNewJournalModal()">
              + Catat Transaksi Baru
            </button>
          </div>

          <!-- Period Filter Bar -->
          <div id="journal-period-bar" style="margin-bottom:var(--space-4);"></div>

          <div id="journal-empty-capital-banner" style="display:none;"></div>

          <!-- Ringkasan Kas & Performa Cepat UMKM -->
          <div id="journal-kpi-strip" class="metric-strip" style="margin-bottom:var(--space-4);"></div>

          <!-- Filter Search Toolbar -->
          <div class="toolbar-bar">
            <div class="toolbar-filters">
              <input type="text" id="journal-search-input" class="form-control toolbar-search-input" placeholder="Cari nomor bukti, keterangan, atau kode order..." value="${App.escapeHtml(this.journalSearchKeyword)}" oninput="Accounting.handleJournalSearch(this.value)">
            </div>
            <div id="journal-total-count" style="font-size:12px; color:var(--color-muted);"></div>
          </div>

          <div id="journal-table-wrap"></div>
        `;
      }

      const periodBarEl = document.getElementById('journal-period-bar');
      if (periodBarEl) periodBarEl.innerHTML = this.renderPeriodBar();

      const emptyCapBanner = document.getElementById('journal-empty-capital-banner');
      if (emptyCapBanner) {
        const { startDate, endDate } = this.getPeriodRange();
        const isFilteredPeriod = Boolean(startDate || endDate);
        if (this.journalsCache.length === 0 && !isFilteredPeriod) {
          emptyCapBanner.style.display = 'flex';
          emptyCapBanner.style.cssText = 'display:flex; align-items:center; justify-content:space-between; gap:12px; flex-wrap:wrap; padding:14px 16px; border-radius:12px; background:var(--color-warning-bg); border:1px solid rgba(245, 158, 11, 0.45); margin-bottom:var(--space-4);';
          emptyCapBanner.innerHTML = `
            <div style="font-size:13px; color:var(--color-ink); line-height:1.5;">
              <strong style="color:var(--color-warning);">Pembukuan Toko Masih Kosong:</strong> Catat <strong>Modal Kerja Awal</strong> (Kas / Modal Pemilik) agar posisi Neraca dan saldo Kas operasional toko Anda akurat sejak transaksi pertama.
            </div>
            <button type="button" class="btn btn-primary btn-sm" style="white-space:nowrap;" onclick="Accounting.openNewJournalModal(); Accounting.applyJournalPreset('capital');">+ Isi Modal Kerja Awal</button>
          `;
        } else if (this.journalsCache.length === 0 && isFilteredPeriod) {
          emptyCapBanner.style.display = 'flex';
          emptyCapBanner.style.cssText = 'display:flex; align-items:center; justify-content:space-between; gap:12px; flex-wrap:wrap; padding:12px 16px; border-radius:12px; background:var(--color-muted-surface, #F8FAFC); border:1px solid var(--color-border); margin-bottom:var(--space-4);';
          emptyCapBanner.innerHTML = `
            <div style="font-size:13px; color:var(--color-muted); line-height:1.5;">
              Belum ada transaksi jurnal pada periode ini. Ubah filter ke <strong>Semua Periode</strong> jika ingin melihat seluruh riwayat pembukuan toko.
            </div>
          `;
        } else {
          emptyCapBanner.style.display = 'none';
          emptyCapBanner.innerHTML = '';
        }
      }

      const kpiStrip = document.getElementById('journal-kpi-strip');
      if (kpiStrip && plRes && bsRes) {
        const cashAssets = (bsRes.assets || []).filter(a => String(a.code || '').startsWith('1101'));
        const cashBalance = cashAssets.length > 0
          ? cashAssets.reduce((sum, a) => sum + (parseFloat(a.amount) || 0), 0)
          : (parseFloat(bsRes.total_assets) || 0);
        const totalRevenue = parseFloat(plRes.total_revenue) || 0;
        const totalCogs = (plRes.cogs || []).reduce((sum, c) => sum + (parseFloat(c.amount) || 0), 0);
        const totalOutflow = totalCogs + (parseFloat(plRes.total_expense) || 0);
        const netIncome = parseFloat(plRes.net_income) || 0;

        kpiStrip.innerHTML = `
          <div class="metric-strip-card">
            <div class="metric-strip-label">Saldo Kas &amp; Bank</div>
            <div class="metric-strip-val" style="color:var(--color-forest);">${App.formatRupiah(cashBalance)}</div>
            <div class="metric-strip-sub">posisi kas operasional aktif</div>
          </div>
          <div class="metric-strip-card">
            <div class="metric-strip-label">Total Pendapatan</div>
            <div class="metric-strip-val">${App.formatRupiah(totalRevenue)}</div>
            <div class="metric-strip-sub">penjualan tercatat di jurnal</div>
          </div>
          <div class="metric-strip-card">
            <div class="metric-strip-label">Beban &amp; HPP</div>
            <div class="metric-strip-val" style="color:var(--color-clay);">${App.formatRupiah(totalOutflow)}</div>
            <div class="metric-strip-sub">biaya operasional, komisi &amp; HPP</div>
          </div>
          <div class="metric-strip-card">
            <div class="metric-strip-label">Laba Bersih Usaha</div>
            <div class="metric-strip-val" style="color:${netIncome >= 0 ? 'var(--color-success)' : 'var(--color-danger)'};">${App.formatRupiah(netIncome)}</div>
            <div class="metric-strip-sub">selisih pendapatan dikurangi beban</div>
          </div>
        `;
      }

      this.renderJournalsTableOnly();

    } catch (err) {
      pane.innerHTML = `<div style="color:var(--color-danger); padding:24px;">Gagal memuat jurnal: ${App.escapeHtml(err.message)}</div>`;
    }
  },

    handleJournalSearch(val) {
    this.journalSearchKeyword = val;
    if (this._journalSearchTimer) clearTimeout(this._journalSearchTimer);
    this._journalSearchTimer = setTimeout(() => {
      this.renderJournalsTableOnly();
    }, 200);
  },

  renderJournalsTableOnly() {
    const wrap = document.getElementById('journal-table-wrap');
    if (!wrap) return;

    const entries = this.journalsCache || [];
    const filtered = entries.filter(e => {
      if (!this.journalSearchKeyword) return true;
      const kw = this.journalSearchKeyword.toLowerCase();
      return e.entry_number.toLowerCase().includes(kw) ||
        e.description.toLowerCase().includes(kw) ||
        (e.order_reference_number && e.order_reference_number.toLowerCase().includes(kw));
    });

    const countEl = document.getElementById('journal-total-count');
    if (countEl) {
      countEl.innerHTML = `Total <strong>${filtered.length}</strong> transaksi jurnal tercatat`;
    }

    if (filtered.length === 0) {
      wrap.innerHTML = `
        <div class="empty-state card">
          <div style="width:48px; height:48px; margin:0 auto 10px; background:var(--color-paper); border-radius:50%; display:flex; align-items:center; justify-content:center; color:var(--color-muted);">
            <svg viewBox="0 0 24 24" width="24" height="24" fill="none" stroke="currentColor" stroke-width="2" stroke-linecap="round" stroke-linejoin="round" aria-hidden="true"><path d="M12 20h9"></path><path d="M16.5 3.5a2.121 2.121 0 0 1 3 3L7 19l-4 1 1-4L16.5 3.5z"></path></svg>
          </div>
          <h3 class="empty-state-title">Belum Ada Transaksi yang Dicatat</h3>
          <p class="empty-state-desc">
            ${this.journalsCache && this.journalsCache.length > 0 
              ? 'Tidak ditemukan jurnal yang cocok dengan kata kunci pencarian.' 
              : 'Belum ada transaksi yang dicatat. Catat transaksi pertama untuk mulai membentuk laporan keuangan.'}
          </p>
          ${this.journalsCache && this.journalsCache.length > 0 ? `
            <button type="button" class="btn btn-secondary" onclick="Accounting.journalSearchKeyword=''; const si=document.getElementById('journal-search-input'); if(si) si.value=''; Accounting.renderJournalsTableOnly();">Reset Pencarian</button>
          ` : `
            <button type="button" class="btn btn-primary" onclick="Accounting.openNewJournalModal()">
              Catat Transaksi Pertama &rarr;
            </button>
          `}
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
              <th style="width:140px;">No. Bukti / Tanggal</th>
              <th>Keterangan Transaksi</th>
              <th>Ref. Pesanan</th>
              <th class="number-cell">Total Debit</th>
              <th class="number-cell">Total Kredit</th>
              <th style="width:100px; text-align:center;">Status</th>
            </tr>
          </thead>
          <tbody>
            ${filtered.map(e => `
              <tr style="background:var(--color-muted-surface); font-weight:600; border-top:1px solid var(--color-border);">
                <td>
                  <strong style="color:var(--color-ink); font-family:monospace;">${App.escapeHtml(e.entry_number)}</strong>
                  <div style="font-size:11px; color:var(--color-muted); font-weight:normal;">${App.formatDate(e.entry_date)}</div>
                </td>
                <td>
                  <strong style="color:var(--color-ink);">${App.escapeHtml(e.description)}</strong>
                </td>
                <td>
                  ${e.order_reference_number ? `<span class="badge badge-muted" style="font-size:11px;">#${App.escapeHtml(e.order_reference_number)}</span>` : '<span style="color:var(--color-muted);">-</span>'}
                </td>
                <td class="number-cell">${App.formatRupiah(e.total_amount)}</td>
                <td class="number-cell">${App.formatRupiah(e.total_amount)}</td>
                <td style="text-align:center;"><span class="badge badge-success">Posted</span></td>
              </tr>
              ${(e.lines || []).map(line => `
                <tr style="font-size:12px; color:var(--color-muted);">
                  <td style="padding-left:28px; font-family:monospace; color:var(--color-muted);">${App.escapeHtml(line.code)}</td>
                  <td>${App.escapeHtml(line.account_name)}</td>
                  <td></td>
                  <td class="number-cell">${line.debit > 0 ? App.formatRupiah(line.debit) : '-'}</td>
                  <td class="number-cell">${line.credit > 0 ? App.formatRupiah(line.credit) : '-'}</td>
                  <td></td>
                </tr>
              `).join('')}
            `).join('')}
          </tbody>
        </table>
      </div>

      <!-- Mobile Cards View with Accordion Disclosure for Accounts -->
      <div class="mobile-cards-view">
        ${filtered.map(e => `
          <details class="journal-disclosure">
            <summary class="journal-disclosure-header">
              <div>
                <div style="font-weight:700; color:var(--color-ink);">${App.escapeHtml(e.description)}</div>
                <div style="font-size:11px; color:var(--color-muted); margin-top:2px;">
                  <code style="font-weight:700;">${App.escapeHtml(e.entry_number)}</code> • ${App.formatDate(e.entry_date)}
                </div>
              </div>
              <div style="text-align:right;">
                <div style="font-weight:700; color:var(--color-forest);">${App.formatRupiah(e.total_amount)}</div>
                <span class="badge badge-success" style="font-size:10px;">Posted</span>
              </div>
            </summary>
            <div class="journal-disclosure-body">
              ${e.order_reference_number ? `
                <div style="margin-bottom:8px; font-size:11px; color:var(--color-muted);">
                  Referensi Order: <strong>#${App.escapeHtml(e.order_reference_number)}</strong>
                </div>
              ` : ''}
              <table style="width:100%; border-collapse:collapse; font-size:12px;">
                <thead>
                  <tr style="border-bottom:1px solid var(--color-border); color:var(--color-muted); font-size:11px;">
                    <th style="text-align:left; padding:4px 0;">Akun</th>
                    <th style="text-align:right; padding:4px 0;">Debit</th>
                    <th style="text-align:right; padding:4px 0;">Kredit</th>
                  </tr>
                </thead>
                <tbody>
                  ${(e.lines || []).map(line => `
                    <tr style="border-bottom:1px dashed var(--color-border);">
                      <td style="padding:4px 0;">
                        <code>${App.escapeHtml(line.code)}</code> ${App.escapeHtml(line.account_name)}
                      </td>
                      <td style="text-align:right; padding:4px 0; font-variant-numeric:tabular-nums;">
                        ${line.debit > 0 ? App.formatRupiah(line.debit) : '-'}
                      </td>
                      <td style="text-align:right; padding:4px 0; font-variant-numeric:tabular-nums;">
                        ${line.credit > 0 ? App.formatRupiah(line.credit) : '-'}
                      </td>
                    </tr>
                  `).join('')}
                </tbody>
              </table>
            </div>
          </details>
        `).join('')}
      </div>
    `;
  },

  openNewJournalModal() {
    const cashId = this.findAccountId(['1102'], ['aset']) || this.findAccountId(['1101'], ['aset']);
    const revId = this.findAccountId(['4101'], ['pendapatan']);

    this.journalLinesDraft = [
      { account_id: cashId || this.accounts[0]?.id || '', debit: '', credit: '' },
      { account_id: revId || this.accounts[1]?.id || '', debit: '', credit: '' }
    ];
    this._lastPresetDesc = '';

    document.querySelectorAll('.journal-preset-chip').forEach(btn => btn.classList.remove('active'));

    document.getElementById('jrn-date').value = new Date().toISOString().split('T')[0];
    document.getElementById('jrn-desc').value = '';
    document.getElementById('jrn-ref-order').value = '';

    this.renderJournalLinesTable();
    App.showModal('modal-create-journal');
  },

  applyJournalPreset(presetKey) {
    const presets = {
      sale: {
        debitId: this.findAccountId(['1101'], ['aset']),
        creditId: this.findAccountId(['4101'], ['pendapatan']),
        desc: 'Penerimaan penjualan barang preloved'
      },
      hpp: {
        debitId: this.findAccountId(['5101'], ['hpp']),
        creditId: this.findAccountId(['1103'], ['aset']),
        desc: 'Pengakuan HPP penjualan barang preloved'
      },
      shipping: {
        debitId: this.findAccountId(['6102'], ['beban']),
        creditId: this.findAccountId(['1101'], ['aset']),
        desc: 'Biaya kemasan paket dan pengiriman ekspedisi'
      },
      inventory: {
        debitId: this.findAccountId(['1103'], ['aset']),
        creditId: this.findAccountId(['1101'], ['aset']),
        desc: 'Pembelian stok barang dagang preloved'
      },
      utility: {
        debitId: this.findAccountId(['6103'], ['beban']),
        creditId: this.findAccountId(['1101'], ['aset']),
        desc: 'Pembayaran listrik dan kuota internet operasional toko'
      },
      capital: {
        debitId: this.findAccountId(['1101'], ['aset']),
        creditId: this.findAccountId(['3101'], ['ekuitas']),
        desc: 'Setoran modal kerja pemilik toko'
      }
    };

    const chosen = presets[presetKey];
    if (!chosen) return;

    document.querySelectorAll('.journal-preset-chip').forEach(btn => {
      btn.classList.toggle('active', btn.dataset.preset === presetKey);
    });

    const existingNominal = parseFloat(this.journalLinesDraft[0]?.debit || this.journalLinesDraft[0]?.credit) || '';
    this.journalLinesDraft = [
      { account_id: chosen.debitId, debit: existingNominal, credit: '' },
      { account_id: chosen.creditId, debit: '', credit: existingNominal }
    ];

    const descEl = document.getElementById('jrn-desc');
    if (descEl && (!descEl.value.trim() || descEl.value === this._lastPresetDesc)) {
      descEl.value = chosen.desc;
      this._lastPresetDesc = chosen.desc;
    }

    this.renderJournalLinesTable();
    const firstDebitInput = document.querySelector('#journal-lines-tbody tr input[type="number"]');
    if (firstDebitInput) firstDebitInput.focus();
  },

  addJournalLine() {
    this.journalLinesDraft.push({
      account_id: this.accounts[0]?.id || '',
      debit: '',
      credit: ''
    });
    this.renderJournalLinesTable();
  },

  removeJournalLine(idx) {
    if (this.journalLinesDraft.length <= 2) {
      App.toast('Jurnal minimal harus memiliki 2 baris akun (Debit dan Kredit).', 'warning');
      return;
    }
    this.journalLinesDraft.splice(idx, 1);
    this.renderJournalLinesTable();
  },

  renderJournalLinesTable() {
    const tbody = document.getElementById('journal-lines-tbody');
    if (!tbody) return;

    tbody.innerHTML = this.journalLinesDraft.map((l, idx) => `
      <tr>
        <td data-label="Akun">
          <select class="form-control" style="font-size:13px; min-height:38px;" onchange="Accounting.updateJournalLineAccount(${idx}, this.value)" required>
            ${this.accounts.filter(a => a.is_active).map(a => `
              <option value="${a.id}" ${l.account_id == a.id ? 'selected' : ''}>
                ${App.escapeHtml(a.code)} : ${App.escapeHtml(a.name)} (${a.account_type})
              </option>
            `).join('')}
          </select>
        </td>
        <td data-label="Debit (Rp)">
          <input type="number" class="form-control" style="font-size:13px; text-align:right; min-height:38px;" placeholder="0" min="0" step="any" value="${l.debit || ''}" oninput="Accounting.updateJournalLineDebit(${idx}, this.value)">
        </td>
        <td data-label="Kredit (Rp)">
          <input type="number" class="form-control" style="font-size:13px; text-align:right; min-height:38px;" placeholder="0" min="0" step="any" value="${l.credit || ''}" oninput="Accounting.updateJournalLineCredit(${idx}, this.value)">
        </td>
        <td data-label="Aksi" style="text-align:center;">
          <button type="button" class="btn btn-sm journal-remove-line-btn" style="color:var(--color-danger); border:none; background:none; cursor:pointer; min-width:34px; min-height:34px; font-size:18px; line-height:1;" onclick="Accounting.removeJournalLine(${idx})" aria-label="Hapus baris">&times;</button>
        </td>
      </tr>
    `).join('');

    this.calculateJournalLiveBalance();
  },

  updateJournalLineAccount(idx, accId) {
    this.journalLinesDraft[idx].account_id = accId;
  },

  updateJournalLineDebit(idx, val) {
    this.journalLinesDraft[idx].debit = val;
    if (parseFloat(val) > 0) {
      this.journalLinesDraft[idx].credit = '';
      const creditInput = document.querySelectorAll('#journal-lines-tbody tr')[idx]?.querySelectorAll('input')[1];
      if (creditInput) creditInput.value = '';
    }
    this.calculateJournalLiveBalance();
  },

  updateJournalLineCredit(idx, val) {
    this.journalLinesDraft[idx].credit = val;
    if (parseFloat(val) > 0) {
      this.journalLinesDraft[idx].debit = '';
      const debitInput = document.querySelectorAll('#journal-lines-tbody tr')[idx]?.querySelectorAll('input')[0];
      if (debitInput) debitInput.value = '';
    }
    this.calculateJournalLiveBalance();
  },

  calculateJournalLiveBalance() {
    let totDebit = 0;
    let totCredit = 0;

    this.journalLinesDraft.forEach(l => {
      totDebit += parseFloat(l.debit) || 0;
      totCredit += parseFloat(l.credit) || 0;
    });

    const diff = Math.abs(totDebit - totCredit);
    const isBalanced = (diff < 0.01 && totDebit > 0);

    const debitEl = document.getElementById('jrn-live-debit');
    const creditEl = document.getElementById('jrn-live-credit');
    const badgeEl = document.getElementById('jrn-live-badge');
    const submitBtn = document.getElementById('btn-submit-journal');

    if (debitEl) debitEl.textContent = App.formatRupiah(totDebit);
    if (creditEl) creditEl.textContent = App.formatRupiah(totCredit);

    if (badgeEl) {
      if (isBalanced) {
        badgeEl.className = 'badge badge-success';
        badgeEl.textContent = 'SEIMBANG (Siap Posting)';
      } else {
        badgeEl.className = 'badge badge-danger';
        badgeEl.textContent = `BELUM SEIMBANG (Selisih: ${App.formatRupiah(diff)})`;
      }
    }

    if (submitBtn) {
      submitBtn.disabled = !isBalanced;
    }
  },

  async submitJournalEntry(e) {
    e.preventDefault();
    const entryDate = document.getElementById('jrn-date').value;
    const description = document.getElementById('jrn-desc').value.trim();
    const rawOrderRef = document.getElementById('jrn-ref-order').value.trim();
    const orderRef = rawOrderRef.replace(/^#+/, '').trim().toUpperCase();

    if (orderRef && Array.isArray(this.journalsCache)) {
      const isSpecialAdj = /^(Pembalikan|Pengakuan HPP)/i.test(description);
      if (!isSpecialAdj) {
        const dup = this.journalsCache.find(j =>
          (j.order_reference_number || '').replace(/^#+/, '').trim().toUpperCase() === orderRef
          && j.status === 'posted'
          && !/^(Pembalikan|Pengakuan HPP)/i.test(j.description || '')
        );
        if (dup) {
          App.toast(`Pesanan #${orderRef} sudah tercatat pada jurnal #${dup.entry_number}. Pencatatan ganda tidak diperbolehkan.`, 'error');
          return;
        }
      }
    }

    const lines = this.journalLinesDraft.map(l => ({
      account_id: parseInt(l.account_id),
      debit: parseFloat(l.debit) || 0,
      credit: parseFloat(l.credit) || 0
    })).filter(l => (l.debit > 0 || l.credit > 0));

    try {
      const res = await App.api('api/accounting.php?action=create_journal_entry', 'POST', {
        entry_date: entryDate,
        description,
        order_reference_number: orderRef,
        lines
      });
      App.toast(res.message, 'success');
      App.closeModal('modal-create-journal');
      if (this.activeTab === 'dashboard') {
        this.loadDashboard();
      } else {
        this.loadJournals();
      }
    } catch (err) {
      App.toast(err.message, 'error');
    }
  },

  // -------------------------------------------------------------
  // 3. General Ledger (Buku Besar)
  // -------------------------------------------------------------
  ledgerFilterCategory: 'all',
  ledgerSearchQuery: '',
  ledgerOverviewData: null,

  async loadLedger() {
    const pane = document.getElementById('me-pane-ledger');
    if (!pane) return;
    this.ledgerDetailAccountId = null;

    pane.innerHTML = '<div style="text-align:center; padding:48px; color:var(--color-muted);">Memuat ringkasan buku besar...</div>';

    try {
      const res = await App.api(this.buildAccountingUrl('general_ledger_overview'));
      this.ledgerOverviewData = res.overview || [];
      this.renderLedgerGrid();
    } catch (err) {
      pane.innerHTML = `<div style="color:var(--color-danger); padding:24px;">Gagal memuat buku besar: ${App.escapeHtml(err.message)}</div>`;
    }
  },

  renderLedgerGrid() {
    const pane = document.getElementById('me-pane-ledger');
    if (!pane || !this.ledgerOverviewData) return;

    let cardsWrap = document.getElementById('ledger-cards-wrap');
    if (!cardsWrap) {
      pane.innerHTML = `
        <div class="ledger-grid-container">
          <!-- Toolbar Header (Rendered ONCE - never destroyed on search input) -->
          <div class="ledger-toolbar">
            <div>
              <h2 style="font-size:20px; font-weight:700; color:var(--color-ink); margin:0;">Buku Besar (General Ledger)</h2>
              <div style="font-size:13px; color:var(--color-muted); margin-top:2px;">
                Ringkasan saldo berjalan, mutasi jurnal, dan buku pembukuan per akun standar SAK EMKM.
              </div>
            </div>
            <div style="display:flex; gap:10px; align-items:center; flex-wrap:wrap;">
              <div class="ledger-search-box">
                <span class="ledger-search-icon" aria-hidden="true">
                  <svg viewBox="0 0 24 24" width="14" height="14" fill="none" stroke="currentColor" stroke-width="2" stroke-linecap="round" stroke-linejoin="round"><circle cx="11" cy="11" r="8"></circle><line x1="21" y1="21" x2="16.65" y2="16.65"></line></svg>
                </span>
                <input type="text" id="ledger-search-input" class="form-control" placeholder="Cari nama atau kode akun..." value="${App.escapeHtml(this.ledgerSearchQuery)}" oninput="Accounting.searchLedger(this.value)">
              </div>
            </div>
          </div>

          <div id="ledger-period-bar" style="margin-bottom:14px;"></div>

          <!-- Category Filter Pills -->
          <div style="display:flex; justify-content:space-between; align-items:center; margin-bottom:16px; flex-wrap:wrap; gap:10px;">
            <div class="ledger-filter-pills" id="ledger-category-pills">
              <button type="button" class="ledger-pill-btn ${this.ledgerFilterCategory === 'all' ? 'active' : ''}" data-cat="all" onclick="Accounting.filterLedgerCategory('all')">Semua Akun (${this.ledgerOverviewData.length})</button>
              <button type="button" class="ledger-pill-btn ${this.ledgerFilterCategory === 'aset' ? 'active' : ''}" data-cat="aset" onclick="Accounting.filterLedgerCategory('aset')">Aset</button>
              <button type="button" class="ledger-pill-btn ${this.ledgerFilterCategory === 'kewajiban' ? 'active' : ''}" data-cat="kewajiban" onclick="Accounting.filterLedgerCategory('kewajiban')">Liabilitas</button>
              <button type="button" class="ledger-pill-btn ${this.ledgerFilterCategory === 'ekuitas' ? 'active' : ''}" data-cat="ekuitas" onclick="Accounting.filterLedgerCategory('ekuitas')">Ekuitas</button>
              <button type="button" class="ledger-pill-btn ${this.ledgerFilterCategory === 'pendapatan' ? 'active' : ''}" data-cat="pendapatan" onclick="Accounting.filterLedgerCategory('pendapatan')">Pendapatan</button>
              <button type="button" class="ledger-pill-btn ${this.ledgerFilterCategory === 'beban' ? 'active' : ''}" data-cat="beban" onclick="Accounting.filterLedgerCategory('beban')">Beban &amp; HPP</button>
            </div>
            <div id="ledger-overview-count" style="font-size:12px; color:var(--color-muted); font-weight:600;"></div>
          </div>

          <!-- Dynamic Cards Container -->
          <div id="ledger-cards-wrap"></div>
        </div>
      `;
    }

    const lpBar = document.getElementById('ledger-period-bar');
    if (lpBar) lpBar.innerHTML = this.renderPeriodBar();
    this.renderLedgerCardsOnly();
  },

  renderLedgerCardsOnly() {
    const wrap = document.getElementById('ledger-cards-wrap');
    if (!wrap || !this.ledgerOverviewData) return;

    const query = (this.ledgerSearchQuery || '').toLowerCase().trim();
    const cat = this.ledgerFilterCategory || 'all';

    // Update filter pills active state
    document.querySelectorAll('#ledger-category-pills .ledger-pill-btn').forEach(btn => {
      btn.classList.toggle('active', btn.dataset.cat === cat);
    });

    const filtered = this.ledgerOverviewData.filter(acc => {
      if (cat !== 'all') {
        if (cat === 'aset' && acc.account_type !== 'aset') return false;
        if ((cat === 'kewajiban' || cat === 'liabilitas') && !['kewajiban', 'liabilitas'].includes(acc.account_type)) return false;
        if (cat === 'ekuitas' && acc.account_type !== 'ekuitas') return false;
        if (cat === 'pendapatan' && acc.account_type !== 'pendapatan') return false;
        if (cat === 'beban' && !['beban', 'hpp'].includes(acc.account_type)) return false;
      }
      if (query) {
        const matchName = (acc.name || '').toLowerCase().includes(query);
        const matchCode = (acc.code || '').toLowerCase().includes(query);
        if (!matchName && !matchCode) return false;
      }
      return true;
    });

    const countEl = document.getElementById('ledger-overview-count');
    if (countEl) {
      countEl.innerHTML = `Menampilkan <strong>${filtered.length}</strong> dari ${this.ledgerOverviewData.length} akun`;
    }

    const formatCodeDisplay = (code) => {
      if (!code) return '';
      return code.replace(/^([1-6])-([1-6])00([0-9])$/, '$1$20$3');
    };

    const getCategoryClass = (type) => {
      if (['kewajiban', 'liabilitas'].includes(type)) return 'cat-kewajiban';
      if (type === 'ekuitas') return 'cat-ekuitas';
      if (type === 'pendapatan') return 'cat-pendapatan';
      if (['beban', 'hpp'].includes(type)) return 'cat-beban';
      return 'cat-aset';
    };

    const getCategoryBadgeClass = (type) => {
      if (['kewajiban', 'liabilitas'].includes(type)) return 'badge-coa-liabilitas';
      if (type === 'ekuitas') return 'badge-coa-ekuitas';
      if (type === 'pendapatan') return 'badge-coa-pendapatan';
      if (['beban', 'hpp'].includes(type)) return 'badge-coa-beban';
      return 'badge-coa-aset';
    };

    const getCategoryLabel = (type) => {
      if (['kewajiban', 'liabilitas'].includes(type)) return 'LIABILITAS';
      if (type === 'ekuitas') return 'EKUITAS';
      if (type === 'pendapatan') return 'PENDAPATAN';
      if (type === 'hpp') return 'HPP';
      if (type === 'beban') return 'BEBAN';
      return 'ASET';
    };

    if (filtered.length === 0) {
      wrap.innerHTML = `
        <div style="background:var(--color-surface); border:1px dashed var(--color-border); border-radius:12px; padding:48px 24px; text-align:center; color:var(--color-muted);">
          Tidak ada akun buku besar yang cocok dengan kata kunci "${App.escapeHtml(query)}" atau filter kategori ini.
        </div>
      `;
      return;
    }

    wrap.innerHTML = `
      <div class="ledger-card-grid">
        ${filtered.map(acc => {
          const displayCode = formatCodeDisplay(acc.code);
          const catClass = getCategoryClass(acc.account_type);
          const catBadgeClass = getCategoryBadgeClass(acc.account_type);
          const catLabel = getCategoryLabel(acc.account_type);
          const normLabel = acc.is_debit_normal ? 'DEBIT' : 'KREDIT';
          const normBadgeClass = acc.is_debit_normal ? 'ledger-badge-debit' : 'ledger-badge-kredit';

          return `
            <div class="ledger-card ${catClass}" role="button" tabindex="0" onclick="Accounting.viewLedgerDetail(${acc.id})" onkeydown="if(event.key==='Enter'||event.key===' '){event.preventDefault();Accounting.viewLedgerDetail(${acc.id});}">
              <div class="ledger-card-header">
                <span class="ledger-card-code">${App.escapeHtml(displayCode)}</span>
                <span class="badge ${catBadgeClass}">${catLabel}</span>
              </div>
              <div class="ledger-card-name" title="${App.escapeHtml(acc.name)}">${App.escapeHtml(acc.name)}</div>
              
              <div class="ledger-card-balance-block">
                <div class="ledger-card-balance-label">SALDO AKHIR BUKU BESAR</div>
                <div class="ledger-card-balance-val">${App.formatRupiah(acc.current_balance)}</div>
                <div style="margin-top:6px; display:flex; align-items:center; gap:6px; flex-wrap:wrap;">
                  <span class="badge ${normBadgeClass}">NORMAL: ${normLabel}</span>
                  <span class="ledger-card-mutasi-count">${acc.mutation_count} mutasi tercatat</span>
                </div>
              </div>

              <div class="ledger-card-footer">
                <span>Rincian Transaksi &rarr;</span>
              </div>
            </div>
          `;
        }).join('')}
      </div>
    `;
  },

  filterLedgerCategory(cat) {
    this.ledgerFilterCategory = cat || 'all';
    const lpBar = document.getElementById('ledger-period-bar');
    if (lpBar) lpBar.innerHTML = this.renderPeriodBar();
    this.renderLedgerCardsOnly();
  },

  searchLedger(query) {
    this.ledgerSearchQuery = query;
    if (this._ledgerSearchTimer) clearTimeout(this._ledgerSearchTimer);
    this._ledgerSearchTimer = setTimeout(() => {
      const lpBar = document.getElementById('ledger-period-bar');
    if (lpBar) lpBar.innerHTML = this.renderPeriodBar();
    this.renderLedgerCardsOnly();
    }, 200);
  },

  async viewLedgerDetail(accountId) {
    const pane = document.getElementById('me-pane-ledger');
    if (!pane) return;

    if (accountId) this.ledgerDetailAccountId = accountId;
    else accountId = this.ledgerDetailAccountId;

    const { label: periodLabel } = this.getPeriodRange();

    pane.innerHTML = '<div style="text-align:center; padding:48px; color:var(--color-muted);">Memuat rincian transaksi buku besar...</div>';

    try {
      const res = await App.api(this.buildAccountingUrl('general_ledger', { account_id: accountId }));
      const acc = res.account;
      const entries = res.entries || [];
      const accountsList = this.ledgerOverviewData || this.accounts || [];

      pane.innerHTML = `
        <div class="ledger-detail-topbar">
          <button type="button" class="btn btn-secondary btn-sm" onclick="Accounting.loadLedger()" style="display:inline-flex; align-items:center; gap:6px;">
            &larr; Kembali ke Ringkasan Buku Besar
          </button>
          <div style="display:flex; gap:10px; align-items:center; flex-wrap:wrap;">
            <label for="ledger-detail-select" style="font-size:12px; color:var(--color-muted); font-weight:600;">Pindah Akun:</label>
            <select id="ledger-detail-select" class="form-control" style="max-width:260px; min-height:34px; font-size:var(--text-xs);" onchange="Accounting.viewLedgerDetail(this.value)">
              ${accountsList.map(a => `
                <option value="${a.id}" ${a.id == acc.id ? 'selected' : ''}>
                  [${App.escapeHtml(a.code)}] ${App.escapeHtml(a.name)}
                </option>
              `).join('')}
            </select>
            <button type="button" class="btn btn-secondary btn-sm" onclick="window.print()" title="Cetak Rincian Buku Besar" style="display:inline-flex; align-items:center; gap:5px;">
              <svg viewBox="0 0 24 24" width="14" height="14" fill="none" stroke="currentColor" stroke-width="2" stroke-linecap="round" stroke-linejoin="round" aria-hidden="true"><polyline points="6 9 6 2 18 2 18 9"></polyline><path d="M6 18H4a2 2 0 0 1-2-2v-5a2 2 0 0 1 2-2h16a2 2 0 0 1 2 2v5a2 2 0 0 1-2 2h-2"></path><rect x="6" y="14" width="12" height="8"></rect></svg>
              <span>Cetak</span>
            </button>
          </div>
        </div>

        <div style="margin-top:10px;">
          ${this.renderPeriodBar()}
        </div>

        <div class="financial-sheet" style="margin-top:12px;">
          <div class="financial-header">
            <div class="financial-store-name">${App.escapeHtml(App.currentUser.store_name || 'Toko Preloved')}</div>
            <h3 class="financial-report-title">Buku Besar: [${App.escapeHtml(acc.code)}] : ${App.escapeHtml(acc.name)}</h3>
            <div class="financial-period">Klasifikasi: <strong>${acc.account_type.toUpperCase()}</strong> • Saldo Normal: <strong>${res.is_debit_normal ? 'Debit' : 'Kredit'}</strong> • Periode: <strong>${App.escapeHtml(periodLabel)}</strong> • Total ${entries.length} Mutasi</div>
          </div>

          <!-- Desktop Table -->
          <div class="desktop-table-view">
            <table class="table" style="margin-top:16px;">
              <thead>
                <tr>
                  <th>Tanggal</th>
                  <th>No. Bukti</th>
                  <th>Keterangan</th>
                  <th class="number-cell">Debit</th>
                  <th class="number-cell">Kredit</th>
                  <th class="number-cell">Saldo Berjalan</th>
                </tr>
              </thead>
              <tbody>
                <tr style="background:var(--color-muted-surface); font-weight:600;">
                  <td colspan="3">Saldo Awal Periode</td>
                  <td class="number-cell">-</td>
                  <td class="number-cell">-</td>
                  <td class="number-cell">${App.formatRupiah(res.opening_balance)}</td>
                </tr>
                ${entries.length === 0 ? `
                  <tr>
                    <td colspan="6" style="text-align:center; padding:24px; color:var(--color-muted);">Belum ada ayat jurnal transaksi yang diposting untuk akun ini.</td>
                  </tr>
                ` : entries.map(e => `
                  <tr>
                    <td>${App.formatDate(e.entry_date)}</td>
                    <td><strong style="font-family:monospace;">${App.escapeHtml(e.entry_number)}</strong></td>
                    <td>${App.escapeHtml(e.description)}</td>
                    <td class="number-cell">${e.debit > 0 ? App.formatRupiah(e.debit) : '-'}</td>
                    <td class="number-cell">${e.credit > 0 ? App.formatRupiah(e.credit) : '-'}</td>
                    <td class="number-cell" style="font-weight:700;">${App.formatRupiah(e.running_balance)}</td>
                  </tr>
                `).join('')}
                <tr style="font-weight:700; background:var(--color-primary-soft); border-top:2px solid var(--color-ink);">
                  <td colspan="3">Total Mutasi &amp; Saldo Akhir</td>
                  <td class="number-cell">${App.formatRupiah(res.total_period_debit)}</td>
                  <td class="number-cell">${App.formatRupiah(res.total_period_credit)}</td>
                  <td class="number-cell" style="color:var(--color-forest);">${App.formatRupiah(res.closing_balance)}</td>
                </tr>
              </tbody>
            </table>
          </div>

          <!-- Mobile Stacked View -->
          <div class="mobile-cards-view" style="margin-top:16px;">
            <div class="mobile-data-card" style="background:var(--color-muted-surface);">
              <div class="mobile-data-card-row">
                <span>Saldo Awal:</span>
                <strong>${App.formatRupiah(res.opening_balance)}</strong>
              </div>
            </div>
            ${entries.map(e => `
              <div class="mobile-data-card">
                <div class="mobile-data-card-header">
                  <div>
                    <div class="mobile-data-card-title">${App.escapeHtml(e.description)}</div>
                    <div class="mobile-data-card-meta">${App.formatDate(e.entry_date)} • <code>${App.escapeHtml(e.entry_number)}</code></div>
                  </div>
                </div>
                <div class="mobile-data-card-body">
                  <div class="mobile-data-card-row">
                    <span>Mutasi:</span>
                    <span>${e.debit > 0 ? `Debit: +${App.formatRupiah(e.debit)}` : `Kredit: +${App.formatRupiah(e.credit)}`}</span>
                  </div>
                  <div class="mobile-data-card-row">
                    <span>Saldo Berjalan:</span>
                    <strong style="color:var(--color-forest);">${App.formatRupiah(e.running_balance)}</strong>
                  </div>
                </div>
              </div>
            `).join('')}
            <div class="mobile-data-card" style="background:var(--color-primary-soft); border:2px solid var(--color-forest);">
              <div class="mobile-data-card-row">
                <span style="font-weight:700;">Saldo Akhir Akun:</span>
                <strong style="color:var(--color-forest); font-size:16px;">${App.formatRupiah(res.closing_balance)}</strong>
              </div>
            </div>
          </div>
        </div>
      `;
    } catch (err) {
      pane.innerHTML = `<div style="color:var(--color-danger); padding:24px;">Gagal memuat rincian akun: ${App.escapeHtml(err.message)}</div>`;
    }
  },

  // -------------------------------------------------------------
  // 4. Trial Balance (Neraca Saldo / Cek Keseimbangan)
  // -------------------------------------------------------------
  async loadTrialBalance() {
    const pane = document.getElementById('me-pane-trial_balance');
    if (!pane) return;

    pane.innerHTML = '<div style="text-align:center; padding:32px; color:var(--color-muted);">Memeriksa keseimbangan akun...</div>';

    try {
      const res = await App.api(this.buildAccountingUrl('trial_balance'));
      const rows = res.rows || [];

      pane.innerHTML = `
        <div style="display:flex; justify-content:space-between; align-items:center; margin-bottom:var(--space-4); flex-wrap:wrap; gap:var(--space-3);">
          <div>
            <h2 style="font-size:20px; font-weight:700; color:var(--color-ink); margin:0;">Neraca Saldo (Trial Balance)</h2>
            <div style="font-size:13px; color:var(--color-muted);">Pengujian matematis posisi saldo kumulatif seluruh akun hingga tanggal akhir periode (berbeda dengan Laba Rugi yang hanya menghitung mutasi rentang tanggal terpilih).</div>
          </div>
          <button type="button" class="btn btn-secondary btn-sm" onclick="window.print()">Cetak / Simpan PDF</button>
        </div>

        <div style="margin-bottom:var(--space-4);">
          ${this.renderPeriodBar()}
        </div>

        <div class="financial-sheet">
          <div class="financial-header">
            <div class="financial-store-name">${App.escapeHtml(App.currentUser.store_name || 'Toko Preloved')}</div>
            <h3 class="financial-report-title">Neraca Saldo</h3>
            <div class="financial-period">Per Tanggal: ${App.formatDate(res.as_of_date)}</div>
          </div>

          <div class="balance-banner ${res.is_balanced ? 'balanced' : 'unbalanced'}">
            <span>
              ${res.is_balanced 
                ? '<strong>STATUS SEIMBANG:</strong> Total saldo debit sama persis dengan total saldo kredit.' 
                : '<strong>PERINGATAN TIDAK SEIMBANG:</strong> Terdapat selisih antara saldo debit dan kredit. Laporan belum valid.'}
            </span>
            <span>Selisih: ${App.formatRupiah(Math.abs(res.grand_debit - res.grand_credit))}</span>
          </div>

          <!-- Desktop Table -->
          <div class="desktop-table-view">
            <table class="table">
              <thead>
                <tr>
                  <th style="width:96px;">Kode Akun</th>
                  <th>Nama Akun</th>
                  <th style="width:120px;">Klasifikasi</th>
                  <th class="number-cell" style="width:150px;">Saldo Debit</th>
                  <th class="number-cell" style="width:150px;">Saldo Kredit</th>
                </tr>
              </thead>
              <tbody>
                ${rows.map(r => `
                  <tr>
                    <td><strong style="font-family:monospace;">${App.escapeHtml(r.code)}</strong></td>
                    <td>${App.escapeHtml(r.name)}</td>
                    <td><span class="badge badge-muted" style="font-size:11px;">${App.escapeHtml(r.account_type === 'hpp' ? 'HPP' : String(r.account_type || '-').replace(/^./, c => c.toUpperCase()))}</span></td>
                    <td class="number-cell">${r.balance_debit > 0 ? App.formatRupiah(r.balance_debit) : '-'}</td>
                    <td class="number-cell">${r.balance_credit > 0 ? App.formatRupiah(r.balance_credit) : '-'}</td>
                  </tr>
                `).join('')}
                <tr class="trial-balance-total-row">
                  <td colspan="3">TOTAL KESELURUHAN</td>
                  <td class="number-cell">${App.formatRupiah(res.grand_debit)}</td>
                  <td class="number-cell">${App.formatRupiah(res.grand_credit)}</td>
                </tr>
              </tbody>
            </table>
          </div>

          <!-- Mobile Cards View -->
          <div class="mobile-cards-view">
            ${rows.map(r => `
              <div class="mobile-data-card">
                <div class="mobile-data-card-header">
                  <div>
                    <div class="mobile-data-card-title">${App.escapeHtml(r.name)}</div>
                    <div class="mobile-data-card-meta"><code>${App.escapeHtml(r.code)}</code> • ${App.escapeHtml(r.account_type === 'hpp' ? 'HPP' : String(r.account_type || '-').replace(/^./, c => c.toUpperCase()))}</div>
                  </div>
                </div>
                <div class="mobile-data-card-body">
                  <div class="mobile-data-card-row">
                    <span>Saldo Debit:</span>
                    <strong>${r.balance_debit > 0 ? App.formatRupiah(r.balance_debit) : '-'}</strong>
                  </div>
                  <div class="mobile-data-card-row">
                    <span>Saldo Kredit:</span>
                    <strong>${r.balance_credit > 0 ? App.formatRupiah(r.balance_credit) : '-'}</strong>
                  </div>
                </div>
              </div>
            `).join('')}
            <div class="mobile-data-card" style="background:var(--color-primary-soft); font-weight:700;">
              <div class="mobile-data-card-row">
                <span>Total Debit:</span>
                <strong>${App.formatRupiah(res.grand_debit)}</strong>
              </div>
              <div class="mobile-data-card-row">
                <span>Total Kredit:</span>
                <strong>${App.formatRupiah(res.grand_credit)}</strong>
              </div>
            </div>
          </div>
        </div>
      `;

    } catch (err) {
      pane.innerHTML = `<div style="color:var(--color-danger); padding:24px;">Gagal memuat neraca saldo: ${App.escapeHtml(err.message)}</div>`;
    }
  },

  // -------------------------------------------------------------
  // 5. Financial Reports (Laba Rugi & Neraca)
  // -------------------------------------------------------------
  async loadReports() {
    const pane = document.getElementById('me-pane-reports');
    if (!pane) return;

    pane.innerHTML = '<div style="text-align:center; padding:32px; color:var(--color-muted);">Menyusun laporan keuangan toko...</div>';

    try {
      const [plRes, bsRes] = await Promise.all([
        App.api(this.buildAccountingUrl('income_statement')),
        App.api(this.buildAccountingUrl('balance_sheet'))
      ]);
      const { label: periodLabel } = this.getPeriodRange();
      const retainedEarnings = parseFloat(bsRes.retained_earnings || 0);

      pane.innerHTML = `
        <div style="display:flex; justify-content:space-between; align-items:center; margin-bottom:var(--space-4); flex-wrap:wrap; gap:var(--space-3);">
          <div>
            <h2 style="font-size:20px; font-weight:700; color:var(--color-ink); margin:0;">Laporan Keuangan Toko (ME)</h2>
            <div style="font-size:13px; color:var(--color-muted);">Laporan Laba Rugi, Posisi Keuangan (Neraca), dan Catatan Ringkas sesuai standar SAK EMKM.</div>
          </div>
          <div style="display:flex; gap:8px;">
            <button type="button" class="btn btn-secondary btn-sm" onclick="Accounting.exportToCsv()">Ekspor ke CSV</button>
            <button type="button" class="btn btn-primary btn-sm" onclick="window.print()">Cetak / PDF</button>
          </div>
        </div>

        <div style="margin-bottom:var(--space-4);">
          ${this.renderPeriodBar()}
        </div>

        <div class="input-row input-row-2" style="align-items:start;">
          <!-- Income Statement -->
          <div class="financial-sheet" style="margin:0;">
            <div class="financial-header">
              <div class="financial-store-name">${App.escapeHtml(App.currentUser.store_name || 'Toko Preloved')}</div>
              <h3 class="financial-report-title">Laporan Laba Rugi</h3>
              <div class="financial-period">Periode: ${App.formatDate(plRes.start_date)} s/d ${App.formatDate(plRes.end_date)}</div>
            </div>

            <div class="financial-section-title">Pendapatan Usaha</div>
            ${plRes.revenues.map(r => `
              <div class="financial-row">
                <span>${App.escapeHtml(r.name)}</span>
                <span class="num-tabular">${App.formatRupiah(r.amount)}</span>
              </div>
            `).join('')}
            <div class="financial-row total">
              <span>Total Pendapatan</span>
              <span class="num-tabular" style="color:var(--color-forest);">${App.formatRupiah(plRes.total_revenue)}</span>
            </div>

            <div class="financial-section-title">Harga Pokok Penjualan (HPP)</div>
            ${plRes.cogs.map(c => `
              <div class="financial-row">
                <span>${App.escapeHtml(c.name)}</span>
                <span class="num-tabular">${App.formatRupiah(c.amount)}</span>
              </div>
            `).join('')}
            <div class="financial-row total">
              <span>Laba Kotor</span>
              <span class="num-tabular">${App.formatRupiah(plRes.gross_profit)}</span>
            </div>

            <div class="financial-section-title">Beban Operasional &amp; Komisi</div>
            ${plRes.expenses.map(e => `
              <div class="financial-row">
                <span>${App.escapeHtml(e.name)}</span>
                <span class="num-tabular">${App.formatRupiah(e.amount)}</span>
              </div>
            `).join('')}
            <div class="financial-row total">
              <span>Total Beban Operasional</span>
              <span class="num-tabular" style="color:var(--color-danger);">${App.formatRupiah(plRes.total_expense)}</span>
            </div>

            <div class="financial-row grand-total">
              <span>LABA BERSIH PERIODE BERJALAN</span>
              <span class="num-tabular" style="font-size:17px; color:${plRes.net_income >= 0 ? 'var(--color-forest)' : 'var(--color-danger)'};">
                ${App.formatRupiah(plRes.net_income)}
              </span>
            </div>
          </div>

          <!-- Balance Sheet -->
          <div class="financial-sheet" style="margin:0;">
            <div class="financial-header">
              <div class="financial-store-name">${App.escapeHtml(App.currentUser.store_name || 'Toko Preloved')}</div>
              <h3 class="financial-report-title">Neraca Sederhana</h3>
              <div class="financial-period">Per Tanggal: ${App.formatDate(bsRes.as_of_date)}</div>
            </div>

            <div class="financial-section-title">Aset (Harta)</div>
            ${bsRes.assets.map(a => `
              <div class="financial-row">
                <span>${App.escapeHtml(a.name)}</span>
                <span class="num-tabular">${App.formatRupiah(a.amount)}</span>
              </div>
            `).join('')}
            <div class="financial-row total">
              <span>TOTAL ASET</span>
              <span class="num-tabular" style="color:var(--color-forest);">${App.formatRupiah(bsRes.total_assets)}</span>
            </div>

            <div class="financial-section-title">Liabilitas (Kewajiban)</div>
            ${bsRes.liabilities.map(l => `
              <div class="financial-row">
                <span>${App.escapeHtml(l.name)}</span>
                <span class="num-tabular">${App.formatRupiah(l.amount)}</span>
              </div>
            `).join('')}
            <div class="financial-row total">
              <span>Total Liabilitas</span>
              <span class="num-tabular">${App.formatRupiah(bsRes.total_liabilities)}</span>
            </div>

            <div class="financial-section-title">Ekuitas (Modal)</div>
            ${bsRes.equities.map(e => `
              <div class="financial-row">
                <span>${App.escapeHtml(e.name)}</span>
                <span class="num-tabular">${App.formatRupiah(e.amount)}</span>
              </div>
            `).join('')}
            ${retainedEarnings !== 0 ? `
              <div class="financial-row">
                <span>Laba Ditahan (Periode Sebelumnya)</span>
                <span class="num-tabular">${App.formatRupiah(retainedEarnings)}</span>
              </div>
            ` : ''}
            <div class="financial-row">
              <span>Laba Bersih Periode Berjalan</span>
              <span class="num-tabular">${App.formatRupiah(bsRes.current_period_earnings)}</span>
            </div>
            <div class="financial-row total">
              <span>Total Ekuitas</span>
              <span class="num-tabular">${App.formatRupiah(bsRes.total_equity)}</span>
            </div>

            <div class="financial-row grand-total">
              <span>TOTAL LIABILITAS &amp; EKUITAS</span>
              <span class="num-tabular" style="font-size:17px;">${App.formatRupiah(bsRes.total_liab_equity)}</span>
            </div>

            <div style="margin-top:16px; font-size:12px; text-align:center; color:${bsRes.is_balanced ? 'var(--color-success)' : 'var(--color-danger)'}; font-weight:600;">
              ${bsRes.is_balanced ? 'Neraca Seimbang: Total Aset = Total Liabilitas + Ekuitas' : 'Neraca Belum Seimbang'}
            </div>
          </div>
        </div>

        <!-- Catatan atas Laporan Keuangan (CALK) Ringkas per SAK EMKM -->
        <div class="card" style="margin-top:var(--space-4); padding:18px 20px; background:var(--color-muted-surface);">
          <h4 style="margin:0 0 8px; font-size:14px; font-weight:700; color:var(--color-ink);">Catatan atas Laporan Keuangan (CALK) Ringkas - SAK EMKM</h4>
          <ul style="margin:0; padding-left:18px; font-size:12.5px; color:var(--color-muted); line-height:1.65;">
            <li><strong>Entitas Pelaporan:</strong> ${App.escapeHtml(App.currentUser.store_name || 'Toko Preloved UMKM')} (pembukuan terpisah per unit toko).</li>
            <li><strong>Periode Pelaporan Aktif:</strong> ${App.escapeHtml(periodLabel)} (Laba Rugi mencakup rentang ${App.formatDate(plRes.start_date)} s/d ${App.formatDate(plRes.end_date)}; Neraca menyajikan posisi kumulatif per tanggal ${App.formatDate(bsRes.as_of_date)}).</li>
            <li><strong>Dasar Penyusunan &amp; Mata Uang:</strong> Disusun mengacu pada Standar Akuntansi Keuangan Entitas Mikro, Kecil, dan Menengah (SAK EMKM) dalam mata uang Rupiah (Rp) berdasarkan pencatatan berpasangan (double-entry) atas jurnal berstatus posted.</li>
            <li><strong>Kebijakan Laba Ditahan Lintas Periode:</strong> Saat laporan difilter ke periode harian, bulanan, atau tahunan tertentu, akumulasi laba/rugi sebelum tanggal awal periode otomatis dipisahkan sebagai Laba Ditahan agar Neraca tetap seimbang dan tidak tercampur dengan kinerja periode berjalan.</li>
          </ul>
        </div>
      `;

    } catch (err) {
      pane.innerHTML = `<div style="color:var(--color-danger); padding:24px;">Gagal memuat laporan keuangan: ${App.escapeHtml(err.message)}</div>`;
    }
  },

  async exportToCsv() {
    try {
      const [plRes, bsRes, tbRes, jrnRes] = await Promise.all([
        App.api(this.buildAccountingUrl('income_statement')),
        App.api(this.buildAccountingUrl('balance_sheet')),
        App.api(this.buildAccountingUrl('trial_balance')),
        App.api(this.buildAccountingUrl('journal_entries'))
      ]);
      const { label: periodLabel } = this.getPeriodRange();

      const storeName = App.currentUser.store_name || 'Toko Preloved';
      const rows = [
        ['PRELOVEDIA ME - LAPORAN KEUANGAN LENGKAP'],
        ['Nama Toko', storeName],
        ['Filter Periode', periodLabel],
        ['Tanggal Ekspor', new Date().toLocaleDateString('id-ID', { day: 'numeric', month: 'long', year: 'numeric' })],
        ['Standar Pembukuan', 'SAK EMKM UMKM Preloved'],
        [],
        ['=== 1. LAPORAN LABA RUGI ==='],
        ['Periode', `${plRes.start_date} s/d ${plRes.end_date}`],
        ['Kategori Akun', 'Kode', 'Nama Akun', 'Jumlah (Rp)'],
        ['Pendapatan Usaha']
      ];

      (plRes.revenues || []).forEach(r => {
        rows.push(['', r.code, r.name, r.amount]);
      });
      rows.push(['Total Pendapatan', '', '', plRes.total_revenue]);
      rows.push(['Harga Pokok Penjualan (HPP)']);
      (plRes.cogs || []).forEach(c => {
        rows.push(['', c.code, c.name, c.amount]);
      });
      rows.push(['Laba Kotor (Gross Profit)', '', '', plRes.gross_profit]);
      rows.push(['Beban Operasional & Komisi']);
      (plRes.expenses || []).forEach(e => {
        rows.push(['', e.code, e.name, e.amount]);
      });
      rows.push(['Total Beban Operasional', '', '', plRes.total_expense]);
      rows.push(['LABA BERSIH PERIODE BERJALAN', '', '', plRes.net_income]);
      rows.push([]);

      rows.push(['=== 2. NERACA SEDERHANA (BALANCE SHEET) ===']);
      rows.push(['Posisi Per Tanggal', bsRes.as_of_date]);
      rows.push(['Klasifikasi', 'Kode', 'Nama Akun', 'Saldo (Rp)']);
      rows.push(['Aset (Harta)']);
      (bsRes.assets || []).forEach(a => {
        rows.push(['', a.code, a.name, a.amount]);
      });
      rows.push(['TOTAL ASET', '', '', bsRes.total_assets]);
      rows.push(['Liabilitas (Kewajiban / Hutang)']);
      (bsRes.liabilities || []).forEach(l => {
        rows.push(['', l.code, l.name, l.amount]);
      });
      rows.push(['Total Liabilitas', '', '', bsRes.total_liabilities]);
      rows.push(['Ekuitas (Modal Pemilik)']);
      (bsRes.equities || []).forEach(e => {
        rows.push(['', e.code, e.name, e.amount]);
      });
      if (parseFloat(bsRes.retained_earnings || 0) !== 0) {
        rows.push(['', '', 'Laba Ditahan (Periode Sebelumnya)', bsRes.retained_earnings]);
      }
      rows.push(['', '', 'Laba Bersih Periode Berjalan', bsRes.current_period_earnings]);
      rows.push(['Total Ekuitas', '', '', bsRes.total_equity]);
      rows.push(['TOTAL LIABILITAS & EKUITAS', '', '', bsRes.total_liab_equity]);
      rows.push(['Status Keseimbangan Neraca', '', '', bsRes.is_balanced ? 'SEIMBANG (BALANCED)' : 'BELUM SEIMBANG']);
      rows.push([]);

      rows.push(['=== 3. NERACA SALDO (TRIAL BALANCE) ===']);
      rows.push(['Kode Akun', 'Nama Akun', 'Klasifikasi', 'Debit (Rp)', 'Kredit (Rp)']);
      (tbRes.rows || []).forEach(r => {
        rows.push([r.code, r.name, r.account_type, r.balance_debit, r.balance_credit]);
      });
      rows.push(['TOTAL NERACA SALDO', '', '', tbRes.grand_debit, tbRes.grand_credit]);
      rows.push([]);

      rows.push(['=== 4. DAFTAR AKUN (CHART OF ACCOUNTS) ===']);
      rows.push(['Kode Akun', 'Nama Akun', 'Kategori', 'Status']);
      this.accounts.forEach(a => {
        rows.push([a.code, a.name, a.account_type, a.is_active ? 'Aktif' : 'Nonaktif']);
      });
      rows.push([]);

      rows.push(['=== 5. BUKU JURNAL TRANSAKSI ===']);
      rows.push(['No. Jurnal', 'Tanggal', 'Keterangan', 'Kode Akun', 'Nama Akun', 'Debit (Rp)', 'Kredit (Rp)']);
      (jrnRes.entries || []).forEach(j => {
        (j.lines || []).forEach(l => {
          rows.push([j.entry_number, j.entry_date, j.description, l.code, l.account_name, l.debit, l.credit]);
        });
      });

      const safeCsvCell = (v) => {
        const raw = String(v ?? '');
        const escaped = /^[=+\-@\t\r]/.test(raw) ? "'" + raw : raw;
        return `"${escaped.replace(/"/g, '""')}"`;
      };
      const csvText = '\uFEFF' + rows.map(e => e.map(safeCsvCell).join(',')).join('\n');
      const blob = new Blob([csvText], { type: 'text/csv;charset=utf-8;' });
      const blobUrl = URL.createObjectURL(blob);
      const link = document.createElement('a');
      link.setAttribute('href', blobUrl);
      link.setAttribute('download', `Laporan_Keuangan_ME_${storeName.replace(/\s+/g, '_')}_${this.getLocalDateStr()}.csv`);
      document.body.appendChild(link);
      link.click();
      link.remove();
      setTimeout(() => URL.revokeObjectURL(blobUrl), 1500);

      App.toast('Laporan keuangan lengkap (Laba Rugi, Neraca, Neraca Saldo, Jurnal & COA) berhasil diekspor.', 'success');
    } catch (err) {
      App.toast('Gagal mengekspor CSV: ' + err.message, 'error');
    }
  },

  // -------------------------------------------------------------
  // 6. Persediaan & Valuasi Stok (SAK EMKM Inventory Tab)
  // -------------------------------------------------------------
  async loadInventory() {
    const pane = document.getElementById('me-pane-inventory');
    if (!pane) return;

    pane.innerHTML = '<div style="text-align:center; padding:32px; color:var(--color-muted);">Memuat data persediaan &amp; buku pembantu stok...</div>';

    try {
      const [stockRes, moveRes, glRes] = await Promise.all([
        App.api('api/inventory.php?action=stocks'),
        App.api('api/inventory.php?action=movements'),
        App.api('api/accounting.php?action=general_ledger_overview')
      ]);

      this._erpInvStocks = stockRes.stocks || [];
      this._erpInvMoves = moveRes.movements || [];

      const invAcc = (glRes.overview || []).find(a => a.code === '1103' || a.code === '1-1004' || (a.name || '').toLowerCase().includes('persediaan'));
      this._erpInvAccountBalance = invAcc ? (parseFloat(invAcc.closing_balance) || 0) : 0;

      this.renderInventoryView();
    } catch (err) {
      pane.innerHTML = `<div style="color:var(--color-danger); padding:24px;">Gagal memuat persediaan ERP: ${App.escapeHtml(err.message)}</div>`;
    }
  },

  switchInventorySubTab(tab) {
    this.inventorySubTab = tab === 'movements' ? 'movements' : 'stocks';
    this.renderInventoryView();
  },

  renderInventoryView() {
    const pane = document.getElementById('me-pane-inventory');
    if (!pane) return;

    const stocks = this._erpInvStocks || [];
    const movements = this._erpInvMoves || [];
    const totalSku = stocks.length;
    const totalUnits = stocks.reduce((s, x) => s + (parseInt(x.stock_quantity) || 0), 0);
    const totalSold = stocks.reduce((s, x) => s + Math.abs(parseInt(x.total_sold) || 0), 0);
    const totalRetailValue = stocks.reduce((s, x) => s + ((parseFloat(x.price) || 0) * (parseInt(x.stock_quantity) || 0)), 0);
    const totalCostValue = stocks.reduce((s, x) => s + ((parseFloat(x.cost_price) || 0) * (parseInt(x.stock_quantity) || 0)), 0);

    const kw = (this.inventorySearch || '').toLowerCase().trim();
    const filteredStocks = stocks.filter(s => {
      if (this.inventoryFilter === 'low' && (parseInt(s.stock_quantity) || 0) > 1) return false;
      if (this.inventoryFilter === 'ok' && (parseInt(s.stock_quantity) || 0) <= 1) return false;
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
    const restoreSearch = activeEl && activeEl.id === 'acc-inv-search';
    const selStart = restoreSearch ? activeEl.selectionStart : null;
    const selEnd = restoreSearch ? activeEl.selectionEnd : null;

    pane.innerHTML = `
      <div style="display:flex; justify-content:space-between; align-items:center; margin-bottom:var(--space-4); flex-wrap:wrap; gap:var(--space-3);">
        <div>
          <h2 style="font-size:20px; font-weight:700; color:var(--color-ink); margin:0;">Persediaan &amp; Buku Pembantu Stok (ME)</h2>
          <div style="font-size:13px; color:var(--color-muted);">Sinkronisasi stok fisik etalase, nilai persediaan, mutasi barang, dan saldo akun Persediaan (1103) di Neraca.</div>
        </div>
        <button type="button" class="btn btn-primary btn-sm" onclick="Accounting.openErpStockModal()">
          + Penyesuaian Stok Manual
        </button>
      </div>

      <div class="metric-strip" style="margin-bottom:var(--space-4);">
        <div class="metric-strip-card">
          <div class="metric-strip-label">Total SKU &amp; Terjual</div>
          <div class="metric-strip-val">${totalSku} SKU</div>
          <div class="metric-strip-sub">${totalSold} unit terjual tercatat</div>
        </div>
        <div class="metric-strip-card">
          <div class="metric-strip-label">Unit Fisik Gudang</div>
          <div class="metric-strip-val" style="color:var(--color-forest);">${totalUnits} unit</div>
          <div class="metric-strip-sub">stok tersedia di toko</div>
        </div>
        <div class="metric-strip-card">
          <div class="metric-strip-label">Nilai Jual Etalase</div>
          <div class="metric-strip-val">${App.formatRupiah(totalRetailValue)}</div>
          <div class="metric-strip-sub">harga jual &times; stok fisik</div>
        </div>
        <div class="metric-strip-card">
          <div class="metric-strip-label">Saldo Akun Persediaan (COA)</div>
          <div class="metric-strip-val" style="color:var(--color-forest);">${App.formatRupiah(this._erpInvAccountBalance)}</div>
          <div class="metric-strip-sub">Nilai Modal Fisik: ${App.formatRupiah(totalCostValue)}</div>
        </div>
      </div>

      ${Math.abs((parseFloat(this._erpInvAccountBalance) || 0) - totalCostValue) >= 1 ? `
        <div style="display:flex; justify-content:space-between; align-items:center; gap:12px; flex-wrap:wrap; padding:12px 16px; border-radius:10px; background:var(--color-warning-bg, #FFFBEB); border:1px solid var(--color-warning-line, #FDE68A); margin-bottom:var(--space-4); font-size:12.5px;">
          <div style="flex:1; min-width:220px; color:var(--color-ink);">
            <strong style="color:var(--color-warning, #B45309);">Peringatan Rekonsiliasi Persediaan (Selisih ${App.formatRupiah(Math.abs((parseFloat(this._erpInvAccountBalance) || 0) - totalCostValue))}):</strong>
            Saldo akun GL <code>1103</code> (${App.formatRupiah(this._erpInvAccountBalance)}) berbeda dengan nilai HPP stok fisik etalase (${App.formatRupiah(totalCostValue)}). Biasanya terjadi akibat penyesuaian HPP/saldo awal; catat jurnal penyesuaian bila perlu.
          </div>
          <button type="button" class="btn btn-secondary btn-sm" onclick="Accounting.openNewJournalModal()">Buat Jurnal Penyesuaian</button>
        </div>
      ` : ''}

      <div class="toolbar-bar" style="margin-bottom:16px;">
        <div style="display:flex; align-items:center; gap:8px; flex-wrap:wrap;">
          <button type="button" class="toolbar-filter-btn ${isStocks ? 'active' : ''}" onclick="Accounting.switchInventorySubTab('stocks')">
            Saldo &amp; Valuasi Stok (${stocks.length})
          </button>
          <button type="button" class="toolbar-filter-btn ${!isStocks ? 'active' : ''}" onclick="Accounting.switchInventorySubTab('movements')">
            Riwayat Mutasi Stok (${movements.length})
          </button>
        </div>
        <div style="display:flex; align-items:center; gap:8px; flex-wrap:wrap;">
          ${isStocks ? `
            <select class="form-control" style="width:auto; min-height:34px; font-size:12.5px;" onchange="Accounting.inventoryFilter = this.value; Accounting.renderInventoryView();">
              <option value="all" ${this.inventoryFilter === 'all' ? 'selected' : ''}>Semua Status Stok</option>
              <option value="ok" ${this.inventoryFilter === 'ok' ? 'selected' : ''}>Stok Aman (&gt; 1)</option>
              <option value="low" ${this.inventoryFilter === 'low' ? 'selected' : ''}>Menipis / Habis (&le; 1)</option>
            </select>
          ` : ''}
          <input type="text" id="acc-inv-search" class="form-control toolbar-search-input" style="min-width:210px;" placeholder="Cari barang atau mutasi..." value="${App.escapeHtml(this.inventorySearch)}" oninput="Accounting.inventorySearch = this.value; Accounting.renderInventoryView();">
        </div>
      </div>

      ${isStocks ? `
        <div class="card">
          <div class="card-body" style="padding:0;">
            ${filteredStocks.length === 0 ? `
              <div style="padding:36px; text-align:center; color:var(--color-muted); font-size:13px;">Tidak ada barang persediaan yang sesuai filter.</div>
            ` : `
              <div class="desktop-table-view">
                <table class="table" style="margin:0;">
                  <thead>
                    <tr>
                      <th>Produk</th>
                      <th>Kategori</th>
                      <th class="number-cell">Harga Jual</th>
                      <th class="number-cell">Harga Modal</th>
                      <th class="number-cell">Terjual</th>
                      <th class="number-cell">Sisa Unit</th>
                      <th class="number-cell">Nilai Modal (HPP)</th>
                      <th style="text-align:right; width:125px;">Aksi</th>
                    </tr>
                  </thead>
                  <tbody>
                    ${filteredStocks.map(s => {
                      const costVal = (parseFloat(s.cost_price) || 0) * (parseInt(s.stock_quantity) || 0);
                      return `
                        <tr>
                          <td>
                            <strong>${App.escapeHtml(s.name)}</strong>
                            <div style="font-size:11.5px; color:var(--color-muted);">${App.escapeHtml(s.condition_desc || '')}</div>
                          </td>
                          <td><span class="badge badge-muted" style="font-size:11px;">${App.escapeHtml(s.category || '-')}</span></td>
                          <td class="number-cell">${App.formatRupiah(s.price || 0)}</td>
                          <td class="number-cell" style="color:var(--color-muted);">${App.formatRupiah(s.cost_price || 0)}</td>
                          <td class="number-cell">${s.total_sold ? Math.abs(s.total_sold) : 0} unit</td>
                          <td class="number-cell"><span class="badge ${s.stock_quantity > 1 ? 'badge-success' : 'badge-danger'}">${s.stock_quantity} unit</span></td>
                          <td class="number-cell"><strong>${App.formatRupiah(costVal)}</strong></td>
                          <td style="text-align:right;">
                            <button type="button" class="btn btn-secondary btn-sm" onclick="Accounting.openErpStockModal(${s.id})">Sesuaikan</button>
                          </td>
                        </tr>
                      `;
                    }).join('')}
                  </tbody>
                </table>
              </div>

              <div class="mobile-cards-view" style="padding:12px;">
                ${filteredStocks.map(s => {
                  const costVal = (parseFloat(s.cost_price) || 0) * (parseInt(s.stock_quantity) || 0);
                  return `
                    <div class="mobile-data-card">
                      <div class="mobile-data-card-header">
                        <div style="min-width:0;">
                          <div class="mobile-data-card-title">${App.escapeHtml(s.name)}</div>
                          <div class="mobile-data-card-meta">${App.escapeHtml(s.category || '')} &bull; Jual: ${App.formatRupiah(s.price || 0)}</div>
                        </div>
                        <span class="badge ${s.stock_quantity > 1 ? 'badge-success' : 'badge-danger'}">${s.stock_quantity} unit</span>
                      </div>
                      <div class="mobile-data-card-body">
                        <div class="mobile-data-card-row"><span>Harga Modal:</span><span>${App.formatRupiah(s.cost_price || 0)}</span></div>
                        <div class="mobile-data-card-row"><span>Terjual:</span><span>${s.total_sold ? Math.abs(s.total_sold) : 0} unit</span></div>
                        <div class="mobile-data-card-row"><span>Nilai Modal (HPP):</span><strong>${App.formatRupiah(costVal)}</strong></div>
                      </div>
                      <div class="mobile-data-card-actions">
                        <button type="button" class="btn btn-secondary btn-sm" onclick="Accounting.openErpStockModal(${s.id})">Sesuaikan Stok</button>
                      </div>
                    </div>
                  `;
                }).join('')}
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
                      <th>Keterangan</th>
                    </tr>
                  </thead>
                  <tbody>
                    ${filteredMoves.map(m => `
                      <tr>
                        <td style="font-size:12px; color:var(--color-muted);">${App.formatDate(m.created_at)}</td>
                        <td style="font-weight:600;">${App.escapeHtml(m.product_name)}</td>
                        <td><span class="badge badge-muted" style="font-size:11px;">${App.escapeHtml(m.movement_type || 'mutasi')}</span></td>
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
                        <div class="mobile-data-card-meta">${App.formatDate(m.created_at)} &bull; ${App.escapeHtml(m.movement_type || 'mutasi')}</div>
                      </div>
                      <span class="badge ${m.quantity > 0 ? 'badge-success' : 'badge-danger'}">${m.quantity > 0 ? `+${m.quantity}` : m.quantity} unit</span>
                    </div>
                    <div style="font-size:12px; color:var(--color-muted); margin-top:6px;">${App.escapeHtml(m.reason)}</div>
                  </div>
                `).join('')}
              </div>
            `}
          </div>
        </div>
      `}
    `;

    if (restoreSearch) {
      const inp = document.getElementById('acc-inv-search');
      if (inp) {
        inp.focus();
        if (selStart !== null && selEnd !== null && typeof inp.setSelectionRange === 'function') {
          inp.setSelectionRange(selStart, selEnd);
        }
      }
    }
  },

  openErpStockModal(preselectPid = null) {
    App.showModal('modal-erp-stock-adjustment');
    const fundEl = document.getElementById('erp-adj-funding-source');
    if (fundEl) fundEl.value = 'kas';
    const autoJrnEl = document.getElementById('erp-adj-auto-journal');
    if (autoJrnEl) autoJrnEl.checked = true;
    const select = document.getElementById('erp-adj-product-id');
    if (select) {
      select.innerHTML = (this._erpInvStocks || []).map(s => `
        <option value="${s.id}" ${preselectPid && String(s.id) === String(preselectPid) ? 'selected' : ''}>${App.escapeHtml(s.name)} (Stok saat ini: ${s.stock_quantity})</option>
      `).join('');
    }
    this.updateErpStockVariants();
  },

  updateErpStockVariants() {
    const pid = document.getElementById('erp-adj-product-id')?.value;
    const varGroup = document.getElementById('erp-adj-variant-group');
    const varSelect = document.getElementById('erp-adj-variant-name');
    if (!varGroup || !varSelect) return;

    const prod = (this._erpInvStocks || []).find(s => String(s.id) === String(pid));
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

  async submitErpStockAdjust(e) {
    e.preventDefault();
    const pid = document.getElementById('erp-adj-product-id')?.value;
    const varSelect = document.getElementById('erp-adj-variant-name');
    const variantName = (varSelect && varSelect.required) ? String(varSelect.value || '').trim() : '';
    if (varSelect && varSelect.required && !variantName) {
      App.toast('Pilih varian produk yang ingin disesuaikan stoknya.', 'warning');
      return;
    }
    const qty = parseInt(document.getElementById('erp-adj-quantity')?.value || '0', 10);
    const reason = (document.getElementById('erp-adj-reason')?.value || '').trim();
    const fundingSource = document.getElementById('erp-adj-funding-source')?.value || 'kas';
    const autoJournal = document.getElementById('erp-adj-auto-journal') ? !!document.getElementById('erp-adj-auto-journal').checked : true;
    try {
      const res = await App.api('api/inventory.php?action=adjust_stock', 'POST', {
        product_id: pid,
        variant_name: variantName || undefined,
        quantity: qty,
        reason,
        funding_source: fundingSource,
        auto_journal: autoJournal
      });
      App.toast(res.message, 'success');
      App.closeModal('modal-erp-stock-adjustment');
      await this.loadInventory();
    } catch (err) {
      App.toast(err.message, 'error');
    }
  }
};

window.Accounting = Accounting;
