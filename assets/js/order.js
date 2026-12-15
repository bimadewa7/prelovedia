/**
 * ShopME Order Processing, Checkout & Payment Tracking
 */

const Order = {
  currentOrder: null,

  formatOrderStatus(status) {
    const map = {
      menunggu_pembayaran: 'Menunggu Pembayaran',
      menunggu_konfirmasi: 'Menunggu Verifikasi Admin',
      diproses: 'Sedang Diproses Penjual',
      dikirim: 'Dalam Pengiriman',
      selesai: 'Selesai',
      mengajukan_retur: 'Mengajukan Retur',
      retur: 'Retur Disetujui',
      dibatalkan: 'Dibatalkan'
    };
    return map[status] || String(status || '-').replace(/_/g, ' ');
  },

  formatEscrowStatus(status) {
    const map = {
      unpaid: 'Belum Dibayar',
      waiting_approval: 'Menunggu Verifikasi Escrow',
      held: 'Dana Ditahan Escrow',
      released: 'Dana Cair ke Penjual',
      refunded: 'Dana Direfund'
    };
    return map[String(status || '').toLowerCase()] || '';
  },

  async initCheckout(opts = {}) {
    const container = document.getElementById('checkout-container');
    if (!container) return;

    if (!App.currentUser) {
      container.innerHTML = App.renderLoginPromptCard({
        title: 'Login Diperlukan untuk Keranjang',
        returnHash: 'index.html#checkout'
      });
      return;
    }

    if (App.currentUser.role === 'admin') {
      container.innerHTML = `
        <div class="empty-state">
          <h3 class="empty-state-title">Checkout Tidak Tersedia untuk Admin</h3>
          <p class="empty-state-desc">Akun Admin Platform tidak diizinkan membuat pesanan pembelian. Gunakan akun Pembeli atau Penjual untuk berbelanja.</p>
          <a href="admin.html" class="btn btn-primary" style="padding:10px 24px;">Kembali ke CMS Admin &rarr;</a>
        </div>
      `;
      return;
    }

    if (App.cart.length === 0) {
      container.innerHTML = `
        <div style="text-align:center; padding:64px 20px; background:var(--color-surface, #FFFFFF); border-radius:var(--radius-cards, 16px); border:1px solid var(--color-border, #E5E7EB); box-shadow:var(--shadow-sm); max-width:540px; margin:40px auto;">
          <div style="width:56px; height:56px; margin:0 auto 14px; border-radius:50%; background:var(--color-primary-soft, #EFF6FF); color:var(--color-primary, #2563EB); display:flex; align-items:center; justify-content:center;">
            <svg viewBox="0 0 24 24" width="26" height="26" fill="none" stroke="currentColor" stroke-width="2" stroke-linecap="round" stroke-linejoin="round" aria-hidden="true"><circle cx="9" cy="21" r="1"></circle><circle cx="20" cy="21" r="1"></circle><path d="M1 1h4l2.68 13.39a2 2 0 0 0 2 1.61h9.72a2 2 0 0 0 2-1.61L23 6H6"></path></svg>
          </div>
          <h3 style="font-size:22px; font-weight:700; color:var(--color-ink, #111827); margin-bottom:8px;">Keranjang Belanja Kosong</h3>
          <p style="font-size:14px; color:var(--color-muted, #4B5563); max-width:380px; margin:0 auto 24px;">Pilih barang preloved unik di Prelovedia untuk mulai berbelanja.</p>
          <button class="btn btn-primary" onclick="App.navigate('catalog')" style="padding:10px 24px;">Mulai Belanja &rarr;</button>
        </div>
      `;
      return;
    }

    // Sinkronkan harga & stok terbaru dari server saat masuk checkout agar stale cart segera diperbarui
    let cartModified = false;
    if (!opts.skipSync) {
      try {
        const syncRes = await App.api('api/products.php?action=list&limit=200');
        const liveMap = new Map((syncRes.products || []).map(p => [Number(p.id), p]));
        App.cart.forEach(item => {
          const live = liveMap.get(Number(item.product_id));
          if (!live) return;
          let livePrice = Number(live.price || item.price);
          let liveStock = Math.max(0, parseInt(live.stock_quantity, 10) || 0);
          if (item.selected_variant && Array.isArray(live.variants)) {
            const matchedVar = live.variants.find(v => v.name === item.selected_variant);
            if (matchedVar) {
              liveStock = Math.max(0, parseInt(matchedVar.stock, 10) || 0);
              if (matchedVar.price !== undefined) livePrice = Number(matchedVar.price);
            }
          }
          if (liveStock !== item.max_stock || livePrice !== item.price) {
            item.max_stock = liveStock;
            item.price = livePrice;
            if (liveStock > 0 && item.quantity > liveStock) item.quantity = liveStock;
            if (liveStock <= 0) item.selected = false;
            cartModified = true;
          }
        });
      } catch (_) {}
    }

    // Pastikan hanya 1 toko yang tercentang aktif secara default
    const selectedVendors = new Set(
      App.cart.filter(i => i.selected === true).map(i => i.vendor_id || 1)
    );
    const activeVendorId = selectedVendors.size > 0
      ? [...selectedVendors][0]
      : (App.cart[0]?.vendor_id || 1);

    App.cart.forEach(i => {
      const vId = i.vendor_id || 1;
      if (i.selected === undefined) {
        i.selected = (vId === activeVendorId);
        cartModified = true;
      } else if (i.selected && vId !== activeVendorId) {
        i.selected = false;
        cartModified = true;
      }
    });
    if (cartModified) {
      App.saveCart();
    }

    // Kelompokkan item di keranjang berdasarkan toko (vendor_id)
    const storesMap = {};
    App.cart.forEach((item, idx) => {
      const vId = item.vendor_id || 1;
      if (!storesMap[vId]) {
        storesMap[vId] = {
          vendor_id: vId,
          store_name: item.store_name || 'Toko Preloved',
          items: []
        };
      }
      storesMap[vId].items.push({ item, idx });
    });

    const selectedItems = App.cart.filter(i => i.selected);
    const activeStoreName = selectedItems.length > 0 ? selectedItems[0].store_name : null;
    const totalUnits = selectedItems.reduce((sum, item) => sum + (parseInt(item.quantity, 10) || 1), 0);
    const subtotal = selectedItems.reduce((sum, item) => sum + (item.price * item.quantity), 0);

    const storeGroupsHtml = Object.values(storesMap).map(st => {
      const isStoreFullySelected = st.items.every(entry => entry.item.selected);
      const isStorePartiallySelected = st.items.some(entry => entry.item.selected);

      const itemsInStoreHtml = st.items.map(({ item, idx }) => `
        <div class="checkout-cart-item-row">
          <div class="checkout-cart-item-left">
            <input type="checkbox" id="cart-item-check-${idx}" style="width:18px; height:18px; accent-color:var(--color-primary, #2563EB); cursor:pointer; flex-shrink:0;" ${item.selected ? 'checked' : ''} onchange="Order.toggleItemSelect(${idx}, this.checked)">
            <label for="cart-item-check-${idx}" class="checkout-cart-item-label">
              <img src="${App.escapeHtml(item.image_path)}" alt="${App.escapeHtml(item.name)}" style="width:60px; height:60px; border-radius:12px; object-fit:cover; border:1px solid var(--color-border, #E5E7EB); flex-shrink:0;">
              <div class="checkout-cart-item-info">
                <div class="checkout-cart-item-title">${App.escapeHtml(item.name)}</div>
                ${item.selected_variant ? `<div class="cart-item-variant" style="margin-top:3px;">Varian: ${App.escapeHtml(item.selected_variant)}</div>` : ''}
                <div style="font-size:12px; color:var(--color-muted, #4B5563); margin-top:3px;">${App.formatRupiah(item.price)}</div>
              </div>
            </label>
          </div>
          <div class="checkout-cart-item-right">
            <div style="display:flex; align-items:center; gap:6px; flex-shrink:0;">
              <div style="display:inline-flex; align-items:center; border:1px solid var(--color-border, #EBEBEB); border-radius:9999px; overflow:hidden; background:var(--color-surface, #FFFFFF);">
                <button type="button" class="btn btn-sm" style="padding:2px 8px; border:none; background:transparent;" onclick="Order.updateQuantity(${idx}, -1)" aria-label="Kurangi kuantitas">-</button>
                <span style="padding:2px 8px; font-size:12px; font-weight:600; min-width:24px; text-align:center;">${item.quantity}</span>
                <button type="button" class="btn btn-sm" style="padding:2px 8px; border:none; background:transparent;" onclick="Order.updateQuantity(${idx}, 1)" aria-label="Tambah kuantitas">+</button>
              </div>
              <button type="button" style="color:var(--color-danger); border:none; background:none; cursor:pointer; font-size:18px; min-width:36px; min-height:36px; display:inline-flex; align-items:center; justify-content:center;" onclick="Order.removeItem(${idx})" aria-label="Hapus barang" title="Hapus dari keranjang">&times;</button>
            </div>
            <div class="checkout-cart-item-subtotal">
              ${App.formatRupiah(item.price * item.quantity)}
            </div>
          </div>
        </div>
      `).join('');

      return `
        <div class="card" style="margin-bottom:20px; box-shadow:var(--shadow-sm);">
          <div class="card-header" style="background:var(--color-primary-soft, #EFF6FF); display:flex; align-items:center; justify-content:space-between; padding:12px 18px;">
            <div style="display:flex; align-items:center; gap:8px;">
              <input type="checkbox" id="store-check-${st.vendor_id}" style="width:18px; height:18px; accent-color:var(--color-primary, #2563EB); cursor:pointer;" ${isStoreFullySelected ? 'checked' : ''} onchange="Order.toggleStoreSelect(${st.vendor_id}, this.checked)">
              <label for="store-check-${st.vendor_id}" style="cursor:pointer; margin:0; font-weight:700; font-size:14px; color:var(--color-ink, #111827); display:inline-flex; align-items:center; gap:6px;">
                <svg viewBox="0 0 24 24" width="15" height="15" fill="none" stroke="var(--color-primary, #2563EB)" stroke-width="2" stroke-linecap="round" stroke-linejoin="round" aria-hidden="true"><path d="M3 9l9-7 9 7v11a2 2 0 0 1-2 2H5a2 2 0 0 1-2-2z"></path><polyline points="9 22 9 12 15 12 15 22"></polyline></svg>
                <span>${App.escapeHtml(st.store_name)}</span>
              </label>
            </div>
            <span style="font-size:12px; color:var(--color-muted-gray);">${st.items.length} jenis barang</span>
          </div>
          <div class="card-body" style="padding:12px 18px;">
            ${itemsInStoreHtml}
          </div>
        </div>
      `;
    }).join('');

    const savedPhone = App.escapeHtml(App.currentUser.phone || '');
    const rawAddr = (App.currentUser.shipping_address || '').trim();
    const rawCity = (App.currentUser.city || '').trim();
    const addrLower = rawAddr.toLowerCase();
    const cityLower = rawCity.toLowerCase();
    const savedAddressParts = [];
    if (rawAddr) savedAddressParts.push(rawAddr);
    if (rawCity && (!addrLower || !addrLower.includes(cityLower))) {
      savedAddressParts.push(rawCity);
    }
    const savedAddress = App.escapeHtml(savedAddressParts.join(', '));

    container.innerHTML = `
      <div class="checkout-header-row">
        <div>
          <a href="#catalog" onclick="App.navigate('catalog'); return false;" style="font-size:13px; font-weight:600; color:var(--color-muted, #4B5563); text-decoration:none;">&larr; Lanjutkan Belanja</a>
          <h2 class="checkout-page-title" style="margin-top:4px;">Keranjang &amp; Checkout</h2>
        </div>
        <div>
          <span style="font-size:13px; color:var(--color-muted, #4B5563);">
            ${selectedItems.length} dari ${App.cart.length} barang terpilih
          </span>
        </div>
      </div>

      ${selectedItems.length > 0 ? `
        <div class="checkout-mobile-jump-bar">
          <div>
            <div style="font-size:11px; font-weight:700; text-transform:uppercase; color:var(--color-muted, #4B5563); letter-spacing:0.03em;">${totalUnits} Unit Terpilih</div>
            <div style="font-size:17px; font-weight:800; color:var(--color-ink-brand, #1E3A8A);">${App.formatRupiah(subtotal)}</div>
          </div>
          <button type="button" class="btn btn-primary btn-sm" onclick="document.getElementById('form-checkout')?.scrollIntoView({behavior:'smooth', block:'start'});">
            Isi Alamat &amp; Bayar &darr;
          </button>
        </div>
      ` : ''}

      <div class="checkout-main-grid">
        <!-- Left: Cart Items Grouped by Store (Shopee/Tokopedia Style) -->
        <div>
          <div style="font-size:12px; color:var(--color-muted, #4B5563); margin-bottom:12px;">
            * Centang 1 atau beberapa barang yang ingin Anda bayar sekarang. Transaksi diproses per 1 toko pilihan.
          </div>
          ${storeGroupsHtml}
        </div>

        <!-- Right: Shipping Address & Order Summary (Sticky) -->
        <div style="display:flex; flex-direction:column; gap:20px;">
          <!-- Shipping Form Card -->
          <div class="card" style="box-shadow:var(--shadow-sm);">
            <div class="card-header">
              <h3 class="card-title" style="font-size:16px;">Tujuan Pengiriman</h3>
            </div>
            <div class="card-body">
              <form id="form-checkout" onsubmit="Order.submitCheckout(event)">
                <div class="form-group" style="margin-bottom:10px;">
                  <label class="form-label" for="co-name" style="font-size:12px;">Nama Penerima *</label>
                  <input type="text" id="co-name" class="form-control" value="${App.escapeHtml(App.currentUser.name)}" required style="padding:8px 14px;">
                </div>

                <div class="form-group" style="margin-bottom:10px;">
                  <label class="form-label" for="co-phone" style="font-size:12px;">Nomor Telepon / WhatsApp *</label>
                  <input type="tel" id="co-phone" class="form-control" value="${savedPhone}" placeholder="08..." required style="padding:8px 14px;">
                </div>

                <div class="form-group" style="margin-bottom:10px;">
                  <label class="form-label" for="co-address" style="font-size:12px;">Alamat Lengkap Pengiriman *</label>
                  <textarea id="co-address" class="form-control" rows="2" placeholder="Alamat lengkap..." required style="padding:8px 14px; min-height:64px;">${savedAddress}</textarea>
                </div>

                <div class="form-group" style="margin-bottom:14px;">
                  <label class="form-label" for="co-notes" style="font-size:12px;">Catatan (Opsional)</label>
                  <input type="text" id="co-notes" class="form-control" placeholder="Instruksi kurir..." style="padding:8px 14px;">
                </div>

                <div style="border-top:1px solid var(--color-border, #E5E7EB); padding-top:14px; margin-bottom:14px;">
                  <div style="display:flex; justify-content:space-between; margin-bottom:6px; font-size:13px;">
                    <span style="color:var(--color-muted, #4B5563);">Barang Terpilih</span>
                    <span style="font-weight:600; color:var(--color-ink, #1F2937);">${totalUnits} unit (${App.escapeHtml(activeStoreName || '-')})</span>
                  </div>
                  <div style="display:flex; justify-content:space-between; margin-bottom:6px; font-size:13px;">
                    <span style="color:var(--color-muted, #4B5563);">Subtotal</span>
                    <span style="font-weight:600; color:var(--color-ink, #1F2937);">${App.formatRupiah(subtotal)}</span>
                  </div>
                  <div style="display:flex; justify-content:space-between; margin-bottom:10px; font-size:13px;">
                    <span style="color:var(--color-muted, #4B5563);">Ongkir</span>
                    <span style="font-weight:600; color:var(--color-success, #047857);">Bebas Ongkir</span>
                  </div>
                  <div style="display:flex; justify-content:space-between; border-top:1px solid var(--color-border, #E5E7EB); padding-top:10px; font-size:16px;">
                    <span style="font-weight:700; color:var(--color-ink-brand, #1E3A8A);">Total Tagihan</span>
                    <span style="font-weight:700; color:var(--color-ink-brand, #1E3A8A);">${App.formatRupiah(subtotal)}</span>
                  </div>
                </div>

                <button type="submit" id="btn-submit-order" class="btn btn-primary btn-block btn-lg" ${selectedItems.length === 0 ? 'disabled style="opacity:0.5; cursor:not-allowed;"' : ''}>
                  ${selectedItems.length > 0 ? `Bayar ${totalUnits} Unit (${App.formatRupiah(subtotal)}) &rarr;` : 'Pilih Minimal 1 Barang'}
                </button>
              </form>
            </div>
          </div>
        </div>
      </div>
    `;
  },

  toggleItemSelect(itemIndex, isChecked) {
    if (!App.cart[itemIndex]) return;
    const targetItem = App.cart[itemIndex];

    if (isChecked) {
      // Jika mencentang item dari toko yang berbeda, alihkan pilihan ke toko baru tersebut
      const currentSelected = App.cart.filter(i => i.selected);
      if (currentSelected.length > 0 && currentSelected[0].vendor_id !== targetItem.vendor_id) {
        App.cart.forEach(i => {
          if (i.vendor_id !== targetItem.vendor_id) i.selected = false;
        });
        App.toast(`Checkout dialihkan ke produk toko "${targetItem.store_name}".`, 'info');
      }
      targetItem.selected = true;
    } else {
      targetItem.selected = false;
    }

    App.saveCart();
    this.initCheckout({ skipSync: true });
  },

  toggleStoreSelect(vendorId, isChecked) {
    if (isChecked) {
      // Unselect all items from other stores, select all items from this store
      App.cart.forEach(i => {
        i.selected = (i.vendor_id === vendorId);
      });
      const selectedItem = App.cart.find(i => i.vendor_id === vendorId);
      if (selectedItem) {
        App.toast(`Semua barang dari toko "${selectedItem.store_name}" dipilih.`, 'info');
      }
    } else {
      // Unselect all items from this store
      App.cart.forEach(i => {
        if (i.vendor_id === vendorId) i.selected = false;
      });
    }

    App.saveCart();
    this.initCheckout({ skipSync: true });
  },

  async updateQuantity(index, delta) {
    if (!App.cart[index]) return;
    const item = App.cart[index];
    const newQty = (parseInt(item.quantity, 10) || 1) + delta;
    if (newQty <= 0) {
      const ok = await App.confirm(`Hapus "${item.name}" dari keranjang belanja?`, 'Hapus Barang', 'Hapus', 'Batal');
      if (ok) {
        this.removeItem(index);
      }
      return;
    }
    const parsedMax = parseInt(item.max_stock, 10);
    const maxStock = Number.isFinite(parsedMax) && parsedMax >= 0 ? parsedMax : 0;
    if (maxStock <= 0) {
      App.toast(`Stok produk "${item.name}" saat ini habis.`, 'warning');
      return;
    }
    if (newQty > maxStock) {
      App.toast(`Stok produk "${item.name}" hanya tersedia ${maxStock} unit.`, 'warning');
      return;
    }
    item.quantity = newQty;
    App.saveCart();
    this.initCheckout({ skipSync: true });
  },

  removeItem(index) {
    App.cart.splice(index, 1);
    App.saveCart();
    this.initCheckout({ skipSync: true });
  },

  async submitCheckout(e) {
    e.preventDefault();
    const btn = document.getElementById('btn-submit-order');
    if (btn) btn.disabled = true;

    const selectedItems = App.cart.filter(i => i.selected);
    if (selectedItems.length === 0) {
      App.toast('Silakan centang minimal 1 barang untuk diproses.', 'warning');
      if (btn) btn.disabled = false;
      return;
    }

    const recipientName = document.getElementById('co-name').value.trim();
    const recipientPhone = document.getElementById('co-phone').value.trim();
    const shippingAddress = document.getElementById('co-address').value.trim();
    const shippingNotes = document.getElementById('co-notes').value.trim();

    const payload = {
      recipient_name: recipientName,
      recipient_phone: recipientPhone,
      shipping_address: shippingAddress,
      shipping_notes: shippingNotes,
      items: selectedItems.map(i => ({ 
        product_id: i.product_id, 
        quantity: i.quantity,
        selected_variant: i.selected_variant || null,
        selected_variant_id: i.selected_variant_id || null,
        unit_price: i.price
      }))
    };

    try {
      const res = await App.api('api/orders.php?action=create', 'POST', payload);
      App.toast(res.message, 'success');
      // Hapus HANYA barang yang baru saja dibeli, barang toko lain tetap tersimpan di keranjang!
      App.cart = App.cart.filter(i => !i.selected);
      App.saveCart();
      App.navigate('order_detail', { orderId: res.order_id });
    } catch (err) {
      App.toast(err.message, 'error');
      if (btn) btn.disabled = false;
    }
  },

  async loadOrderList() {
    const container = document.getElementById('orders-list-container');
    if (!container) return;

    if (!App.currentUser) {
      container.innerHTML = App.renderLoginPromptCard({
        title: 'Masuk untuk Melihat Pesanan',
        returnHash: 'index.html#orders'
      });
      return;
    }

    if (App.currentUser.role === 'admin') {
      container.innerHTML = `
        <div class="empty-state">
          <h3 class="empty-state-title">Pemesanan Pelanggan Tidak Tersedia untuk Admin</h3>
          <p class="empty-state-desc">Akun Admin Platform hanya memantau operasional dan komisi melalui CMS Admin.</p>
          <a href="admin.html" class="btn btn-primary" style="padding:10px 24px;">Buka CMS Admin &rarr;</a>
        </div>
      `;
      return;
    }

    if (!container.innerHTML || !container.innerHTML.trim()) {
      container.innerHTML = '<div style="text-align:center; padding:32px;">Memuat riwayat pesanan...</div>';
    }

    try {
      const res = await App.api('api/orders.php?action=list&scope=buyer');
      const orders = res.orders || [];

      if (orders.length === 0) {
        container.innerHTML = `
          <div class="empty-state">
            <div class="empty-state-icon-badge" aria-hidden="true">
              <svg viewBox="0 0 24 24" width="26" height="26" fill="none" stroke="currentColor" stroke-width="2" stroke-linecap="round" stroke-linejoin="round"><path d="M14 2H6a2 2 0 0 0-2 2v16a2 2 0 0 0 2 2h12a2 2 0 0 0 2-2V8z"></path><polyline points="14 2 14 8 20 8"></polyline></svg>
            </div>
            <h3 class="empty-state-title">Belum Ada Riwayat Pesanan</h3>
            <p class="empty-state-desc">Anda belum pernah membuat transaksi pembelian di Prelovedia.</p>
            <button class="btn btn-primary" style="padding:10px 24px;" onclick="App.navigate('catalog')">Mulai Belanja &rarr;</button>
          </div>
        `;
        return;
      }

      container.innerHTML = orders.map(o => {
        let badgeClass = 'badge-muted';
        if (o.order_status === 'menunggu_pembayaran') badgeClass = 'badge-warning';
        if (o.order_status === 'menunggu_konfirmasi') badgeClass = 'badge-clay';
        if (o.order_status === 'diproses') badgeClass = 'badge-forest';
        if (o.order_status === 'dikirim') badgeClass = 'badge-forest';
        if (o.order_status === 'mengajukan_retur') badgeClass = 'badge-danger';
        if (o.order_status === 'retur') badgeClass = 'badge-danger';
        if (o.order_status === 'selesai') badgeClass = 'badge-success';
        if (o.order_status === 'dibatalkan') badgeClass = 'badge-muted';

        return `
          <div class="card" tabindex="0" role="button" style="margin-bottom:16px; cursor:pointer;" onclick="App.navigate('order_detail', { orderId: ${o.id} })" onkeydown="if(event.key==='Enter'||event.key===' '){event.preventDefault();App.navigate('order_detail',{orderId:${o.id}});}">
            <div class="card-body">
              <div style="display:flex; justify-content:space-between; align-items:flex-start; margin-bottom:12px;">
                <div>
                  <span style="font-weight:700; font-size:15px; color:var(--color-ink);">#${App.escapeHtml(o.order_number)}</span>
                  <div style="font-size:12px; color:var(--color-muted);">${App.formatDateTime(o.created_at)} • Toko: <strong>${App.escapeHtml(o.store_name)}</strong></div>
                </div>
                <span class="badge ${badgeClass}">${App.escapeHtml(this.formatOrderStatus(o.order_status))}</span>
              </div>

              <div style="font-size:14px; margin-bottom:8px;">
                <strong>${App.escapeHtml(o.first_item_name)}</strong>
                <span class="badge badge-forest" style="font-size:11px; margin-left:6px;">${o.total_quantity || o.item_count || 1} unit total</span>
                ${(o.distinct_item_count || 1) > 1 ? `<span style="color:var(--color-muted); font-size:12px; margin-left:4px;">(+${(o.distinct_item_count || 1) - 1} jenis barang lainnya)</span>` : ''}
              </div>

              <div style="display:flex; justify-content:space-between; align-items:center; border-top:1px solid var(--color-border); padding-top:8px;">
                <div style="font-size:13px; color:var(--color-muted);">Total Pembayaran:</div>
                <div style="font-size:16px; font-weight:700; color:var(--color-forest);">${App.formatRupiah(o.total)}</div>
              </div>
            </div>
          </div>
        `;
      }).join('');

    } catch (err) {
      container.innerHTML = `<div style="color:var(--color-danger); text-align:center;">Gagal memuat pesanan: ${App.escapeHtml(err.message)}</div>`;
    }
  },

  async loadOrderDetail(orderId) {
    const container = document.getElementById('order-detail-container');
    if (!container) return;

    container.innerHTML = '<div style="text-align:center; padding:32px;">Memuat rincian pesanan...</div>';

    try {
      const res = await App.api(`api/orders.php?action=detail&id=${orderId}`);
      const o = res.order;
      this.currentOrder = o;

      let escrowCfg = this._escrowSettings || null;
      if (!escrowCfg) {
        try {
          const escRes = await App.api('api/escrow.php?action=get_platform_settings');
          if (escRes && escRes.settings) {
            escrowCfg = escRes.settings;
            this._escrowSettings = escrowCfg;
          }
        } catch (e) {}
      }

      // Status Badge
      let badgeClass = 'badge-muted';
      if (o.order_status === 'menunggu_pembayaran') badgeClass = 'badge-warning';
      if (o.order_status === 'menunggu_konfirmasi') badgeClass = 'badge-clay';
      if (o.order_status === 'diproses') badgeClass = 'badge-forest';
      if (o.order_status === 'dikirim') badgeClass = 'badge-forest';
      if (o.order_status === 'mengajukan_retur') badgeClass = 'badge-danger';
      if (o.order_status === 'retur') badgeClass = 'badge-danger';
      if (o.order_status === 'selesai') badgeClass = 'badge-success';
      if (o.order_status === 'dibatalkan') badgeClass = 'badge-muted';

      // Items list
      const itemsHtml = o.items.map(it => `
        <div style="display:flex; align-items:center; gap:16px; padding:12px 0; border-bottom:1px solid var(--color-border);">
          <img src="${App.escapeHtml(it.image_path)}" alt="${App.escapeHtml(it.product_name_snapshot)}" style="width:56px; height:56px; border-radius:6px; object-fit:cover; border:1px solid var(--color-border);">
          <div style="flex:1;">
            <div style="font-weight:600; font-size:14px;">${App.escapeHtml(it.product_name_snapshot)}</div>
            ${it.variant_name_snapshot ? `<div style="font-size:12px; color:var(--color-clay); font-weight:600; margin:2px 0;">Varian: ${App.escapeHtml(it.variant_name_snapshot)}</div>` : ''}
            <div style="font-size:13px; color:var(--color-ink); margin-top:2px;">
              <span class="badge badge-forest" style="font-size:11px; font-weight:700;">${it.quantity} unit</span> × ${App.formatRupiah(it.unit_price_snapshot)}
            </div>
          </div>
          <div style="font-weight:700; font-size:14px; color:var(--color-ink);">${App.formatRupiah(it.line_total)}</div>
        </div>
      `).join('');

      // Payment Instructions Card (Platform Escrow Bank) — tampilkan hanya saat menunggu pembayaran / bukti ditolak
      let paymentInstrHtml = '';
      const needsBuyerTransfer = (o.payment_status === 'belum_dibayar' || o.payment_status === 'ditolak')
        && !['dibatalkan', 'retur', 'selesai'].includes(o.order_status);
      if (needsBuyerTransfer && escrowCfg && escrowCfg.escrow_account_number) {
        paymentInstrHtml = `
          <div class="card" style="margin-bottom:24px; border-color:var(--color-primary-line, #BFDBFE);">
            <div class="card-header" style="background:var(--color-primary-soft, #EFF6FF);">
              <h3 class="card-title" style="color:var(--color-ink-brand, #1E3A8A);">Rekening Escrow Resmi Prelovedia (Rekber)</h3>
            </div>
            <div class="card-body">
              <p style="font-size:13px; color:var(--color-muted); margin-bottom:12px;">
                Silakan transfer sesuai total tagihan <strong>${App.formatRupiah(o.total)}</strong> ke Rekening Bersama Prelovedia berikut:
              </p>
              <div style="padding:14px; background:var(--color-paper); border-radius:10px; margin-bottom:10px; border:1px solid var(--color-border);">
                <div style="font-weight:700; color:var(--color-primary, #2563EB);">${App.escapeHtml(escrowCfg.escrow_bank_name || 'Bank Resmi Prelovedia')}</div>
                <div style="font-size:14px; margin:6px 0; display:flex; align-items:center; justify-content:space-between; gap:10px; flex-wrap:wrap;">
                  <div>
                    Nomor Rekening: <strong style="font-size:16px; color:var(--color-ink); letter-spacing:0.5px;">${App.escapeHtml(escrowCfg.escrow_account_number)}</strong>
                    <span style="font-size:12px; color:var(--color-muted);"> (a/n ${App.escapeHtml(escrowCfg.escrow_account_holder || 'Prelovedia')})</span>
                  </div>
                  <button type="button" class="btn btn-secondary btn-sm" data-copy-val="${App.escapeHtml(escrowCfg.escrow_account_number)}" onclick="App.copyTextValue(this.dataset.copyVal, 'Nomor rekening Escrow disalin.')">Salin No. Rek</button>
                </div>
                ${escrowCfg.escrow_instructions ? `<div style="font-size:12px; color:var(--color-muted); line-height:1.5;">${App.escapeHtml(escrowCfg.escrow_instructions)}</div>` : ''}
              </div>
              <div style="font-size:12px; color:var(--color-success, #047857); font-weight:600;">
                Dana aman ditahan di Rekening Escrow Prelovedia hingga pesanan selesai dan dikonfirmasi.
              </div>
            </div>
          </div>
        `;
      } else if (needsBuyerTransfer && o.vendor_payment_methods && o.vendor_payment_methods.length > 0) {
        paymentInstrHtml = `
          <div class="card" style="margin-bottom:24px;">
            <div class="card-header">
              <h3 class="card-title">Instruksi Pembayaran Manual</h3>
            </div>
            <div class="card-body">
              <p style="font-size:13px; color:var(--color-muted); margin-bottom:12px;">
                Silakan transfer sebesar <strong>${App.formatRupiah(o.total)}</strong> ke salah satu rekening toko berikut:
              </p>
              ${o.vendor_payment_methods.map(pm => `
                <div style="padding:12px; background:var(--color-paper); border-radius:8px; margin-bottom:10px; border:1px solid var(--color-border);">
                  <div style="font-weight:700; color:var(--color-forest);">${App.escapeHtml(pm.display_name)}</div>
                  <div style="font-size:14px; margin:4px 0;">
                    Nomor Rekening: <strong style="font-size:16px; color:var(--color-ink);">${App.escapeHtml(pm.account_number || '-')}</strong> 
                    <span style="font-size:12px; color:var(--color-muted);">(a/n ${App.escapeHtml(pm.account_name)})</span>
                  </div>
                  ${pm.instructions ? `<div style="font-size:12px; color:var(--color-muted);">${App.escapeHtml(pm.instructions)}</div>` : ''}
                  ${pm.qr_image_path ? `
                    <div style="margin-top:8px;">
                      <img src="${App.escapeHtml(pm.qr_image_path)}" alt="QRIS" style="max-width:180px; border-radius:6px; border:1px solid var(--color-border);">
                    </div>
                  ` : ''}
                </div>
              `).join('')}
            </div>
          </div>
        `;
      }

      // Proof Upload or Status Card
      let proofSectionHtml = '';
      const isBuyer = (App.currentUser && App.currentUser.id == o.buyer_user_id);
      const isVendor = (App.currentUser && App.currentUser.role === 'vendor' && App.currentUser.vendor_id == o.vendor_id);

      if (o.order_status === 'menunggu_pembayaran' && isBuyer) {
        const latestSub = (o.payment_submissions && o.payment_submissions[0]) || null;
        const isRejected = o.payment_status === 'ditolak' || (latestSub && latestSub.status === 'ditolak');
        const rejectReason = o.payment_reject_reason || (latestSub && latestSub.review_note) || 'Bukti pembayaran sebelumnya ditolak Admin Escrow. Silakan unggah bukti transfer yang valid.';
        const rawAdminWa = (escrowCfg && escrowCfg.escrow_admin_whatsapp) ? String(escrowCfg.escrow_admin_whatsapp) : '6281234567890';
        let adminWaDigits = rawAdminWa.replace(/[^0-9]/g, '');
        if (adminWaDigits.startsWith('0')) adminWaDigits = '62' + adminWaDigits.slice(1);
        const waMsg = encodeURIComponent(
          `Halo Admin Escrow Prelovedia, saya ingin mengirim bukti transfer untuk pesanan #${o.order_number} senilai ${App.formatRupiah(o.total)} (Pembeli: ${App.currentUser ? App.currentUser.name : o.recipient_name}, Toko: ${o.store_name || '-'}).`
        );
        const waHref = adminWaDigits ? `https://wa.me/${adminWaDigits}?text=${waMsg}` : '';

        proofSectionHtml = `
          ${isRejected ? `
            <div style="margin-bottom:16px; padding:14px 16px; border-radius:12px; background:var(--color-danger-bg, #FEF2F2); border:1px solid var(--color-danger-border, #FECACA); color:var(--color-danger, #B91C1C);">
              <div style="font-weight:700; font-size:14px; margin-bottom:4px;">Bukti Pembayaran Ditolak Admin Escrow</div>
              <div style="font-size:13px; color:var(--color-ink);">Alasan: <strong>${App.escapeHtml(rejectReason)}</strong></div>
              <div style="font-size:12px; color:var(--color-muted); margin-top:4px;">Silakan periksa kembali nominal/rekening tujuan, lalu unggah ulang bukti transfer di bawah ini sebelum batas waktu 24 jam.</div>
            </div>
          ` : ''}
          <div class="card" style="margin-bottom:24px; border-color:var(--color-primary-line, #BFDBFE);">
            <div class="card-header" style="background:var(--color-primary-soft, #EFF6FF);">
              <h3 class="card-title" style="color:var(--color-ink-brand, #1E3A8A);">Konfirmasi &amp; Kirim Bukti Pembayaran</h3>
            </div>
            <div class="card-body">
              <p style="font-size:13px; color:var(--color-muted); margin-bottom:12px;">
                Anda dapat mengunggah foto bukti transfer di bawah ini <strong>(opsional)</strong> atau langsung mengirimkannya lewat <strong>Chat WhatsApp Admin Escrow</strong>, lalu klik tombol konfirmasi agar pesanan segera diverifikasi Admin.
              </p>
              <form id="form-upload-proof" onsubmit="Order.submitPaymentProof(event, ${o.id})">
                <div class="form-group">
                  <label class="form-label" for="proof-file">Unggah Bukti Transfer (JPG, PNG, WEBP, GIF, BMP, AVIF, atau PDF; opsional jika kirim via WA)</label>
                  <input type="file" id="proof-file" class="form-control" accept="${App.PROOF_FILE_ACCEPT}" onchange="Order.previewProofFile(this)">
                </div>
                <div id="proof-preview-wrap" style="display:none; margin-bottom:16px;">
                  <img id="proof-preview-img" alt="Preview Bukti Transfer" style="max-height:200px; border-radius:6px; border:1px solid var(--color-border);">
                  <div id="proof-preview-pdf" style="display:none; padding:10px 12px; border-radius:8px; border:1px solid var(--color-border); background:var(--color-paper); font-size:12.5px; font-weight:600;"></div>
                </div>
                <div class="form-group">
                  <label class="form-label" for="proof-notes">Catatan Tambahan (Opsional)</label>
                  <input type="text" id="proof-notes" class="form-control" placeholder="Contoh: Sudah transfer dari BCA a/n ... atau bukti dikirim via WA">
                </div>
                <div style="display:flex; gap:10px; flex-wrap:wrap;">
                  ${waHref ? `
                    <a href="${waHref}" target="_blank" rel="noopener noreferrer" class="btn btn-secondary btn-lg" style="flex:1; min-width:190px; display:inline-flex; align-items:center; justify-content:center; gap:6px; border-color:var(--color-success); color:var(--color-success);">
                      <span>Chat WA Admin Escrow &rarr;</span>
                    </a>
                  ` : ''}
                  <button type="submit" id="btn-submit-proof" class="btn btn-primary btn-lg" style="flex:1.4; min-width:210px;">
                    Konfirmasi Sudah Transfer &rarr;
                  </button>
                </div>
              </form>
            </div>
          </div>
        `;
      } else if (o.payment_submissions && o.payment_submissions.length > 0) {
        const latestSub = o.payment_submissions[0];
        const hasProofImg = Boolean(latestSub.proof_path && latestSub.proof_path !== 'assets/images/proof-sample.svg');
        proofSectionHtml = `
          <div class="card" style="margin-bottom:24px;">
            <div class="card-header">
              <h3 class="card-title">Status Bukti Pembayaran</h3>
            </div>
            <div class="card-body">
              <div style="display:flex; gap:16px; align-items:flex-start; flex-wrap:wrap;">
                ${(() => {
                  const previewHtml = hasProofImg
                    ? App.renderProofPreviewLink(latestSub.proof_path, {
                        alt: 'Bukti Transfer',
                        pdfLabel: 'Bukti Transfer (PDF)',
                        width: '120px'
                      })
                    : '';
                  if (previewHtml) return previewHtml;
                  return `
                  <div style="width:120px; min-height:84px; padding:10px; border-radius:8px; border:1px dashed var(--color-border); background:var(--color-paper); display:flex; align-items:center; justify-content:center; text-align:center; font-size:11.5px; color:var(--color-forest); font-weight:600;">
                    Verifikasi Admin Escrow
                  </div>`;
                })()}
                <div style="flex:1; min-width:220px;">
                  <div style="font-weight:600; font-size:14px; margin-bottom:4px;">
                    Status: <span class="badge ${latestSub.status === 'diterima' ? 'badge-success' : (latestSub.status === 'ditolak' ? 'badge-danger' : 'badge-warning')}">${latestSub.status}</span>
                  </div>
                  <div style="font-size:12px; color:var(--color-muted);">Metode: ${App.escapeHtml(latestSub.method_snapshot)}</div>
                  <div style="font-size:12px; color:var(--color-muted);">Waktu: ${App.formatDateTime(latestSub.reviewed_at || latestSub.created_at)}</div>
                  ${latestSub.review_note ? `
                    <div style="margin-top:8px; padding:8px 10px; background:var(--color-muted-surface, #FAF6F2); border:1px solid var(--color-border); border-radius:6px; font-size:12px; color:var(--color-ink);">
                      <strong>Catatan Verifikasi:</strong> ${App.escapeHtml(latestSub.review_note)}
                    </div>
                  ` : ''}

                  ${latestSub.status === 'ditolak' && isBuyer ? `
                    <button class="btn btn-accent btn-sm" style="margin-top:12px;" onclick="document.getElementById('retry-upload-box').style.display='block'">
                      Unggah Ulang Bukti Pembayaran
                    </button>
                    <div id="retry-upload-box" style="display:none; margin-top:12px;">
                      <input type="file" id="retry-file" class="form-control" accept="${App.PROOF_FILE_ACCEPT}" style="margin-bottom:8px;">
                      <button class="btn btn-primary btn-sm" onclick="Order.retryProof(${o.id})">Kirim Ulang</button>
                    </div>
                  ` : ''}
                </div>
              </div>
            </div>
          </div>
        `;
      }

      // Review Section for Completed Order (per unique product in order)
      let reviewSectionHtml = '';
      if (o.order_status === 'selesai' && isBuyer) {
        const reviewedIds = Array.isArray(o.reviewed_product_ids) ? o.reviewed_product_ids.map(Number) : [];
        const uniqueItems = [];
        const seenPids = new Set();
        (o.items || []).forEach(it => {
          const pid = Number(it.product_id);
          if (pid && !seenPids.has(pid)) {
            seenPids.add(pid);
            uniqueItems.push(it);
          }
        });

        reviewSectionHtml = `
          <div class="card" style="margin-bottom:24px; border-color:var(--color-forest);">
            <div class="card-header" style="background:var(--color-primary-soft, #EBF3EF);">
              <h3 class="card-title" style="color:var(--color-forest);">Beri Ulasan Barang Preloved (${uniqueItems.length} Produk)</h3>
            </div>
            <div class="card-body" style="display:flex; flex-direction:column; gap:16px;">
              ${uniqueItems.map(it => {
                const pid = Number(it.product_id);
                const alreadyReviewed = reviewedIds.includes(pid);
                if (alreadyReviewed) {
                  return `
                    <div style="display:flex; justify-content:space-between; align-items:center; gap:12px; padding:12px; background:var(--color-success-bg, #ECFDF5); border:1px solid var(--color-border); border-radius:8px;">
                      <div style="display:flex; align-items:center; gap:10px;">
                        <img src="${App.escapeHtml(it.image_path)}" alt="${App.escapeHtml(it.product_name_snapshot)}" style="width:42px; height:42px; border-radius:6px; object-fit:cover; border:1px solid var(--color-border);">
                        <div>
                          <div style="font-weight:700; font-size:13.5px; color:var(--color-ink);">${App.escapeHtml(it.product_name_snapshot)}</div>
                          <div style="font-size:12px; color:var(--color-muted);">Terima kasih, ulasan Anda sudah tayang di halaman produk.</div>
                        </div>
                      </div>
                      <span class="badge badge-success">Sudah Diulas</span>
                    </div>
                  `;
                }
                return `
                  <form onsubmit="Order.submitReview(event, ${o.id}, ${pid})" style="padding:14px; background:var(--color-paper); border:1px solid var(--color-border); border-radius:10px;">
                    <div style="display:flex; align-items:center; gap:10px; margin-bottom:12px;">
                      <img src="${App.escapeHtml(it.image_path)}" alt="${App.escapeHtml(it.product_name_snapshot)}" style="width:40px; height:40px; border-radius:6px; object-fit:cover; border:1px solid var(--color-border);">
                      <div style="font-weight:700; font-size:14px; color:var(--color-ink);">${App.escapeHtml(it.product_name_snapshot)}</div>
                    </div>
                    <div class="form-group">
                      <label class="form-label">Rating Bintang *</label>
                      <input type="hidden" id="rev-rating-${pid}" value="5">
                      <div class="star-rating-picker" id="rev-stars-${pid}" role="radiogroup" aria-label="Pilih rating bintang">
                        ${[1, 2, 3, 4, 5].map(star => `
                          <button type="button" class="star-pick-btn active" data-star="${star}" onclick="Order.setReviewRating(${pid}, ${star})" aria-label="${star} Bintang" aria-checked="${star === 5 ? 'true' : 'false'}">
                            <svg viewBox="0 0 24 24" width="22" height="22" fill="currentColor" stroke="currentColor" stroke-width="1.3" aria-hidden="true"><polygon points="12 2 15.09 8.26 22 9.27 17 14.14 18.18 21.02 12 17.77 5.82 21.02 7 14.14 2 9.27 8.91 8.26 12 2"></polygon></svg>
                          </button>
                        `).join('')}
                        <span id="rev-rating-text-${pid}" class="star-pick-label">5/5 (Sangat Puas)</span>
                      </div>
                    </div>
                    <div class="form-group">
                      <div style="display:flex; justify-content:space-between; align-items:center; gap:8px;">
                        <label class="form-label" for="rev-comment-${pid}" style="margin-bottom:4px;">Ulasan Kejujuran Kondisi Barang *</label>
                        <span id="rev-char-count-${pid}" class="review-char-count">0/1000</span>
                      </div>
                      <textarea id="rev-comment-${pid}" class="form-control" minlength="5" maxlength="1000" oninput="Order.updateReviewCharCount(${pid}, this.value)" placeholder="Ceritakan kesesuaian kondisi barang, pengiriman, dan respons toko (minimal 5 karakter)..." required></textarea>
                    </div>
                    <div style="display:flex; justify-content:space-between; align-items:center; gap:12px; flex-wrap:wrap; margin-top:10px;">
                      <label style="display:inline-flex; align-items:center; gap:7px; font-size:12.5px; color:var(--color-muted); cursor:pointer;">
                        <input type="checkbox" id="rev-anon-${pid}">
                        <span>Samarkan nama saya di ulasan</span>
                      </label>
                      <button type="submit" id="rev-submit-btn-${pid}" class="btn btn-primary btn-sm">Kirim Ulasan Produk Ini &rarr;</button>
                    </div>
                  </form>
                `;
              }).join('')}
            </div>
          </div>
        `;
      }

      // Actions and Status Banners for Buyer
      let completeActionBtn = '';
      if (isBuyer) {
        if (o.order_status === 'dikirim') {
          const shipRef = o.shipped_at || o.created_at;
          const ret = o.return_request || null;
          const isRejectedByVendor = ret && ret.status === 'ditolak';
          const isRejectedFinal = ret && ret.status === 'ditolak_final';
          const retRejReason = ret ? (ret.review_notes || ret.review_note || '-') : '-';
          const retRejBox = (isRejectedByVendor || isRejectedFinal) ? `
            <div style="margin-bottom:12px; padding:10px 12px; background:var(--color-danger-bg, #FEF2F2); border:1px solid var(--color-danger-border, #FECACA); border-radius:6px; font-size:12.5px; color:var(--color-ink);">
              <div style="font-weight:700; color:var(--color-danger, #B91C1C); margin-bottom:3px;">
                ${isRejectedFinal ? 'Pengajuan Retur Ditolak Final oleh Mediasi Admin' : 'Pengajuan Retur Ditolak Penjual'}
              </div>
              <div>Alasan Penolakan: <strong>${App.escapeHtml(retRejReason)}</strong></div>
              ${isRejectedByVendor ? '<div style="margin-top:4px; color:var(--color-muted);">Masih tidak sesuai? Anda dapat mengajukan eskalasi ke Mediasi Admin.</div>' : ''}
            </div>
          ` : '';
          completeActionBtn = `
            <div style="margin-bottom:24px; padding:16px; background:var(--color-success-bg, #E8F3ED); border:1px solid var(--color-border); border-radius:8px;">
              <div style="font-weight:700; color:var(--color-success); margin-bottom:4px;">Barang Sudah Sampai?</div>
              <p style="font-size:13px; color:var(--color-ink); margin-bottom:8px;">
                Jika paket telah Anda terima dengan baik, silakan konfirmasi pesanan selesai. Jika ada cacat atau ketidaksesuaian barang, Anda dapat mengajukan retur.
              </p>
              <div style="font-size:12px; color:var(--color-muted); margin-bottom:12px;">
                Dikirim: <strong>${App.formatDateTime(shipRef)}</strong> &bull; Menunggu konfirmasi penerimaan dari Anda.
              </div>
              ${retRejBox}
              <div style="display:flex; gap:8px; flex-wrap:wrap;">
                <button class="btn btn-primary" onclick="Order.markCompleted(${o.id})">Konfirmasi Barang Diterima (Selesai)</button>
                ${isRejectedByVendor ? `
                  <button type="button" class="btn btn-secondary" onclick="Order.escalateReturn(${o.id})" style="border-color:var(--color-danger); color:var(--color-danger);">
                    Ajukan Mediasi Admin &rarr;
                  </button>
                ` : (!isRejectedFinal ? `
                  <button class="btn btn-secondary" onclick="Order.openReturnModal(${o.id})" style="border-color:var(--color-clay); color:var(--color-clay); display:inline-flex; align-items:center; gap:5px;">
                    <svg viewBox="0 0 24 24" width="14" height="14" fill="none" stroke="currentColor" stroke-width="2" stroke-linecap="round" stroke-linejoin="round" aria-hidden="true"><path d="M10.29 3.86L1.82 18a2 2 0 0 0 1.71 3h16.94a2 2 0 0 0 1.71-3L13.71 3.86a2 2 0 0 0-3.42 0z"></path><line x1="12" y1="9" x2="12" y2="13"></line><line x1="12" y1="17" x2="12.01" y2="17"></line></svg>
                    <span>Ajukan Komplain / Retur</span>
                  </button>
                ` : '')}
              </div>
            </div>
          `;
        } else if (o.order_status === 'mengajukan_retur') {
          const ret = o.return_request || {};
          const safeRetProof = App.sanitizeUrl(ret.proof_path || '');
          completeActionBtn = `
            <div style="margin-bottom:24px; padding:16px; background:var(--color-warning-bg, #FAF2EF); border:1px solid var(--color-border); border-radius:8px;">
              <div style="display:flex; justify-content:space-between; align-items:center; margin-bottom:6px; flex-wrap:wrap; gap:8px;">
                <h4 style="font-weight:700; color:var(--color-clay); margin:0; font-size:15px; display:inline-flex; align-items:center; gap:6px;">
                  <svg viewBox="0 0 24 24" width="15" height="15" fill="none" stroke="currentColor" stroke-width="2" stroke-linecap="round" stroke-linejoin="round" aria-hidden="true"><path d="M10.29 3.86L1.82 18a2 2 0 0 0 1.71 3h16.94a2 2 0 0 0 1.71-3L13.71 3.86a2 2 0 0 0-3.42 0z"></path><line x1="12" y1="9" x2="12" y2="13"></line><line x1="12" y1="17" x2="12.01" y2="17"></line></svg>
                  <span>${ret.status === 'mediasi_admin' ? 'Retur Dalam Mediasi Admin Platform' : 'Pengajuan Retur Sedang Ditinjau Toko'}</span>
                </h4>
                <span class="badge badge-danger">${ret.status === 'mediasi_admin' ? 'Mediasi Admin' : 'Menunggu Persetujuan Penjual'}</span>
              </div>
              <div style="font-size:13px; color:var(--color-ink); background:var(--color-surface, #FFFFFF); padding:10px 12px; border-radius:6px; border:1px solid var(--color-border); margin-bottom:8px;">
                <div><strong>Alasan Retur:</strong> ${App.escapeHtml(ret.reason || 'Barang tidak sesuai')}</div>
                <div><strong>Keterangan Keluhan:</strong> <em>${App.escapeHtml(ret.notes || '-')}</em></div>
                ${ret.escalation_notes ? `<div style="margin-top:4px;"><strong>Catatan Mediasi:</strong> <em>${App.escapeHtml(ret.escalation_notes)}</em></div>` : ''}
                ${safeRetProof ? `<div style="margin-top:8px;"><a href="${App.escapeHtml(safeRetProof)}" target="_blank" rel="noopener noreferrer" class="btn btn-secondary btn-sm">Lihat Bukti Retur &nearr;</a></div>` : ''}
                <div style="font-size:11px; color:var(--color-muted); margin-top:4px;">Diajukan pada: ${App.formatDateTime(ret.requested_at)}</div>
              </div>
              <div style="display:flex; justify-content:space-between; align-items:center; flex-wrap:wrap; gap:10px; font-size:12px; color:var(--color-muted);">
                <span>${ret.status === 'mediasi_admin' ? 'Admin sedang meninjau sengketa retur Anda secara objektif.' : 'Penjual akan meninjau pengajuan retur Anda. Jika butuh bantuan lebih lanjut, ajukan mediasi ke Admin.'}</span>
                ${ret.status !== 'mediasi_admin' ? `<button type="button" class="btn btn-secondary btn-sm" onclick="Order.escalateReturn(${o.id})">Ajukan Mediasi Admin</button>` : ''}
              </div>
            </div>
          `;
        } else if (o.order_status === 'retur') {
          const cleanVendorWa = App.normalizePhone(o.whatsapp_number);
          const ret = o.return_request || {};
          const safeRetProof = App.sanitizeUrl(ret.proof_path || '');
          completeActionBtn = `
            <div style="margin-bottom:24px; padding:16px; background:var(--color-danger-bg, #FDF0EF); border:1px solid var(--color-border); border-radius:8px;">
              <div style="font-weight:700; color:var(--color-danger); margin-bottom:4px; font-size:15px;">&#10003; Pengajuan Retur Disetujui${o.total ? ` &bull; Refund ${App.formatRupiah(o.total)}` : ''}</div>
              <p style="font-size:13px; color:var(--color-ink); margin-bottom:6px;">
                ${o.refund_note ? App.escapeHtml(o.refund_note) : 'Pengembalian barang pesanan ini telah disetujui. Silakan hubungi penjual atau Admin Escrow untuk proses pengembalian dana.'}
                ${o.refund_reference ? `<span style="display:block; margin-top:4px; font-size:12px; color:var(--color-muted);">Ref. Refund: <strong>${App.escapeHtml(o.refund_reference)}</strong></span>` : ''}
              </p>
              <div style="display:flex; gap:8px; flex-wrap:wrap;">
                ${safeRetProof ? `<a href="${App.escapeHtml(safeRetProof)}" target="_blank" rel="noopener noreferrer" class="btn btn-secondary btn-sm">Lihat Bukti Retur &nearr;</a>` : ''}
                ${cleanVendorWa ? `
                  <a href="https://wa.me/${cleanVendorWa}?text=${encodeURIComponent(`Halo ${o.store_name}, saya ingin koordinasi pengiriman retur barang pesanan #${o.order_number}`)}" target="_blank" rel="noopener noreferrer" class="btn btn-primary btn-sm" style="background:var(--color-success); border-color:var(--color-success); color:#FFFFFF;">
                    Hubungi Penjual via WhatsApp &nearr;
                  </a>
                ` : ''}
              </div>
            </div>
          `;
        } else if (o.order_status === 'selesai') {
          const rejRet = (o.return_request && (o.return_request.status === 'ditolak' || o.return_request.status === 'ditolak_final')) ? o.return_request : null;
          completeActionBtn = `
            <div style="margin-bottom:24px; padding:14px 16px; background:var(--color-success-bg, #E8F3ED); border:1px solid var(--color-border); border-radius:8px; display:flex; justify-content:space-between; align-items:center; flex-wrap:wrap; gap:10px;">
              <div>
                <div style="font-weight:700; color:var(--color-success); font-size:14px;">Pesanan Telah Selesai ${o.auto_completed ? '(Otomatis)' : ''}</div>
                <div style="font-size:12px; color:var(--color-muted);">Dana Escrow telah diteruskan ke penjual setelah konfirmasi selesai.</div>
                ${rejRet ? `<div style="font-size:12px; color:var(--color-danger); margin-top:4px;">Riwayat retur ditolak: ${App.escapeHtml(rejRet.review_notes || rejRet.review_note || '-')}</div>` : ''}
              </div>
            </div>
          `;
        } else if (o.order_status === 'menunggu_pembayaran' || o.order_status === 'menunggu_konfirmasi') {
          completeActionBtn = `
            <div style="margin-bottom:24px; padding:12px 16px; background:var(--color-muted-surface, #FAF6F2); border:1px solid var(--color-border); border-radius:8px; display:flex; justify-content:space-between; align-items:center; flex-wrap:wrap; gap:10px;">
              <div style="font-size:13px; color:var(--color-muted);">Ingin membatalkan transaksi ini sebelum dikirim?</div>
              <button class="btn btn-danger btn-sm" onclick="Order.cancelOrder(${o.id})">✕ Batalkan Pesanan</button>
            </div>
          `;
        }
      }

      const escStatus = String(o.escrow_status || '').toLowerCase();
      let escBadgeHtml = '';
      if (escStatus === 'held') {
        escBadgeHtml = `<span class="badge badge-info" style="font-size:12px; padding:5px 10px;">Escrow: Dana Ditahan</span>`;
      } else if (escStatus === 'released') {
        escBadgeHtml = `<span class="badge badge-success" style="font-size:12px; padding:5px 10px;">Escrow: Dana Cair ke Penjual</span>`;
      } else if (escStatus === 'refunded') {
        escBadgeHtml = `<span class="badge badge-danger" style="font-size:12px; padding:5px 10px;">Escrow: Dana Direfund</span>`;
      }

      const canSendReceipt = o.payment_status === 'diterima'
        || ['diproses', 'dikirim', 'selesai'].includes(o.order_status)
        || ['held', 'released'].includes(escStatus);
      const receiptBtnHtml = canSendReceipt
        ? `<button type="button" id="btn-resend-receipt" class="btn btn-secondary btn-sm" style="min-height:36px;" onclick="Order.resendReceiptEmail(${o.id})">Kirim Bukti ke Email</button>`
        : '';

      container.innerHTML = `
        <div style="margin-bottom:24px; display:flex; justify-content:space-between; align-items:center; flex-wrap:wrap; gap:10px;">
          <div>
            <a href="#orders" onclick="App.navigate('orders')" style="font-size:13px; font-weight:600;">&larr; Kembali ke Daftar Pesanan</a>
            <h2 style="font-size:24px; margin-top:4px;">Pesanan #${App.escapeHtml(o.order_number)}</h2>
            <div style="font-size:12px; color:var(--color-muted);">Dibuat pada: ${App.formatDateTime(o.created_at)}</div>
          </div>
          <div style="display:flex; gap:8px; flex-wrap:wrap; align-items:center;">
            ${receiptBtnHtml}
            ${escBadgeHtml}
            <span class="badge ${badgeClass}" style="font-size:14px; padding:6px 14px;">${App.escapeHtml(this.formatOrderStatus(o.order_status))}</span>
          </div>
        </div>

        ${completeActionBtn}
        ${proofSectionHtml}
        ${paymentInstrHtml}
        ${reviewSectionHtml}

        <!-- Details Grid -->
        <div class="input-row input-row-2">
          <!-- Item Details -->
          <div class="card">
            <div class="card-header">
              <h3 class="card-title">Rincian Barang</h3>
            </div>
            <div class="card-body">
              ${itemsHtml}
              <div style="display:flex; justify-content:space-between; padding-top:12px; font-weight:700;">
                <span>Total Pesanan</span>
                <span style="color:var(--color-forest); font-size:16px;">${App.formatRupiah(o.total)}</span>
              </div>
            </div>
          </div>

          <!-- Shipping Details -->
          <div class="card">
            <div class="card-header">
              <h3 class="card-title">Pengiriman & Penerima</h3>
            </div>
            <div class="card-body" style="font-size:14px;">
              <div style="margin-bottom:12px;">
                <div style="font-size:12px; color:var(--color-muted);">Penerima:</div>
                <div style="font-weight:700;">${App.escapeHtml(o.recipient_name)} (${App.escapeHtml(o.recipient_phone)})</div>
              </div>
              <div style="margin-bottom:12px;">
                <div style="font-size:12px; color:var(--color-muted);">Alamat Pengiriman:</div>
                <div>${App.escapeHtml(o.shipping_address)}</div>
              </div>
              ${o.shipping_notes ? `
                <div style="margin-bottom:12px;">
                  <div style="font-size:12px; color:var(--color-muted);">Catatan:</div>
                  <div>${App.escapeHtml(o.shipping_notes)}</div>
                </div>
              ` : ''}
              ${o.tracking_number ? `
                <div style="margin-top:16px; padding:12px; background:var(--color-paper); border-radius:6px; display:flex; justify-content:space-between; align-items:center; gap:10px; flex-wrap:wrap;">
                  <div>
                    <div style="font-size:12px; color:var(--color-muted);">Ekspedisi &amp; Nomor Resi:</div>
                    <div style="font-weight:700; color:var(--color-forest); font-size:15px;">
                      ${App.escapeHtml(o.courier_name || '-')} : ${App.escapeHtml(o.tracking_number)}
                    </div>
                  </div>
                  <button type="button" class="btn btn-secondary btn-sm" data-tracking="${App.escapeHtml(o.tracking_number)}" onclick="Order.copyTracking(this.dataset.tracking)">Salin Resi</button>
                </div>
              ` : ''}
            </div>
          </div>
        </div>
      `;

    } catch (err) {
      container.innerHTML = `<div style="color:var(--color-danger); text-align:center;">Gagal memuat rincian pesanan: ${App.escapeHtml(err.message)}</div>`;
    }
  },

  previewProofFile(input) {
    const previewWrap = document.getElementById('proof-preview-wrap');
    const previewImg = document.getElementById('proof-preview-img');
    const previewPdf = document.getElementById('proof-preview-pdf');
    if (!previewWrap || !previewImg) return;
    if (input && input.files && input.files[0]) {
      const file = input.files[0];
      const isPdf = file.type === 'application/pdf' || /\.pdf$/i.test(file.name || '');
      const isImg = Boolean((file.type && file.type.startsWith('image/')) || /\.(jpe?g|jfif|png|webp|gif|bmp|avif|heic|heif)$/i.test(file.name || ''));
      if (isPdf) {
        previewImg.style.display = 'none';
        previewImg.removeAttribute('src');
        if (previewPdf) {
          const sizeKb = Math.max(1, Math.round(file.size / 1024));
          previewPdf.textContent = `Dokumen PDF siap diunggah: ${file.name} (${sizeKb} KB)`;
          previewPdf.style.display = 'block';
        }
        previewWrap.style.display = 'block';
        return;
      }
      if (!isImg) {
        App.toast('Format file bukti tidak didukung. Gunakan JPG, PNG, WEBP, GIF, BMP, AVIF, atau PDF.', 'warning');
        input.value = '';
        previewWrap.style.display = 'none';
        previewImg.removeAttribute('src');
        if (previewPdf) previewPdf.style.display = 'none';
        return;
      }
      const reader = new FileReader();
      reader.onload = (e) => {
        if (previewPdf) previewPdf.style.display = 'none';
        previewImg.style.display = 'block';
        previewImg.onerror = () => {
          previewImg.style.display = 'none';
          if (previewPdf) {
            previewPdf.textContent = `Berkas siap diunggah: ${file.name}`;
            previewPdf.style.display = 'block';
          }
        };
        previewImg.src = e.target.result;
        previewWrap.style.display = 'block';
      };
      reader.readAsDataURL(file);
    } else {
      previewWrap.style.display = 'none';
      previewImg.removeAttribute('src');
      if (previewPdf) previewPdf.style.display = 'none';
    }
  },

  async submitPaymentProof(e, orderId) {
    e.preventDefault();
    const btn = document.getElementById('btn-submit-proof');
    if (btn) btn.disabled = true;

    const fileInput = document.getElementById('proof-file');
    const notesInput = document.getElementById('proof-notes');

    const formData = new FormData();
    formData.append('order_id', orderId);
    const hasFile = Boolean(fileInput && fileInput.files && fileInput.files[0]);
    if (hasFile) {
      formData.append('proof_file', fileInput.files[0]);
      formData.append('method_snapshot', 'Upload Bukti Transfer Web');
    } else {
      formData.append('method_snapshot', 'Konfirmasi via WhatsApp Admin');
    }
    const rawNotes = notesInput ? notesInput.value.trim() : '';
    formData.append('notes', rawNotes || (hasFile ? '' : 'Bukti transfer dikirim via WhatsApp Admin'));

    try {
      const res = await App.api('api/payments.php?action=submit_proof', 'POST', formData);
      App.toast(res.message, 'success');
      this.loadOrderDetail(orderId);
    } catch (err) {
      App.toast(err.message, 'error');
      if (btn) btn.disabled = false;
    }
  },

  async markCompleted(orderId) {
    const ok = await App.confirm(
      'Pastikan barang sudah Anda terima dengan baik. Tandai pesanan sebagai selesai?',
      'Konfirmasi Barang Diterima',
      'Ya, Selesaikan',
      'Batal'
    );
    if (!ok) return;
    try {
      const res = await App.api('api/orders.php?action=update_status', 'POST', {
        id: orderId,
        order_status: 'selesai'
      });
      App.toast(res.message, 'success');
      this.loadOrderDetail(orderId);
    } catch (err) {
      App.toast(err.message, 'error');
    }
  },

  async resendReceiptEmail(orderId) {
    const btn = document.getElementById('btn-resend-receipt');
    if (btn) {
      btn.disabled = true;
      btn.textContent = 'Mengirim...';
    }
    try {
      const res = await App.api('api/orders.php?action=resend_receipt', 'POST', { order_id: orderId });
      App.toast((res && res.message) || 'Bukti transaksi resmi telah dikirim ke email Anda.', 'success');
    } catch (err) {
      App.toast(err.message, 'error');
    } finally {
      if (btn) {
        btn.disabled = false;
        btn.textContent = 'Kirim Bukti ke Email';
      }
    }
  },

  setReviewRating(productId, stars) {
    const val = Math.max(1, Math.min(5, parseInt(stars, 10) || 5));
    const input = document.getElementById(`rev-rating-${productId}`);
    if (input) input.value = String(val);

    const wrap = document.getElementById(`rev-stars-${productId}`);
    if (wrap) {
      wrap.querySelectorAll('.star-pick-btn').forEach(btn => {
        const s = parseInt(btn.dataset.star, 10);
        btn.classList.toggle('active', s <= val);
        btn.setAttribute('aria-checked', s === val ? 'true' : 'false');
      });
    }

    const labels = {
      1: '1/5 (Kecewa)',
      2: '2/5 (Kurang)',
      3: '3/5 (Cukup)',
      4: '4/5 (Puas)',
      5: '5/5 (Sangat Puas)'
    };
    const lbl = document.getElementById(`rev-rating-text-${productId}`);
    if (lbl) lbl.textContent = labels[val] || `${val}/5`;
  },

  updateReviewCharCount(productId, val) {
    const el = document.getElementById(`rev-char-count-${productId}`);
    if (!el) return;
    const len = String(val || '').trim().length;
    el.textContent = `${String(val || '').length}/1000`;
    el.style.color = (len > 0 && len < 5) ? 'var(--color-danger, #BE123C)' : 'var(--color-muted)';
  },

  async submitReview(e, orderId, productId) {
    e.preventDefault();
    const ratingEl = document.getElementById(`rev-rating-${productId}`) || document.getElementById('rev-rating');
    const commentEl = document.getElementById(`rev-comment-${productId}`) || document.getElementById('rev-comment');
    const anonEl = document.getElementById(`rev-anon-${productId}`);
    const submitBtn = document.getElementById(`rev-submit-btn-${productId}`);
    const rating = ratingEl ? ratingEl.value : 5;
    const comment = commentEl ? commentEl.value.trim() : '';
    const isAnonymous = Boolean(anonEl && anonEl.checked);

    if (comment.length < 5) {
      App.toast('Ulasan minimal 5 karakter agar membantu pembeli lain.', 'warning');
      return;
    }
    if (comment.length > 1000) {
      App.toast('Ulasan maksimal 1000 karakter.', 'warning');
      return;
    }

    if (submitBtn) {
      submitBtn.disabled = true;
      submitBtn.textContent = 'Mengirim...';
    }
    try {
      const res = await App.api('api/reviews.php?action=create', 'POST', {
        order_id: orderId,
        product_id: productId,
        rating: parseInt(rating, 10),
        comment: comment,
        is_anonymous: isAnonymous
      });
      if (window.Catalog) {
        Catalog.products = [];
        Catalog.vendors = [];
        Catalog.activeStoreId = null;
      }
      App.toast(res.message, 'success');
      this.loadOrderDetail(orderId);
    } catch (err) {
      App.toast(err.message, 'error');
      if (submitBtn) {
        submitBtn.disabled = false;
        submitBtn.textContent = 'Kirim Ulasan Produk Ini \u2192';
      }
    }
  },

  copyTracking(trackingNumber) {
    if (!trackingNumber) return;
    if (navigator.clipboard && typeof navigator.clipboard.writeText === 'function') {
      navigator.clipboard.writeText(trackingNumber)
        .then(() => App.toast(`Nomor resi "${trackingNumber}" disalin.`, 'success'))
        .catch(() => App.toast(`Nomor resi: ${trackingNumber}`, 'info'));
    } else {
      App.toast(`Nomor resi: ${trackingNumber}`, 'info');
    }
  },

  async retryProof(orderId) {
    const fileInput = document.getElementById('retry-file');
    if (!fileInput || !fileInput.files || !fileInput.files[0]) {
      App.toast('Pilih file bukti pembayaran terlebih dahulu.', 'warning');
      return;
    }

    const file = fileInput.files[0];

    try {
      const dataUrl = await App.prepareProofFile(file);
      const res = await App.api('api/payments.php?action=submit_proof', 'POST', {
        order_id: orderId,
        proof_path: dataUrl,
        notes: 'Unggah ulang bukti pembayaran'
      });
      App.toast(res.message, 'success');
      this.loadOrderDetail(orderId);
    } catch (err) {
      App.toast(err.message, 'error');
    }
  },

  previewReturnProof(input) {
    const wrap = document.getElementById('return-proof-preview-wrap');
    const img = document.getElementById('return-proof-preview');
    const pdfEl = document.getElementById('return-proof-pdf');
    if (!wrap || !img) return;
    if (input && input.files && input.files[0]) {
      const file = input.files[0];
      const isPdf = file.type === 'application/pdf' || /\.pdf$/i.test(file.name || '');
      const isImg = Boolean((file.type && file.type.startsWith('image/')) || /\.(jpe?g|jfif|png|webp|gif|bmp|avif|heic|heif)$/i.test(file.name || ''));
      if (isPdf) {
        img.style.display = 'none';
        img.removeAttribute('src');
        if (pdfEl) {
          const sizeKb = Math.max(1, Math.round(file.size / 1024));
          pdfEl.textContent = `Dokumen PDF siap diunggah: ${file.name} (${sizeKb} KB)`;
          pdfEl.style.display = 'block';
        }
        wrap.style.display = 'block';
        return;
      }
      if (!isImg) {
        App.toast('Pilih file bukti JPG, PNG, WEBP, GIF, BMP, AVIF, atau PDF.', 'warning');
        input.value = '';
        wrap.style.display = 'none';
        img.removeAttribute('src');
        if (pdfEl) pdfEl.style.display = 'none';
        return;
      }
      const reader = new FileReader();
      reader.onload = (ev) => {
        if (pdfEl) pdfEl.style.display = 'none';
        img.style.display = 'block';
        img.onerror = () => {
          img.style.display = 'none';
          if (pdfEl) {
            pdfEl.textContent = `Berkas siap diunggah: ${file.name}`;
            pdfEl.style.display = 'block';
          }
        };
        img.src = ev.target.result;
        wrap.style.display = 'block';
      };
      reader.readAsDataURL(file);
    } else {
      wrap.style.display = 'none';
      img.removeAttribute('src');
      if (pdfEl) pdfEl.style.display = 'none';
    }
  },

  openReturnModal(orderId) {
    const hiddenInput = document.getElementById('return-order-id');
    const reasonSelect = document.getElementById('return-reason');
    const notesArea = document.getElementById('return-notes');
    const proofInput = document.getElementById('return-proof-file');
    const proofWrap = document.getElementById('return-proof-preview-wrap');
    const proofImg = document.getElementById('return-proof-preview');
    const proofPdf = document.getElementById('return-proof-pdf');
    if (hiddenInput) hiddenInput.value = orderId;
    if (reasonSelect) reasonSelect.value = '';
    if (notesArea) notesArea.value = '';
    if (proofInput) proofInput.value = '';
    if (proofWrap) proofWrap.style.display = 'none';
    if (proofImg) {
      proofImg.removeAttribute('src');
      proofImg.style.display = 'none';
    }
    if (proofPdf) {
      proofPdf.textContent = '';
      proofPdf.style.display = 'none';
    }
    App.showModal('modal-return-request');
  },

  async submitReturn(e) {
    e.preventDefault();
    const orderId = document.getElementById('return-order-id').value;
    const reason = document.getElementById('return-reason').value;
    const notes = document.getElementById('return-notes').value.trim();
    const proofInput = document.getElementById('return-proof-file');
    const submitBtn = document.getElementById('btn-submit-return');

    if (submitBtn) {
      submitBtn.disabled = true;
      submitBtn.textContent = 'Mengirim...';
    }

    try {
      let proofPath = '';
      if (proofInput && proofInput.files && proofInput.files[0]) {
        proofPath = await App.prepareProofFile(proofInput.files[0], { quality: 0.85 });
      }
      const res = await App.api('api/orders.php?action=request_return', 'POST', {
        id: orderId,
        reason: reason,
        notes: notes,
        proof_path: proofPath || undefined
      });
      App.toast(res.message, 'success');
      App.closeModal('modal-return-request');
      this.loadOrderDetail(orderId);
    } catch (err) {
      App.toast(err.message, 'error');
    } finally {
      if (submitBtn) {
        submitBtn.disabled = false;
        submitBtn.textContent = 'Kirim Pengajuan Retur';
      }
    }
  },

  async cancelOrder(orderId) {
    const ok = await App.confirm(
      'Apakah Anda yakin ingin membatalkan pesanan ini?',
      'Batalkan Pesanan',
      'Ya, Batalkan',
      'Kembali'
    );
    if (!ok) return;
    try {
      const res = await App.api('api/orders.php?action=update_status', 'POST', {
        id: orderId,
        order_status: 'dibatalkan',
        reason: 'Dibatalkan oleh pembeli'
      });
      App.toast(res.message, 'success');
      this.loadOrderDetail(orderId);
    } catch (err) {
      App.toast(err.message, 'error');
    }
  },

  async escalateReturn(orderId) {
    const reason = await App.prompt(
      'Tuliskan alasan singkat permintaan mediasi Admin atas sengketa retur pesanan ini:',
      {
        title: 'Ajukan Mediasi Admin',
        placeholder: 'Contoh: Penjual menolak retur padahal barang tidak sesuai foto...',
        confirmText: 'Kirim ke Admin',
        allowEmpty: false
      }
    );
    if (reason === null) return;
    try {
      const res = await App.api('api/orders.php?action=escalate_return', 'POST', {
        id: orderId,
        notes: reason
      });
      App.toast((res && res.message) || 'Sengketa retur dikirim untuk mediasi Admin.', 'success');
      this.loadOrderDetail(orderId);
    } catch (err) {
      App.toast(err.message, 'error');
    }
  }
};

window.Order = Order;
