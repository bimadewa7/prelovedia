/**
 * Prelovedia Vendor Escrow Wallet & Withdraw Module
 * Shared across index.html (opened from Profile), vendor.html (bottom-right FAB), and erp.html (bottom-right FAB).
 */
const EscrowWallet = {
  _walletData: null,

  ensureModal() {
    if (document.getElementById('modal-vendor-wallet')) return;
    const modal = document.createElement('div');
    modal.id = 'modal-vendor-wallet';
    modal.className = 'modal-backdrop';
    modal.setAttribute('role', 'dialog');
    modal.setAttribute('aria-modal', 'true');
    modal.setAttribute('aria-hidden', 'true');
    modal.innerHTML = `
      <div class="modal-dialog modal-dialog-lg">
        <div class="modal-header">
          <h3 class="modal-title">Dompet Escrow &amp; Withdraw Penjual</h3>
          <button type="button" class="modal-close" onclick="App.closeModal('modal-vendor-wallet')" aria-label="Tutup">&times;</button>
        </div>
        <div class="modal-body" id="modal-vendor-wallet-body">
          <div style="text-align:center; padding:32px; color:var(--color-muted);">Memuat data dompet...</div>
        </div>
      </div>
    `;
    modal.addEventListener('click', (e) => {
      if (e.target === modal) App.closeModal('modal-vendor-wallet');
    });
    document.body.appendChild(modal);
  },

  async refreshFabBalance() {
    const badgeEl = document.getElementById('floating-wallet-fab-balance');
    if (!badgeEl) return;
    if (!window.App || !App.currentUser || App.currentUser.role !== 'vendor') {
      const fab = document.getElementById('floating-wallet-fab');
      if (fab) fab.style.display = 'none';
      return;
    }
    const fab = document.getElementById('floating-wallet-fab');
    if (fab) fab.style.display = 'inline-flex';
    try {
      const res = await App.api('api/escrow.php?action=vendor_get_wallet');
      if (res && res.success && res.wallet) {
        this._walletData = res;
        badgeEl.textContent = App.formatRupiah(res.wallet.wallet_balance || 0);
      }
    } catch (e) {}
  },

  mountFloatingButton() {
    const pathname = (window.location.pathname || '').toLowerCase();
    if (!pathname.includes('vendor.html') && !pathname.includes('erp.html')) return;
    if (document.getElementById('floating-wallet-fab')) {
      this.refreshFabBalance();
      return;
    }

    const btn = document.createElement('button');
    btn.type = 'button';
    btn.id = 'floating-wallet-fab';
    btn.className = 'wallet-fab-btn no-print';
    btn.setAttribute('aria-label', 'Buka Dompet Escrow dan Withdraw');
    btn.title = 'Dompet Escrow & Withdraw';
    btn.style.display = 'none';
    btn.onclick = () => this.openModal();
    btn.innerHTML = `
      <svg viewBox="0 0 24 24" width="18" height="18" fill="none" stroke="currentColor" stroke-width="2.1" stroke-linecap="round" stroke-linejoin="round" aria-hidden="true">
        <path d="M21 12V7H5a2 2 0 0 1 0-4h14v4"></path>
        <path d="M3 5v14a2 2 0 0 0 2 2h16v-5"></path>
        <path d="M18 12a2 2 0 0 0 0 4h4v-4Z"></path>
      </svg>
      <span class="wallet-fab-label">Dompet</span>
      <span id="floating-wallet-fab-balance" class="wallet-fab-balance">Rp 0</span>
    `;
    document.body.appendChild(btn);

    setTimeout(() => this.refreshFabBalance(), 450);
  },

  async openModal() {
    if (!window.App || !App.currentUser || App.currentUser.role !== 'vendor') {
      if (window.App) App.toast('Dompet & Withdraw khusus untuk akun Penjual.', 'warning');
      return;
    }
    this.ensureModal();
    const body = document.getElementById('modal-vendor-wallet-body');
    if (body) {
      body.innerHTML = '<div style="text-align:center; padding:32px; color:var(--color-muted);">Memuat saldo dompet Escrow...</div>';
    }
    App.showModal('modal-vendor-wallet');
    await this.loadWalletModalContent();
  },

  async loadWalletModalContent() {
    const body = document.getElementById('modal-vendor-wallet-body');
    if (!body) return;
    try {
      const res = await App.api('api/escrow.php?action=vendor_get_wallet');
      if (!res || !res.success || !res.wallet) {
        throw new Error((res && res.message) || 'Gagal memuat dompet penjual.');
      }
      this._walletData = res;
      const w = res.wallet;
      const withdrawals = Array.isArray(res.withdrawals) ? res.withdrawals : [];
      const badgeEl = document.getElementById('floating-wallet-fab-balance');
      if (badgeEl) badgeEl.textContent = App.formatRupiah(w.wallet_balance || 0);

      const minWd = parseFloat(w.min_withdraw_amount || 20000);
      const canWithdraw = parseFloat(w.wallet_balance || 0) >= minWd;

      body.innerHTML = `
        <div class="input-row input-row-3" style="margin-bottom:18px;">
          <div style="padding:14px; border-radius:12px; background:var(--color-primary-soft, #EFF6FF); border:1px solid var(--color-primary-line, #BFDBFE);">
            <div style="font-size:11px; font-weight:700; text-transform:uppercase; color:var(--color-muted);">Saldo Siap Tarik</div>
            <div style="font-size:20px; font-weight:800; color:var(--color-primary, #2563EB); margin-top:4px;">${App.formatRupiah(w.wallet_balance || 0)}</div>
            <div style="font-size:11px; color:var(--color-muted); margin-top:2px;">Min. tarik: ${App.formatRupiah(minWd)}</div>
          </div>
          <div style="padding:14px; border-radius:12px; background:var(--color-paper); border:1px solid var(--color-border);">
            <div style="font-size:11px; font-weight:700; text-transform:uppercase; color:var(--color-muted);">Dana di Escrow</div>
            <div style="font-size:20px; font-weight:800; color:var(--color-ink); margin-top:4px;">${App.formatRupiah(w.escrow_held_total || 0)}</div>
            <div style="font-size:11px; color:var(--color-muted); margin-top:2px;">Order berjalan (ditahan Admin)</div>
          </div>
          <div style="padding:14px; border-radius:12px; background:var(--color-paper); border:1px solid var(--color-border);">
            <div style="font-size:11px; font-weight:700; text-transform:uppercase; color:var(--color-muted);">Total Dicairkan</div>
            <div style="font-size:20px; font-weight:800; color:var(--color-success, #047857); margin-top:4px;">${App.formatRupiah(w.total_withdrawn || 0)}</div>
            <div style="font-size:11px; color:var(--color-muted); margin-top:2px;">Pending: ${App.formatRupiah(w.pending_withdraw || 0)}</div>
          </div>
        </div>

        <div class="input-row input-row-2" style="gap:16px; margin-bottom:20px;">
          <form onsubmit="EscrowWallet.savePayoutAccount(event)" style="padding:14px; border-radius:12px; background:var(--color-paper); border:1px solid var(--color-border);">
            <h4 style="font-size:14px; font-weight:700; margin:0 0 10px;">Rekening Tujuan Pencairan</h4>
            <div class="form-group" style="margin-bottom:10px;">
              <label class="form-label" for="wd-bank-name" style="font-size:12px;">Nama Bank / E-Wallet *</label>
              <input type="text" id="wd-bank-name" class="form-control" value="${App.escapeHtml(w.payout_bank_name || '')}" placeholder="Contoh: Bank BCA / Mandiri / GoPay" required>
            </div>
            <div class="form-group" style="margin-bottom:10px;">
              <label class="form-label" for="wd-acc-number" style="font-size:12px;">Nomor Rekening / HP *</label>
              <input type="text" id="wd-acc-number" class="form-control" value="${App.escapeHtml(w.payout_account_number || '')}" placeholder="Nomor rekening pencairan" required>
            </div>
            <div class="form-group" style="margin-bottom:12px;">
              <label class="form-label" for="wd-acc-holder" style="font-size:12px;">Atas Nama Pemilik Rekening *</label>
              <input type="text" id="wd-acc-holder" class="form-control" value="${App.escapeHtml(w.payout_account_holder || '')}" placeholder="Nama sesuai buku tabungan" required>
            </div>
            <button type="submit" class="btn btn-secondary btn-sm btn-block">Simpan Rekening Pencairan</button>
          </form>

          <form onsubmit="EscrowWallet.requestWithdraw(event)" style="padding:14px; border-radius:12px; background:var(--color-paper); border:1px solid var(--color-border); display:flex; flex-direction:column; justify-content:space-between;">
            <div>
              <h4 style="font-size:14px; font-weight:700; margin:0 0 10px;">Ajukan Pencairan Dana (Withdraw)</h4>
              <div class="form-group" style="margin-bottom:10px;">
                <label class="form-label" for="wd-request-amount" style="font-size:12px;">Nominal Penarikan (Rp) *</label>
                <input type="number" id="wd-request-amount" class="form-control" min="${minWd}" max="${Math.floor(w.wallet_balance || 0)}" step="1000" value="${canWithdraw ? Math.floor(w.wallet_balance || 0) : ''}" placeholder="Min. ${minWd}" required ${!canWithdraw ? 'disabled' : ''}>
              </div>
              <div style="font-size:12px; color:var(--color-muted); line-height:1.5; margin-bottom:12px;">
                Dana akan ditransfer manual oleh Admin Prelovedia ke rekening di samping (${App.escapeHtml(w.payout_bank_name || 'belum diatur')} ${App.escapeHtml(w.payout_account_number || '')}).
              </div>
            </div>
            <button type="submit" class="btn btn-primary btn-sm btn-block" ${!canWithdraw ? 'disabled' : ''}>
              ${canWithdraw ? 'Ajukan Withdraw Sekarang' : `Saldo Belum Mencukupi (Min. ${App.formatRupiah(minWd)})`}
            </button>
          </form>
        </div>

        <div>
          <h4 style="font-size:14px; font-weight:700; margin:0 0 10px;">Riwayat Penarikan Dana (${withdrawals.length})</h4>
          ${withdrawals.length === 0 ? `
            <div style="padding:18px; text-align:center; border-radius:10px; background:var(--color-paper); border:1px solid var(--color-border); font-size:13px; color:var(--color-muted);">
              Belum ada pengajuan withdraw.
            </div>
          ` : `
            <div class="table-responsive" style="border:1px solid var(--color-border); border-radius:10px; overflow:auto;">
              <table class="table" style="margin:0;">
                <thead>
                  <tr>
                    <th>Tanggal</th>
                    <th>Tujuan Transfer</th>
                    <th class="number-cell">Nominal</th>
                    <th>Status &amp; Referensi</th>
                  </tr>
                </thead>
                <tbody>
                  ${withdrawals.map(wd => {
                    const badge = wd.status === 'paid' ? 'badge-success' : (wd.status === 'rejected' ? 'badge-danger' : 'badge-warning');
                    const statusLabel = wd.status === 'paid' ? 'Sudah Ditransfer' : (wd.status === 'rejected' ? 'Ditolak' : 'Menunggu Transfer Admin');
                    return `
                      <tr>
                        <td style="font-size:12px;">${App.formatDateTime(wd.requested_at)}</td>
                        <td style="font-size:12px;">
                          <strong>${App.escapeHtml(wd.bank_name)}</strong><br>
                          <span style="color:var(--color-muted);">${App.escapeHtml(wd.account_number)} a/n ${App.escapeHtml(wd.account_holder)}</span>
                        </td>
                        <td class="number-cell" style="font-weight:700;">${App.formatRupiah(wd.amount)}</td>
                        <td>
                          <span class="badge ${badge}">${statusLabel}</span>
                          ${wd.transfer_ref ? `<div style="font-size:11px; color:var(--color-success); margin-top:3px;">Ref: ${App.escapeHtml(wd.transfer_ref)}</div>` : ''}
                          ${wd.admin_note ? `<div style="font-size:11px; color:var(--color-muted); margin-top:2px;">${App.escapeHtml(wd.admin_note)}</div>` : ''}
                        </td>
                      </tr>
                    `;
                  }).join('')}
                </tbody>
              </table>
            </div>
          `}
        </div>
      `;
    } catch (err) {
      body.innerHTML = `<div style="padding:20px; color:var(--color-danger); text-align:center;">${App.escapeHtml(err.message)}</div>`;
    }
  },

  async savePayoutAccount(e) {
    e.preventDefault();
    const bankName = (document.getElementById('wd-bank-name')?.value || '').trim();
    const accNumber = (document.getElementById('wd-acc-number')?.value || '').trim();
    const accHolder = (document.getElementById('wd-acc-holder')?.value || '').trim();
    try {
      const res = await App.api('api/escrow.php?action=vendor_save_payout_account', 'POST', {
        bank_name: bankName,
        account_number: accNumber,
        account_holder: accHolder
      });
      if (!res || res.success === false) {
        throw new Error((res && res.message) || 'Gagal menyimpan rekening pencairan.');
      }
      App.toast(res.message || 'Rekening pencairan disimpan.', 'success');
      await this.loadWalletModalContent();
    } catch (err) {
      App.toast(err.message, 'error');
    }
  },

  async requestWithdraw(e) {
    e.preventDefault();
    const amount = parseFloat(document.getElementById('wd-request-amount')?.value || 0);
    if (!amount || amount <= 0) {
      App.toast('Masukkan nominal penarikan yang valid.', 'warning');
      return;
    }
    try {
      const res = await App.api('api/escrow.php?action=vendor_request_withdraw', 'POST', { amount });
      if (!res || res.success === false) {
        throw new Error((res && res.message) || 'Gagal mengajukan withdraw.');
      }
      App.toast(res.message || 'Pengajuan withdraw berhasil dikirim.', 'success');
      await this.loadWalletModalContent();
    } catch (err) {
      App.toast(err.message, 'error');
    }
  }
};

window.EscrowWallet = EscrowWallet;

document.addEventListener('DOMContentLoaded', () => {
  EscrowWallet.mountFloatingButton();
});
