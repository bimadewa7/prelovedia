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

  onMethodTypeChange(methodType) {
    const bankFields = document.getElementById('wd-bank-fields');
    const qrisFields = document.getElementById('wd-qris-fields');
    const bankNameInput = document.getElementById('wd-bank-name');
    const accNumInput = document.getElementById('wd-acc-number');
    const bankLabel = document.getElementById('wd-bank-label');
    const accLabel = document.getElementById('wd-acc-label');
    const isQris = methodType === 'qris';

    if (bankFields) bankFields.style.display = isQris ? 'none' : 'block';
    if (qrisFields) qrisFields.style.display = isQris ? 'block' : 'none';
    if (bankNameInput) bankNameInput.required = !isQris;
    if (accNumInput) accNumInput.required = !isQris;
    if (bankLabel) {
      bankLabel.textContent = methodType === 'ewallet' ? 'Nama E-Wallet (GoPay, OVO, DANA, ShopeePay) *' : 'Nama Bank *';
    }
    if (accLabel) {
      accLabel.textContent = methodType === 'ewallet' ? 'Nomor HP E-Wallet *' : 'Nomor Rekening *';
    }
  },

  async handleQrisUpload(input) {
    if (!input || !input.files || !input.files[0]) return;
    const file = input.files[0];
    if (!file.type || !file.type.startsWith('image/')) {
      App.toast('Pilih file gambar QRIS yang valid (JPG, PNG, WEBP).', 'warning');
      return;
    }
    try {
      const dataUrl = await App.compressImageFile(file, {
        keepOriginalBelowBytes: 1.0 * 1024 * 1024,
        maxWidth: 1000,
        maxHeight: 1000,
        quality: 0.9
      });
      const hidden = document.getElementById('wd-qris-data');
      const preview = document.getElementById('wd-qris-preview');
      if (hidden) hidden.value = dataUrl;
      if (preview) {
        preview.src = dataUrl;
        preview.style.display = 'block';
      }
      App.toast('Gambar QRIS siap disimpan.', 'info');
    } catch (err) {
      App.toast('Gagal memproses gambar QRIS: ' + err.message, 'error');
    }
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

      const methodType = (w.payout_method_type || 'bank').toLowerCase();
      const isQris = methodType === 'qris';
      const hasPayout = isQris
        ? Boolean(w.payout_qris_url && w.payout_account_holder)
        : Boolean(w.payout_bank_name && w.payout_account_number && w.payout_account_holder);
      const minWd = parseFloat(w.min_withdraw_amount || 20000);
      const hasBalance = parseFloat(w.wallet_balance || 0) >= minWd;
      const canWithdraw = hasPayout && hasBalance;

      let payoutSummaryText = 'Belum diatur';
      if (hasPayout) {
        payoutSummaryText = isQris
          ? `QRIS a/n ${w.payout_account_holder}`
          : `${w.payout_bank_name} ${w.payout_account_number} a/n ${w.payout_account_holder}`;
      }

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
            <h4 style="font-size:14px; font-weight:700; margin:0 0 10px;">Rekening / E-Wallet / QRIS Pencairan (Wajib)</h4>
            <div class="form-group" style="margin-bottom:10px;">
              <label class="form-label" for="wd-method-type" style="font-size:12px;">Jenis Tujuan Pencairan *</label>
              <select id="wd-method-type" class="form-control" onchange="EscrowWallet.onMethodTypeChange(this.value)">
                <option value="bank" ${methodType === 'bank' ? 'selected' : ''}>Transfer Bank</option>
                <option value="ewallet" ${methodType === 'ewallet' ? 'selected' : ''}>E-Wallet (GoPay / OVO / DANA)</option>
                <option value="qris" ${methodType === 'qris' ? 'selected' : ''}>QRIS Toko</option>
              </select>
            </div>
            <div id="wd-bank-fields" style="display:${isQris ? 'none' : 'block'};">
              <div class="form-group" style="margin-bottom:10px;">
                <label class="form-label" id="wd-bank-label" for="wd-bank-name" style="font-size:12px;">${methodType === 'ewallet' ? 'Nama E-Wallet (GoPay, OVO, DANA, ShopeePay) *' : 'Nama Bank *'}</label>
                <input type="text" id="wd-bank-name" class="form-control" value="${App.escapeHtml(w.payout_bank_name || '')}" placeholder="Contoh: Bank BCA / GoPay" ${isQris ? '' : 'required'}>
              </div>
              <div class="form-group" style="margin-bottom:10px;">
                <label class="form-label" id="wd-acc-label" for="wd-acc-number" style="font-size:12px;">${methodType === 'ewallet' ? 'Nomor HP E-Wallet *' : 'Nomor Rekening *'}</label>
                <input type="text" id="wd-acc-number" class="form-control" value="${App.escapeHtml(w.payout_account_number || '')}" placeholder="Nomor rekening atau HP" ${isQris ? '' : 'required'}>
              </div>
            </div>
            <div id="wd-qris-fields" style="display:${isQris ? 'block' : 'none'}; margin-bottom:10px;">
              <label class="form-label" for="wd-qris-file" style="font-size:12px;">Upload Gambar QRIS Toko *</label>
              <input type="hidden" id="wd-qris-data" value="${App.escapeHtml(w.payout_qris_url || '')}">
              <input type="file" id="wd-qris-file" class="form-control" accept="image/*" onchange="EscrowWallet.handleQrisUpload(this)" style="font-size:12px;">
              <img id="wd-qris-preview" src="${App.escapeHtml(w.payout_qris_url || '')}" alt="Preview QRIS" style="display:${w.payout_qris_url ? 'block' : 'none'}; width:120px; height:120px; object-fit:contain; border-radius:8px; border:1px solid var(--color-border); margin-top:8px; background:#FFFFFF;">
            </div>
            <div class="form-group" style="margin-bottom:12px;">
              <label class="form-label" for="wd-acc-holder" style="font-size:12px;">Atas Nama Pemilik *</label>
              <input type="text" id="wd-acc-holder" class="form-control" value="${App.escapeHtml(w.payout_account_holder || '')}" placeholder="Nama sesuai rekening / merchant QRIS" required>
            </div>
            <button type="submit" class="btn btn-secondary btn-sm btn-block">Simpan Tujuan Pencairan</button>
          </form>

          <form onsubmit="EscrowWallet.requestWithdraw(event)" style="padding:14px; border-radius:12px; background:var(--color-paper); border:1px solid var(--color-border); display:flex; flex-direction:column; justify-content:space-between;">
            <div>
              <h4 style="font-size:14px; font-weight:700; margin:0 0 10px;">Ajukan Pencairan Dana (Withdraw)</h4>
              <div class="form-group" style="margin-bottom:10px;">
                <label class="form-label" for="wd-request-amount" style="font-size:12px;">Nominal Penarikan (Rp) *</label>
                <input type="number" id="wd-request-amount" class="form-control" min="${minWd}" max="${Math.floor(w.wallet_balance || 0)}" step="1" value="${canWithdraw ? Math.floor(w.wallet_balance || 0) : ''}" placeholder="Min. ${minWd}" required ${!canWithdraw ? 'disabled' : ''}>
              </div>
              <div style="font-size:12px; color:var(--color-muted); line-height:1.5; margin-bottom:12px;">
                Saldo yang masuk sudah bersih setelah potongan komisi platform. Tujuan pencairan aktif: <strong>${App.escapeHtml(payoutSummaryText)}</strong>.
              </div>
            </div>
            <button type="submit" class="btn btn-primary btn-sm btn-block" ${!canWithdraw ? 'disabled' : ''}>
              ${!hasPayout ? 'Lengkapi Rekening / E-Wallet / QRIS Dulu' : (hasBalance ? 'Ajukan Withdraw Sekarang' : `Saldo Belum Mencukupi (Min. ${App.formatRupiah(minWd)})`)}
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
            <div class="desktop-table-view">
              <div class="table-responsive" style="border:1px solid var(--color-border); border-radius:10px; overflow:auto;">
                <table class="table" style="margin:0;">
                  <thead>
                    <tr>
                      <th>Tanggal</th>
                      <th>Tujuan Transfer</th>
                      <th class="number-cell">Nominal</th>
                      <th>Status &amp; Bukti Admin</th>
                    </tr>
                  </thead>
                  <tbody>
                    ${withdrawals.map(wd => {
                      const badge = wd.status === 'paid' ? 'badge-success' : (wd.status === 'rejected' ? 'badge-danger' : 'badge-warning');
                      const statusLabel = wd.status === 'paid' ? 'Sudah Ditransfer' : (wd.status === 'rejected' ? 'Ditolak' : 'Menunggu Transfer Admin');
                      const mLabel = (wd.payout_method_type || 'bank').toUpperCase();
                      return `
                        <tr>
                          <td style="font-size:12px;">${App.formatDateTime(wd.requested_at)}</td>
                          <td style="font-size:12px;">
                            <span class="badge badge-secondary" style="font-size:10px; margin-bottom:2px;">${App.escapeHtml(mLabel)}</span><br>
                            ${wd.payout_method_type === 'qris' ? `
                              <strong>QRIS a/n ${App.escapeHtml(wd.account_holder)}</strong>
                              ${(() => {
                                const safeQrisHref = App.sanitizeUrl(wd.qris_image_url);
                                return safeQrisHref ? `<div><a href="${App.escapeHtml(safeQrisHref)}" target="_blank" rel="noopener noreferrer" style="font-size:11px;">Lihat QRIS</a></div>` : '';
                              })()}
                            ` : `
                              <strong>${App.escapeHtml(wd.bank_name)}</strong><br>
                              <span style="color:var(--color-muted);">${App.escapeHtml(wd.account_number)} a/n ${App.escapeHtml(wd.account_holder)}</span>
                            `}
                          </td>
                          <td class="number-cell" style="font-weight:700;">${App.formatRupiah(wd.amount)}</td>
                          <td>
                            <span class="badge ${badge}">${statusLabel}</span>
                            ${wd.transfer_ref ? `<div style="font-size:11px; color:var(--color-success); margin-top:3px;">Ref: ${App.escapeHtml(wd.transfer_ref)}</div>` : ''}
                            ${(() => {
                              const safeProofHref = App.sanitizeUrl(wd.transfer_proof_url);
                              return safeProofHref ? `
                              <div style="margin-top:4px;">
                                <a href="${App.escapeHtml(safeProofHref)}" target="_blank" rel="noopener noreferrer" style="font-size:11px; font-weight:600;">Lihat Bukti Transfer Admin &rarr;</a>
                              </div>` : '';
                            })()}
                            ${wd.admin_note ? `<div style="font-size:11px; color:var(--color-muted); margin-top:2px;">${App.escapeHtml(wd.admin_note)}</div>` : ''}
                          </td>
                        </tr>
                      `;
                    }).join('')}
                  </tbody>
                </table>
              </div>
            </div>
            <div class="mobile-cards-view" style="display:flex; flex-direction:column; gap:10px;">
              ${withdrawals.map(wd => {
                const badge = wd.status === 'paid' ? 'badge-success' : (wd.status === 'rejected' ? 'badge-danger' : 'badge-warning');
                const statusLabel = wd.status === 'paid' ? 'Sudah Ditransfer' : (wd.status === 'rejected' ? 'Ditolak' : 'Menunggu Transfer Admin');
                const mLabel = (wd.payout_method_type || 'bank').toUpperCase();
                const safeQrisHref = App.sanitizeUrl(wd.qris_image_url);
                const safeProofHref = App.sanitizeUrl(wd.transfer_proof_url);
                return `
                  <div class="mobile-data-card">
                    <div class="mobile-data-card-header">
                      <div>
                        <div class="mobile-data-card-title">${App.formatRupiah(wd.amount)}</div>
                        <div class="mobile-data-card-meta">${App.formatDateTime(wd.requested_at)} &bull; ${App.escapeHtml(mLabel)}</div>
                      </div>
                      <span class="badge ${badge}">${statusLabel}</span>
                    </div>
                    <div class="mobile-data-card-body">
                      <div class="mobile-data-card-row">
                        <span style="color:var(--color-muted);">Tujuan</span>
                        <span>${wd.payout_method_type === 'qris' ? `QRIS a/n ${App.escapeHtml(wd.account_holder)}` : `${App.escapeHtml(wd.bank_name)} &bull; ${App.escapeHtml(wd.account_number)}`}</span>
                      </div>
                      ${wd.transfer_ref ? `<div class="mobile-data-card-row"><span style="color:var(--color-muted);">Referensi</span><strong style="color:var(--color-success);">${App.escapeHtml(wd.transfer_ref)}</strong></div>` : ''}
                      ${wd.admin_note ? `<div class="mobile-data-card-row"><span style="color:var(--color-muted);">Catatan</span><span>${App.escapeHtml(wd.admin_note)}</span></div>` : ''}
                    </div>
                    ${(safeQrisHref || safeProofHref) ? `
                      <div class="mobile-data-card-actions">
                        ${safeQrisHref ? `<a href="${App.escapeHtml(safeQrisHref)}" target="_blank" rel="noopener noreferrer" class="btn btn-secondary btn-sm">Lihat QRIS</a>` : ''}
                        ${safeProofHref ? `<a href="${App.escapeHtml(safeProofHref)}" target="_blank" rel="noopener noreferrer" class="btn btn-secondary btn-sm">Lihat Bukti Transfer</a>` : ''}
                      </div>
                    ` : ''}
                  </div>
                `;
              }).join('')}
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
    const methodType = document.getElementById('wd-method-type')?.value || 'bank';
    const bankName = (document.getElementById('wd-bank-name')?.value || '').trim();
    const accNumber = (document.getElementById('wd-acc-number')?.value || '').trim();
    const accHolder = (document.getElementById('wd-acc-holder')?.value || '').trim();
    const qrisUrl = (document.getElementById('wd-qris-data')?.value || '').trim();

    if (!accHolder) {
      App.toast('Nama pemilik rekening / QRIS wajib diisi.', 'warning');
      return;
    }
    if (methodType === 'qris' && !qrisUrl) {
      App.toast('Silakan unggah gambar QRIS toko Anda terlebih dahulu.', 'warning');
      return;
    }
    if (methodType !== 'qris' && (!bankName || !accNumber)) {
      App.toast('Nama bank/e-wallet dan nomor rekening/HP wajib diisi.', 'warning');
      return;
    }

    try {
      const res = await App.api('api/escrow.php?action=vendor_save_payout_account', 'POST', {
        payout_method_type: methodType,
        bank_name: methodType === 'qris' ? 'QRIS' : bankName,
        account_number: methodType === 'qris' ? '-' : accNumber,
        account_holder: accHolder,
        qris_image_url: methodType === 'qris' ? qrisUrl : ''
      });
      if (!res || res.success === false) {
        throw new Error((res && res.message) || 'Gagal menyimpan tujuan pencairan.');
      }
      App.toast(res.message || 'Tujuan pencairan disimpan.', 'success');
      await this.loadWalletModalContent();
    } catch (err) {
      App.toast(err.message, 'error');
    }
  },

  async requestWithdraw(e) {
    e.preventDefault();
    if (this._isWithdrawing) return;
    const rawVal = document.getElementById('wd-request-amount')?.value || '0';
    const amount = Math.trunc(Number(rawVal));
    if (!Number.isFinite(amount) || amount <= 0) {
      App.toast('Masukkan nominal penarikan yang valid.', 'warning');
      return;
    }
    const submitBtn = e.target?.querySelector('button[type="submit"]');
    this._isWithdrawing = true;
    if (submitBtn) {
      submitBtn.disabled = true;
      submitBtn.dataset.prevText = submitBtn.textContent;
      submitBtn.textContent = 'Mengirim...';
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
    } finally {
      this._isWithdrawing = false;
      if (submitBtn) {
        submitBtn.disabled = false;
        if (submitBtn.dataset.prevText) submitBtn.textContent = submitBtn.dataset.prevText;
      }
    }
  }
};

window.EscrowWallet = EscrowWallet;

document.addEventListener('DOMContentLoaded', () => {
  EscrowWallet.mountFloatingButton();
});
