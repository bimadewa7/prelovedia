/**
 * Prelovedia Escrow Commission, Vendor Wallet/Withdraw, & Admin Operational CMS + Mini ERP
 * - Tiered Global Commission: < Rp 100.000 => Flat Rp 3.000; >= Rp 100.000 => 5% Cap Rp 50.000
 * - Admin approves/rejects buyer payments with proof inspection, processes vendor withdrawals,
 *   and monitors Platform Mini ERP SAK EMKM (Kas Escrow vs Utang Titipan Vendor vs Pendapatan Komisi).
 */
(function (global) {
  'use strict';

  function esc(str) {
    return String(str == null ? '' : str)
      .replace(/&/g, '&amp;').replace(/</g, '&lt;').replace(/>/g, '&gt;')
      .replace(/"/g, '&quot;').replace(/'/g, '&#39;');
  }

  function rp(n) {
    return 'Rp ' + Math.round(Number(n || 0)).toLocaleString('id-ID');
  }

  async function callEscrow(action, payload = {}) {
    if (!global.SupabaseAPI || !global.SupabaseAPI.isEnabled()) {
      throw new Error('Koneksi backend belum aktif.');
    }
    return await global.SupabaseAPI.handleRequest(`api/escrow.php?action=${action}`, 'POST', payload);
  }

  async function fetchUser() {
    if (!global.SupabaseAPI || !global.SupabaseAPI.isEnabled()) return null;
    const res = await global.SupabaseAPI.handleRequest('api/auth.php?action=me', 'GET');
    return res && res.user ? res.user : null;
  }

  function ensureModal(id) {
    let el = document.getElementById(id);
    if (el) return el;
    el = document.createElement('div');
    el.id = id;
    el.style.cssText = 'position:fixed;inset:0;z-index:1250;display:none;align-items:center;justify-content:center;padding:16px;background:var(--modal-backdrop,rgba(0,0,0,0.68));backdrop-filter:blur(3px);';
    el.addEventListener('click', (e) => {
      if (e.target === el) el.style.display = 'none';
    });
    document.body.appendChild(el);
    return el;
  }

  // =========================================================================
  // 1. VENDOR WALLET & WITHDRAW MODAL
  // =========================================================================
  async function openVendorWallet() {
    const modal = ensureModal('plv-vendor-wallet-modal');
    modal.innerHTML = `<div style="background:var(--fm-surface);color:var(--fm-ink);padding:28px;border-radius:18px;border:1px solid var(--fm-border);">Memuat Dompet Penjual...</div>`;
    modal.style.display = 'flex';

    try {
      const [wRes, cfgRes] = await Promise.all([
        callEscrow('vendor_get_wallet'),
        callEscrow('get_platform_settings')
      ]);
      if (!wRes || !wRes.success) throw new Error((wRes && wRes.message) || 'Gagal memuat dompet.');
      const w = wRes.wallet;
      const cfg = (cfgRes && cfgRes.settings) || {};
      const list = Array.isArray(wRes.withdrawals) ? wRes.withdrawals : [];

      modal.innerHTML = `
        <div style="width:100%;max-width:760px;max-height:92vh;overflow-y:auto;background:var(--fm-surface);color:var(--fm-ink);border:1px solid var(--fm-border);border-radius:18px;box-shadow:var(--shadow-popover);padding:24px;">
          <div style="display:flex;justify-content:space-between;align-items:center;margin-bottom:16px;">
            <div>
              <h2 style="margin:0;font-family:var(--font-display);font-size:20px;font-weight:800;">Dompet Penjual &amp; Withdraw</h2>
              <p style="margin:4px 0 0;font-size:12px;color:var(--fm-subtle);">Komisi platform: Flat ${rp(cfg.commission_flat_fee || 3000)} (&lt; ${rp(cfg.commission_threshold || 100000)}) | ${cfg.commission_rate || 5}% maks ${rp(cfg.commission_cap || 50000)} (&ge; ${rp(cfg.commission_threshold || 100000)})</p>
            </div>
            <button type="button" id="plv-vw-close" style="width:36px;height:36px;border-radius:9999px;border:1px solid var(--fm-border);background:var(--fm-muted-surface);color:var(--fm-ink);cursor:pointer;font-size:18px;">&times;</button>
          </div>

          <div id="plv-vw-msg" style="display:none;margin-bottom:12px;padding:10px 14px;border-radius:10px;font-size:13px;font-weight:600;"></div>

          <div style="display:grid;grid-template-columns:repeat(auto-fit,minmax(160px,1fr));gap:12px;margin-bottom:18px;">
            <div style="padding:14px;border-radius:12px;border:1px solid var(--fm-border);background:var(--fm-primary-soft);">
              <div style="font-size:12px;color:var(--fm-subtle);">Saldo Siap Tarik</div>
              <div style="font-size:20px;font-weight:800;color:var(--fm-primary);margin-top:4px;">${rp(w.wallet_balance)}</div>
            </div>
            <div style="padding:14px;border-radius:12px;border:1px solid var(--fm-border);background:var(--fm-bg);">
              <div style="font-size:12px;color:var(--fm-subtle);">Dana di Escrow</div>
              <div style="font-size:18px;font-weight:800;margin-top:4px;">${rp(w.escrow_held_total)}</div>
            </div>
            <div style="padding:14px;border-radius:12px;border:1px solid var(--fm-border);background:var(--fm-bg);">
              <div style="font-size:12px;color:var(--fm-subtle);">Menunggu Transfer Admin</div>
              <div style="font-size:18px;font-weight:800;color:var(--color-warning);margin-top:4px;">${rp(w.pending_withdraw)}</div>
            </div>
            <div style="padding:14px;border-radius:12px;border:1px solid var(--fm-border);background:var(--fm-bg);">
              <div style="font-size:12px;color:var(--fm-subtle);">Total Komisi Terpotong</div>
              <div style="font-size:18px;font-weight:800;margin-top:4px;">${rp(w.total_commission_paid)}</div>
            </div>
          </div>

          <div style="display:grid;grid-template-columns:repeat(auto-fit,minmax(280px,1fr));gap:16px;margin-bottom:20px;">
            <form id="plv-vw-bank-form" style="padding:16px;border-radius:14px;border:1px solid var(--fm-border);background:var(--fm-bg);display:flex;flex-direction:column;gap:10px;">
              <strong style="font-size:14px;">1. Rekening Tujuan Pencairan</strong>
              <input id="vw-bank" type="text" required value="${esc(w.payout_bank_name)}" placeholder="Nama Bank / E-Wallet (BCA, Mandiri, BRI...)" style="padding:9px 12px;border-radius:9px;border:1px solid var(--fm-border);font-size:13px;">
              <input id="vw-acc" type="text" required value="${esc(w.payout_account_number)}" placeholder="Nomor Rekening" style="padding:9px 12px;border-radius:9px;border:1px solid var(--fm-border);font-size:13px;">
              <input id="vw-holder" type="text" required value="${esc(w.payout_account_holder)}" placeholder="Atas Nama Pemilik Rekening" style="padding:9px 12px;border-radius:9px;border:1px solid var(--fm-border);font-size:13px;">
              <button type="submit" style="padding:9px 14px;border-radius:9999px;border:1px solid var(--fm-border-strong);background:var(--fm-surface);color:var(--fm-ink);font-weight:700;font-size:13px;cursor:pointer;">Simpan Rekening</button>
            </form>

            <form id="plv-vw-req-form" style="padding:16px;border-radius:14px;border:1px solid var(--fm-border);background:var(--fm-bg);display:flex;flex-direction:column;gap:10px;">
              <strong style="font-size:14px;">2. Ajukan Request Withdraw</strong>
              <div style="font-size:12px;color:var(--fm-subtle);">Minimal penarikan: <strong>${rp(w.min_withdraw_amount)}</strong>. Dana sudah bersih (komisi telah dipotong otomatis saat order selesai).</div>
              <input id="vw-amount" type="number" min="${w.min_withdraw_amount}" max="${w.wallet_balance}" required value="${w.wallet_balance >= w.min_withdraw_amount ? Math.floor(w.wallet_balance) : ''}" placeholder="Nominal Withdraw (Rp)" style="padding:10px 12px;border-radius:9px;border:1px solid var(--fm-border);font-size:14px;font-weight:700;">
              <button type="submit" style="padding:10px 16px;border-radius:9999px;border:none;background:var(--fm-primary);color:#fff;font-weight:700;font-size:13px;cursor:pointer;">Ajukan Pencairan Dana</button>
            </form>
          </div>

          <strong style="display:block;font-size:14px;margin-bottom:8px;">Riwayat Penarikan Dana</strong>
          <div style="overflow-x:auto;border:1px solid var(--fm-border);border-radius:12px;">
            <table style="width:100%;border-collapse:collapse;font-size:13px;">
              <thead>
                <tr style="background:var(--color-table-header);text-align:left;">
                  <th style="padding:10px 12px;">Tanggal</th>
                  <th style="padding:10px 12px;">Rekening</th>
                  <th style="padding:10px 12px;">Nominal</th>
                  <th style="padding:10px 12px;">Status &amp; Ref</th>
                </tr>
              </thead>
              <tbody>
                ${list.length ? list.map((it) => `
                  <tr style="border-top:1px solid var(--fm-line);">
                    <td style="padding:10px 12px;">${new Date(it.requested_at).toLocaleDateString('id-ID')}</td>
                    <td style="padding:10px 12px;">${esc(it.bank_name)} - ${esc(it.account_number)}<br><small style="color:var(--fm-subtle);">${esc(it.account_holder)}</small></td>
                    <td style="padding:10px 12px;font-weight:700;">${rp(it.amount)}</td>
                    <td style="padding:10px 12px;">
                      <span style="padding:3px 9px;border-radius:9999px;font-size:11px;font-weight:700;background:${it.status === 'paid' ? 'var(--color-success-bg)' : it.status === 'rejected' ? 'var(--color-danger-bg)' : 'var(--color-warning-bg)'};color:${it.status === 'paid' ? 'var(--color-success)' : it.status === 'rejected' ? 'var(--color-danger)' : 'var(--color-warning)'};">${it.status === 'paid' ? 'Sudah Ditransfer' : it.status === 'rejected' ? 'Ditolak' : 'Menunggu Admin'}</span>
                      ${it.transfer_ref ? `<div style="font-size:11px;color:var(--fm-subtle);margin-top:3px;">Ref: ${esc(it.transfer_ref)}</div>` : ''}
                      ${it.admin_note ? `<div style="font-size:11px;color:var(--fm-subtle);">${esc(it.admin_note)}</div>` : ''}
                    </td>
                  </tr>`).join('') : `<tr><td colspan="4" style="padding:16px;text-align:center;color:var(--fm-subtle);">Belum ada riwayat penarikan.</td></tr>`}
              </tbody>
            </table>
          </div>
        </div>
      `;

      const msgEl = document.getElementById('plv-vw-msg');
      const setMsg = (txt, err) => {
        msgEl.style.display = 'block';
        msgEl.textContent = txt;
        msgEl.style.background = err ? 'var(--color-danger-bg)' : 'var(--color-success-bg)';
        msgEl.style.color = err ? 'var(--color-danger)' : 'var(--color-success)';
      };

      document.getElementById('plv-vw-close').onclick = () => { modal.style.display = 'none'; };

      document.getElementById('plv-vw-bank-form').addEventListener('submit', async (e) => {
        e.preventDefault();
        const r = await callEscrow('vendor_save_payout_account', {
          bank_name: document.getElementById('vw-bank').value,
          account_number: document.getElementById('vw-acc').value,
          account_holder: document.getElementById('vw-holder').value
        });
        setMsg(r.message || 'Tersimpan', !r.success);
      });

      document.getElementById('plv-vw-req-form').addEventListener('submit', async (e) => {
        e.preventDefault();
        const r = await callEscrow('vendor_request_withdraw', {
          amount: document.getElementById('vw-amount').value
        });
        setMsg(r.message || 'Diproses', !r.success);
        if (r.success) setTimeout(openVendorWallet, 800);
      });
    } catch (err) {
      modal.innerHTML = `<div style="background:var(--fm-surface);color:var(--color-danger);padding:24px;border-radius:16px;">${esc(err.message)}</div>`;
    }
  }

  // =========================================================================
  // 2. ADMIN OPERATIONAL CMS & MINI ERP MODAL
  // =========================================================================
  let adminTab = 'orders';
  let adminOrderFilter = 'all';
  let adminOrderQuery = '';
  let adminErpPeriod = 'all';
  let cachedOrders = [];

  async function openAdminHub(initialTab) {
    if (initialTab) adminTab = initialTab;
    const modal = ensureModal('plv-admin-hub-modal');
    modal.style.display = 'flex';
    modal.innerHTML = `<div style="background:var(--fm-surface);color:var(--fm-ink);padding:28px;border-radius:18px;border:1px solid var(--fm-border);">Memuat CMS Admin &amp; Mini ERP...</div>`;

    try {
      const [ordRes, wdRes, erpRes, cfgRes] = await Promise.all([
        callEscrow('admin_list_orders'),
        callEscrow('admin_list_withdrawals'),
        callEscrow('admin_get_erp', { period: adminErpPeriod }),
        callEscrow('get_platform_settings')
      ]);

      if (!ordRes || !ordRes.success) throw new Error((ordRes && ordRes.message) || 'Akses khusus Admin.');

      cachedOrders = ordRes.orders || [];
      const counts = ordRes.counts || {};
      const withdrawals = (wdRes && wdRes.withdrawals) || [];
      const pendingWdCount = withdrawals.filter((w) => w.status === 'pending').length;
      const erp = erpRes || {};
      const kpi = erp.kpi || {};
      const cfg = (cfgRes && cfgRes.settings) || {};

      const filteredOrders = cachedOrders.filter((o) => {
        if (adminOrderFilter === 'waiting_approval' && o.payment_status !== 'menunggu_verifikasi') return false;
        if (adminOrderFilter === 'ongoing' && !['menunggu_pembayaran', 'menunggu_verifikasi', 'diproses', 'dikirim'].includes(o.order_status)) return false;
        if (adminOrderFilter === 'completed' && o.order_status !== 'selesai') return false;
        if (adminOrderFilter === 'cancelled' && !['dibatalkan', 'dikembalikan'].includes(o.order_status)) return false;
        if (adminOrderQuery) {
          const q = adminOrderQuery.toLowerCase();
          const hay = `${o.order_number} ${o.buyer_name} ${o.store_name}`.toLowerCase();
          if (!hay.includes(q)) return false;
        }
        return true;
      });

      const tabBtn = (id, label, badge) => `
        <button type="button" data-atab="${id}" style="padding:9px 14px;border-radius:10px;border:none;font-size:13px;font-weight:700;cursor:pointer;display:inline-flex;align-items:center;gap:6px;background:${adminTab === id ? 'var(--fm-primary)' : 'transparent'};color:${adminTab === id ? '#fff' : 'var(--fm-muted)'};">
          ${label}${badge ? `<span style="padding:2px 7px;border-radius:9999px;font-size:11px;background:${adminTab === id ? 'rgba(255,255,255,0.22)' : 'var(--color-danger-bg)'};color:${adminTab === id ? '#fff' : 'var(--color-danger)'};">${badge}</span>` : ''}
        </button>`;

      let bodyHtml = '';

      if (adminTab === 'orders') {
        const fPill = (k, lbl, cnt) => `
          <button type="button" data-ofilter="${k}" style="padding:6px 12px;border-radius:9999px;border:1px solid var(--fm-border);font-size:12px;font-weight:700;cursor:pointer;background:${adminOrderFilter === k ? 'var(--fm-primary)' : 'var(--fm-bg)'};color:${adminOrderFilter === k ? '#fff' : 'var(--fm-muted)'};">${lbl} (${cnt || 0})</button>`;

        bodyHtml = `
          <div style="display:flex;flex-wrap:wrap;justify-content:space-between;gap:10px;margin-bottom:14px;">
            <div style="display:flex;flex-wrap:wrap;gap:6px;">
              ${fPill('all', 'Semua', counts.all)}
              ${fPill('waiting_approval', 'Perlu Approve Bayar', counts.waiting_approval)}
              ${fPill('ongoing', 'Berlangsung', counts.ongoing)}
              ${fPill('completed', 'Selesai', counts.completed)}
              ${fPill('cancelled', 'Batal/Refund', counts.cancelled)}
            </div>
            <input id="plv-adm-oq" type="search" value="${esc(adminOrderQuery)}" placeholder="Cari Order ID / Pembeli / Toko..." style="padding:7px 12px;border-radius:9999px;border:1px solid var(--fm-border);font-size:13px;min-width:230px;">
          </div>

          <div style="overflow-x:auto;border:1px solid var(--fm-border);border-radius:12px;">
            <table style="width:100%;border-collapse:collapse;font-size:12.5px;">
              <thead>
                <tr style="background:var(--color-table-header);text-align:left;">
                  <th style="padding:10px 12px;">Order &amp; Waktu</th>
                  <th style="padding:10px 12px;">Pembeli &amp; Toko</th>
                  <th style="padding:10px 12px;">Status Order / Escrow</th>
                  <th style="padding:10px 12px;">Total Bayar</th>
                  <th style="padding:10px 12px;">Komisi Platform</th>
                  <th style="padding:10px 12px;">Hak Bersih Vendor</th>
                  <th style="padding:10px 12px;">Aksi</th>
                </tr>
              </thead>
              <tbody>
                ${filteredOrders.length ? filteredOrders.map((o) => `
                  <tr style="border-top:1px solid var(--fm-line);">
                    <td style="padding:10px 12px;"><strong>${esc(o.order_number)}</strong><br><small style="color:var(--fm-subtle);">${new Date(o.created_at).toLocaleString('id-ID')}</small></td>
                    <td style="padding:10px 12px;">${esc(o.buyer_name)}<br><small style="color:var(--fm-primary);font-weight:600;">${esc(o.store_name)}</small></td>
                    <td style="padding:10px 12px;">
                      <span style="padding:3px 8px;border-radius:9999px;font-size:11px;font-weight:700;background:var(--fm-primary-soft);color:var(--fm-primary);">${esc(o.order_status)}</span>
                      <div style="font-size:11px;color:var(--fm-subtle);margin-top:3px;">Bayar: <strong>${esc(o.payment_status)}</strong> | Escrow: ${esc(o.escrow_status)}</div>
                    </td>
                    <td style="padding:10px 12px;font-weight:700;">${rp(o.total)}</td>
                    <td style="padding:10px 12px;color:var(--color-success);font-weight:700;">${rp(o.commission_amount)}<br><small style="color:var(--fm-subtle);font-weight:400;">${o.commission_type === 'flat' ? 'Flat <100rb' : o.commission_rate + '% (Cap)'}</small></td>
                    <td style="padding:10px 12px;font-weight:700;">${rp(o.vendor_net_amount)}</td>
                    <td style="padding:10px 12px;">
                      <button type="button" data-odetail="${o.id}" style="padding:6px 11px;border-radius:8px;border:none;background:${o.payment_status === 'menunggu_verifikasi' ? 'var(--fm-primary)' : 'var(--fm-muted-surface)'};color:${o.payment_status === 'menunggu_verifikasi' ? '#fff' : 'var(--fm-ink)'};font-size:12px;font-weight:700;cursor:pointer;">${o.payment_status === 'menunggu_verifikasi' ? 'Cek & Approve' : 'Detail'}</button>
                    </td>
                  </tr>`).join('') : `<tr><td colspan="7" style="padding:20px;text-align:center;color:var(--fm-subtle);">Tidak ada transaksi pada filter ini.</td></tr>`}
              </tbody>
            </table>
          </div>
          <div id="plv-adm-order-detail-box" style="margin-top:16px;"></div>
        `;
      } else if (adminTab === 'withdrawals') {
        bodyHtml = `
          <div style="overflow-x:auto;border:1px solid var(--fm-border);border-radius:12px;">
            <table style="width:100%;border-collapse:collapse;font-size:13px;">
              <thead>
                <tr style="background:var(--color-table-header);text-align:left;">
                  <th style="padding:10px 12px;">Tanggal</th>
                  <th style="padding:10px 12px;">Toko Vendor</th>
                  <th style="padding:10px 12px;">Rekening Tujuan</th>
                  <th style="padding:10px 12px;">Nominal Transfer (Bersih)</th>
                  <th style="padding:10px 12px;">Status / Aksi</th>
                </tr>
              </thead>
              <tbody>
                ${withdrawals.length ? withdrawals.map((w) => `
                  <tr style="border-top:1px solid var(--fm-line);">
                    <td style="padding:10px 12px;">${new Date(w.requested_at).toLocaleString('id-ID')}</td>
                    <td style="padding:10px 12px;"><strong>${esc(w.store_name)}</strong><br><small style="color:var(--fm-subtle);">${esc(w.owner_name)}</small></td>
                    <td style="padding:10px 12px;"><strong>${esc(w.bank_name)}</strong><br>${esc(w.account_number)} a.n. ${esc(w.account_holder)}</td>
                    <td style="padding:10px 12px;font-weight:800;color:var(--fm-primary);font-size:14px;">${rp(w.amount)}</td>
                    <td style="padding:10px 12px;">
                      ${w.status === 'pending' ? `
                        <div style="display:flex;gap:6px;flex-wrap:wrap;">
                          <button type="button" data-wd-pay="${w.id}" style="padding:6px 12px;border-radius:8px;border:none;background:var(--color-success);color:#fff;font-size:12px;font-weight:700;cursor:pointer;">Tandai Ditransfer</button>
                          <button type="button" data-wd-rej="${w.id}" style="padding:6px 10px;border-radius:8px;border:1px solid var(--color-danger);background:transparent;color:var(--color-danger);font-size:12px;font-weight:700;cursor:pointer;">Tolak</button>
                        </div>
                      ` : `<span style="font-weight:700;color:${w.status === 'paid' ? 'var(--color-success)' : 'var(--color-danger)'};">${w.status === 'paid' ? 'Sudah Ditransfer' : 'Ditolak'}</span>${w.transfer_ref ? `<br><small>Ref: ${esc(w.transfer_ref)}</small>` : ''}`}
                    </td>
                  </tr>`).join('') : `<tr><td colspan="5" style="padding:20px;text-align:center;color:var(--fm-subtle);">Belum ada permintaan withdraw dari vendor.</td></tr>`}
              </tbody>
            </table>
          </div>
        `;
      } else if (adminTab === 'erp') {
        const diff = Math.abs((kpi.total_debit || 0) - (kpi.total_credit || 0));
        const pBtn = (k, lbl) => `<button type="button" data-eperiod="${k}" style="padding:6px 12px;border-radius:9999px;border:1px solid var(--fm-border);font-size:12px;font-weight:700;cursor:pointer;background:${adminErpPeriod === k ? 'var(--fm-primary)' : 'var(--fm-bg)'};color:${adminErpPeriod === k ? '#fff' : 'var(--fm-muted)'};">${lbl}</button>`;

        bodyHtml = `
          <div style="display:flex;justify-content:space-between;align-items:center;flex-wrap:wrap;gap:10px;margin-bottom:14px;">
            <div style="display:flex;gap:6px;flex-wrap:wrap;">
              ${pBtn('month', 'Bulan Ini')}
              ${pBtn('quarter', 'Kuartal Ini')}
              ${pBtn('year', 'Tahun Berjalan')}
              ${pBtn('all', 'Semua Periode')}
            </div>
            <span style="padding:5px 12px;border-radius:9999px;font-size:12px;font-weight:700;background:${diff === 0 ? 'var(--color-success-bg)' : 'var(--color-danger-bg)'};color:${diff === 0 ? 'var(--color-success)' : 'var(--color-danger)'};">Neraca Platform: ${diff === 0 ? 'Seimbang (Selisih Rp 0)' : 'Selisih ' + rp(diff)}</span>
          </div>

          <div style="display:grid;grid-template-columns:repeat(auto-fit,minmax(175px,1fr));gap:12px;margin-bottom:18px;">
            <div style="padding:14px;border-radius:12px;border:1px solid var(--fm-border);background:var(--fm-bg);">
              <div style="font-size:12px;color:var(--fm-subtle);">1101 - Kas Escrow Platform</div>
              <div style="font-size:19px;font-weight:800;margin-top:4px;">${rp(kpi.kas_escrow)}</div>
            </div>
            <div style="padding:14px;border-radius:12px;border:1px solid var(--fm-border);background:var(--fm-bg);">
              <div style="font-size:12px;color:var(--fm-subtle);">2103 - Utang Titipan Vendor</div>
              <div style="font-size:19px;font-weight:800;color:var(--color-warning);margin-top:4px;">${rp(kpi.utang_titipan_vendor)}</div>
            </div>
            <div style="padding:14px;border-radius:12px;border:1px solid var(--fm-border);background:var(--fm-primary-soft);">
              <div style="font-size:12px;color:var(--fm-subtle);">4102 - Pendapatan Komisi</div>
              <div style="font-size:19px;font-weight:800;color:var(--color-success);margin-top:4px;">${rp(kpi.pendapatan_komisi)}</div>
            </div>
            <div style="padding:14px;border-radius:12px;border:1px solid var(--fm-border);background:var(--fm-bg);">
              <div style="font-size:12px;color:var(--fm-subtle);">Total Withdraw Dicairkan</div>
              <div style="font-size:19px;font-weight:800;margin-top:4px;">${rp(kpi.total_withdraw_paid)}</div>
            </div>
          </div>

          <div style="display:grid;grid-template-columns:1fr 1.5fr;gap:16px;">
            <div style="border:1px solid var(--fm-border);border-radius:12px;overflow:hidden;">
              <div style="padding:10px 14px;background:var(--color-table-header);font-weight:700;font-size:13px;">Neraca Saldo Platform</div>
              <table style="width:100%;border-collapse:collapse;font-size:12px;">
                <tbody>
                  ${(erp.trial_balance || []).map((a) => `
                    <tr style="border-top:1px solid var(--fm-line);">
                      <td style="padding:8px 12px;"><strong>${esc(a.code)}</strong> ${esc(a.name)}</td>
                      <td style="padding:8px 10px;text-align:right;">${rp(a.debit)}</td>
                      <td style="padding:8px 10px;text-align:right;">${rp(a.credit)}</td>
                    </tr>`).join('')}
                </tbody>
              </table>
            </div>

            <div style="border:1px solid var(--fm-border);border-radius:12px;overflow:hidden;max-height:360px;overflow-y:auto;">
              <div style="padding:10px 14px;background:var(--color-table-header);font-weight:700;font-size:13px;">Jurnal Umum Platform (Double-Entry)</div>
              <table style="width:100%;border-collapse:collapse;font-size:12px;">
                <tbody>
                  ${(erp.journals || []).length ? (erp.journals || []).map((j) => (j.lines || []).map((ln, idx) => `
                    <tr style="border-top:1px solid var(--fm-line);">
                      <td style="padding:7px 10px;">${idx === 0 ? esc(j.entry_date) : ''}</td>
                      <td style="padding:7px 10px;">${idx === 0 ? `<strong>${esc(j.description)}</strong><br>` : ''}<span style="color:var(--fm-subtle);">${esc(ln.account_code)} - ${esc(ln.account_name)}</span></td>
                      <td style="padding:7px 10px;text-align:right;">${ln.debit ? rp(ln.debit) : '-'}</td>
                      <td style="padding:7px 10px;text-align:right;">${ln.credit ? rp(ln.credit) : '-'}</td>
                    </tr>`).join('')).join('') : `<tr><td colspan="4" style="padding:18px;text-align:center;color:var(--fm-subtle);">Belum ada jurnal platform pada periode ini.</td></tr>`}
                </tbody>
              </table>
            </div>
          </div>
        `;
      } else if (adminTab === 'settings') {
        bodyHtml = `
          <form id="plv-adm-cfg-form" style="display:grid;grid-template-columns:repeat(auto-fit,minmax(260px,1fr));gap:14px;">
            <div style="display:flex;flex-direction:column;gap:5px;">
              <label style="font-size:12px;font-weight:700;">Batas Nominal Tarif Persen (Rp)</label>
              <input id="cfg-thr" type="number" value="${cfg.commission_threshold || 100000}" style="padding:10px 12px;border-radius:10px;border:1px solid var(--fm-border);">
            </div>
            <div style="display:flex;flex-direction:column;gap:5px;">
              <label style="font-size:12px;font-weight:700;">Komisi Flat di Bawah Batas (Rp)</label>
              <input id="cfg-flat" type="number" value="${cfg.commission_flat_fee || 3000}" style="padding:10px 12px;border-radius:10px;border:1px solid var(--fm-border);">
            </div>
            <div style="display:flex;flex-direction:column;gap:5px;">
              <label style="font-size:12px;font-weight:700;">Komisi Persen di Atas/Sama Batas (%)</label>
              <input id="cfg-rate" type="number" step="0.1" value="${cfg.commission_rate || 5}" style="padding:10px 12px;border-radius:10px;border:1px solid var(--fm-border);">
            </div>
            <div style="display:flex;flex-direction:column;gap:5px;">
              <label style="font-size:12px;font-weight:700;">Batas Maksimal Komisi / Cap (Rp)</label>
              <input id="cfg-cap" type="number" value="${cfg.commission_cap || 50000}" style="padding:10px 12px;border-radius:10px;border:1px solid var(--fm-border);">
            </div>
            <div style="display:flex;flex-direction:column;gap:5px;">
              <label style="font-size:12px;font-weight:700;">Minimal Withdraw Vendor (Rp)</label>
              <input id="cfg-minwd" type="number" value="${cfg.min_withdraw_amount || 20000}" style="padding:10px 12px;border-radius:10px;border:1px solid var(--fm-border);">
            </div>
            <div style="display:flex;flex-direction:column;gap:5px;">
              <label style="font-size:12px;font-weight:700;">Nama Bank Rekening Escrow Prelovedia</label>
              <input id="cfg-bank" type="text" value="${esc(cfg.escrow_bank_name)}" style="padding:10px 12px;border-radius:10px;border:1px solid var(--fm-border);">
            </div>
            <div style="display:flex;flex-direction:column;gap:5px;">
              <label style="font-size:12px;font-weight:700;">Nomor Rekening Escrow</label>
              <input id="cfg-acc" type="text" value="${esc(cfg.escrow_account_number)}" style="padding:10px 12px;border-radius:10px;border:1px solid var(--fm-border);">
            </div>
            <div style="display:flex;flex-direction:column;gap:5px;">
              <label style="font-size:12px;font-weight:700;">Atas Nama Rekening Escrow</label>
              <input id="cfg-holder" type="text" value="${esc(cfg.escrow_account_holder)}" style="padding:10px 12px;border-radius:10px;border:1px solid var(--fm-border);">
            </div>
            <div style="grid-column:1/-1;display:flex;justify-content:flex-end;">
              <button type="submit" style="padding:11px 22px;border-radius:9999px;border:none;background:var(--fm-primary);color:#fff;font-weight:700;cursor:pointer;">Simpan Pengaturan Platform</button>
            </div>
          </form>
        `;
      }

      modal.innerHTML = `
        <div style="width:100%;max-width:1120px;max-height:92vh;overflow-y:auto;background:var(--fm-surface);color:var(--fm-ink);border:1px solid var(--fm-border);border-radius:18px;box-shadow:var(--shadow-popover);padding:24px;">
          <div style="display:flex;justify-content:space-between;align-items:center;margin-bottom:14px;">
            <div>
              <h2 style="margin:0;font-family:var(--font-display);font-size:21px;font-weight:800;">CMS Admin Escrow &amp; Mini ERP Platform</h2>
              <p style="margin:3px 0 0;font-size:12.5px;color:var(--fm-subtle);">Kontrol transaksi live, approval pembayaran buyer, pencairan withdraw vendor, dan pembukuan platform.</p>
            </div>
            <button type="button" id="plv-adm-close" style="width:36px;height:36px;border-radius:9999px;border:1px solid var(--fm-border);background:var(--fm-muted-surface);color:var(--fm-ink);cursor:pointer;font-size:18px;">&times;</button>
          </div>

          <div style="display:flex;flex-wrap:wrap;gap:6px;padding:5px;border-radius:12px;background:var(--fm-muted-surface);margin-bottom:16px;">
            ${tabBtn('orders', 'Transaksi & Approval Buyer', counts.waiting_approval || 0)}
            ${tabBtn('withdrawals', 'Request Withdraw Vendor', pendingWdCount)}
            ${tabBtn('erp', 'Mini ERP Admin', 0)}
            ${tabBtn('settings', 'Tarif Komisi & Escrow', 0)}
          </div>

          <div id="plv-adm-msg" style="display:none;margin-bottom:12px;padding:10px 14px;border-radius:10px;font-size:13px;font-weight:600;"></div>
          ${bodyHtml}
        </div>
      `;

      const admMsg = document.getElementById('plv-adm-msg');
      const setAdmMsg = (t, err) => {
        admMsg.style.display = 'block';
        admMsg.textContent = t;
        admMsg.style.background = err ? 'var(--color-danger-bg)' : 'var(--color-success-bg)';
        admMsg.style.color = err ? 'var(--color-danger)' : 'var(--color-success)';
      };

      document.getElementById('plv-adm-close').onclick = () => { modal.style.display = 'none'; };

      modal.querySelectorAll('[data-atab]').forEach((b) => {
        b.addEventListener('click', () => openAdminHub(b.getAttribute('data-atab')));
      });

      modal.querySelectorAll('[data-ofilter]').forEach((b) => {
        b.addEventListener('click', () => {
          adminOrderFilter = b.getAttribute('data-ofilter');
          openAdminHub('orders');
        });
      });

      const oq = document.getElementById('plv-adm-oq');
      if (oq) {
        oq.addEventListener('change', () => {
          adminOrderQuery = oq.value.trim();
          openAdminHub('orders');
        });
      }

      modal.querySelectorAll('[data-odetail]').forEach((b) => {
        b.addEventListener('click', () => {
          const oid = Number(b.getAttribute('data-odetail'));
          const o = cachedOrders.find((x) => Number(x.id) === oid);
          if (!o) return;
          const box = document.getElementById('plv-adm-order-detail-box');
          const proof = o.payment_proof;
          box.innerHTML = `
            <div style="padding:18px;border-radius:14px;border:1px solid var(--fm-primary-line);background:var(--fm-bg);">
              <div style="display:flex;justify-content:space-between;align-items:flex-start;gap:16px;flex-wrap:wrap;">
                <div style="flex:1;min-width:260px;">
                  <h3 style="margin:0 0 8px;font-size:16px;">Detail ${esc(o.order_number)} (${esc(o.store_name)})</h3>
                  <div style="font-size:13px;line-height:1.6;">
                    <div><strong>Pembeli:</strong> ${esc(o.buyer_name)} (${esc(o.buyer_email)})</div>
                    <div><strong>Penerima:</strong> ${esc(o.recipient_name)} | ${esc(o.recipient_phone)}</div>
                    <div><strong>Alamat:</strong> ${esc(o.shipping_address)}</div>
                    <div><strong>Item:</strong> ${(o.items || []).map((i) => `${esc(i.product_name)} x${i.quantity} (${rp(i.line_total)})`).join(', ')}</div>
                    <div style="margin-top:6px;"><strong>Total Transfer:</strong> ${rp(o.total)} | <strong>Komisi:</strong> ${rp(o.commission_amount)} | <strong>Hak Bersih Vendor:</strong> ${rp(o.vendor_net_amount)}</div>
                  </div>
                  ${o.payment_status === 'menunggu_verifikasi' || o.payment_status === 'belum_dibayar' ? `
                    <div style="display:flex;gap:10px;margin-top:14px;flex-wrap:wrap;">
                      <button type="button" id="plv-btn-approve-pay" style="padding:9px 18px;border-radius:9999px;border:none;background:var(--color-success);color:#fff;font-weight:700;cursor:pointer;">Approve Pembayaran Buyer (Escrow)</button>
                      <button type="button" id="plv-btn-reject-pay" style="padding:9px 16px;border-radius:9999px;border:1px solid var(--color-danger);background:transparent;color:var(--color-danger);font-weight:700;cursor:pointer;">Tolak Bukti Transfer</button>
                    </div>
                  ` : ''}
                </div>
                ${proof && proof.proof_path ? `
                  <div style="width:220px;">
                    <div style="font-size:12px;font-weight:700;margin-bottom:6px;">Bukti Transfer Buyer</div>
                    <a href="${esc(proof.proof_path)}" target="_blank" rel="noopener">
                      <img src="${esc(proof.proof_path)}" alt="Bukti transfer" style="width:100%;max-height:220px;object-fit:cover;border-radius:10px;border:1px solid var(--fm-border);">
                    </a>
                    <div style="font-size:11px;color:var(--fm-subtle);margin-top:4px;">Klik gambar untuk perbesar</div>
                  </div>
                ` : `<div style="font-size:12px;color:var(--fm-subtle);">Belum ada bukti transfer yang diunggah.</div>`}
              </div>
            </div>
          `;
          const ap = document.getElementById('plv-btn-approve-pay');
          if (ap) {
            ap.onclick = async () => {
              const r = await callEscrow('admin_approve_payment', { order_id: o.id, decision: 'approve' });
              setAdmMsg(r.message, !r.success);
              if (r.success) setTimeout(() => openAdminHub('orders'), 700);
            };
          }
          const rj = document.getElementById('plv-btn-reject-pay');
          if (rj) {
            rj.onclick = async () => {
              const reason = global.prompt('Masukkan alasan penolakan bukti transfer:', 'Nominal tidak sesuai / bukti buram');
              if (reason === null) return;
              const r = await callEscrow('admin_approve_payment', { order_id: o.id, decision: 'reject', reason });
              setAdmMsg(r.message, !r.success);
              if (r.success) setTimeout(() => openAdminHub('orders'), 700);
            };
          }
        });
      });

      modal.querySelectorAll('[data-wd-pay]').forEach((b) => {
        b.addEventListener('click', async () => {
          const ref = global.prompt('Masukkan Nomor Referensi Transfer Bank (opsional):', 'TRF-' + Date.now().toString().slice(-6));
          if (ref === null) return;
          const r = await callEscrow('admin_process_withdraw', {
            withdrawal_id: Number(b.getAttribute('data-wd-pay')),
            decision: 'paid',
            transfer_ref: ref
          });
          setAdmMsg(r.message, !r.success);
          if (r.success) setTimeout(() => openAdminHub('withdrawals'), 700);
        });
      });

      modal.querySelectorAll('[data-wd-rej]').forEach((b) => {
        b.addEventListener('click', async () => {
          const note = global.prompt('Alasan penolakan withdraw:', 'Nomor rekening tidak valid');
          if (note === null) return;
          const r = await callEscrow('admin_process_withdraw', {
            withdrawal_id: Number(b.getAttribute('data-wd-rej')),
            decision: 'reject',
            admin_note: note
          });
          setAdmMsg(r.message, !r.success);
          if (r.success) setTimeout(() => openAdminHub('withdrawals'), 700);
        });
      });

      modal.querySelectorAll('[data-eperiod]').forEach((b) => {
        b.addEventListener('click', () => {
          adminErpPeriod = b.getAttribute('data-eperiod');
          openAdminHub('erp');
        });
      });

      const cfgForm = document.getElementById('plv-adm-cfg-form');
      if (cfgForm) {
        cfgForm.addEventListener('submit', async (e) => {
          e.preventDefault();
          const r = await callEscrow('admin_update_platform_settings', {
            commission_threshold: document.getElementById('cfg-thr').value,
            commission_flat_fee: document.getElementById('cfg-flat').value,
            commission_rate: document.getElementById('cfg-rate').value,
            commission_cap: document.getElementById('cfg-cap').value,
            min_withdraw_amount: document.getElementById('cfg-minwd').value,
            escrow_bank_name: document.getElementById('cfg-bank').value,
            escrow_account_number: document.getElementById('cfg-acc').value,
            escrow_account_holder: document.getElementById('cfg-holder').value
          });
          setAdmMsg(r.message, !r.success);
        });
      }
    } catch (err) {
      modal.innerHTML = `<div style="background:var(--fm-surface);color:var(--color-danger);padding:24px;border-radius:16px;">${esc(err.message)}</div>`;
    }
  }

  function mountRoleLaunchers() {
    fetchUser().then((user) => {
      if (!user) return;
      if (user.role === 'admin' && !document.getElementById('plv-admin-hub-btn')) {
        const btn = document.createElement('button');
        btn.id = 'plv-admin-hub-btn';
        btn.type = 'button';
        btn.textContent = 'CMS Admin & Mini ERP';
        btn.style.cssText = 'position:fixed;right:16px;bottom:184px;z-index:940;padding:10px 16px;border-radius:9999px;border:none;background:var(--fm-primary);color:#fff;font-size:12px;font-weight:700;box-shadow:var(--shadow-popover);cursor:pointer;';
        btn.addEventListener('click', () => openAdminHub('orders'));
        document.body.appendChild(btn);
      } else if ((user.role === 'vendor' || user.vendor_id) && !document.getElementById('plv-vendor-wallet-btn')) {
        const btn = document.createElement('button');
        btn.id = 'plv-vendor-wallet-btn';
        btn.type = 'button';
        btn.textContent = 'Dompet & Withdraw';
        btn.style.cssText = 'position:fixed;right:16px;bottom:184px;z-index:940;padding:10px 16px;border-radius:9999px;border:none;background:var(--fm-primary);color:#fff;font-size:12px;font-weight:700;box-shadow:var(--shadow-popover);cursor:pointer;';
        btn.addEventListener('click', openVendorWallet);
        document.body.appendChild(btn);
      }
    }).catch(() => {});
  }

  if (document.readyState === 'loading') {
    document.addEventListener('DOMContentLoaded', mountRoleLaunchers);
  } else {
    mountRoleLaunchers();
  }

  global.PrelovediaEscrow = {
    openVendorWallet,
    openAdminHub,
    getSettings: () => callEscrow('get_platform_settings')
  };
})(window);
