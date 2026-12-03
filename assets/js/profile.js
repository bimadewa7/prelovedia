/**
 * Prelovedia Profile & Security Manager (Customer & Vendor)
 * - Customer: Email, Password, Name, Phone, Address (Province/City/Address optional)
 * - Vendor: Province & City REQUIRED (shown as seller location), detail address optional
 * - Email change requires current password confirmation
 */
(function (global) {
  'use strict';

  const PROVINCES = [
    'Aceh', 'Sumatera Utara', 'Sumatera Barat', 'Riau', 'Kepulauan Riau', 'Jambi',
    'Sumatera Selatan', 'Kepulauan Bangka Belitung', 'Bengkulu', 'Lampung',
    'DKI Jakarta', 'Banten', 'Jawa Barat', 'Jawa Tengah', 'DI Yogyakarta', 'Jawa Timur',
    'Bali', 'Nusa Tenggara Barat', 'Nusa Tenggara Timur',
    'Kalimantan Barat', 'Kalimantan Tengah', 'Kalimantan Selatan', 'Kalimantan Timur', 'Kalimantan Utara',
    'Sulawesi Utara', 'Gorontalo', 'Sulawesi Tengah', 'Sulawesi Barat', 'Sulawesi Selatan', 'Sulawesi Tenggara',
    'Maluku', 'Maluku Utara', 'Papua', 'Papua Barat', 'Papua Selatan', 'Papua Tengah', 'Papua Pegunungan', 'Papua Barat Daya'
  ];

  const EYE_SVG = '<svg width="18" height="18" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2" stroke-linecap="round" stroke-linejoin="round"><path d="M2 12s3.5-7 10-7 10 7 10 7-3.5 7-10 7-10-7-10-7Z"/><circle cx="12" cy="12" r="3"/></svg>';
  const EYE_OFF_SVG = '<svg width="18" height="18" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2" stroke-linecap="round" stroke-linejoin="round"><path d="M9.88 9.88a3 3 0 1 0 4.24 4.24"/><path d="M10.73 5.08A10.43 10.43 0 0 1 12 5c7 0 10 7 10 7a13.16 13.16 0 0 1-1.67 2.68"/><path d="M6.61 6.61A13.526 13.526 0 0 0 2 12s3 7 10 7a9.74 9.74 0 0 0 5.39-1.61"/><line x1="2" x2="22" y1="2" y2="22"/></svg>';

  function esc(str) {
    return String(str == null ? '' : str)
      .replace(/&/g, '&amp;').replace(/</g, '&lt;').replace(/>/g, '&gt;')
      .replace(/"/g, '&quot;').replace(/'/g, '&#39;');
  }

  async function callApi(action, payload) {
    if (global.SupabaseAPI && global.SupabaseAPI.isEnabled()) {
      return await global.SupabaseAPI.handleRequest(`api/profile.php?action=${action}`, 'POST', payload);
    }
    throw new Error('Koneksi backend belum aktif.');
  }

  async function fetchCurrentUser() {
    if (global.SupabaseAPI && global.SupabaseAPI.isEnabled()) {
      const res = await global.SupabaseAPI.handleRequest('api/auth.php?action=me', 'GET');
      return res && res.user ? res.user : null;
    }
    return null;
  }

  function showMsg(el, text, isErr) {
    if (!el) return;
    el.textContent = text;
    el.style.display = text ? 'block' : 'none';
    el.style.padding = '10px 14px';
    el.style.borderRadius = '10px';
    el.style.fontSize = '13px';
    el.style.fontWeight = '600';
    el.style.background = isErr ? 'var(--color-danger-bg)' : 'var(--color-success-bg)';
    el.style.color = isErr ? 'var(--color-danger)' : 'var(--color-success)';
  }

  function ensureModalRoot() {
    let root = document.getElementById('prelovedia-profile-modal');
    if (root) return root;
    root = document.createElement('div');
    root.id = 'prelovedia-profile-modal';
    root.style.cssText = 'position:fixed;inset:0;z-index:1200;display:none;align-items:center;justify-content:center;padding:16px;background:var(--modal-backdrop,rgba(0,0,0,0.6));backdrop-filter:blur(3px);';
    root.addEventListener('click', (e) => {
      if (e.target === root) closeProfileModal();
    });
    document.body.appendChild(root);
    return root;
  }

  function closeProfileModal() {
    const root = document.getElementById('prelovedia-profile-modal');
    if (root) root.style.display = 'none';
  }

  function pwFieldHtml(id, label, placeholder) {
    return `
      <div style="display:flex;flex-direction:column;gap:6px;">
        <label for="${id}" style="font-size:13px;font-weight:600;color:var(--fm-ink);">${label}</label>
        <div style="position:relative;display:flex;align-items:center;">
          <input id="${id}" type="password" placeholder="${placeholder}" autocomplete="off"
            style="width:100%;padding:11px 42px 11px 14px;border-radius:10px;border:1px solid var(--fm-border);background:var(--fm-surface);color:var(--fm-ink);font-size:14px;">
          <button type="button" data-pw-toggle="${id}" aria-label="Tampilkan sandi"
            style="position:absolute;right:10px;background:none;border:none;color:var(--fm-subtle);cursor:pointer;display:flex;align-items:center;padding:4px;">
            ${EYE_SVG}
          </button>
        </div>
      </div>`;
  }

  async function openProfileModal(prefetchedUser) {
    const user = prefetchedUser || await fetchCurrentUser();
    if (!user) {
      global.location.href = 'login.html';
      return;
    }

    const isVendor = user.role === 'vendor' || Boolean(user.vendor_id);
    const curProv = user.store_province || user.province || '';
    const curCity = user.store_city || user.city || '';
    const root = ensureModalRoot();

    const provOptions = ['<option value="">-- Pilih Provinsi --</option>']
      .concat(PROVINCES.map((p) => `<option value="${esc(p)}"${p === curProv ? ' selected' : ''}>${esc(p)}</option>`))
      .join('');

    root.innerHTML = `
      <div style="width:100%;max-width:540px;max-height:90vh;overflow-y:auto;background:var(--fm-surface);color:var(--fm-ink);border:1px solid var(--fm-border);border-radius:18px;box-shadow:var(--shadow-popover);padding:24px;">
        <div style="display:flex;align-items:center;justify-content:space-between;gap:12px;margin-bottom:16px;">
          <div>
            <h2 style="margin:0;font-family:var(--font-display);font-size:20px;font-weight:800;color:var(--fm-ink);">Pengaturan Profil</h2>
            <p style="margin:4px 0 0;font-size:13px;color:var(--fm-subtle);">${isVendor ? 'Akun Penjual (Provinsi & Kota wajib untuk lokasi toko)' : 'Akun Pembeli (Alamat bersifat opsional)'}</p>
          </div>
          <button type="button" id="plv-prof-close" aria-label="Tutup" style="width:36px;height:36px;border-radius:9999px;border:1px solid var(--fm-border);background:var(--fm-muted-surface);color:var(--fm-ink);cursor:pointer;font-size:18px;">&times;</button>
        </div>

        <div style="display:flex;gap:8px;padding:4px;border-radius:12px;background:var(--fm-muted-surface);margin-bottom:18px;">
          <button type="button" data-ptab="info" style="flex:1;padding:9px 12px;border-radius:9px;border:none;font-weight:700;font-size:13px;cursor:pointer;background:var(--fm-primary);color:#fff;">Data Diri &amp; Alamat</button>
          <button type="button" data-ptab="pw" style="flex:1;padding:9px 12px;border-radius:9px;border:none;font-weight:700;font-size:13px;cursor:pointer;background:transparent;color:var(--fm-muted);">Ubah Kata Sandi</button>
        </div>

        <div id="plv-prof-msg" style="display:none;margin-bottom:14px;"></div>

        <form id="plv-prof-form" style="display:flex;flex-direction:column;gap:14px;">
          <div style="display:flex;flex-direction:column;gap:6px;">
            <label for="plv-p-name" style="font-size:13px;font-weight:600;">Nama Lengkap *</label>
            <input id="plv-p-name" type="text" required value="${esc(user.name)}" style="padding:11px 14px;border-radius:10px;border:1px solid var(--fm-border);background:var(--fm-surface);color:var(--fm-ink);font-size:14px;">
          </div>

          <div style="display:grid;grid-template-columns:1fr 1fr;gap:12px;">
            <div style="display:flex;flex-direction:column;gap:6px;">
              <label for="plv-p-email" style="font-size:13px;font-weight:600;">Email *</label>
              <input id="plv-p-email" type="email" required value="${esc(user.email)}" style="padding:11px 14px;border-radius:10px;border:1px solid var(--fm-border);background:var(--fm-surface);color:var(--fm-ink);font-size:14px;">
            </div>
            <div style="display:flex;flex-direction:column;gap:6px;">
              <label for="plv-p-phone" style="font-size:13px;font-weight:600;">Nomor HP / WhatsApp</label>
              <input id="plv-p-phone" type="tel" value="${esc(user.phone || user.whatsapp_number || '')}" placeholder="08xxxxxxxxxx" style="padding:11px 14px;border-radius:10px;border:1px solid var(--fm-border);background:var(--fm-surface);color:var(--fm-ink);font-size:14px;">
            </div>
          </div>

          <div id="plv-email-pw-wrap" style="display:none;padding:12px;border-radius:12px;background:var(--fm-primary-soft);border:1px solid var(--fm-primary-line);">
            ${pwFieldHtml('plv-p-curpw-email', 'Konfirmasi Kata Sandi Saat Ini (wajib karena email diubah)', 'Masukkan kata sandi Anda')}
          </div>

          <div style="display:grid;grid-template-columns:1fr 1fr;gap:12px;">
            <div style="display:flex;flex-direction:column;gap:6px;">
              <label for="plv-p-prov" style="font-size:13px;font-weight:600;">Provinsi ${isVendor ? '<span style="color:var(--color-danger);">*</span>' : '<span style="color:var(--fm-subtle);font-weight:400;">(Opsional)</span>'}</label>
              <select id="plv-p-prov" ${isVendor ? 'required' : ''} style="padding:11px 12px;border-radius:10px;border:1px solid var(--fm-border);background:var(--fm-surface);color:var(--fm-ink);font-size:14px;">${provOptions}</select>
            </div>
            <div style="display:flex;flex-direction:column;gap:6px;">
              <label for="plv-p-city" style="font-size:13px;font-weight:600;">Kota / Kabupaten ${isVendor ? '<span style="color:var(--color-danger);">*</span>' : '<span style="color:var(--fm-subtle);font-weight:400;">(Opsional)</span>'}</label>
              <input id="plv-p-city" type="text" ${isVendor ? 'required' : ''} value="${esc(curCity)}" placeholder="Contoh: Bandung" style="padding:11px 14px;border-radius:10px;border:1px solid var(--fm-border);background:var(--fm-surface);color:var(--fm-ink);font-size:14px;">
            </div>
          </div>

          <div style="display:flex;flex-direction:column;gap:6px;">
            <label for="plv-p-addr" style="font-size:13px;font-weight:600;">Alamat Lengkap <span style="color:var(--fm-subtle);font-weight:400;">(Opsional)</span></label>
            <textarea id="plv-p-addr" rows="2" placeholder="${isVendor ? 'Opsional. Tidak ditampilkan ke pembeli, pembeli hanya melihat Kota & Provinsi.' : 'Opsional. Otomatis dipakai untuk mempermudah checkout.'}" style="padding:10px 14px;border-radius:10px;border:1px solid var(--fm-border);background:var(--fm-surface);color:var(--fm-ink);font-size:14px;resize:vertical;">${esc(user.shipping_address || '')}</textarea>
          </div>

          <div style="display:flex;justify-content:flex-end;gap:10px;margin-top:6px;">
            <button type="button" id="plv-prof-cancel" style="padding:11px 18px;border-radius:9999px;border:1px solid var(--fm-border-strong);background:var(--fm-surface);color:var(--fm-ink);font-weight:600;font-size:14px;cursor:pointer;">Batal</button>
            <button type="submit" id="plv-prof-save" style="padding:11px 22px;border-radius:9999px;border:none;background:var(--fm-primary);color:#fff;font-weight:700;font-size:14px;cursor:pointer;">Simpan Profil</button>
          </div>
        </form>

        <form id="plv-pw-form" style="display:none;flex-direction:column;gap:14px;">
          ${pwFieldHtml('plv-pw-cur', 'Kata Sandi Saat Ini *', 'Masukkan sandi saat ini')}
          ${pwFieldHtml('plv-pw-new', 'Kata Sandi Baru (min. 8 karakter) *', 'Masukkan sandi baru')}
          ${pwFieldHtml('plv-pw-conf', 'Konfirmasi Kata Sandi Baru *', 'Ulangi sandi baru')}
          <div style="display:flex;justify-content:flex-end;gap:10px;margin-top:6px;">
            <button type="submit" id="plv-pw-save" style="padding:11px 22px;border-radius:9999px;border:none;background:var(--fm-primary);color:#fff;font-weight:700;font-size:14px;cursor:pointer;">Perbarui Kata Sandi</button>
          </div>
        </form>
      </div>
    `;

    root.style.display = 'flex';

    const msgEl = document.getElementById('plv-prof-msg');
    const infoForm = document.getElementById('plv-prof-form');
    const pwForm = document.getElementById('plv-pw-form');
    const emailInput = document.getElementById('plv-p-email');
    const emailPwWrap = document.getElementById('plv-email-pw-wrap');
    const origEmail = String(user.email || '').trim().toLowerCase();

    document.getElementById('plv-prof-close').onclick = closeProfileModal;
    document.getElementById('plv-prof-cancel').onclick = closeProfileModal;

    root.querySelectorAll('[data-pw-toggle]').forEach((btn) => {
      btn.addEventListener('click', () => {
        const inp = document.getElementById(btn.getAttribute('data-pw-toggle'));
        if (!inp) return;
        const show = inp.type === 'password';
        inp.type = show ? 'text' : 'password';
        btn.innerHTML = show ? EYE_OFF_SVG : EYE_SVG;
      });
    });

    root.querySelectorAll('[data-ptab]').forEach((tabBtn) => {
      tabBtn.addEventListener('click', () => {
        const target = tabBtn.getAttribute('data-ptab');
        showMsg(msgEl, '', false);
        root.querySelectorAll('[data-ptab]').forEach((b) => {
          const active = b.getAttribute('data-ptab') === target;
          b.style.background = active ? 'var(--fm-primary)' : 'transparent';
          b.style.color = active ? '#fff' : 'var(--fm-muted)';
        });
        infoForm.style.display = target === 'info' ? 'flex' : 'none';
        pwForm.style.display = target === 'pw' ? 'flex' : 'none';
      });
    });

    emailInput.addEventListener('input', () => {
      const changed = emailInput.value.trim().toLowerCase() !== origEmail;
      emailPwWrap.style.display = changed ? 'block' : 'none';
    });

    infoForm.addEventListener('submit', async (e) => {
      e.preventDefault();
      const saveBtn = document.getElementById('plv-prof-save');
      saveBtn.disabled = true;
      saveBtn.textContent = 'Menyimpan...';
      try {
        const res = await callApi('update_profile', {
          name: document.getElementById('plv-p-name').value.trim(),
          email: emailInput.value.trim(),
          phone: document.getElementById('plv-p-phone').value.trim(),
          province: document.getElementById('plv-p-prov').value.trim(),
          city: document.getElementById('plv-p-city').value.trim(),
          shipping_address: document.getElementById('plv-p-addr').value.trim(),
          current_password: (document.getElementById('plv-p-curpw-email') || {}).value || ''
        });
        if (!res || !res.success) {
          showMsg(msgEl, (res && res.message) || 'Gagal memperbarui profil.', true);
        } else {
          showMsg(msgEl, res.message || 'Profil berhasil diperbarui.', false);
          if (global.PrelovediaState && res.user) global.PrelovediaState.user = res.user;
          setTimeout(() => {
            closeProfileModal();
            if (typeof global.refreshAuthUI === 'function') global.refreshAuthUI();
            else global.location.reload();
          }, 900);
        }
      } catch (err) {
        showMsg(msgEl, err.message || 'Terjadi kesalahan.', true);
      } finally {
        saveBtn.disabled = false;
        saveBtn.textContent = 'Simpan Profil';
      }
    });

    pwForm.addEventListener('submit', async (e) => {
      e.preventDefault();
      const cur = document.getElementById('plv-pw-cur').value;
      const nw = document.getElementById('plv-pw-new').value;
      const cf = document.getElementById('plv-pw-conf').value;
      if (nw !== cf) {
        showMsg(msgEl, 'Konfirmasi kata sandi baru tidak cocok.', true);
        return;
      }
      const btn = document.getElementById('plv-pw-save');
      btn.disabled = true;
      btn.textContent = 'Memproses...';
      try {
        const res = await callApi('change_password', { current_password: cur, new_password: nw });
        if (!res || !res.success) {
          showMsg(msgEl, (res && res.message) || 'Gagal mengubah kata sandi.', true);
        } else {
          showMsg(msgEl, res.message || 'Kata sandi berhasil diperbarui.', false);
          pwForm.reset();
        }
      } catch (err) {
        showMsg(msgEl, err.message || 'Terjadi kesalahan.', true);
      } finally {
        btn.disabled = false;
        btn.textContent = 'Perbarui Kata Sandi';
      }
    });
  }

  function mountProfileLauncher() {
    if (document.getElementById('plv-profile-launcher')) return;
    fetchCurrentUser().then((user) => {
      if (!user) return;
      const btn = document.createElement('button');
      btn.id = 'plv-profile-launcher';
      btn.type = 'button';
      btn.textContent = 'Ubah Profil';
      btn.title = 'Pengaturan Data Diri & Kata Sandi';
      btn.style.cssText = 'position:fixed;right:16px;bottom:136px;z-index:940;padding:10px 14px;border-radius:9999px;border:1px solid var(--fm-border-strong);background:var(--fm-surface);color:var(--fm-ink);font-size:12px;font-weight:700;box-shadow:var(--shadow-popover);cursor:pointer;display:inline-flex;align-items:center;gap:6px;';
      btn.addEventListener('click', () => openProfileModal());
      document.body.appendChild(btn);
    }).catch(() => {});
  }

  if (document.readyState === 'loading') {
    document.addEventListener('DOMContentLoaded', mountProfileLauncher);
  } else {
    mountProfileLauncher();
  }

  global.PrelovediaProfile = {
    PROVINCES,
    open: openProfileModal,
    close: closeProfileModal
  };
})(window);
