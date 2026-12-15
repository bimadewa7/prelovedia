/**
 * Prelovedia Admin ME: Mini ERP Akuntansi Platform
 * Jurnal Umum (Double-Entry), COA, Buku Besar, Neraca Saldo, Laba Rugi, dan Neraca
 */

const AdminAccounting = {
  activeTab: 'dashboard',
  accounts: [],
  journalsCache: [],
  journalLinesDraft: [],
  journalSearchKeyword: '',
  filterPreset: 'all',
  filterStartDate: '',
  filterEndDate: '',
  ledgerDetailAccountId: null,

  getLocalDateStr(d = new Date()) {
    const pad = n => String(n).padStart(2, '0');
    return `${d.getFullYear()}-${pad(d.getMonth() + 1)}-${pad(d.getDate())}`;
  },

  computePresetDates(preset) {
    const now = new Date();
    const pad = n => String(n).padStart(2, '0');
    const todayStr = this.getLocalDateStr(now);
    if (preset === 'today') return { start: todayStr, end: todayStr };
    if (preset === 'month') {
      return { start: `${now.getFullYear()}-${pad(now.getMonth() + 1)}-01`, end: todayStr };
    }
    if (preset === 'year') {
      return { start: `${now.getFullYear()}-01-01`, end: todayStr };
    }
    return { start: '', end: '' };
  },

  applyPeriodPreset(preset) {
    this.filterPreset = preset;
    if (preset !== 'custom') {
      const r = this.computePresetDates(preset);
      this.filterStartDate = r.start;
      this.filterEndDate = r.end;
    }
    this.switchTab(this.activeTab);
  },

  applyCustomPeriod(startVal, endVal) {
    this.filterPreset = 'custom';
    this.filterStartDate = startVal || '';
    this.filterEndDate = endVal || '';
    this.switchTab(this.activeTab);
  },

  buildApiUrl(action, extra = {}) {
    const p = new URLSearchParams({ action });
    if (this.filterStartDate) p.set('start_date', this.filterStartDate);
    if (this.filterEndDate) p.set('end_date', this.filterEndDate);
    Object.entries(extra).forEach(([k, v]) => {
      if (v !== undefined && v !== null && v !== '') p.set(k, v);
    });
    return `api/admin_accounting.php?${p.toString()}`;
  },

  renderPeriodFilterBar() {
    const scopeKey = App.escapeHtml(String(this.activeTab || 'default').replace(/[^a-z0-9_-]/gi, ''));
    const startId = `adm-erp-start-${scopeKey}`;
    const endId = `adm-erp-end-${scopeKey}`;
    const presets = [
      { id: 'all', label: 'Semua Waktu' },
      { id: 'today', label: 'Hari Ini' },
      { id: 'month', label: 'Bulan Ini' },
      { id: 'year', label: 'Tahun Ini' }
    ];
    return `
      <div class="period-filter-bar no-print" style="display:flex; justify-content:space-between; align-items:center; flex-wrap:wrap; gap:10px; padding:12px 14px; background:var(--color-surface); border:1px solid var(--color-border); border-radius:12px;">
        <div style="display:flex; gap:6px; flex-wrap:wrap;">
          ${presets.map(pr => `
            <button type="button" class="btn btn-sm ${this.filterPreset === pr.id ? 'btn-primary' : 'btn-secondary'}" onclick="AdminAccounting.applyPeriodPreset('${pr.id}')">${pr.label}</button>
          `).join('')}
        </div>
        <div style="display:flex; align-items:center; gap:6px; flex-wrap:wrap; font-size:12px;">
          <input type="date" id="${startId}" name="start_date_${scopeKey}" aria-label="Tanggal mulai periode" class="form-control" value="${this.filterStartDate}" style="width:auto; padding:5px 8px; font-size:12px;">
          <span>s/d</span>
          <input type="date" id="${endId}" name="end_date_${scopeKey}" aria-label="Tanggal akhir periode" class="form-control" value="${this.filterEndDate}" style="width:auto; padding:5px 8px; font-size:12px;">
          <button type="button" class="btn btn-secondary btn-sm" onclick="AdminAccounting.applyCustomPeriod(document.getElementById('${startId}').value, document.getElementById('${endId}').value)">Terapkan</button>
        </div>
      </div>
    `;
  },

  async init() {
    const gate = document.getElementById('admin-erp-auth-gate');
    const main = document.getElementById('admin-erp-main-content');
    if (!App.currentUser || App.currentUser.role !== 'admin') {
      if (gate) gate.style.display = 'flex';
      if (main) main.style.display = 'none';
      return;
    }
    if (gate) gate.style.display = 'none';
    if (main) main.style.display = 'flex';

    const userEl = document.getElementById('admin-erp-user-name');
    if (userEl) userEl.textContent = App.currentUser.name || 'Administrator';

    if (!this.filterStartDate && !this.filterEndDate && this.filterPreset === 'month') {
      const r = this.computePresetDates('month');
      this.filterStartDate = r.start;
      this.filterEndDate = r.end;
    }

    await this.fetchAccounts();
    this.switchTab(this.activeTab);
  },

  async fetchAccounts() {
    try {
      const res = await App.api('api/admin_accounting.php?action=accounts');
      this.accounts = res.accounts || [];
    } catch (e) {
      this.accounts = [];
    }
  },

  toggleDrawer() {
    const layout = document.getElementById('admin-erp-main-content');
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
    const layout = document.getElementById('admin-erp-main-content');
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

    document.querySelectorAll('.me-tab, .workbench-bottom-tab').forEach(btn => {
      btn.classList.toggle('active', btn.dataset.tab === tabName);
    });
    document.querySelectorAll('.erp-tab-pane').forEach(pane => {
      pane.style.display = 'none';
    });
    const activePane = document.getElementById(`me-pane-${tabName}`);
    if (activePane) activePane.style.display = 'block';

    const titles = {
      dashboard: 'Ringkasan Keuangan Platform',
      journal: 'Jurnal Transaksi Platform',
      coa: 'Daftar Akun Platform (COA)',
      ledger: 'Buku Besar Platform',
      trial_balance: 'Neraca Saldo Platform',
      reports: 'Laporan Keuangan Platform'
    };
    const titleEl = document.getElementById('me-current-title');
    if (titleEl) titleEl.textContent = titles[tabName] || 'Mini ERP Admin';

    if (tabName === 'dashboard') this.loadDashboard();
    else if (tabName === 'journal') this.loadJournals();
    else if (tabName === 'coa') this.loadCOA();
    else if (tabName === 'ledger') this.loadLedger();
    else if (tabName === 'trial_balance') this.loadTrialBalance();
    else if (tabName === 'reports') this.loadReports();
  },

  // 0. Ringkasan Keuangan Platform
  async loadDashboard() {
    const pane = document.getElementById('me-pane-dashboard');
    if (!pane) return;
    pane.innerHTML = '<div style="text-align:center; padding:32px; color:var(--color-muted);">Memuat ringkasan keuangan platform...</div>';

    try {
      const [inc, bs, tb, jrn] = await Promise.all([
        App.api(this.buildApiUrl('income_statement')),
        App.api(this.buildApiUrl('balance_sheet')),
        App.api(this.buildApiUrl('trial_balance')),
        App.api(this.buildApiUrl('journal_entries'))
      ]);

      const assets = bs.assets || [];
      const liabilities = bs.liabilities || [];
      const revenues = inc.revenues || [];

      const findSum = (list, code, kw) => list
        .filter(item => String(item.code || '') === code || (kw && (item.name || '').toLowerCase().includes(kw)))
        .reduce((s, item) => s + (parseFloat(item.amount) || 0), 0);

      const escrowCash = findSum(assets, '1101', 'escrow');
      const opsCash = findSum(assets, '1102', 'operasional');
      const vendorPayable = findSum(liabilities, '2103', 'titipan') || findSum(liabilities, '2103', 'vendor');
      const commissionRev = findSum(revenues, '4102', 'komisi');

      const totalRevenue = parseFloat(inc.total_revenue) || 0;
      const totalExpense = parseFloat(inc.total_expense) || 0;
      const netIncome = parseFloat(inc.net_income) || 0;

      const totalAssets = parseFloat(bs.total_assets) || 0;
      const totalLiabilities = parseFloat(bs.total_liabilities) || 0;
      const totalEquity = parseFloat(bs.total_equity) || 0;
      const isBalanced = Boolean(tb.is_balanced) && Boolean(bs.is_balanced);

      const escrowSurplus = escrowCash - vendorPayable;
      const escrowCovered = escrowCash + 0.01 >= vendorPayable;
      const entries = (jrn.entries || []).slice();
      this.journalsCache = entries;
      const recentEntries = entries.slice(0, 5);

      const maxBar = Math.max(1, totalRevenue, totalExpense, Math.abs(netIncome));
      const pct = (val) => Math.max(0, Math.min(100, Math.round((Math.abs(val) / maxBar) * 100)));

      const trendData = window.ErpCharts
        ? ErpCharts.aggregateByTime(entries, (entry) => {
          let escrowIn = 0;
          let rev = 0;
          (entry.lines || []).forEach((l) => {
            const c = String(l.code || '');
            const deb = parseFloat(l.debit) || 0;
            const crd = parseFloat(l.credit) || 0;
            if (c === '1101') escrowIn += deb;
            else if (c.startsWith('4')) rev += (crd - deb);
          });
          return { a: Math.max(0, escrowIn), b: Math.max(0, rev) };
        })
        : { modeLabel: 'Per Tanggal', buckets: [] };

      const escrowSegments = [
        { label: 'Utang Titipan Vendor (2103)', amount: Math.max(0, vendorPayable), color: '#EAB308' },
        { label: 'Hak Komisi di Escrow', amount: Math.max(0, escrowCash - vendorPayable), color: '#2563EB' },
        { label: 'Kas Operasional (1102)', amount: Math.max(0, opsCash), color: '#16A34A' }
      ];

      const chartsHtml = window.ErpCharts ? `
        <div class="erp-charts-grid">
          <div class="card">
            <div class="card-header" style="display:flex; justify-content:space-between; align-items:center; gap:8px;">
              <h3 class="card-title">Arus Escrow &amp; Pendapatan Platform</h3>
              <span class="badge badge-muted" style="font-size:11px;">${App.escapeHtml(trendData.modeLabel)}</span>
            </div>
            <div class="card-body">
              ${ErpCharts.renderGroupedBarChart({
                buckets: trendData.buckets,
                seriesA: { label: 'Escrow Masuk (1101)', color: '#2563EB' },
                seriesB: { label: 'Pendapatan Platform', color: '#16A34A' },
                emptyText: 'Belum ada transaksi Escrow atau pendapatan pada periode ini.'
              })}
            </div>
          </div>
          <div class="card">
            <div class="card-header" style="display:flex; justify-content:space-between; align-items:center; gap:8px;">
              <h3 class="card-title">Alokasi Kas &amp; Dana Escrow</h3>
              <span class="badge badge-muted" style="font-size:11px;">Rekonsiliasi</span>
            </div>
            <div class="card-body">
              ${ErpCharts.renderDonutChart({
                centerLabel: 'TOTAL KAS',
                centerValue: `Rp ${ErpCharts.formatCompactRupiah(escrowCash + opsCash)}`,
                segments: escrowSegments,
                emptyText: 'Belum ada saldo kas tercatat.'
              })}
            </div>
          </div>
        </div>
      ` : '';

      pane.innerHTML = `
        <div class="erp-dash-header">
          <div>
            <h2 class="erp-dash-title">Ringkasan Keuangan Platform</h2>
            <div class="erp-dash-subtitle">Rekonsiliasi dana Escrow (Rekber), kewajiban vendor, komisi marketplace, dan status neraca entitas platform.</div>
          </div>
          <div class="erp-dash-actions no-print">
            <button type="button" class="btn btn-secondary btn-sm" onclick="AdminAccounting.switchTab('reports')">Laporan Keuangan</button>
            <button type="button" class="btn btn-primary btn-sm" onclick="AdminAccounting.openNewJournalModal()">+ Catat Transaksi</button>
          </div>
        </div>

        <div style="margin-bottom:16px;">${this.renderPeriodFilterBar()}</div>

        <div class="erp-health-banner ${isBalanced && escrowCovered ? 'is-ok' : 'is-danger'}">
          <div class="erp-health-meta">
            <div class="erp-health-title">
              <span class="badge ${isBalanced ? 'badge-success' : 'badge-danger'}">${isBalanced ? 'Neraca Seimbang' : 'Neraca Selisih'}</span>
              <span class="badge ${escrowCovered ? 'badge-success' : 'badge-danger'}">${escrowCovered ? 'Dana Escrow Tercover' : 'Peringatan: Kas Escrow < Utang Vendor'}</span>
            </div>
            <div class="erp-health-desc">
              Kas Escrow (1101): <strong>${App.formatRupiah(escrowCash)}</strong> dibanding Utang Titipan Vendor (2103): <strong>${App.formatRupiah(vendorPayable)}</strong>
              (${escrowSurplus >= 0 ? `selisih aman +${App.formatRupiah(escrowSurplus)}` : `kekurangan ${App.formatRupiah(Math.abs(escrowSurplus))}`}).
            </div>
          </div>
          <button type="button" class="btn btn-secondary btn-sm no-print" onclick="AdminAccounting.switchTab('trial_balance')">Cek Neraca Saldo</button>
        </div>

        <div class="metric-strip" style="margin-bottom:var(--space-5);">
          <div class="metric-strip-card">
            <div class="metric-strip-label">Kas Escrow Platform (1101)</div>
            <div class="metric-strip-val" style="color:var(--color-primary);">${App.formatRupiah(escrowCash)}</div>
            <div class="metric-strip-sub">Kas Operasional (1102): ${App.formatRupiah(opsCash)}</div>
          </div>
          <div class="metric-strip-card">
            <div class="metric-strip-label">Utang Titipan Vendor (2103)</div>
            <div class="metric-strip-val" style="color:var(--color-warning);">${App.formatRupiah(vendorPayable)}</div>
            <div class="metric-strip-sub">Kewajiban dana penjual di Escrow</div>
          </div>
          <div class="metric-strip-card">
            <div class="metric-strip-label">Pendapatan Platform</div>
            <div class="metric-strip-val">${App.formatRupiah(totalRevenue)}</div>
            <div class="metric-strip-sub">Komisi (4102): ${App.formatRupiah(commissionRev)}</div>
          </div>
          <div class="metric-strip-card">
            <div class="metric-strip-label">Laba Bersih Platform</div>
            <div class="metric-strip-val" style="color:${netIncome >= 0 ? 'var(--color-forest)' : 'var(--color-danger)'};">${App.formatRupiah(netIncome)}</div>
            <div class="metric-strip-sub">Total Beban: ${App.formatRupiah(totalExpense)}</div>
          </div>
        </div>

        ${chartsHtml}

        <div class="erp-dash-grid">
          <div class="card">
            <div class="card-header" style="display:flex; justify-content:space-between; align-items:center; gap:8px;">
              <h3 class="card-title">Kinerja &amp; Posisi Keuangan Platform</h3>
              <span class="badge badge-muted" style="font-size:11px;">Entitas Platform</span>
            </div>
            <div class="card-body">
              <div class="erp-bar-list">
                <div class="erp-bar-item">
                  <div class="erp-bar-head">
                    <span>Total Pendapatan Platform</span>
                    <strong style="color:var(--color-primary);">${App.formatRupiah(totalRevenue)}</strong>
                  </div>
                  <div class="erp-bar-track"><div class="erp-bar-fill is-primary" style="width:${pct(totalRevenue)}%;"></div></div>
                </div>
                <div class="erp-bar-item">
                  <div class="erp-bar-head">
                    <span>Total Beban Operasional</span>
                    <strong style="color:var(--color-danger);">${App.formatRupiah(totalExpense)}</strong>
                  </div>
                  <div class="erp-bar-track"><div class="erp-bar-fill is-danger" style="width:${pct(totalExpense)}%;"></div></div>
                </div>
                <div class="erp-bar-item">
                  <div class="erp-bar-head">
                    <span>Laba Bersih Platform</span>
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
                <button type="button" class="btn btn-secondary btn-sm" onclick="AdminAccounting.switchTab('coa')">Daftar Akun (COA)</button>
                <button type="button" class="btn btn-secondary btn-sm" onclick="AdminAccounting.switchTab('ledger')">Buku Besar</button>
                <button type="button" class="btn btn-secondary btn-sm" onclick="AdminAccounting.switchTab('trial_balance')">Neraca Saldo</button>
              </div>
            </div>
          </div>

          <div class="card">
            <div class="card-header" style="display:flex; justify-content:space-between; align-items:center; gap:8px;">
              <h3 class="card-title">5 Jurnal Platform Terbaru</h3>
              <button type="button" class="btn btn-secondary btn-sm no-print" onclick="AdminAccounting.switchTab('journal')">Lihat Semua &rarr;</button>
            </div>
            <div class="card-body" style="padding:0;">
              ${recentEntries.length === 0 ? `
                <div style="padding:28px 20px; text-align:center;">
                  <div style="font-size:13.5px; font-weight:600; color:var(--color-ink); margin-bottom:4px;">Belum ada entri jurnal pada periode ini</div>
                  <div style="font-size:12.5px; color:var(--color-muted); margin-bottom:14px;">Transaksi komisi, iklan, atau biaya operasional platform akan tampil di sini.</div>
                  <button type="button" class="btn btn-primary btn-sm" onclick="AdminAccounting.openNewJournalModal()">+ Catat Transaksi</button>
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
      pane.innerHTML = `<div style="color:var(--color-danger); padding:24px;">Gagal memuat ringkasan keuangan platform: ${App.escapeHtml(err.message)}</div>`;
    }
  },

  // 1. Jurnal Transaksi
  handleJournalSearchInput(val) {
    this.journalSearchKeyword = val;
    clearTimeout(this._journalSearchTimer);
    this._journalSearchTimer = setTimeout(() => {
      if (Array.isArray(this.journalsCache)) {
        this.renderJournalsPane();
      } else {
        this.loadJournals();
      }
    }, 180);
  },

  renderJournalsPane() {
    const pane = document.getElementById('me-pane-journal');
    if (!pane) return;
    const entries = this.journalsCache || [];
    const kw = (this.journalSearchKeyword || '').trim().toLowerCase();
    const filtered = kw
      ? entries.filter(e =>
        (e.entry_number || '').toLowerCase().includes(kw) ||
        (e.description || '').toLowerCase().includes(kw) ||
        (e.order_reference_number || '').toLowerCase().includes(kw))
      : entries;

    const totalVal = filtered.reduce((s, e) => s + (parseFloat(e.total_amount) || 0), 0);
    const activeEl = document.activeElement;
    const restoreSearch = activeEl && activeEl.id === 'admin-acc-journal-search';
    const selStart = restoreSearch ? activeEl.selectionStart : null;
    const selEnd = restoreSearch ? activeEl.selectionEnd : null;

    pane.innerHTML = `
      <div class="workbench-page-header" style="display:flex; justify-content:space-between; align-items:center; flex-wrap:wrap; gap:12px; margin-bottom:16px;">
        <div>
          <h2 style="font-size:20px; font-weight:700; color:var(--color-ink); margin:0;">Jurnal Transaksi Platform</h2>
          <div style="font-size:13px; color:var(--color-muted);">Pencatatan kas, komisi marketplace, modal, dan beban operasional platform.</div>
        </div>
        <button type="button" class="btn btn-primary" onclick="AdminAccounting.openNewJournalModal()">+ Catat Transaksi</button>
      </div>

      <div style="margin-bottom:16px;">${this.renderPeriodFilterBar()}</div>

      <div class="metric-strip" style="margin-bottom:16px;">
        <div class="metric-strip-item">
          <div class="metric-strip-label">Total Bukti Jurnal</div>
          <div class="metric-strip-value">${filtered.length} Entri</div>
        </div>
        <div class="metric-strip-item">
          <div class="metric-strip-label">Total Mutasi Periode</div>
          <div class="metric-strip-value">${App.formatRupiah(totalVal)}</div>
        </div>
      </div>

      <div class="card">
        <div class="card-header" style="display:flex; justify-content:space-between; align-items:center; flex-wrap:wrap; gap:10px;">
          <input type="text" id="admin-acc-journal-search" class="form-control" style="max-width:320px; font-size:13px;" placeholder="Cari nomor bukti atau keterangan..." value="${App.escapeHtml(this.journalSearchKeyword)}" oninput="AdminAccounting.handleJournalSearchInput(this.value);">
        </div>
        <div class="card-body" style="padding:0; overflow-x:auto;">
          ${filtered.length === 0 ? `
            <div style="padding:32px; text-align:center; color:var(--color-muted); font-size:13px;">Belum ada entri jurnal pada periode ini.</div>
          ` : `
            <div class="desktop-table-view">
              <table class="table" style="margin:0;">
                <thead>
                  <tr>
                    <th>Tanggal &amp; Bukti</th>
                    <th>Keterangan</th>
                    <th>Rincian Akun (Debit / Kredit)</th>
                    <th class="number-cell">Nominal</th>
                  </tr>
                </thead>
                <tbody>
                  ${filtered.map(j => `
                    <tr>
                      <td>
                        <strong>${App.escapeHtml(j.entry_number)}</strong>
                        <div style="font-size:11px; color:var(--color-muted);">${App.formatDate(j.entry_date)}</div>
                      </td>
                      <td>
                        <div>${App.escapeHtml(j.description)}</div>
                        ${j.order_reference_number ? `<span class="badge badge-secondary" style="font-size:10px;">Ref: ${App.escapeHtml(j.order_reference_number)}</span>` : ''}
                      </td>
                      <td>
                        ${(j.lines || []).map(l => `
                          <div style="font-size:12px; display:flex; justify-content:space-between; gap:12px;">
                            <span>${App.escapeHtml(l.code)} - ${App.escapeHtml(l.account_name)}</span>
                            <span style="font-family:monospace; color:${l.debit > 0 ? 'var(--color-ink)' : 'var(--color-muted)'};">
                              ${l.debit > 0 ? 'D ' + App.formatRupiah(l.debit) : 'K ' + App.formatRupiah(l.credit)}
                            </span>
                          </div>
                        `).join('')}
                      </td>
                      <td class="number-cell"><strong>${App.formatRupiah(j.total_amount)}</strong></td>
                    </tr>
                  `).join('')}
                </tbody>
              </table>
            </div>
            <div class="mobile-cards-view" style="padding:12px;">
              ${filtered.map(j => `
                <div class="mobile-data-card">
                  <div class="mobile-data-card-header">
                    <div>
                      <div class="mobile-data-card-title">${App.escapeHtml(j.entry_number)}</div>
                      <div class="mobile-data-card-meta">${App.formatDate(j.entry_date)}${j.order_reference_number ? ` &bull; Ref: ${App.escapeHtml(j.order_reference_number)}` : ''}</div>
                    </div>
                    <strong style="font-size:13px;">${App.formatRupiah(j.total_amount)}</strong>
                  </div>
                  <div style="font-size:12.5px; margin-bottom:8px;">${App.escapeHtml(j.description)}</div>
                  <div style="display:flex; flex-direction:column; gap:4px; font-size:11.5px; color:var(--color-muted); border-top:1px solid var(--color-border); padding-top:6px;">
                    ${(j.lines || []).map(l => `
                      <div style="display:flex; justify-content:space-between; gap:8px;">
                        <span>${App.escapeHtml(l.code)} ${App.escapeHtml(l.account_name)}</span>
                        <span style="font-family:monospace; color:${l.debit > 0 ? 'var(--color-ink)' : 'var(--color-muted)'};">${l.debit > 0 ? 'D ' + App.formatRupiah(l.debit) : 'K ' + App.formatRupiah(l.credit)}</span>
                      </div>
                    `).join('')}
                  </div>
                </div>
              `).join('')}
            </div>
          `}
        </div>
      </div>
    `;

    if (restoreSearch) {
      const inp = document.getElementById('admin-acc-journal-search');
      if (inp) {
        inp.focus();
        if (selStart !== null && selEnd !== null && typeof inp.setSelectionRange === 'function') {
          inp.setSelectionRange(selStart, selEnd);
        }
      }
    }
  },

  async loadJournals() {
    const pane = document.getElementById('me-pane-journal');
    if (!pane) return;
    pane.innerHTML = '<div style="text-align:center; padding:32px;">Memuat jurnal platform...</div>';

    try {
      const res = await App.api(this.buildApiUrl('journal_entries'));
      this.journalsCache = res.entries || [];
      this.renderJournalsPane();
    } catch (err) {
      pane.innerHTML = `<div style="color:var(--color-danger); padding:24px;">Gagal memuat jurnal: ${App.escapeHtml(err.message)}</div>`;
    }
  },

  // 2. COA
  async loadCOA() {
    const pane = document.getElementById('me-pane-coa');
    if (!pane) return;
    pane.innerHTML = '<div style="text-align:center; padding:32px;">Memuat daftar akun...</div>';

    try {
      await this.fetchAccounts();
      const typeLabels = { aset: 'Aset', liabilitas: 'Liabilitas', ekuitas: 'Ekuitas', pendapatan: 'Pendapatan', beban: 'Beban' };
      pane.innerHTML = `
        <div style="display:flex; justify-content:space-between; align-items:center; flex-wrap:wrap; gap:12px; margin-bottom:16px;">
          <div>
            <h2 style="font-size:20px; font-weight:700; color:var(--color-ink); margin:0;">Daftar Akun Platform (COA)</h2>
            <div style="font-size:13px; color:var(--color-muted);">Bagan akun akuntansi entitas platform Prelovedia.</div>
          </div>
          <button type="button" class="btn btn-primary" onclick="App.showModal('modal-add-account')">+ Tambah Akun</button>
        </div>

        <div class="card">
          <div class="card-body" style="padding:0; overflow-x:auto;">
            <div class="desktop-table-view">
              <table class="table" style="margin:0;">
                <thead>
                  <tr>
                    <th>Kode</th>
                    <th>Nama Akun</th>
                    <th>Klasifikasi</th>
                    <th class="number-cell">Mutasi</th>
                    <th>Status</th>
                    <th style="text-align:right;">Aksi</th>
                  </tr>
                </thead>
                <tbody>
                  ${this.accounts.map(a => `
                    <tr>
                      <td><strong>${App.escapeHtml(a.code)}</strong></td>
                      <td>${App.escapeHtml(a.name)}</td>
                      <td><span class="badge badge-secondary">${typeLabels[a.account_type] || a.account_type}</span></td>
                      <td class="number-cell">${a.transaction_count || 0}</td>
                      <td><span class="badge ${a.is_active ? 'badge-success' : 'badge-danger'}">${a.is_active ? 'Aktif' : 'Nonaktif'}</span></td>
                      <td style="text-align:right;">
                        ${['1101', '2101', '2103', '4101', '4102'].includes(String(a.code)) ? `
                          <span class="badge badge-muted" title="Akun inti platform terkunci untuk menjaga jurnal otomatis">Akun Inti</span>
                        ` : `
                          <button type="button" class="btn btn-secondary btn-sm" onclick="AdminAccounting.toggleAccountStatus(${a.id})">${a.is_active ? 'Nonaktifkan' : 'Aktifkan'}</button>
                        `}
                      </td>
                    </tr>
                  `).join('')}
                </tbody>
              </table>
            </div>
            <div class="mobile-cards-view" style="padding:12px;">
              ${this.accounts.map(a => `
                <div class="mobile-data-card">
                  <div class="mobile-data-card-header">
                    <div>
                      <div class="mobile-data-card-title">${App.escapeHtml(a.code)} &bull; ${App.escapeHtml(a.name)}</div>
                      <div class="mobile-data-card-meta">${typeLabels[a.account_type] || a.account_type} &bull; ${a.transaction_count || 0} mutasi</div>
                    </div>
                    <span class="badge ${a.is_active ? 'badge-success' : 'badge-danger'}">${a.is_active ? 'Aktif' : 'Nonaktif'}</span>
                  </div>
                  ${['1101', '2101', '2103', '4101', '4102'].includes(String(a.code)) ? `
                    <div style="margin-top:8px;"><span class="badge badge-muted">Akun Inti (Terkunci)</span></div>
                  ` : `
                    <button type="button" class="btn btn-secondary btn-sm btn-block" onclick="AdminAccounting.toggleAccountStatus(${a.id})">${a.is_active ? 'Nonaktifkan' : 'Aktifkan'}</button>
                  `}
                </div>
              `).join('')}
            </div>
          </div>
        </div>
      `;
    } catch (err) {
      pane.innerHTML = `<div style="color:var(--color-danger); padding:24px;">Gagal memuat COA: ${App.escapeHtml(err.message)}</div>`;
    }
  },

  async submitNewAccount(e) {
    e.preventDefault();
    try {
      const res = await App.api('api/admin_accounting.php?action=save_account', 'POST', {
        code: document.getElementById('acc-code').value.trim(),
        name: document.getElementById('acc-name').value.trim(),
        account_type: document.getElementById('acc-type').value
      });
      App.toast(res.message, 'success');
      App.closeModal('modal-add-account');
      e.target.reset();
      this.loadCOA();
    } catch (err) {
      App.toast(err.message, 'error');
    }
  },

  async toggleAccountStatus(id) {
    try {
      const res = await App.api('api/admin_accounting.php?action=toggle_account_status', 'POST', { id });
      App.toast(res.message, 'success');
      this.loadCOA();
    } catch (err) {
      App.toast(err.message, 'error');
    }
  },

  // 3. Modal Buat Jurnal
  findAccountId(codes = [], fallbackTypes = []) {
    const active = this.accounts.filter(a => a.is_active);
    for (const c of codes) {
      const m = active.find(a => a.code === c);
      if (m) return m.id;
    }
    for (const t of fallbackTypes) {
      const m = active.find(a => a.account_type === t);
      if (m) return m.id;
    }
    return active[0]?.id || '';
  },

  openNewJournalModal() {
    const dateEl = document.getElementById('jrn-date');
    const descEl = document.getElementById('jrn-desc');
    const refEl = document.getElementById('jrn-ref-order');
    if (dateEl) dateEl.value = this.getLocalDateStr();
    if (descEl) descEl.value = '';
    if (refEl) refEl.value = '';
    const cashId = this.findAccountId(['1102', '1101'], ['aset']);
    const revId = this.findAccountId(['4102', '4101'], ['pendapatan']);
    this.journalLinesDraft = [
      { account_id: cashId, debit: '', credit: '' },
      { account_id: revId, debit: '', credit: '' }
    ];
    this.renderJournalLinesTable();
    App.showModal('modal-create-journal');
  },

  applyJournalPreset(preset) {
    const cashOp = this.findAccountId(['1102', '1101'], ['aset']);
    const map = {
      commission: { desc: 'Penerimaan pendapatan komisi marketplace', d: cashOp, k: this.findAccountId(['4102'], ['pendapatan']) },
      ads: { desc: 'Pendapatan pemasangan banner/iklan toko', d: cashOp, k: this.findAccountId(['4101'], ['pendapatan']) },
      server: { desc: 'Pembayaran biaya server & cloud bulanan', d: this.findAccountId(['6102', '6101'], ['beban']), k: cashOp },
      marketing: { desc: 'Biaya promosi & pemasaran platform', d: this.findAccountId(['6103', '6101'], ['beban']), k: cashOp },
      capital: { desc: 'Setoran modal operasional platform', d: cashOp, k: this.findAccountId(['3101'], ['ekuitas']) }
    };
    const cfg = map[preset];
    if (!cfg) return;
    const descEl = document.getElementById('jrn-desc');
    if (descEl) descEl.value = cfg.desc;
    this.journalLinesDraft = [
      { account_id: cfg.d, debit: '', credit: '' },
      { account_id: cfg.k, debit: '', credit: '' }
    ];
    this.renderJournalLinesTable();
  },

  addJournalLine() {
    this.journalLinesDraft.push({ account_id: this.accounts[0]?.id || '', debit: '', credit: '' });
    this.renderJournalLinesTable();
  },

  removeJournalLine(idx) {
    if (this.journalLinesDraft.length <= 2) return;
    this.journalLinesDraft.splice(idx, 1);
    this.renderJournalLinesTable();
  },

  renderJournalLinesTable() {
    const tbody = document.getElementById('journal-lines-tbody');
    if (!tbody) return;
    const opts = this.accounts.filter(a => a.is_active).map(a =>
      `<option value="${a.id}">${App.escapeHtml(a.code)} - ${App.escapeHtml(a.name)}</option>`
    ).join('');

    tbody.innerHTML = this.journalLinesDraft.map((l, idx) => `
      <tr>
        <td data-label="Akun">
          <select id="adm-jrn-acc-${idx}" name="account_id_${idx}" class="form-control" aria-label="Akun baris ${idx + 1}" style="font-size:12px;" onchange="AdminAccounting.journalLinesDraft[${idx}].account_id=this.value">
            ${opts}
          </select>
        </td>
        <td data-label="Debit"><input type="number" id="adm-jrn-deb-${idx}" name="debit_${idx}" class="form-control" aria-label="Debit baris ${idx + 1}" style="text-align:right; font-size:12px;" min="0" step="1" value="${l.debit}" oninput="AdminAccounting.journalLinesDraft[${idx}].debit=this.value; AdminAccounting.updateLiveBalance();"></td>
        <td data-label="Kredit"><input type="number" id="adm-jrn-crd-${idx}" name="credit_${idx}" class="form-control" aria-label="Kredit baris ${idx + 1}" style="text-align:right; font-size:12px;" min="0" step="1" value="${l.credit}" oninput="AdminAccounting.journalLinesDraft[${idx}].credit=this.value; AdminAccounting.updateLiveBalance();"></td>
        <td data-label="Aksi">${this.journalLinesDraft.length > 2 ? `<button type="button" class="btn btn-secondary btn-sm" aria-label="Hapus baris ${idx + 1}" onclick="AdminAccounting.removeJournalLine(${idx})">&times;</button>` : ''}</td>
      </tr>
    `).join('');

    const selects = tbody.querySelectorAll('select');
    this.journalLinesDraft.forEach((l, i) => {
      if (selects[i] && l.account_id) selects[i].value = String(l.account_id);
    });
    this.updateLiveBalance();
  },

  updateLiveBalance() {
    let deb = 0;
    let crd = 0;
    this.journalLinesDraft.forEach(l => {
      deb += parseFloat(l.debit) || 0;
      crd += parseFloat(l.credit) || 0;
    });
    const debEl = document.getElementById('jrn-live-debit');
    const crdEl = document.getElementById('jrn-live-credit');
    const badge = document.getElementById('jrn-live-badge');
    const btn = document.getElementById('btn-submit-journal');
    if (debEl) debEl.textContent = App.formatRupiah(deb);
    if (crdEl) crdEl.textContent = App.formatRupiah(crd);
    const ok = deb > 0 && Math.abs(deb - crd) < 0.01;
    if (badge) {
      badge.className = `badge ${ok ? 'badge-success' : 'badge-danger'}`;
      badge.textContent = ok ? 'SEIMBANG' : 'BELUM SEIMBANG';
    }
    if (btn) btn.disabled = !ok;
  },

  async submitJournalEntry(e) {
    e.preventDefault();
    const lines = this.journalLinesDraft.map(l => ({
      account_id: parseInt(l.account_id, 10),
      debit: parseFloat(l.debit) || 0,
      credit: parseFloat(l.credit) || 0
    })).filter(l => l.debit > 0 || l.credit > 0);

    try {
      const res = await App.api('api/admin_accounting.php?action=create_journal_entry', 'POST', {
        entry_date: document.getElementById('jrn-date').value,
        description: document.getElementById('jrn-desc').value.trim(),
        order_reference_number: document.getElementById('jrn-ref-order').value.trim(),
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

  // 4. Buku Besar
  async loadLedger() {
    const pane = document.getElementById('me-pane-ledger');
    if (!pane) return;
    pane.innerHTML = '<div style="text-align:center; padding:32px;">Memuat buku besar...</div>';

    try {
      if (this.ledgerDetailAccountId) {
        const res = await App.api(this.buildApiUrl('general_ledger', { account_id: this.ledgerDetailAccountId }));
        const acc = res.account || {};
        const entries = res.entries || [];
        pane.innerHTML = `
          <div style="display:flex; justify-content:space-between; align-items:center; flex-wrap:wrap; gap:12px; margin-bottom:16px;">
            <div>
              <button type="button" class="btn btn-secondary btn-sm" onclick="AdminAccounting.ledgerDetailAccountId=null; AdminAccounting.loadLedger();">&larr; Semua Akun</button>
              <h2 style="font-size:20px; font-weight:700; margin:8px 0 0;">${App.escapeHtml(acc.code)} - ${App.escapeHtml(acc.name)}</h2>
            </div>
            <div style="text-align:right;">
              <div style="font-size:12px; color:var(--color-muted);">Saldo Akhir (${App.escapeHtml(acc.normal_balance || 'Debit')})</div>
              <div style="font-size:22px; font-weight:800; color:var(--color-primary);">${App.formatRupiah(res.ending_balance || 0)}</div>
            </div>
          </div>
          <div style="margin-bottom:16px;">${this.renderPeriodFilterBar()}</div>
          <div class="card">
            <div class="card-body" style="padding:0; overflow-x:auto;">
              <div class="desktop-table-view">
                <table class="table" style="margin:0;">
                  <thead>
                    <tr><th>Tanggal</th><th>No. Bukti</th><th>Keterangan</th><th class="number-cell">Debit</th><th class="number-cell">Kredit</th><th class="number-cell">Saldo</th></tr>
                  </thead>
                  <tbody>
                    <tr>
                      <td colspan="5"><em>Saldo Awal Periode</em></td>
                      <td class="number-cell"><strong>${App.formatRupiah(res.opening_balance || 0)}</strong></td>
                    </tr>
                    ${entries.map(en => `
                      <tr>
                        <td>${App.formatDate(en.entry_date)}</td>
                        <td><strong>${App.escapeHtml(en.entry_number)}</strong></td>
                        <td>${App.escapeHtml(en.description)}</td>
                        <td class="number-cell">${en.debit > 0 ? App.formatRupiah(en.debit) : '-'}</td>
                        <td class="number-cell">${en.credit > 0 ? App.formatRupiah(en.credit) : '-'}</td>
                        <td class="number-cell"><strong>${App.formatRupiah(en.running_balance)}</strong></td>
                      </tr>
                    `).join('')}
                  </tbody>
                </table>
              </div>
              <div class="mobile-cards-view" style="padding:12px;">
                <div class="mobile-data-card">
                  <div class="mobile-data-card-header">
                    <span class="mobile-data-card-title">Saldo Awal Periode</span>
                    <strong>${App.formatRupiah(res.opening_balance || 0)}</strong>
                  </div>
                </div>
                ${entries.map(en => `
                  <div class="mobile-data-card">
                    <div class="mobile-data-card-header">
                      <div>
                        <div class="mobile-data-card-title">${App.escapeHtml(en.entry_number)}</div>
                        <div class="mobile-data-card-meta">${App.formatDate(en.entry_date)}</div>
                      </div>
                      <strong>${App.formatRupiah(en.running_balance)}</strong>
                    </div>
                    <div style="font-size:12px; color:var(--color-muted); margin-bottom:4px;">${App.escapeHtml(en.description)}</div>
                    <div style="font-size:11.5px; display:flex; justify-content:space-between;">
                      <span>Debit: ${en.debit > 0 ? App.formatRupiah(en.debit) : '-'}</span>
                      <span>Kredit: ${en.credit > 0 ? App.formatRupiah(en.credit) : '-'}</span>
                    </div>
                  </div>
                `).join('')}
              </div>
            </div>
          </div>
        `;
        return;
      }

      const res = await App.api(this.buildApiUrl('general_ledger_overview'));
      const accs = res.accounts || [];
      pane.innerHTML = `
        <div style="margin-bottom:16px;">
          <h2 style="font-size:20px; font-weight:700; margin:0;">Buku Besar Platform</h2>
          <div style="font-size:13px; color:var(--color-muted);">Klik salah satu akun untuk melihat rincian mutasi saldo berjalan.</div>
        </div>
        <div style="margin-bottom:16px;">${this.renderPeriodFilterBar()}</div>
        <div class="card">
          <div class="card-body" style="padding:0; overflow-x:auto;">
            <div class="desktop-table-view">
              <table class="table" style="margin:0;">
                <thead>
                  <tr><th>Kode</th><th>Nama Akun</th><th class="number-cell">Total Debit</th><th class="number-cell">Total Kredit</th><th class="number-cell">Saldo Akhir</th><th style="text-align:right;">Rincian</th></tr>
                </thead>
                <tbody>
                  ${accs.map(a => `
                    <tr>
                      <td><strong>${App.escapeHtml(a.code)}</strong></td>
                      <td>${App.escapeHtml(a.name)}</td>
                      <td class="number-cell">${App.formatRupiah(a.total_debit)}</td>
                      <td class="number-cell">${App.formatRupiah(a.total_credit)}</td>
                      <td class="number-cell"><strong>${App.formatRupiah(a.ending_balance)}</strong></td>
                      <td style="text-align:right;"><button type="button" class="btn btn-secondary btn-sm" onclick="AdminAccounting.ledgerDetailAccountId=${a.id}; AdminAccounting.loadLedger();">Lihat Mutasi</button></td>
                    </tr>
                  `).join('')}
                </tbody>
              </table>
            </div>
            <div class="mobile-cards-view" style="padding:12px;">
              ${accs.map(a => `
                <div class="mobile-data-card">
                  <div class="mobile-data-card-header">
                    <div>
                      <div class="mobile-data-card-title">${App.escapeHtml(a.code)} &bull; ${App.escapeHtml(a.name)}</div>
                      <div class="mobile-data-card-meta">D: ${App.formatRupiah(a.total_debit)} | K: ${App.formatRupiah(a.total_credit)}</div>
                    </div>
                    <strong>${App.formatRupiah(a.ending_balance)}</strong>
                  </div>
                  <button type="button" class="btn btn-secondary btn-sm btn-block" onclick="AdminAccounting.ledgerDetailAccountId=${a.id}; AdminAccounting.loadLedger();">Lihat Mutasi</button>
                </div>
              `).join('')}
            </div>
          </div>
        </div>
      `;
    } catch (err) {
      pane.innerHTML = `<div style="color:var(--color-danger); padding:24px;">Gagal memuat buku besar: ${App.escapeHtml(err.message)}</div>`;
    }
  },

  // 5. Neraca Saldo
  async loadTrialBalance() {
    const pane = document.getElementById('me-pane-trial_balance');
    if (!pane) return;
    pane.innerHTML = '<div style="text-align:center; padding:32px;">Menghitung neraca saldo...</div>';

    try {
      const res = await App.api(this.buildApiUrl('trial_balance'));
      const rows = res.rows || [];
      pane.innerHTML = `
        <div style="display:flex; justify-content:space-between; align-items:center; flex-wrap:wrap; gap:12px; margin-bottom:16px;">
          <div>
            <h2 style="font-size:20px; font-weight:700; margin:0;">Neraca Saldo Platform</h2>
            <div style="font-size:13px; color:var(--color-muted);">Verifikasi keseimbangan posisi saldo kumulatif Debit &amp; Kredit seluruh akun platform hingga tanggal akhir periode terpilih.</div>
          </div>
          <span class="badge ${res.is_balanced ? 'badge-success' : 'badge-danger'}">${res.is_balanced ? 'SEIMBANG (BALANCED)' : 'TIDAK SEIMBANG'}</span>
        </div>
        <div style="margin-bottom:16px;">${this.renderPeriodFilterBar()}</div>
        <div class="card">
          <div class="card-body" style="padding:0; overflow-x:auto;">
            <div class="desktop-table-view">
              <table class="table" style="margin:0;">
                <thead>
                  <tr><th>Kode</th><th>Nama Akun</th><th class="number-cell">Saldo Debit</th><th class="number-cell">Saldo Kredit</th></tr>
                </thead>
                <tbody>
                  ${rows.map(r => `
                    <tr>
                      <td><strong>${App.escapeHtml(r.code)}</strong></td>
                      <td>${App.escapeHtml(r.name)}</td>
                      <td class="number-cell">${r.balance_debit > 0 ? App.formatRupiah(r.balance_debit) : '-'}</td>
                      <td class="number-cell">${r.balance_credit > 0 ? App.formatRupiah(r.balance_credit) : '-'}</td>
                    </tr>
                  `).join('')}
                  <tr style="background:var(--color-paper); font-weight:800;">
                    <td colspan="2">TOTAL NERACA SALDO</td>
                    <td class="number-cell">${App.formatRupiah(res.total_debit || 0)}</td>
                    <td class="number-cell">${App.formatRupiah(res.total_credit || 0)}</td>
                  </tr>
                </tbody>
              </table>
            </div>
            <div class="mobile-cards-view" style="padding:12px;">
              ${rows.map(r => `
                <div class="mobile-data-card">
                  <div class="mobile-data-card-header">
                    <div class="mobile-data-card-title">${App.escapeHtml(r.code)} &bull; ${App.escapeHtml(r.name)}</div>
                  </div>
                  <div style="font-size:12px; display:flex; justify-content:space-between;">
                    <span>Debit: <strong>${r.balance_debit > 0 ? App.formatRupiah(r.balance_debit) : '-'}</strong></span>
                    <span>Kredit: <strong>${r.balance_credit > 0 ? App.formatRupiah(r.balance_credit) : '-'}</strong></span>
                  </div>
                </div>
              `).join('')}
              <div class="mobile-data-card" style="background:var(--color-paper);">
                <div class="mobile-data-card-title" style="margin-bottom:4px;">TOTAL NERACA SALDO</div>
                <div style="font-size:12.5px; display:flex; justify-content:space-between;">
                  <span>D: <strong>${App.formatRupiah(res.total_debit || 0)}</strong></span>
                  <span>K: <strong>${App.formatRupiah(res.total_credit || 0)}</strong></span>
                </div>
              </div>
            </div>
          </div>
        </div>
      `;
    } catch (err) {
      pane.innerHTML = `<div style="color:var(--color-danger); padding:24px;">Gagal memuat neraca saldo: ${App.escapeHtml(err.message)}</div>`;
    }
  },

  // 6. Laporan Keuangan (Laba Rugi & Neraca)
  async loadReports() {
    const pane = document.getElementById('me-pane-reports');
    if (!pane) return;
    pane.innerHTML = '<div style="text-align:center; padding:32px;">Menyusun laporan keuangan platform...</div>';

    try {
      const [inc, bs] = await Promise.all([
        App.api(this.buildApiUrl('income_statement')),
        App.api(this.buildApiUrl('balance_sheet'))
      ]);
      this._lastReports = { inc, bs };

      pane.innerHTML = `
        <div style="display:flex; justify-content:space-between; align-items:center; flex-wrap:wrap; gap:12px; margin-bottom:16px;">
          <div>
            <h2 style="font-size:20px; font-weight:700; margin:0;">Laporan Keuangan Platform</h2>
            <div style="font-size:13px; color:var(--color-muted);">Laporan Laba Rugi &amp; Posisi Keuangan (Neraca) Entitas Platform.</div>
          </div>
          <div style="display:flex; gap:8px; flex-wrap:wrap;" class="no-print">
            <button type="button" class="btn btn-secondary btn-sm" onclick="window.print()">Cetak / PDF</button>
            <button type="button" class="btn btn-secondary btn-sm" onclick="AdminAccounting.exportReportsCsv()">Export CSV</button>
          </div>
        </div>
        <div style="margin-bottom:16px;">${this.renderPeriodFilterBar()}</div>

        <div class="input-row input-row-2">
          <!-- Laba Rugi -->
          <div class="card">
            <div class="card-header"><h3 class="card-title">Laporan Laba Rugi Platform</h3></div>
            <div class="card-body">
              <div style="font-size:12px; font-weight:700; color:var(--color-muted); margin-bottom:6px;">PENDAPATAN</div>
              ${(inc.revenues || []).map(r => `<div style="display:flex; justify-content:space-between; padding:4px 0; font-size:13px;"><span>${App.escapeHtml(r.code)} ${App.escapeHtml(r.name)}</span><strong>${App.formatRupiah(r.amount)}</strong></div>`).join('')}
              <div style="display:flex; justify-content:space-between; border-top:1px solid var(--color-border); padding:8px 0; margin:6px 0 14px; font-weight:700;">
                <span>Total Pendapatan</span><span>${App.formatRupiah(inc.total_revenue || 0)}</span>
              </div>

              <div style="font-size:12px; font-weight:700; color:var(--color-muted); margin-bottom:6px;">BEBAN OPERASIONAL</div>
              ${(inc.expenses || []).map(x => `<div style="display:flex; justify-content:space-between; padding:4px 0; font-size:13px;"><span>${App.escapeHtml(x.code)} ${App.escapeHtml(x.name)}</span><strong>${App.formatRupiah(x.amount)}</strong></div>`).join('')}
              <div style="display:flex; justify-content:space-between; border-top:1px solid var(--color-border); padding:8px 0; margin:6px 0 14px; font-weight:700;">
                <span>Total Beban</span><span>${App.formatRupiah(inc.total_expense || 0)}</span>
              </div>

              <div style="display:flex; justify-content:space-between; padding:12px; border-radius:10px; background:var(--color-paper); border:1px solid var(--color-border); font-weight:800; font-size:15px;">
                <span>Laba Bersih Platform</span>
                <span style="color:${(inc.net_income || 0) >= 0 ? 'var(--color-success)' : 'var(--color-danger)'};">${App.formatRupiah(inc.net_income || 0)}</span>
              </div>
            </div>
          </div>

          <!-- Neraca -->
          <div class="card">
            <div class="card-header" style="display:flex; justify-content:space-between; align-items:center;">
              <h3 class="card-title">Neraca (Posisi Keuangan)</h3>
              <span class="badge ${bs.is_balanced ? 'badge-success' : 'badge-danger'}">${bs.is_balanced ? 'Seimbang' : 'Selisih'}</span>
            </div>
            <div class="card-body">
              <div style="font-size:12px; font-weight:700; color:var(--color-muted); margin-bottom:6px;">ASET</div>
              ${(bs.assets || []).map(a => `<div style="display:flex; justify-content:space-between; padding:4px 0; font-size:13px;"><span>${App.escapeHtml(a.code)} ${App.escapeHtml(a.name)}</span><strong>${App.formatRupiah(a.amount)}</strong></div>`).join('')}
              <div style="display:flex; justify-content:space-between; border-top:1px solid var(--color-border); padding:8px 0; margin:6px 0 14px; font-weight:700;">
                <span>Total Aset</span><span>${App.formatRupiah(bs.total_assets || 0)}</span>
              </div>

              <div style="font-size:12px; font-weight:700; color:var(--color-muted); margin-bottom:6px;">LIABILITAS &amp; EKUITAS</div>
              ${(bs.liabilities || []).map(l => `<div style="display:flex; justify-content:space-between; padding:4px 0; font-size:13px;"><span>${App.escapeHtml(l.code)} ${App.escapeHtml(l.name)}</span><strong>${App.formatRupiah(l.amount)}</strong></div>`).join('')}
              ${(bs.equities || []).map(q => `<div style="display:flex; justify-content:space-between; padding:4px 0; font-size:13px;"><span>${App.escapeHtml(q.code)} ${App.escapeHtml(q.name)}</span><strong>${App.formatRupiah(q.amount)}</strong></div>`).join('')}
              ${Number(bs.retained_earnings || 0) !== 0 ? `
                <div style="display:flex; justify-content:space-between; padding:4px 0; font-size:13px;">
                  <span>Laba Ditahan (Periode Lalu)</span><strong>${App.formatRupiah(bs.retained_earnings || 0)}</strong>
                </div>
              ` : ''}
              <div style="display:flex; justify-content:space-between; padding:4px 0; font-size:13px;">
                <span>Laba Tahun Berjalan</span><strong>${App.formatRupiah(bs.current_earnings || 0)}</strong>
              </div>
              <div style="display:flex; justify-content:space-between; border-top:1px solid var(--color-border); padding:8px 0; margin-top:6px; font-weight:800;">
                <span>Total Liabilitas &amp; Ekuitas</span><span>${App.formatRupiah(bs.total_liabilities_and_equity || 0)}</span>
              </div>
            </div>
          </div>
        </div>
      `;
    } catch (err) {
      pane.innerHTML = `<div style="color:var(--color-danger); padding:24px;">Gagal memuat laporan keuangan: ${App.escapeHtml(err.message)}</div>`;
    }
  },

  exportReportsCsv() {
    if (!this._lastReports) return;
    const { inc, bs } = this._lastReports;
    const rows = [
      ['PRELOVEDIA PLATFORM - LAPORAN KEUANGAN'],
      [],
      ['=== 1. LABA RUGI PLATFORM ==='],
      ['Kode', 'Akun', 'Jumlah (Rp)'],
      ...(inc.revenues || []).map(r => [r.code, r.name, Number(r.amount || 0)]),
      ['', 'Total Pendapatan', Number(inc.total_revenue || 0)],
      ...(inc.expenses || []).map(x => [x.code, x.name, Number(x.amount || 0)]),
      ['', 'Total Beban', Number(inc.total_expense || 0)],
      ['', 'Laba Bersih Platform', Number(inc.net_income || 0)],
      [],
      ['=== 2. NERACA (POSISI KEUANGAN) ==='],
      ['Kode', 'Akun', 'Jumlah (Rp)'],
      ...(bs.assets || []).map(a => [a.code, a.name, Number(a.amount || 0)]),
      ['', 'Total Aset', Number(bs.total_assets || 0)],
      ...(bs.liabilities || []).map(l => [l.code, l.name, Number(l.amount || 0)]),
      ['', 'Total Liabilitas', Number(bs.total_liabilities || 0)],
      ...(bs.equities || []).map(q => [q.code, q.name, Number(q.amount || 0)]),
      ['', 'Laba Ditahan (Periode Lalu)', Number(bs.retained_earnings || 0)],
      ['', 'Laba Tahun Berjalan', Number(bs.current_earnings || 0)],
      ['', 'Total Ekuitas', Number(bs.total_equity || 0)],
      ['', 'Total Liabilitas & Ekuitas', Number(bs.total_liabilities_and_equity || 0)],
      ['', 'Status Neraca', bs.is_balanced ? 'SEIMBANG' : 'SELISIH']
    ];
    const safeCell = (v) => {
      const raw = String(v ?? '');
      const escaped = /^[=+\-@\t\r]/.test(raw) ? "'" + raw : raw;
      return `"${escaped.replace(/"/g, '""')}"`;
    };
    const csv = '\uFEFF' + rows.map(r => r.map(safeCell).join(',')).join('\n');
    const blob = new Blob([csv], { type: 'text/csv;charset=utf-8;' });
    const url = URL.createObjectURL(blob);
    const a = document.createElement('a');
    a.href = url;
    a.download = `prelovedia-admin-erp-${this.getLocalDateStr()}.csv`;
    document.body.appendChild(a);
    a.click();
    a.remove();
    setTimeout(() => URL.revokeObjectURL(url), 1500);
  }
};

window.AdminAccounting = AdminAccounting;
