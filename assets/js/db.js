/**
 * ShopME + ME Client-Side Database & Mock Server
 * Pure HTML5, CSS, and Vanilla JavaScript
 * Persisted in browser localStorage with pre-seeded demo data
 */

const DB = {
  STORAGE_KEY: 'shopme_preloved_db_v4',
  SESSION_KEY: 'shopme_current_user_id',

  // Initialize database in localStorage
  init() {
    const existing = localStorage.getItem(this.STORAGE_KEY);
    if (!existing) {
      // Auto-migrate from older storage key or initialize clean v3
      this.resetToDefault();
    } else {
      try {
        const parsed = JSON.parse(existing);
        if (!parsed.products || parsed.products.length < 12) {
          this.resetToDefault();
        }
      } catch (e) {
        this.resetToDefault();
      }
    }
    this.cleanupExpiredOrders();
    this.ensureAuthAndStoreFields();
    this.ensureStandardAccounts();
    this.migrateProductImagesAndVariants();
  },

  normalizePhone(raw) {
    if (!raw) return '';
    let digits = String(raw).replace(/[^\d]/g, '');
    if (!digits) return '';
    if (digits.startsWith('62')) {
      digits = '0' + digits.slice(2);
    } else if (digits.startsWith('8')) {
      digits = '0' + digits;
    }
    return digits;
  },

  getStandardVendorAccountsTemplate() {
    return [
      ['1101', 'Kas', 'aset'],
      ['1102', 'Piutang Usaha (Pesanan Pending)', 'aset'],
      ['1103', 'Persediaan Barang Dagang', 'aset'],
      ['1201', 'Peralatan & Perlengkapan Toko', 'aset'],
      ['2101', 'Utang Usaha / Supplier', 'liabilitas'],
      ['2102', 'Utang Komisi Marketplace Prelovedia', 'liabilitas'],
      ['3101', 'Modal Pemilik Toko', 'ekuitas'],
      ['4101', 'Pendapatan Penjualan Produk', 'pendapatan'],
      ['5101', 'Harga Pokok Penjualan (HPP)', 'hpp'],
      ['6101', 'Beban Komisi Marketplace', 'beban'],
      ['6102', 'Beban Pengemasan & Pengiriman', 'beban'],
      ['6103', 'Beban Listrik, Air & Internet Toko', 'beban']
    ];
  },

  ensureAuthAndStoreFields() {
    let db = null;
    try {
      const raw = localStorage.getItem(this.STORAGE_KEY);
      if (raw) db = JSON.parse(raw);
    } catch (e) {
      return;
    }
    if (!db || !Array.isArray(db.users) || !Array.isArray(db.vendors)) return;
    let modified = false;

    const buyerSeeds = {
      5: { phone: '081355667788', city: 'Jakarta Selatan', shipping_address: 'Jl. Kemang Timur No. 28, Kemang, Jakarta Selatan' },
      6: { phone: '081299887766', city: 'Bandung', shipping_address: 'Jl. Riau No. 114, Citarum, Kota Bandung' },
      7: { phone: '081744556677', city: 'Surabaya', shipping_address: 'Jl. Darmo Permai Selatan No. 9, Dukuh Pakis, Surabaya' }
    };

    const vendorSeeds = {
      1: { specialty: 'Fashion Kurasi', city: 'Bandung' },
      2: { specialty: 'Audio & Kamera', city: 'Yogyakarta' },
      3: { specialty: 'Sepatu & Jam', city: 'Jakarta Pusat' }
    };

    db.users.forEach(u => {
      if (buyerSeeds[u.id]) {
        const s = buyerSeeds[u.id];
        if (!u.phone) { u.phone = s.phone; modified = true; }
        if (!u.city) { u.city = s.city; modified = true; }
        if (!u.shipping_address) { u.shipping_address = s.shipping_address; modified = true; }
      }
      if (u.role === 'vendor' && !u.phone) {
        const v = db.vendors.find(ven => ven.owner_user_id == u.id);
        if (v && v.whatsapp_number) {
          u.phone = v.whatsapp_number;
          modified = true;
        }
      }
    });

    db.vendors.forEach(v => {
      if (vendorSeeds[v.id]) {
        const s = vendorSeeds[v.id];
        if (!v.specialty) { v.specialty = s.specialty; modified = true; }
        if (!v.city) { v.city = s.city; modified = true; }
      }
    });

    if (modified) {
      this.saveData(db);
    }
  },

  migrateProductImagesAndVariants() {
    let db = null;
    try {
      const raw = localStorage.getItem(this.STORAGE_KEY);
      if (raw) db = JSON.parse(raw);
    } catch (e) {
      return;
    }
    if (!db || !db.products || !db.product_images) return;
    let modified = false;

    // Pastikan konfigurasi batas hari auto-complete & garansi retur tersedia
    if (!db.marketplace_config) {
      db.marketplace_config = {
        commission_type: 'percentage',
        commission_value: 5.0,
        auto_complete_days: 2,
        return_window_days: 2
      };
      modified = true;
    }

    // Pastikan tabel banners tersedia & perbarui teks bawaan yang terlalu panjang
    if (!db.banners || !Array.isArray(db.banners) || db.banners.length === 0) {
      db.banners = [
        {
          id: 1,
          title: 'Koleksi Preloved Pilihan',
          subtitle: 'Terawat, jujur sesuai kondisi.',
          image_url: 'https://images.unsplash.com/photo-1526170375885-4d8ecf77b99f?auto=format&fit=crop&w=1200&h=600&q=80',
          cta_text: 'Belanja Sekarang',
          target_action: 'category:Pakaian',
          placement: 'home',
          is_active: 1
        },
        {
          id: 2,
          title: 'Diskon Pilihan s/d 25%',
          subtitle: 'Harga spesial stok terbatas.',
          image_url: 'https://images.unsplash.com/photo-1524805444758-089113d48a6d?auto=format&fit=crop&w=1200&h=600&q=80',
          cta_text: 'Lihat Promo',
          target_action: 'deals',
          placement: 'deals',
          is_active: 1
        },
        {
          id: 3,
          title: 'Tas Kulit & Aksesori Klasik',
          subtitle: 'Pilihan kulit asli dan detail terawat.',
          image_url: 'https://images.unsplash.com/photo-1548036328-c9fa89d128fa?auto=format&fit=crop&w=1200&h=600&q=80',
          cta_text: 'Lihat Koleksi',
          target_action: 'category:Tas & Aksesori',
          placement: 'home',
          is_active: 1
        }
      ];
      modified = true;
    } else {
      db.banners.forEach(b => {
        if (!b.placement) {
          b.placement = (b.id === 2 || (b.target_action && b.target_action.includes('deals'))) ? 'deals' : 'home';
          modified = true;
        }
        if (b.id === 1 && b.title === 'The Vintage & Preloved Edit') {
          b.title = 'Koleksi Preloved Pilihan';
          b.subtitle = 'Terawat, jujur sesuai kondisi.';
          b.cta_text = 'Belanja Sekarang';
          modified = true;
        }
        if (b.id === 2 && b.title === 'Holiday Special: Diskon s/d 25%') {
          b.title = 'Diskon Pilihan s/d 25%';
          b.subtitle = 'Harga spesial stok terbatas.';
          b.cta_text = 'Lihat Promo';
          modified = true;
        }
      });
      if (db.banners.length < 3 && !db.banners.some(b => b.id === 3)) {
        db.banners.push({
          id: 3,
          title: 'Tas Kulit & Aksesori Klasik',
          subtitle: 'Pilihan kulit asli dan detail terawat.',
          image_url: 'https://images.unsplash.com/photo-1548036328-c9fa89d128fa?auto=format&fit=crop&w=1200&h=600&q=80',
          cta_text: 'Lihat Koleksi',
          target_action: 'category:Tas & Aksesori',
          placement: 'home',
          is_active: 1
        });
        modified = true;
      }
    }

    if (db.marketplace_config.auto_complete_days === undefined) {
      db.marketplace_config.auto_complete_days = 2;
      modified = true;
    }
    if (db.marketplace_config.return_window_days === undefined) {
      db.marketplace_config.return_window_days = 2;
      modified = true;
    }
    if (!db.marketplace_config.login_showcase_image || db.marketplace_config.login_showcase_image.includes('photo-1526170375885-4d8ecf77b99f')) {
      db.marketplace_config.login_showcase_image = 'mascot:rotate';
      modified = true;
    }

    const realImages = {
      1: { p: 'https://images.unsplash.com/photo-1576995853123-5a10305d93c0?auto=format&fit=crop&w=800&h=800&q=80', s: 'https://images.unsplash.com/photo-1551537482-f2075a1d41f2?auto=format&fit=crop&w=800&h=800&q=80' },
      2: { p: 'https://images.unsplash.com/photo-1548036328-c9fa89d128fa?auto=format&fit=crop&w=800&h=800&q=80', s: 'https://images.unsplash.com/photo-1590874103328-eac38a683ce7?auto=format&fit=crop&w=800&h=800&q=80' },
      3: { p: 'https://images.unsplash.com/photo-1596755094514-f87e34085b2c?auto=format&fit=crop&w=800&h=800&q=80', s: 'https://images.unsplash.com/photo-1602810318383-e386cc2a3ccf?auto=format&fit=crop&w=800&h=800&q=80' },
      4: { p: 'https://images.unsplash.com/photo-1576871337632-b9aef4c17ab9?auto=format&fit=crop&w=800&h=800&q=80', s: 'https://images.unsplash.com/photo-1620799140408-edc6dcb6d633?auto=format&fit=crop&w=800&h=800&q=80' },
      5: { p: 'https://images.unsplash.com/photo-1597484662317-9bd7bdda2907?auto=format&fit=crop&w=800&h=800&q=80', s: 'https://images.unsplash.com/photo-1544816155-12df9643f363?auto=format&fit=crop&w=800&h=800&q=80' },
      6: { p: 'https://images.unsplash.com/photo-1511499767150-a48a237f0083?auto=format&fit=crop&w=800&h=800&q=80', s: 'https://images.unsplash.com/photo-1572635196237-14b3f281503f?auto=format&fit=crop&w=800&h=800&q=80' },
      7: { p: 'https://images.unsplash.com/photo-1526170375885-4d8ecf77b99f?auto=format&fit=crop&w=800&h=800&q=80', s: 'https://images.unsplash.com/photo-1502920917128-1aa500764cbd?auto=format&fit=crop&w=800&h=800&q=80' },
      8: { p: 'https://images.unsplash.com/photo-1539185441755-769473a23570?auto=format&fit=crop&w=800&h=800&q=80', s: 'https://images.unsplash.com/photo-1603048588665-791ca8aea617?auto=format&fit=crop&w=800&h=800&q=80' },
      9: { p: 'https://images.unsplash.com/photo-1611186871348-b1ce696e52c9?auto=format&fit=crop&w=800&h=800&q=80', s: 'https://images.unsplash.com/photo-1508700115892-45ecd05ae2ad?auto=format&fit=crop&w=800&h=800&q=80' },
      10: { p: 'https://images.unsplash.com/photo-1545454675-3531b543be5d?auto=format&fit=crop&w=800&h=800&q=80', s: 'https://images.unsplash.com/photo-1593078166039-c9878df5c520?auto=format&fit=crop&w=800&h=800&q=80' },
      11: { p: 'https://images.unsplash.com/photo-1587829741301-dc798b83add3?auto=format&fit=crop&w=800&h=800&q=80', s: 'https://images.unsplash.com/photo-1505740420928-5e560c06d30e?auto=format&fit=crop&w=800&h=800&q=80' },
      12: { p: 'https://images.unsplash.com/photo-1520639888713-7851133b1ed0?auto=format&fit=crop&w=800&h=800&q=80', s: 'https://images.unsplash.com/photo-1542291026-7eec264c27ff?auto=format&fit=crop&w=800&h=800&q=80' },
      13: { p: 'https://images.unsplash.com/photo-1595950653106-6c9ebd614d3a?auto=format&fit=crop&w=800&h=800&q=80', s: 'https://images.unsplash.com/photo-1552346154-21d32810aba3?auto=format&fit=crop&w=800&h=800&q=80' },
      14: { p: 'https://images.unsplash.com/photo-1524805444758-089113d48a6d?auto=format&fit=crop&w=800&h=800&q=80', s: 'https://images.unsplash.com/photo-1522335789203-aabd1fc54bc9?auto=format&fit=crop&w=800&h=800&q=80' }
    };

    db.product_images.forEach(pi => {
      const map = realImages[pi.product_id];
      if (map) {
        if (pi.is_primary) pi.image_path = map.p;
        else if (pi.image_path.includes('.svg') || pi.sort_order === 2) pi.image_path = map.s;
        modified = true;
      }
    });

    db.product_images.forEach(pi => {
      if (pi.is_primary && pi.image_path && pi.image_path.includes('.svg') && realImages[pi.product_id]) {
        pi.image_path = realImages[pi.product_id].p;
        modified = true;
      }
    });

    db.products.forEach(p => {
      if (p.has_variants === undefined) {
        if (p.id === 1) {
          p.has_variants = true;
          p.variant_name = 'Pilihan Model & Ukuran';
          p.variants = [
            { id: 1, name: 'Vintage Oversized L', price_diff: 0, stock: 1 },
            { id: 2, name: 'Distressed Collar XL', price_diff: 20000, stock: 1 }
          ];
          p.stock_quantity = 2;
        } else if (p.id === 2) {
          p.has_variants = true;
          p.variant_name = 'Warna Kulit';
          p.variants = [
            { id: 1, name: 'Vintage Caramel Tan', price_diff: 0, stock: 1 },
            { id: 2, name: 'Dark Mocha Brown', price_diff: 15000, stock: 1 }
          ];
          p.stock_quantity = 2;
        } else if (p.id === 7) {
          p.has_variants = true;
          p.variant_name = 'Paket Kelengkapan';
          p.variants = [
            { id: 1, name: 'Body Saja (Siap Pakai)', price_diff: 0, stock: 1 },
            { id: 2, name: 'Paket Lensa 40mm + Leather Case', price_diff: 150000, stock: 1 }
          ];
          p.stock_quantity = 2;
        } else if (p.id === 12) {
          p.has_variants = true;
          p.variant_name = 'Pilihan Ukuran Sepatu';
          p.variants = [
            { id: 1, name: 'Size 38 (Insole 24cm)', price_diff: 0, stock: 1 },
            { id: 2, name: 'Size 39 (Insole 24.5cm)', price_diff: 0, stock: 1 },
            { id: 3, name: 'Size 40 (Insole 25cm)', price_diff: 10000, stock: 1 }
          ];
          p.stock_quantity = 3;
        } else if (p.id === 14) {
          p.has_variants = true;
          p.variant_name = 'Pilihan Tipe Strap';
          p.variants = [
            { id: 1, name: 'Rantai Stainless Original', price_diff: 0, stock: 1 },
            { id: 2, name: 'Bonus Kulit Vintage Tan', price_diff: 45000, stock: 1 }
          ];
          p.stock_quantity = 2;
        } else {
          p.has_variants = false;
          p.variant_name = '';
          p.variants = [];
        }
        modified = true;
      }
    });

    if (modified) {
      this.saveData(db);
    }
  },

  ensureStandardAccounts() {
    let db = null;
    try {
      const raw = localStorage.getItem(this.STORAGE_KEY);
      if (raw) db = JSON.parse(raw);
    } catch (e) {
      return;
    }
    if (!db || !db.accounts) return;
    let modified = false;

    // Standard SAK EMKM mapping and names matching user reference
    const mapping = {
      '1-1001': { code: '1101', name: 'Kas', account_type: 'aset' },
      '1-1002': { code: '1101', name: 'Kas', account_type: 'aset' },
      '1-1003': { code: '1102', name: 'Piutang Usaha (Pesanan Pending)', account_type: 'aset' },
      '1-1004': { code: '1103', name: 'Persediaan Barang Dagang', account_type: 'aset' },
      '2-2001': { code: '2101', name: 'Utang Usaha / Supplier', account_type: 'liabilitas' },
      '2-2002': { code: '2102', name: 'Utang Komisi Marketplace Prelovedia', account_type: 'liabilitas' },
      '3-3001': { code: '3101', name: 'Modal Pemilik Toko', account_type: 'ekuitas' },
      '4-4001': { code: '4101', name: 'Pendapatan Penjualan Produk', account_type: 'pendapatan' },
      '5-5001': { code: '5101', name: 'Harga Pokok Penjualan (HPP)', account_type: 'hpp' },
      '6-6001': { code: '6101', name: 'Beban Komisi Marketplace', account_type: 'beban' },
      '6-6002': { code: '6102', name: 'Beban Pengemasan & Pengiriman', account_type: 'beban' },
      '6-6003': { code: '6103', name: 'Beban Listrik, Air & Internet Toko', account_type: 'beban' }
    };

    (db.vendors || []).map(v => v.id).forEach(vid => {
      const vAccs = db.accounts.filter(a => a.vendor_id == vid);
      vAccs.forEach(acc => {
        const m = mapping[acc.code];
        if (m) {
          acc.name = m.name;
          acc.code = m.code;
          acc.account_type = m.account_type;
          modified = true;
        }
      });

      const has1201 = vAccs.some(a => a.code === '1201');
      if (!has1201) {
        const nextId = (Math.max(0, ...db.accounts.map(a => a.id)) || 0) + 1;
        db.accounts.push({
          id: nextId,
          vendor_id: vid,
          code: '1201',
          name: 'Peralatan & Perlengkapan Toko',
          account_type: 'aset',
          is_active: 1
        });
        modified = true;
      }
    });

    if (modified) {
      this.saveData(db);
    }
  },

  resetToDefault() {
    const initialData = {
      marketplace_config: {
        commission_type: 'percentage',
        commission_value: 5.00,
        auto_complete_days: 2,
        return_window_days: 2,
        login_showcase_image: 'mascot:rotate'
      },
      banners: [
        {
          id: 1,
          title: 'Koleksi Preloved Pilihan',
          subtitle: 'Terawat, jujur sesuai kondisi.',
          image_url: 'https://images.unsplash.com/photo-1526170375885-4d8ecf77b99f?auto=format&fit=crop&w=1200&h=600&q=80',
          cta_text: 'Belanja Sekarang',
          target_action: 'category:Pakaian',
          placement: 'home',
          is_active: 1
        },
        {
          id: 2,
          title: 'Diskon Pilihan s/d 25%',
          subtitle: 'Harga spesial stok terbatas.',
          image_url: 'https://images.unsplash.com/photo-1524805444758-089113d48a6d?auto=format&fit=crop&w=1200&h=600&q=80',
          cta_text: 'Lihat Promo',
          target_action: 'deals',
          placement: 'deals',
          is_active: 1
        },
        {
          id: 3,
          title: 'Tas Kulit & Aksesori Klasik',
          subtitle: 'Pilihan kulit asli dan detail terawat.',
          image_url: 'https://images.unsplash.com/photo-1548036328-c9fa89d128fa?auto=format&fit=crop&w=1200&h=600&q=80',
          cta_text: 'Lihat Koleksi',
          target_action: 'category:Tas & Aksesori',
          placement: 'home',
          is_active: 1
        }
      ],
      users: [
        { id: 1, name: 'Administrator Platform', email: 'admin@shopme.test', phone: '', password: 'ef92b778bafe771e89245b89ecbc08a44a4e166c06659911881f383d4473e94f', role: 'admin', status: 'active', created_at: '2026-10-01 08:00:00' },
        { id: 2, name: 'Dina Kartika', email: 'dina@shopme.test', phone: '6281234567890', password: 'ef92b778bafe771e89245b89ecbc08a44a4e166c06659911881f383d4473e94f', role: 'vendor', status: 'active', vendor_id: 1, store_name: 'Dina Vintage Wardrobe', city: 'Bandung', created_at: '2026-10-01 09:00:00' },
        { id: 3, name: 'Budi Santoso', email: 'budi@shopme.test', phone: '6289876543210', password: 'ef92b778bafe771e89245b89ecbc08a44a4e166c06659911881f383d4473e94f', role: 'vendor', status: 'active', vendor_id: 2, store_name: 'Retro Budi Corner', city: 'Yogyakarta', created_at: '2026-10-01 10:00:00' },
        { id: 4, name: 'Anita Wijaya', email: 'anita@shopme.test', phone: '6281122334455', password: 'ef92b778bafe771e89245b89ecbc08a44a4e166c06659911881f383d4473e94f', role: 'vendor', status: 'active', vendor_id: 3, store_name: 'Langkah Klasik & Co.', city: 'Jakarta Pusat', created_at: '2026-10-01 10:30:00' },
        { id: 5, name: 'Raka Pratama', email: 'raka@shopme.test', phone: '081355667788', password: 'ef92b778bafe771e89245b89ecbc08a44a4e166c06659911881f383d4473e94f', role: 'buyer', status: 'active', city: 'Jakarta Selatan', shipping_address: 'Jl. Kemang Timur No. 28, Kemang, Jakarta Selatan', created_at: '2026-10-01 11:00:00' },
        { id: 6, name: 'Siti Rahma', email: 'siti@shopme.test', phone: '081299887766', password: 'ef92b778bafe771e89245b89ecbc08a44a4e166c06659911881f383d4473e94f', role: 'buyer', status: 'active', city: 'Bandung', shipping_address: 'Jl. Riau No. 114, Citarum, Kota Bandung', created_at: '2026-10-01 12:00:00' },
        { id: 7, name: 'Dimas Aditya', email: 'dimas@shopme.test', phone: '081744556677', password: 'ef92b778bafe771e89245b89ecbc08a44a4e166c06659911881f383d4473e94f', role: 'buyer', status: 'active', city: 'Surabaya', shipping_address: 'Jl. Darmo Permai Selatan No. 9, Dukuh Pakis, Surabaya', created_at: '2026-10-01 13:00:00' }
      ],
      vendors: [
        { id: 1, owner_user_id: 2, store_name: 'Dina Vintage Wardrobe', specialty: 'Fashion Kurasi', city: 'Bandung', description: 'Pakaian, tas, sweater, dan aksesori preloved kurasi istimewa dengan kejujuran kondisi terawat.', whatsapp_number: '6281234567890', status: 'aktif', created_at: '2026-10-01 09:00:00' },
        { id: 2, owner_user_id: 3, store_name: 'Retro Budi Corner', specialty: 'Audio & Kamera', city: 'Yogyakarta', description: 'Koleksi audio vintage, kamera analog 35mm, piringan hitam klasik, dan pernak-pernik retro siap pakai.', whatsapp_number: '6289876543210', status: 'aktif', created_at: '2026-10-01 10:00:00' },
        { id: 3, owner_user_id: 4, store_name: 'Langkah Klasik & Co.', specialty: 'Sepatu & Jam', city: 'Jakarta Pusat', description: 'Spesialis sepatu boots kulit, sneakers suede vintage terawat, serta jam tangan mekanik legendaris.', whatsapp_number: '6281122334455', status: 'aktif', created_at: '2026-10-01 10:30:00' }
      ],
      vendor_payment_methods: [
        { id: 1, vendor_id: 1, type: 'bank_transfer', display_name: 'BCA Virtual / Rekening', account_name: 'Dina Kartika', account_number: '8820129381', instructions: 'Transfer sesuai total tagihan dan simpan screenshot resi untuk diunggah.', qr_image_path: null, is_active: 1 },
        { id: 2, vendor_id: 1, type: 'qris', display_name: 'QRIS Toko Dina Wardrobe', account_name: 'Dina Vintage', account_number: 'NMID: ID1029384756', instructions: 'Scan barcode QRIS menggunakan m-Banking atau E-Wallet apa saja.', qr_image_path: 'assets/images/qris-dina.svg', is_active: 1 },
        { id: 3, vendor_id: 2, type: 'bank_transfer', display_name: 'Bank Mandiri', account_name: 'Budi Santoso', account_number: '140009876543', instructions: 'Kirim bukti pembayaran dengan mencantumkan nomor order pada catatan transfer.', qr_image_path: null, is_active: 1 },
        { id: 4, vendor_id: 2, type: 'ewallet', display_name: 'GoPay / OVO', account_name: 'Budi Santoso', account_number: '089876543210', instructions: 'Transfer ke nomor e-wallet Budi Santoso.', qr_image_path: null, is_active: 1 },
        { id: 5, vendor_id: 3, type: 'bank_transfer', display_name: 'Bank BRI', account_name: 'Anita Wijaya', account_number: '012301098765501', instructions: 'Transfer ke rekening BRI dan upload bukti transfer resmi.', qr_image_path: null, is_active: 1 },
        { id: 6, vendor_id: 3, type: 'qris', display_name: 'QRIS Langkah Klasik', account_name: 'Langkah Klasik Co', account_number: 'NMID: ID2039485761', instructions: 'Scan barcode QRIS dari aplikasi dompet digital atau m-Banking Anda.', qr_image_path: 'assets/images/qris-dina.svg', is_active: 1 }
      ],
      products: [
        // Toko Dina (Vendor 1)
        { 
          id: 1, vendor_id: 1, 
          name: 'Jaket Denim Vintage 90s Oversized', 
          category: 'Pakaian', 
          description: 'Jaket jeans tebal khas era 90-an dengan cutting relaxed oversized. Kancing kuningan original lengkap, jahitan rantai masih sangat kokoh.', 
          condition_desc: 'Bekas wajar (fading alami di bagian siku, tidak ada robek)', 
          price: 185000, stock_quantity: 2, status: 'aktif',
          has_variants: true,
          variant_name: 'Pilihan Model & Ukuran',
          variants: [
            { id: 1, name: 'Vintage Oversized L', price: 185000, price_diff: 0, stock: 1, sku: 'JKT-01-L' },
            { id: 2, name: 'Distressed Collar XL', price: 205000, price_diff: 20000, stock: 1, sku: 'JKT-01-XL' }
          ],
          created_at: '2026-10-01 10:00:00' 
        },
        { 
          id: 2, vendor_id: 1, 
          name: 'Tas Kulit Sling Bag Preloved Asli', 
          category: 'Tas & Aksesori', 
          description: 'Tas selempang kulit sapi asli warna cokelat karamel (tan). Tali adjustable, resleting lancar, muat dompet panjang dan HP ukuran besar.', 
          condition_desc: 'Mulus 92% (ada goresan halus khas kulit vintage, tanpa kelupas)', 
          price: 275000, stock_quantity: 2, status: 'aktif',
          has_variants: true,
          variant_name: 'Warna Kulit',
          variants: [
            { id: 1, name: 'Vintage Caramel Tan', price: 275000, price_diff: 0, stock: 1, sku: 'BAG-02-TAN' },
            { id: 2, name: 'Dark Mocha Brown', price: 290000, price_diff: 15000, stock: 1, sku: 'BAG-02-BRN' }
          ],
          created_at: '2026-10-01 10:30:00' 
        },
        { id: 3, vendor_id: 1, name: 'Kemeja Linen Santai Lengan Panjang', category: 'Pakaian', description: 'Kemeja bahan katun linen premium warna sage green. Adem dipakai harian, kancing batok kelapa lengkap dan rapi.', condition_desc: 'Seperti Baru (hanya dipakai 2x untuk acara wisuda keluarga)', price: 95000, stock_quantity: 4, status: 'aktif', has_variants: false, variant_name: '', variants: [], created_at: '2026-10-02 09:00:00' },
        { id: 4, vendor_id: 1, name: 'Sweater Rajut Wool Cable Vintage', category: 'Pakaian', description: 'Sweater rajut tebal motif cable knit warna cokelat hangat (terracotta). Bahan wool lembut tidak gatal, karet pergelangan tangan elastis.', condition_desc: 'Sangat Baik (serat wol rapi, tidak melar, bebas noda)', price: 135000, stock_quantity: 3, status: 'aktif', has_variants: false, variant_name: '', variants: [], created_at: '2026-10-02 09:30:00' },
        { id: 5, vendor_id: 1, name: 'Tote Bag Kanvas Tebal Heavyweight', category: 'Tas & Aksesori', description: 'Tote bag kanvas katun tebal 16 oz warna broken white dengan kantong saku depan. Muat laptop 14 inch dan buku tebal.', condition_desc: 'Mulus 95% (sablon utuh, tali jinjing kuat teruji)', price: 65000, stock_quantity: 5, status: 'aktif', has_variants: false, variant_name: '', variants: [], created_at: '2026-10-02 10:00:00' },
        { id: 6, vendor_id: 1, name: 'Kacamata Aviator Vintage Gold Frame', category: 'Tas & Aksesori', description: 'Kacamata gaya aviator klasik dengan frame metal lapis emas dan lensa dark green berproteksi UV. Nose pad nyaman.', condition_desc: 'Mulus (engsel kencang, lensa bersih bebas goresan dalam)', price: 85000, stock_quantity: 2, status: 'aktif', has_variants: false, variant_name: '', variants: [], created_at: '2026-10-02 10:30:00' },

        // Toko Budi (Vendor 2)
        { 
          id: 7, vendor_id: 2, 
          name: 'Kamera Analog Canon Canonet QL17', 
          category: 'Elektronik & Gadget', 
          description: 'Kamera rangefinder klasik legendaris era 70-an dengan lensa 40mm f/1.7 tajam. Mekanikal shutter berfungsi di semua speed, viewfinder jernih patch fokus kontras.', 
          condition_desc: 'Berfungsi Normal (body bersih minor brassing di sudut bawah)', 
          price: 1450000, stock_quantity: 2, status: 'aktif',
          has_variants: true,
          variant_name: 'Paket Kelengkapan',
          variants: [
            { id: 1, name: 'Body Saja (Siap Pakai)', price: 1450000, price_diff: 0, stock: 1, sku: 'CAM-07-BODY' },
            { id: 2, name: 'Paket Lensa 40mm + Leather Case', price: 1600000, price_diff: 150000, stock: 1, sku: 'CAM-07-KIT' }
          ],
          created_at: '2026-10-02 13:00:00' 
        },
        { id: 8, vendor_id: 2, name: 'Piringan Hitam Vinyl Chrisye - Badai Pasti Berlalu', category: 'Hobi & Koleksi', description: 'Vinyl reissue 180 gram album mahakarya musik Indonesia. Kondisi piringan kinclong bebas baret dalam, suara jernih tanpa skip.', condition_desc: 'Sangat Baik (VG+ to NM, cover luar terbungkus sleeve plastik tebal)', price: 350000, stock_quantity: 1, status: 'aktif', has_variants: false, variant_name: '', variants: [], created_at: '2026-10-03 14:00:00' },
        { id: 9, vendor_id: 2, name: 'Sony Walkman Cassette Player Retro', category: 'Elektronik & Gadget', description: 'Walkman pemutar kaset pita klasik dengan fitur auto-reverse dan Mega Bass. Karet belt baru diganti, play, fast-forward dan rewind lancar.', condition_desc: 'Baik (body lecet pemakaian wajar, mekanik 100% normal)', price: 420000, stock_quantity: 2, status: 'aktif', has_variants: false, variant_name: '', variants: [], created_at: '2026-10-03 15:30:00' },
        { id: 10, vendor_id: 2, name: 'Radio Tabung Kayu Vintage Wood AM/FM', category: 'Elektronik & Gadget', description: 'Radio meja berbalut kabinet kayu jati solid klasik. Penerimaan frekuensi AM/FM sangat sensitif dan suara tabung hangat khas analog.', condition_desc: 'Normal (suara jernih, tombol putar volume lancar tanpa kresek)', price: 580000, stock_quantity: 1, status: 'aktif', has_variants: false, variant_name: '', variants: [], created_at: '2026-10-03 16:00:00' },
        { id: 11, vendor_id: 2, name: 'Mesin Tik Manual Portable Brother 70s', category: 'Hobi & Koleksi', description: 'Mesin tik manual portabel lengkap dengan koper hardcase asli. Tuts ketik empuk responsif, pita ribbon hitam-merah baru diganti.', condition_desc: 'Sangat Baik (mekanisme lancar, bell denting berfungsi nyaring)', price: 650000, stock_quantity: 1, status: 'aktif', has_variants: false, variant_name: '', variants: [], created_at: '2026-10-04 11:00:00' },

        // Toko Anita (Vendor 3)
        { 
          id: 12, vendor_id: 3, 
          name: 'Sepatu Boots Chunky Kulit Sintetis', 
          category: 'Sepatu', 
          description: 'Sepatu boots hitam sol tebal 4cm. Sangat nyaman untuk jalan kaki dan gaya streetwear preloved stylish.', 
          condition_desc: 'Baik (bekas pemakaian di lipatan depan, tapak sol masih sangat tebal)', 
          price: 210000, stock_quantity: 3, status: 'aktif',
          has_variants: true,
          variant_name: 'Pilihan Ukuran Sepatu',
          variants: [
            { id: 1, name: 'Size 38 (Insole 24cm)', price: 210000, price_diff: 0, stock: 1, sku: 'BOT-12-38' },
            { id: 2, name: 'Size 39 (Insole 24.5cm)', price: 210000, price_diff: 0, stock: 1, sku: 'BOT-12-39' },
            { id: 3, name: 'Size 40 (Insole 25cm)', price: 220000, price_diff: 10000, stock: 1, sku: 'BOT-12-40' }
          ],
          created_at: '2026-10-04 14:00:00' 
        },
        { id: 13, vendor_id: 3, name: 'Sneakers Retro Court Suede Grey Size 42', category: 'Sepatu', description: 'Sneakers klasik bahan suede abu-abu kombinasi kulit putih. Insole empuk original, cocok untuk outfit kasual harian.', condition_desc: 'Mulus 88% (suede bersih terawat, outsole karet cengkeram kuat)', price: 290000, stock_quantity: 1, status: 'aktif', has_variants: false, variant_name: '', variants: [], created_at: '2026-10-04 15:00:00' },
        { 
          id: 14, vendor_id: 3, 
          name: 'Jam Tangan Seiko 5 Vintage Automatic', 
          category: 'Tas & Aksesori', 
          description: 'Jam tangan mekanik otomatis legendaris 21 jewels cal. 7S26. Dial putih bersih, jarum glow in the dark, rantai stainless steel original.', 
          condition_desc: 'Akurasi Bagus (power reserve 36 jam normal, baret halus di bezel)', 
          price: 750000, stock_quantity: 2, status: 'aktif',
          has_variants: true,
          variant_name: 'Pilihan Tipe Strap',
          variants: [
            { id: 1, name: 'Rantai Stainless Original', price: 750000, price_diff: 0, stock: 1, sku: 'WAT-14-SS' },
            { id: 2, name: 'Bonus Kulit Vintage Tan', price: 795000, price_diff: 45000, stock: 1, sku: 'WAT-14-LEA' }
          ],
          created_at: '2026-10-05 09:00:00' 
        }
      ],
      product_images: [
        {
                "id": 1,
                "product_id": 1,
                "image_path": "https://images.unsplash.com/photo-1576995853123-5a10305d93c0?auto=format&fit=crop&w=800&h=800&q=80",
                "sort_order": 1,
                "is_primary": 1
        },
        {
                "id": 2,
                "product_id": 1,
                "image_path": "https://images.unsplash.com/photo-1551537482-f2075a1d41f2?auto=format&fit=crop&w=800&h=800&q=80",
                "sort_order": 2,
                "is_primary": 0
        },
        {
                "id": 3,
                "product_id": 2,
                "image_path": "https://images.unsplash.com/photo-1548036328-c9fa89d128fa?auto=format&fit=crop&w=800&h=800&q=80",
                "sort_order": 1,
                "is_primary": 1
        },
        {
                "id": 4,
                "product_id": 2,
                "image_path": "https://images.unsplash.com/photo-1590874103328-eac38a683ce7?auto=format&fit=crop&w=800&h=800&q=80",
                "sort_order": 2,
                "is_primary": 0
        },
        {
                "id": 5,
                "product_id": 3,
                "image_path": "https://images.unsplash.com/photo-1596755094514-f87e34085b2c?auto=format&fit=crop&w=800&h=800&q=80",
                "sort_order": 1,
                "is_primary": 1
        },
        {
                "id": 6,
                "product_id": 3,
                "image_path": "https://images.unsplash.com/photo-1602810318383-e386cc2a3ccf?auto=format&fit=crop&w=800&h=800&q=80",
                "sort_order": 2,
                "is_primary": 0
        },
        {
                "id": 7,
                "product_id": 4,
                "image_path": "https://images.unsplash.com/photo-1576871337632-b9aef4c17ab9?auto=format&fit=crop&w=800&h=800&q=80",
                "sort_order": 1,
                "is_primary": 1
        },
        {
                "id": 8,
                "product_id": 4,
                "image_path": "https://images.unsplash.com/photo-1620799140408-edc6dcb6d633?auto=format&fit=crop&w=800&h=800&q=80",
                "sort_order": 2,
                "is_primary": 0
        },
        {
                "id": 9,
                "product_id": 5,
                "image_path": "https://images.unsplash.com/photo-1597484662317-9bd7bdda2907?auto=format&fit=crop&w=800&h=800&q=80",
                "sort_order": 1,
                "is_primary": 1
        },
        {
                "id": 10,
                "product_id": 5,
                "image_path": "https://images.unsplash.com/photo-1544816155-12df9643f363?auto=format&fit=crop&w=800&h=800&q=80",
                "sort_order": 2,
                "is_primary": 0
        },
        {
                "id": 11,
                "product_id": 6,
                "image_path": "https://images.unsplash.com/photo-1511499767150-a48a237f0083?auto=format&fit=crop&w=800&h=800&q=80",
                "sort_order": 1,
                "is_primary": 1
        },
        {
                "id": 12,
                "product_id": 6,
                "image_path": "https://images.unsplash.com/photo-1572635196237-14b3f281503f?auto=format&fit=crop&w=800&h=800&q=80",
                "sort_order": 2,
                "is_primary": 0
        },
        {
                "id": 13,
                "product_id": 7,
                "image_path": "https://images.unsplash.com/photo-1526170375885-4d8ecf77b99f?auto=format&fit=crop&w=800&h=800&q=80",
                "sort_order": 1,
                "is_primary": 1
        },
        {
                "id": 14,
                "product_id": 7,
                "image_path": "https://images.unsplash.com/photo-1502920917128-1aa500764cbd?auto=format&fit=crop&w=800&h=800&q=80",
                "sort_order": 2,
                "is_primary": 0
        },
        {
                "id": 15,
                "product_id": 8,
                "image_path": "https://images.unsplash.com/photo-1539185441755-769473a23570?auto=format&fit=crop&w=800&h=800&q=80",
                "sort_order": 1,
                "is_primary": 1
        },
        {
                "id": 16,
                "product_id": 8,
                "image_path": "https://images.unsplash.com/photo-1603048588665-791ca8aea617?auto=format&fit=crop&w=800&h=800&q=80",
                "sort_order": 2,
                "is_primary": 0
        },
        {
                "id": 17,
                "product_id": 9,
                "image_path": "https://images.unsplash.com/photo-1611186871348-b1ce696e52c9?auto=format&fit=crop&w=800&h=800&q=80",
                "sort_order": 1,
                "is_primary": 1
        },
        {
                "id": 18,
                "product_id": 9,
                "image_path": "https://images.unsplash.com/photo-1508700115892-45ecd05ae2ad?auto=format&fit=crop&w=800&h=800&q=80",
                "sort_order": 2,
                "is_primary": 0
        },
        {
                "id": 19,
                "product_id": 10,
                "image_path": "https://images.unsplash.com/photo-1545454675-3531b543be5d?auto=format&fit=crop&w=800&h=800&q=80",
                "sort_order": 1,
                "is_primary": 1
        },
        {
                "id": 20,
                "product_id": 10,
                "image_path": "https://images.unsplash.com/photo-1593078166039-c9878df5c520?auto=format&fit=crop&w=800&h=800&q=80",
                "sort_order": 2,
                "is_primary": 0
        },
        {
                "id": 21,
                "product_id": 11,
                "image_path": "https://images.unsplash.com/photo-1587829741301-dc798b83add3?auto=format&fit=crop&w=800&h=800&q=80",
                "sort_order": 1,
                "is_primary": 1
        },
        {
                "id": 22,
                "product_id": 11,
                "image_path": "https://images.unsplash.com/photo-1505740420928-5e560c06d30e?auto=format&fit=crop&w=800&h=800&q=80",
                "sort_order": 2,
                "is_primary": 0
        },
        {
                "id": 23,
                "product_id": 12,
                "image_path": "https://images.unsplash.com/photo-1520639888713-7851133b1ed0?auto=format&fit=crop&w=800&h=800&q=80",
                "sort_order": 1,
                "is_primary": 1
        },
        {
                "id": 24,
                "product_id": 12,
                "image_path": "https://images.unsplash.com/photo-1542291026-7eec264c27ff?auto=format&fit=crop&w=800&h=800&q=80",
                "sort_order": 2,
                "is_primary": 0
        },
        {
                "id": 25,
                "product_id": 13,
                "image_path": "https://images.unsplash.com/photo-1595950653106-6c9ebd614d3a?auto=format&fit=crop&w=800&h=800&q=80",
                "sort_order": 1,
                "is_primary": 1
        },
        {
                "id": 26,
                "product_id": 13,
                "image_path": "https://images.unsplash.com/photo-1552346154-21d32810aba3?auto=format&fit=crop&w=800&h=800&q=80",
                "sort_order": 2,
                "is_primary": 0
        },
        {
                "id": 27,
                "product_id": 14,
                "image_path": "https://images.unsplash.com/photo-1524805444758-089113d48a6d?auto=format&fit=crop&w=800&h=800&q=80",
                "sort_order": 1,
                "is_primary": 1
        },
        {
                "id": 28,
                "product_id": 14,
                "image_path": "https://images.unsplash.com/photo-1522335789203-aabd1fc54bc9?auto=format&fit=crop&w=800&h=800&q=80",
                "sort_order": 2,
                "is_primary": 0
        }
],
      orders: [
        // Order 1: Selesai (Raka membeli Jaket Denim dari Toko Dina)
        {
          id: 1, order_number: 'ORD-20261001-001', buyer_user_id: 5, vendor_id: 1,
          recipient_name: 'Raka Pratama', recipient_phone: '081299887766',
          shipping_address: 'Jl. Sukajadi No. 42, Sukajadi, Kota Bandung 40161',
          shipping_notes: 'Tolong packing bubble wrap rapi ya kak.',
          subtotal: 185000, commission_rate_snapshot: 5.00, commission_amount: 9250, total: 185000,
          order_status: 'selesai', payment_status: 'diterima',
          courier_name: 'JNE Regular', tracking_number: 'JNE-BDG-99882233',
          created_at: '2026-10-01 14:00:00'
        },
        // Order 2: Menunggu Konfirmasi (Siti mengunggah bukti bayar Tas Kulit ke Toko Dina)
        {
          id: 2, order_number: 'ORD-20261005-002', buyer_user_id: 6, vendor_id: 1,
          recipient_name: 'Siti Rahma', recipient_phone: '085711223344',
          shipping_address: 'Jl. Tebet Raya No. 18, Jakarta Selatan 12820',
          shipping_notes: 'Jangan ditekuk saat packing.',
          subtotal: 275000, commission_rate_snapshot: 5.00, commission_amount: 13750, total: 275000,
          order_status: 'menunggu_konfirmasi', payment_status: 'menunggu_verifikasi',
          courier_name: null, tracking_number: null,
          created_at: '2026-10-05 10:30:00'
        },
        // Order 3: Diproses (Dimas membeli Kemeja Linen dari Toko Dina, pembayaran diterima, siap dikirim)
        {
          id: 3, order_number: 'ORD-20261006-003', buyer_user_id: 7, vendor_id: 1,
          recipient_name: 'Dimas Aditya', recipient_phone: '081377889900',
          shipping_address: 'Jl. Kaliurang KM 5.5 No. 12, Sleman, DI Yogyakarta 55281',
          shipping_notes: 'Mohon dicek kembali kancingnya sebelum dikirim.',
          subtotal: 95000, commission_rate_snapshot: 5.00, commission_amount: 4750, total: 95000,
          order_status: 'diproses', payment_status: 'diterima',
          courier_name: null, tracking_number: null,
          created_at: '2026-10-06 11:15:00'
        },
        // Order 4: Dikirim (Raka membeli Sony Walkman dari Toko Budi, sedang diantar kurir)
        {
          id: 4, order_number: 'ORD-20261007-004', buyer_user_id: 5, vendor_id: 2,
          recipient_name: 'Raka Pratama', recipient_phone: '081299887766',
          shipping_address: 'Jl. Sukajadi No. 42, Sukajadi, Kota Bandung 40161',
          shipping_notes: 'Walkman mohon dilapisi kardus tebal.',
          subtotal: 420000, commission_rate_snapshot: 5.00, commission_amount: 21000, total: 420000,
          order_status: 'dikirim', payment_status: 'diterima',
          courier_name: 'SiCepat REG', tracking_number: 'SICEPAT-0012938192',
          created_at: '2026-10-07 09:20:00'
        },
        // Order 5: Menunggu Pembayaran (Siti checkout Sepatu Boots di Toko Anita, belum upload bukti)
        {
          id: 5, order_number: 'ORD-20261008-005', buyer_user_id: 6, vendor_id: 3,
          recipient_name: 'Siti Rahma', recipient_phone: '085711223344',
          shipping_address: 'Jl. Tebet Raya No. 18, Jakarta Selatan 12820',
          shipping_notes: 'Pastikan size 39 ya kak.',
          subtotal: 210000, commission_rate_snapshot: 5.00, commission_amount: 10500, total: 210000,
          order_status: 'menunggu_pembayaran', payment_status: 'belum_dibayar',
          courier_name: null, tracking_number: null,
          created_at: '2026-10-08 14:00:00'
        },
        // Order 6: Dibatalkan (Dimas checkout Vinyl Chrisye di Toko Budi, bukti bayar ditolak karena nominal kurang)
        {
          id: 6, order_number: 'ORD-20261008-006', buyer_user_id: 7, vendor_id: 2,
          recipient_name: 'Dimas Aditya', recipient_phone: '081377889900',
          shipping_address: 'Jl. Kaliurang KM 5.5 No. 12, Sleman, DI Yogyakarta 55281',
          shipping_notes: 'Packing vinyl pakai kardus pizza box.',
          subtotal: 350000, commission_rate_snapshot: 5.00, commission_amount: 17500, total: 350000,
          order_status: 'dibatalkan', payment_status: 'ditolak',
          courier_name: null, tracking_number: null,
          created_at: '2026-10-08 15:30:00'
        }
      ],
      order_items: [
        { id: 1, order_id: 1, product_id: 1, product_name_snapshot: 'Jaket Denim Vintage 90s Oversized', unit_price_snapshot: 185000, quantity: 1, line_total: 185000 },
        { id: 2, order_id: 2, product_id: 2, product_name_snapshot: 'Tas Kulit Sling Bag Preloved Asli', unit_price_snapshot: 275000, quantity: 1, line_total: 275000 },
        { id: 3, order_id: 3, product_id: 3, product_name_snapshot: 'Kemeja Linen Santai Lengan Panjang', unit_price_snapshot: 95000, quantity: 1, line_total: 95000 },
        { id: 4, order_id: 4, product_id: 9, product_name_snapshot: 'Sony Walkman Cassette Player Retro', unit_price_snapshot: 420000, quantity: 1, line_total: 420000 },
        { id: 5, order_id: 5, product_id: 12, product_name_snapshot: 'Sepatu Boots Chunky Kulit Sintetis', unit_price_snapshot: 210000, quantity: 1, line_total: 210000 },
        { id: 6, order_id: 6, product_id: 8, product_name_snapshot: 'Piringan Hitam Vinyl Chrisye - Badai Pasti Berlalu', unit_price_snapshot: 350000, quantity: 1, line_total: 350000 }
      ],
      payment_submissions: [
        {
          id: 1, order_id: 1, method_snapshot: 'BCA Virtual / Rekening (8820129381)',
          proof_path: 'assets/images/proof-sample.svg', notes: 'Transfer via BCA Mobile ref: 9021983',
          status: 'diterima', reviewed_by: 2, reviewed_at: '2026-10-01 15:00:00',
          review_note: 'Pembayaran sebesar Rp 185.000 sudah masuk rekening BCA toko.',
          created_at: '2026-10-01 14:22:10'
        },
        {
          id: 2, order_id: 2, method_snapshot: 'QRIS Toko Dina Wardrobe',
          proof_path: 'assets/images/proof-qris.svg', notes: 'Sudah bayar via QRIS Gopay atas nama Siti Rahma',
          status: 'menunggu_verifikasi', reviewed_by: null, reviewed_at: null, review_note: null,
          created_at: '2026-10-05 11:00:00'
        },
        {
          id: 3, order_id: 3, method_snapshot: 'BCA Virtual / Rekening (8820129381)',
          proof_path: 'assets/images/proof-sample.svg', notes: 'Transfer m-BCA ref: 88192019',
          status: 'diterima', reviewed_by: 2, reviewed_at: '2026-10-06 12:00:00',
          review_note: 'Dana Rp 95.000 telah masuk. Segera dikemas.',
          created_at: '2026-10-06 11:30:00'
        },
        {
          id: 4, order_id: 4, method_snapshot: 'Bank Mandiri (140009876543)',
          proof_path: 'assets/images/proof-sample.svg', notes: 'Transfer Mandiri Livin ref: 772819',
          status: 'diterima', reviewed_by: 3, reviewed_at: '2026-10-07 10:00:00',
          review_note: 'Pembayaran Rp 420.000 valid dan diterima.',
          created_at: '2026-10-07 09:40:00'
        },
        {
          id: 5, order_id: 6, method_snapshot: 'Bank Mandiri (140009876543)',
          proof_path: 'assets/images/proof-sample.svg', notes: 'Transfer ATM Mandiri',
          status: 'ditolak', reviewed_by: 3, reviewed_at: '2026-10-08 16:00:00',
          review_note: 'Nominal pada resi (Rp 300.000) kurang dari total tagihan pesanan Rp 350.000. Hubungi via WA toko untuk pengembalian dana atau transfer kekurangan.',
          created_at: '2026-10-08 15:45:00'
        }
      ],
      stock_movements: [
        { id: 1, vendor_id: 1, product_id: 1, movement_type: 'stok_awal', quantity: 3, reference_type: 'initial_stock', reference_id: null, reason: 'Pemasukan stok awal jaket denim kurasi vintage', created_by: 2, created_at: '2026-10-01 09:30:00' },
        { id: 2, vendor_id: 1, product_id: 1, movement_type: 'penjualan', quantity: -1, reference_type: 'order', reference_id: 1, reason: 'Pengurangan stok order ORD-20261001-001', created_by: 2, created_at: '2026-10-01 14:00:00' },
        { id: 3, vendor_id: 1, product_id: 2, movement_type: 'stok_awal', quantity: 2, reference_type: 'initial_stock', reference_id: null, reason: 'Pemasukan stok awal tas kulit kurasi', created_by: 2, created_at: '2026-10-01 09:30:00' },
        { id: 4, vendor_id: 1, product_id: 2, movement_type: 'penjualan', quantity: -1, reference_type: 'order', reference_id: 2, reason: 'Pengurangan stok order ORD-20261005-002', created_by: 2, created_at: '2026-10-05 10:30:00' },
        { id: 5, vendor_id: 1, product_id: 3, movement_type: 'stok_awal', quantity: 5, reference_type: 'initial_stock', reference_id: null, reason: 'Stok awal kemeja linen', created_by: 2, created_at: '2026-10-02 09:00:00' },
        { id: 6, vendor_id: 1, product_id: 3, movement_type: 'penjualan', quantity: -1, reference_type: 'order', reference_id: 3, reason: 'Pengurangan stok order ORD-20261006-003', created_by: 2, created_at: '2026-10-06 11:15:00' },
        { id: 7, vendor_id: 1, product_id: 4, movement_type: 'stok_awal', quantity: 3, reference_type: 'initial_stock', reference_id: null, reason: 'Stok awal sweater rajut', created_by: 2, created_at: '2026-10-02 09:30:00' },
        { id: 8, vendor_id: 1, product_id: 5, movement_type: 'stok_awal', quantity: 5, reference_type: 'initial_stock', reference_id: null, reason: 'Stok awal tote bag kanvas', created_by: 2, created_at: '2026-10-02 10:00:00' },
        { id: 9, vendor_id: 1, product_id: 6, movement_type: 'stok_awal', quantity: 2, reference_type: 'initial_stock', reference_id: null, reason: 'Stok awal kacamata aviator', created_by: 2, created_at: '2026-10-02 10:30:00' },

        { id: 10, vendor_id: 2, product_id: 7, movement_type: 'stok_awal', quantity: 1, reference_type: 'initial_stock', reference_id: null, reason: 'Koleksi kamera siap jual', created_by: 3, created_at: '2026-10-02 12:00:00' },
        { id: 11, vendor_id: 2, product_id: 8, movement_type: 'stok_awal', quantity: 1, reference_type: 'initial_stock', reference_id: null, reason: 'Koleksi vinyl siap jual', created_by: 3, created_at: '2026-10-02 12:00:00' },
        { id: 12, vendor_id: 2, product_id: 9, movement_type: 'stok_awal', quantity: 3, reference_type: 'initial_stock', reference_id: null, reason: 'Stok awal Sony Walkman retro', created_by: 3, created_at: '2026-10-02 12:00:00' },
        { id: 13, vendor_id: 2, product_id: 9, movement_type: 'penjualan', quantity: -1, reference_type: 'order', reference_id: 4, reason: 'Pengurangan stok order ORD-20261007-004', created_by: 3, created_at: '2026-10-07 09:20:00' },
        { id: 14, vendor_id: 2, product_id: 10, movement_type: 'stok_awal', quantity: 1, reference_type: 'initial_stock', reference_id: null, reason: 'Stok awal radio tabung vintage', created_by: 3, created_at: '2026-10-03 16:00:00' },
        { id: 15, vendor_id: 2, product_id: 11, movement_type: 'stok_awal', quantity: 1, reference_type: 'initial_stock', reference_id: null, reason: 'Stok awal mesin tik portable Brother', created_by: 3, created_at: '2026-10-04 11:00:00' },

        { id: 16, vendor_id: 3, product_id: 12, movement_type: 'stok_awal', quantity: 2, reference_type: 'initial_stock', reference_id: null, reason: 'Stok awal sepatu boots', created_by: 4, created_at: '2026-10-04 14:00:00' },
        { id: 17, vendor_id: 3, product_id: 13, movement_type: 'stok_awal', quantity: 1, reference_type: 'initial_stock', reference_id: null, reason: 'Stok awal sneakers suede', created_by: 4, created_at: '2026-10-04 15:00:00' },
        { id: 18, vendor_id: 3, product_id: 14, movement_type: 'stok_awal', quantity: 1, reference_type: 'initial_stock', reference_id: null, reason: 'Stok awal jam tangan Seiko 5', created_by: 4, created_at: '2026-10-05 09:00:00' }
      ],
      accounts: [
        // COA Toko Dina (Vendor 1)
        { id: 1, vendor_id: 1, code: '1-1001', name: 'Kas Tunai Toko', account_type: 'aset', is_active: 1 },
        { id: 2, vendor_id: 1, code: '1-1002', name: 'Bank BCA Toko', account_type: 'aset', is_active: 1 },
        { id: 3, vendor_id: 1, code: '1-1003', name: 'Piutang Pembeli', account_type: 'aset', is_active: 1 },
        { id: 4, vendor_id: 1, code: '1-1004', name: 'Persediaan Barang Dagang Preloved', account_type: 'aset', is_active: 1 },
        { id: 5, vendor_id: 1, code: '2-2001', name: 'Hutang Usaha', account_type: 'liabilitas', is_active: 1 },
        { id: 6, vendor_id: 1, code: '2-2002', name: 'Hutang Komisi Marketplace Prelovedia', account_type: 'liabilitas', is_active: 1 },
        { id: 7, vendor_id: 1, code: '3-3001', name: 'Modal Awal Pemilik', account_type: 'ekuitas', is_active: 1 },
        { id: 8, vendor_id: 1, code: '4-4001', name: 'Pendapatan Penjualan Barang', account_type: 'pendapatan', is_active: 1 },
        { id: 9, vendor_id: 1, code: '5-5001', name: 'Harga Pokok Penjualan (HPP)', account_type: 'hpp', is_active: 1 },
        { id: 10, vendor_id: 1, code: '6-6001', name: 'Beban Komisi Marketplace', account_type: 'beban', is_active: 1 },
        { id: 11, vendor_id: 1, code: '6-6002', name: 'Beban Pengemasan & Pengiriman', account_type: 'beban', is_active: 1 },
        { id: 12, vendor_id: 1, code: '6-6003', name: 'Beban Listrik & Internet Toko', account_type: 'beban', is_active: 1 },

        // COA Toko Budi (Vendor 2)
        { id: 13, vendor_id: 2, code: '1-1001', name: 'Kas Tunai Toko', account_type: 'aset', is_active: 1 },
        { id: 14, vendor_id: 2, code: '1-1002', name: 'Bank Mandiri Toko', account_type: 'aset', is_active: 1 },
        { id: 15, vendor_id: 2, code: '1-1003', name: 'Piutang Pembeli', account_type: 'aset', is_active: 1 },
        { id: 16, vendor_id: 2, code: '1-1004', name: 'Persediaan Koleksi Retro', account_type: 'aset', is_active: 1 },
        { id: 17, vendor_id: 2, code: '2-2001', name: 'Hutang Usaha', account_type: 'liabilitas', is_active: 1 },
        { id: 18, vendor_id: 2, code: '2-2002', name: 'Hutang Komisi Marketplace Prelovedia', account_type: 'liabilitas', is_active: 1 },
        { id: 19, vendor_id: 2, code: '3-3001', name: 'Modal Awal Budi', account_type: 'ekuitas', is_active: 1 },
        { id: 20, vendor_id: 2, code: '4-4001', name: 'Pendapatan Penjualan Hobi', account_type: 'pendapatan', is_active: 1 },
        { id: 21, vendor_id: 2, code: '5-5001', name: 'Harga Pokok Penjualan (HPP)', account_type: 'hpp', is_active: 1 },
        { id: 22, vendor_id: 2, code: '6-6001', name: 'Beban Komisi Marketplace', account_type: 'beban', is_active: 1 },
        { id: 23, vendor_id: 2, code: '6-6002', name: 'Beban Pengemasan & Pengiriman', account_type: 'beban', is_active: 1 },

        // COA Toko Anita (Vendor 3)
        { id: 24, vendor_id: 3, code: '1-1001', name: 'Kas Tunai Toko', account_type: 'aset', is_active: 1 },
        { id: 25, vendor_id: 3, code: '1-1002', name: 'Bank BRI Toko', account_type: 'aset', is_active: 1 },
        { id: 26, vendor_id: 3, code: '1-1003', name: 'Piutang Pembeli', account_type: 'aset', is_active: 1 },
        { id: 27, vendor_id: 3, code: '1-1004', name: 'Persediaan Sepatu & Aksesori', account_type: 'aset', is_active: 1 },
        { id: 28, vendor_id: 3, code: '2-2001', name: 'Hutang Usaha', account_type: 'liabilitas', is_active: 1 },
        { id: 29, vendor_id: 3, code: '2-2002', name: 'Hutang Komisi Marketplace Prelovedia', account_type: 'liabilitas', is_active: 1 },
        { id: 30, vendor_id: 3, code: '3-3001', name: 'Modal Awal Anita', account_type: 'ekuitas', is_active: 1 },
        { id: 31, vendor_id: 3, code: '4-4001', name: 'Pendapatan Penjualan Sepatu', account_type: 'pendapatan', is_active: 1 },
        { id: 32, vendor_id: 3, code: '5-5001', name: 'Harga Pokok Penjualan (HPP)', account_type: 'hpp', is_active: 1 },
        { id: 33, vendor_id: 3, code: '6-6001', name: 'Beban Komisi Marketplace', account_type: 'beban', is_active: 1 }
      ],
      journal_entries: [
        // Jurnal Toko Dina (Vendor 1)
        {
          id: 1, vendor_id: 1, entry_number: 'JRN-202610-001', entry_date: '2026-10-01',
          description: 'Penyetoran modal awal tunai dan rekening bank BCA pemilik', source_type: 'manual',
          order_reference_number: null, status: 'posted', created_by: 2, created_at: '2026-10-01 09:15:00'
        },
        {
          id: 2, vendor_id: 1, entry_number: 'JRN-202610-002', entry_date: '2026-10-01',
          description: 'Pembelian persediaan stok pakaian dan tas preloved kurasi awal', source_type: 'manual',
          order_reference_number: null, status: 'posted', created_by: 2, created_at: '2026-10-01 10:00:00'
        },
        {
          id: 3, vendor_id: 1, entry_number: 'JRN-202610-003', entry_date: '2026-10-02',
          description: 'Penjualan Jaket Denim Vintage ref order ORD-20261001-001', source_type: 'order_ref',
          order_reference_number: 'ORD-20261001-001', status: 'posted', created_by: 2, created_at: '2026-10-02 10:00:00'
        },
        {
          id: 4, vendor_id: 1, entry_number: 'JRN-202610-004', entry_date: '2026-10-02',
          description: 'Pengakuan HPP Jaket Denim Vintage ref order ORD-20261001-001', source_type: 'manual',
          order_reference_number: 'ORD-20261001-001', status: 'posted', created_by: 2, created_at: '2026-10-02 10:15:00'
        },
        {
          id: 5, vendor_id: 1, entry_number: 'JRN-202610-005', entry_date: '2026-10-03',
          description: 'Pembelian perlengkapan kemasan (kardus, bubble wrap, lakban cokelat)', source_type: 'manual',
          order_reference_number: null, status: 'posted', created_by: 2, created_at: '2026-10-03 11:00:00'
        },
        {
          id: 6, vendor_id: 1, entry_number: 'JRN-202610-006', entry_date: '2026-10-06',
          description: 'Penjualan Kemeja Linen Santai ref order ORD-20261006-003', source_type: 'order_ref',
          order_reference_number: 'ORD-20261006-003', status: 'posted', created_by: 2, created_at: '2026-10-06 12:00:00'
        },
        {
          id: 7, vendor_id: 1, entry_number: 'JRN-202610-007', entry_date: '2026-10-06',
          description: 'Pengakuan HPP Kemeja Linen Santai ref order ORD-20261006-003', source_type: 'manual',
          order_reference_number: 'ORD-20261006-003', status: 'posted', created_by: 2, created_at: '2026-10-06 12:15:00'
        },

        // Jurnal Toko Budi (Vendor 2)
        {
          id: 8, vendor_id: 2, entry_number: 'JRN-202610-008', entry_date: '2026-10-01',
          description: 'Penyetoran modal awal tunai dan rekening Bank Mandiri pemilik Budi', source_type: 'manual',
          order_reference_number: null, status: 'posted', created_by: 3, created_at: '2026-10-01 10:00:00'
        },
        {
          id: 9, vendor_id: 2, entry_number: 'JRN-202610-009', entry_date: '2026-10-07',
          description: 'Penjualan Sony Walkman Cassette Player ref order ORD-20261007-004', source_type: 'order_ref',
          order_reference_number: 'ORD-20261007-004', status: 'posted', created_by: 3, created_at: '2026-10-07 10:15:00'
        }
      ],
      journal_lines: [
        // JRN 1 (Modal Dina: 2.500.000)
        { id: 1, journal_entry_id: 1, account_id: 2, debit: 2500000, credit: 0 },
        { id: 2, journal_entry_id: 1, account_id: 7, debit: 0, credit: 2500000 },

        // JRN 2 (Beli Persediaan: 1.200.000)
        { id: 3, journal_entry_id: 2, account_id: 4, debit: 1200000, credit: 0 },
        { id: 4, journal_entry_id: 2, account_id: 2, debit: 0, credit: 1200000 },

        // JRN 3 (Penjualan Order 1: Rp 185.000 + Komisi 5% Rp 9.250)
        { id: 5, journal_entry_id: 3, account_id: 2, debit: 185000, credit: 0 },
        { id: 6, journal_entry_id: 3, account_id: 8, debit: 0, credit: 185000 },
        { id: 7, journal_entry_id: 3, account_id: 10, debit: 9250, credit: 0 },
        { id: 8, journal_entry_id: 3, account_id: 6, debit: 0, credit: 9250 },

        // JRN 4 (HPP Order 1: Rp 110.000)
        { id: 9, journal_entry_id: 4, account_id: 9, debit: 110000, credit: 0 },
        { id: 10, journal_entry_id: 4, account_id: 4, debit: 0, credit: 110000 },

        // JRN 5 (Beban Packing: Rp 75.000 tunai)
        { id: 11, journal_entry_id: 5, account_id: 11, debit: 75000, credit: 0 },
        { id: 12, journal_entry_id: 5, account_id: 1, debit: 0, credit: 75000 },

        // JRN 6 (Penjualan Order 3: Rp 95.000 + Komisi 5% Rp 4.750)
        { id: 13, journal_entry_id: 6, account_id: 2, debit: 95000, credit: 0 },
        { id: 14, journal_entry_id: 6, account_id: 8, debit: 0, credit: 95000 },
        { id: 15, journal_entry_id: 6, account_id: 10, debit: 4750, credit: 0 },
        { id: 16, journal_entry_id: 6, account_id: 6, debit: 0, credit: 4750 },

        // JRN 7 (HPP Order 3: Rp 55.000)
        { id: 17, journal_entry_id: 7, account_id: 9, debit: 55000, credit: 0 },
        { id: 18, journal_entry_id: 7, account_id: 4, debit: 0, credit: 55000 },

        // JRN 8 (Modal Budi: 3.000.000)
        { id: 19, journal_entry_id: 8, account_id: 14, debit: 3000000, credit: 0 },
        { id: 20, journal_entry_id: 8, account_id: 19, debit: 0, credit: 3000000 },

        // JRN 9 (Penjualan Walkman Budi: Rp 420.000 + Komisi Rp 21.000)
        { id: 21, journal_entry_id: 9, account_id: 14, debit: 420000, credit: 0 },
        { id: 22, journal_entry_id: 9, account_id: 20, debit: 0, credit: 420000 },
        { id: 23, journal_entry_id: 9, account_id: 22, debit: 21000, credit: 0 },
        { id: 24, journal_entry_id: 9, account_id: 18, debit: 0, credit: 21000 }
      ],
      favorites: [
        { id: 1, buyer_user_id: 5, product_id: 7, created_at: '2026-10-03 16:00:00' },
        { id: 2, buyer_user_id: 5, product_id: 14, created_at: '2026-10-04 10:00:00' },
        { id: 3, buyer_user_id: 6, product_id: 1, created_at: '2026-10-04 11:00:00' },
        { id: 4, buyer_user_id: 6, product_id: 4, created_at: '2026-10-05 14:00:00' },
        { id: 5, buyer_user_id: 7, product_id: 10, created_at: '2026-10-06 08:30:00' },
        { id: 6, buyer_user_id: 7, product_id: 6, created_at: '2026-10-06 09:00:00' }
      ],
      reviews: [
        { id: 1, buyer_user_id: 5, product_id: 1, order_id: 1, rating: 5, comment: 'Kondisi barang persis sesuai foto dan deskripsi! Wanginya bersih, kancing vintage utuh, jahitan rantai rapi. Terima kasih Dina Wardrobe!', moderation_status: 'disetujui', created_at: '2026-10-02 15:00:00' },
        { id: 2, buyer_user_id: 7, product_id: 9, order_id: 4, rating: 5, comment: 'Mekanik walkman berfungsi normal tanpa kendala! Auto-reverse responsif dan Mega Bass-nya mantap. Nostalgia kaset analog jadi hidup lagi.', moderation_status: 'disetujui', created_at: '2026-10-07 15:30:00' },
        { id: 3, buyer_user_id: 6, product_id: 3, order_id: 3, rating: 5, comment: 'Bahan linen sejuk dan nyaman dipakai cuaca tropis. Warna sage green vintage-nya sangat estetik. Pengemasan sangat aman.', moderation_status: 'disetujui', created_at: '2026-10-06 17:00:00' },
        { id: 4, buyer_user_id: 5, product_id: 8, order_id: 6, rating: 5, comment: 'Vinyl mulus, suara jernih bebas baret dalam maupun skipping. Seller Budi sangat ramah dan paham betul audio vintage.', moderation_status: 'disetujui', created_at: '2026-10-08 17:30:00' }
      ],
      notifications: [
        { id: 1, user_id: 2, type: 'order_new', title: 'Pesanan Baru Masuk', body: 'Pesanan #ORD-20261005-002 baru saja dibuat oleh Siti Rahma.', target_type: 'order', target_id: 2, is_read: 0, created_at: '2026-10-05 10:30:00' },
        { id: 2, user_id: 2, type: 'payment_submitted', title: 'Bukti Bayar Diunggah', body: 'Siti Rahma telah mengunggah bukti pembayaran QRIS untuk #ORD-20261005-002. Silakan verifikasi.', target_type: 'order', target_id: 2, is_read: 0, created_at: '2026-10-05 11:00:00' },
        { id: 3, user_id: 5, type: 'order_shipped', title: 'Pesanan Telah Dikirim', body: 'Pesanan #ORD-20261001-001 telah dikirim via JNE Regular (Resi: JNE-BDG-99882233).', target_type: 'order', target_id: 1, is_read: 1, created_at: '2026-10-01 16:00:00' },
        { id: 4, user_id: 2, type: 'order_paid', title: 'Pembayaran Diterima', body: 'Pesanan #ORD-20261006-003 telah diverifikasi dan siap dikemas.', target_type: 'order', target_id: 3, is_read: 1, created_at: '2026-10-06 12:05:00' },
        { id: 5, user_id: 5, type: 'order_shipped', title: 'Pesanan Dikirim Kurir', body: 'Pesanan Sony Walkman #ORD-20261007-004 telah dikirim via SiCepat REG (Resi: SICEPAT-0012938192).', target_type: 'order', target_id: 4, is_read: 0, created_at: '2026-10-07 11:00:00' }
      ],
      marketplace_config: {
        commission_type: 'percentage',
        commission_value: 5.0,
        auto_complete_days: 2,
        return_window_days: 2
      }
    };

    this.saveData(initialData);
  },

  getData() {
    this.init();
    try {
      return JSON.parse(localStorage.getItem(this.STORAGE_KEY));
    } catch (e) {
      this.resetToDefault();
      return JSON.parse(localStorage.getItem(this.STORAGE_KEY));
    }
  },

  saveData(data) {
    localStorage.setItem(this.STORAGE_KEY, JSON.stringify(data));
  },

  getCurrentUser() {
    const uid = localStorage.getItem(this.SESSION_KEY);
    if (!uid) return null;
    const db = this.getData();
    const user = db.users.find(u => u.id == uid && u.status === 'active');
    if (!user) return null;
    const vendor = db.vendors.find(v => v.owner_user_id == user.id);
    return {
      ...user,
      vendor_id: vendor ? vendor.id : null,
      store_name: vendor ? vendor.store_name : null,
      store_status: vendor ? vendor.status : null,
      store_specialty: vendor ? (vendor.specialty || null) : null,
      store_city: vendor ? (vendor.city || null) : null,
      whatsapp_number: vendor ? (vendor.whatsapp_number || user.phone || null) : null
    };
  },

  setCurrentUser(userOrId) {
    if (!userOrId) {
      localStorage.removeItem(this.SESSION_KEY);
    } else {
      const id = typeof userOrId === 'object' ? userOrId.id : userOrId;
      localStorage.setItem(this.SESSION_KEY, String(id));
    }
  },

  cleanupExpiredOrders() {
    const raw = localStorage.getItem(this.STORAGE_KEY);
    if (!raw) return;
    try {
      const db = JSON.parse(raw);
      if (!db || !Array.isArray(db.orders)) return;

      const EXPIRY_HOURS = 24;
      const autoDays = (db.marketplace_config && db.marketplace_config.auto_complete_days) ? parseInt(db.marketplace_config.auto_complete_days) : 2;
      const AUTO_COMPLETE_HOURS = autoDays * 24;
      const now = new Date();
      let changed = false;

      db.orders.forEach(order => {
        // 1. Batalkan pesanan belum dibayar yang melewati batas 24 jam
        if (order.id > 6 && order.order_status === 'menunggu_pembayaran') {
          const createdAt = new Date(order.created_at);
          const hoursDiff = (now - createdAt) / (1000 * 60 * 60);

          if (hoursDiff > EXPIRY_HOURS) {
            order.order_status = 'dibatalkan';
            order.payment_status = 'kadaluarsa';

            const items = (db.order_items || []).filter(oi => oi.order_id === order.id);
            let nextSmId = (Math.max(0, ...(db.stock_movements || []).map(sm => sm.id)) || 0) + 1;
            items.forEach(it => {
              const p = (db.products || []).find(prod => prod.id == it.product_id);
              if (p) {
                p.stock_quantity += it.quantity;
                if (!db.stock_movements) db.stock_movements = [];
                db.stock_movements.push({
                  id: nextSmId++,
                  vendor_id: order.vendor_id,
                  product_id: it.product_id,
                  movement_type: 'pembatalan',
                  quantity: it.quantity,
                  reference_type: 'order',
                  reference_id: order.id,
                  reason: `Pemulihan stok pesanan #${order.order_number} kadaluarsa`,
                  created_by: order.buyer_user_id || 1,
                  created_at: new Date().toISOString()
                });
              }
            });

            changed = true;
          }
        }

        // 2. Otomatis selesaikan pesanan berstatus dikirim yang melewati batas auto_complete_days
        if (order.order_status === 'dikirim' && order.shipped_at) {
          const shippedAt = new Date(order.shipped_at);
          const hoursDiff = (now - shippedAt) / (1000 * 60 * 60);
          if (hoursDiff >= AUTO_COMPLETE_HOURS) {
            order.order_status = 'selesai';
            order.completed_at = now.toISOString();
            order.auto_completed = true;
            changed = true;
          }
        }
      });

      if (changed) {
        this.saveData(db);
      }
    } catch (e) {
      // Quiet fail if parsing fails
    }
  },

  async hashPassword(plaintext) {
    if (!plaintext) return '';
    try {
      const encoder = new TextEncoder();
      const data = encoder.encode(plaintext);
      const hashBuffer = await crypto.subtle.digest('SHA-256', data);
      const hashArray = Array.from(new Uint8Array(hashBuffer));
      return hashArray.map(b => b.toString(16).padStart(2, '0')).join('');
    } catch (e) {
      let hash = 0;
      for (let i = 0; i < plaintext.length; i++) {
        const char = plaintext.charCodeAt(i);
        hash = ((hash << 5) - hash) + char;
        hash = hash & hash;
      }
      return 'fb_' + Math.abs(hash).toString(16);
    }
  },

  // -------------------------------------------------------------
  // Router / Dispatcher to simulate backend API
  // -------------------------------------------------------------
  async handleRequest(endpoint, method = 'GET', data = null) {
    // Artificial small delay for realistic smooth UI loading (50ms)
    await new Promise(r => setTimeout(r, 40));

    const [urlPath, queryString] = endpoint.split('?');
    const params = new URLSearchParams(queryString || '');
    const action = params.get('action') || '';
    const db = this.getData();
    const currentUser = this.getCurrentUser();

    // 1. Auth API
    if (urlPath.includes('auth.php')) {
      if (action === 'login_config') {
        const img = (db.marketplace_config && db.marketplace_config.login_showcase_image) || 'mascot:rotate';
        return { success: true, login_showcase_image: img };
      }
      if (action === 'me') {
        return { success: true, user: currentUser };
      }
      if (action === 'login') {
        const rawIdentifier = (data.identifier || data.email || '').trim();
        const identifierLower = rawIdentifier.toLowerCase();
        const identifierDigits = rawIdentifier.replace(/[^\d]/g, '');
        const normalizedPhoneInput = identifierDigits.length >= 8 ? this.normalizePhone(rawIdentifier) : '';
        const pwd = data.password || '';
        const expectedRole = (data.expected_role || '').trim();

        let matchedUser = db.users.find(u => u.email && u.email.toLowerCase() === identifierLower);

        if (!matchedUser && normalizedPhoneInput) {
          matchedUser = db.users.find(u => {
            if (u.phone && this.normalizePhone(u.phone) === normalizedPhoneInput) return true;
            const v = (db.vendors || []).find(ven => ven.owner_user_id == u.id);
            return Boolean(v && v.whatsapp_number && this.normalizePhone(v.whatsapp_number) === normalizedPhoneInput);
          });
        }

        if (!matchedUser && rawIdentifier) {
          const matchedVendor = (db.vendors || []).find(v => v.store_name && v.store_name.toLowerCase() === identifierLower);
          if (matchedVendor) {
            matchedUser = db.users.find(u => u.id == matchedVendor.owner_user_id);
          }
        }

        if (!matchedUser) {
          throw new Error('Akun atau kata sandi tidak sesuai.');
        }

        const hashedPwd = await this.hashPassword(pwd);
        if (matchedUser.password !== hashedPwd && matchedUser.password !== pwd) {
          throw new Error('Akun atau kata sandi tidak sesuai.');
        }

        if (matchedUser.status === 'suspended') {
          throw new Error('Akun Anda sedang ditangguhkan.');
        }

        if (expectedRole === 'vendor' && matchedUser.role === 'buyer') {
          throw new Error('Akun ini terdaftar sebagai Pembeli. Silakan masuk melalui tab Pembeli atau daftar akun Penjual baru.');
        }
        if (expectedRole === 'buyer' && matchedUser.role === 'vendor') {
          throw new Error('Akun ini terdaftar sebagai Penjual Toko. Silakan masuk melalui tab Penjual / Toko.');
        }

        if (matchedUser.password !== hashedPwd) {
          matchedUser.password = hashedPwd;
          this.saveData(db);
        }
        this.setCurrentUser(matchedUser.id);
        return { success: true, message: 'Berhasil masuk.', user: this.getCurrentUser() };
      }

      if (action === 'register') {
        const role = data.role === 'vendor' ? 'vendor' : 'buyer';
        const name = (data.name || '').trim();
        const email = (data.email || '').trim().toLowerCase();
        const password = data.password || '';

        if (name.length < 2) {
          throw new Error('Nama lengkap minimal 2 karakter.');
        }
        if (!/^[^\s@]+@[^\s@]+\.[^\s@]+$/.test(email)) {
          throw new Error('Format alamat email tidak valid.');
        }
        if (db.users.some(u => u.email && u.email.toLowerCase() === email)) {
          throw new Error('Email sudah terdaftar. Silakan masuk atau gunakan email lain.');
        }
        if (password.length < 6) {
          throw new Error('Kata sandi minimal 6 karakter.');
        }

        if (role === 'buyer') {
          const phoneRaw = (data.phone || '').trim();
          const phoneNorm = this.normalizePhone(phoneRaw);
          if (phoneNorm.length < 9 || phoneNorm.length > 15) {
            throw new Error('Nomor HP / WhatsApp pembeli wajib valid (9 sampai 15 digit).');
          }
          const phoneExists = db.users.some(u => u.phone && this.normalizePhone(u.phone) === phoneNorm);
          if (phoneExists) {
            throw new Error('Nomor HP / WhatsApp sudah terdaftar. Silakan masuk ke akun Anda.');
          }

          const hashedPwd = await this.hashPassword(password);
          const newUserId = (Math.max(0, ...db.users.map(u => u.id)) || 0) + 1;
          const newUser = {
            id: newUserId,
            name,
            email,
            phone: phoneRaw,
            password: hashedPwd,
            role: 'buyer',
            status: 'active',
            city: (data.city || '').trim(),
            shipping_address: (data.shipping_address || '').trim(),
            created_at: new Date().toISOString()
          };
          db.users.push(newUser);

          if (!Array.isArray(db.notifications)) db.notifications = [];
          db.notifications.push({
            id: (Math.max(0, ...db.notifications.map(n => n.id)) || 0) + 1,
            user_id: newUserId,
            type: 'welcome_buyer',
            title: 'Selamat Datang di Prelovedia',
            body: `Halo ${name}, akun pembeli Anda aktif dan siap digunakan untuk berbelanja.`,
            target_type: 'catalog',
            target_id: 0,
            is_read: 0,
            created_at: new Date().toISOString()
          });

          this.saveData(db);
          this.setCurrentUser(newUserId);
          return { success: true, message: 'Akun pembeli berhasil dibuat dan langsung aktif.', user: this.getCurrentUser() };
        }

        // Role: vendor (Penjual / Toko)
        const waRaw = (data.whatsapp_number || data.phone || '').trim();
        const waNorm = this.normalizePhone(waRaw);
        const storeName = (data.store_name || '').trim();
        const specialty = (data.specialty || 'Fashion Kurasi').trim();
        const city = (data.city || '').trim();
        const description = (data.description || '').trim();
        const payType = data.payment_type === 'ewallet' ? 'ewallet' : 'bank_transfer';
        const payProvider = (data.payment_provider || '').trim();
        const payNumber = (data.payment_account_number || '').trim();
        const payHolder = (data.payment_account_name || name).trim();
        const initialCapital = parseFloat(data.initial_capital || 0) || 0;

        if (waNorm.length < 9 || waNorm.length > 15) {
          throw new Error('Nomor WhatsApp toko wajib valid (9 sampai 15 digit).');
        }
        const phoneUsed = db.users.some(u => u.phone && this.normalizePhone(u.phone) === waNorm)
          || (db.vendors || []).some(v => v.whatsapp_number && this.normalizePhone(v.whatsapp_number) === waNorm);
        if (phoneUsed) {
          throw new Error('Nomor WhatsApp ini sudah digunakan akun lain.');
        }
        if (storeName.length < 3) {
          throw new Error('Nama toko preloved minimal 3 karakter.');
        }
        if ((db.vendors || []).some(v => v.store_name && v.store_name.toLowerCase() === storeName.toLowerCase())) {
          throw new Error('Nama toko sudah digunakan. Silakan pilih nama toko lain.');
        }
        if (!city) {
          throw new Error('Kota asal pengiriman toko wajib diisi.');
        }
        if (description.length < 10) {
          throw new Error('Deskripsi kurasi toko minimal 10 karakter.');
        }
        if (!payProvider || !payNumber || !payHolder) {
          throw new Error('Lengkapi nama bank/e-wallet, nomor rekening, dan nama pemilik rekening.');
        }

        const hashedPwd = await this.hashPassword(password);
        const newUserId = (Math.max(0, ...db.users.map(u => u.id)) || 0) + 1;
        const newVid = (Math.max(0, ...(db.vendors || []).map(v => v.id)) || 0) + 1;

        const newUser = {
          id: newUserId,
          name,
          email,
          phone: waRaw,
          password: hashedPwd,
          role: 'vendor',
          status: 'active',
          vendor_id: newVid,
          store_name: storeName,
          city,
          created_at: new Date().toISOString()
        };
        db.users.push(newUser);

        db.vendors.push({
          id: newVid,
          owner_user_id: newUserId,
          store_name: storeName,
          specialty,
          city,
          description,
          whatsapp_number: waRaw,
          status: 'aktif',
          created_at: new Date().toISOString()
        });

        // 12 Akun Standar SAK EMKM
        const defaultAccounts = this.getStandardVendorAccountsTemplate();
        let nextAccId = (Math.max(0, ...(db.accounts || []).map(a => a.id)) || 0) + 1;
        let cashAccountId = null;
        let capitalAccountId = null;
        defaultAccounts.forEach(acc => {
          const accId = nextAccId++;
          if (acc[0] === '1101') cashAccountId = accId;
          if (acc[0] === '3101') capitalAccountId = accId;
          db.accounts.push({
            id: accId,
            vendor_id: newVid,
            code: acc[0],
            name: acc[1],
            account_type: acc[2],
            is_active: 1
          });
        });

        // Metode Pembayaran Utama Toko
        if (!Array.isArray(db.vendor_payment_methods)) db.vendor_payment_methods = [];
        db.vendor_payment_methods.push({
          id: (Math.max(0, ...db.vendor_payment_methods.map(m => m.id)) || 0) + 1,
          vendor_id: newVid,
          type: payType,
          display_name: payProvider,
          account_name: payHolder,
          account_number: payNumber,
          instructions: (data.payment_instructions || '').trim() || `Transfer ke ${payProvider} (${payNumber}) a.n. ${payHolder}, lalu unggah bukti pembayaran.`,
          qr_image_path: null,
          is_active: 1
        });

        // Jurnal Pembukaan Modal Kerja Awal (jika modal awal > 0)
        if (initialCapital > 0 && cashAccountId && capitalAccountId) {
          if (!Array.isArray(db.journal_entries)) db.journal_entries = [];
          if (!Array.isArray(db.journal_lines)) db.journal_lines = [];
          const newJrnId = (Math.max(0, ...db.journal_entries.map(j => j.id)) || 0) + 1;
          const todayIso = new Date().toISOString().slice(0, 10);
          const todayCompact = todayIso.replace(/-/g, '');
          db.journal_entries.push({
            id: newJrnId,
            vendor_id: newVid,
            entry_number: `JRN-${todayCompact}-001`,
            entry_date: todayIso,
            description: `Setoran modal kerja awal pembukaan toko ${storeName}`,
            source_type: 'manual',
            order_reference_number: null,
            status: 'posted',
            created_by: newUserId,
            created_at: new Date().toISOString()
          });
          let nextLineId = (Math.max(0, ...db.journal_lines.map(jl => jl.id)) || 0) + 1;
          db.journal_lines.push(
            { id: nextLineId++, journal_entry_id: newJrnId, account_id: cashAccountId, debit: initialCapital, credit: 0 },
            { id: nextLineId++, journal_entry_id: newJrnId, account_id: capitalAccountId, debit: 0, credit: initialCapital }
          );
        }

        if (!Array.isArray(db.notifications)) db.notifications = [];
        db.notifications.push({
          id: (Math.max(0, ...db.notifications.map(n => n.id)) || 0) + 1,
          user_id: newUserId,
          type: 'welcome_vendor',
          title: 'Toko Berhasil Dibuka',
          body: `Toko "${storeName}" beserta rekening pembayaran dan 12 akun pembukuan SAK EMKM siap digunakan.`,
          target_type: 'vendor',
          target_id: newVid,
          is_read: 0,
          created_at: new Date().toISOString()
        });

        this.saveData(db);
        this.setCurrentUser(newUserId);
        return { success: true, message: `Toko "${storeName}" berhasil dibuka dan siap menerima pesanan.`, user: this.getCurrentUser() };
      }

      if (action === 'update_profile') {
        if (!currentUser) throw new Error('Harap login terlebih dahulu.');
        const user = db.users.find(u => u.id === currentUser.id);
        if (!user) throw new Error('Pengguna tidak ditemukan.');
        if (data.name) user.name = data.name.trim();
        if (data.email && data.email.trim().toLowerCase() !== String(user.email || '').toLowerCase()) {
          const nextEmail = data.email.trim().toLowerCase();
          if (db.users.some(u => u.id !== user.id && String(u.email || '').toLowerCase() === nextEmail)) {
            throw new Error('Alamat email tersebut sudah digunakan oleh akun lain.');
          }
          user.email = nextEmail;
        }
        if (data.phone !== undefined) user.phone = (data.phone || '').trim();
        if (data.city !== undefined) user.city = (data.city || '').trim();
        if (data.shipping_address !== undefined) user.shipping_address = (data.shipping_address || '').trim();
        if (data.password && data.password.trim().length >= 6) {
          user.password = await this.hashPassword(data.password.trim());
        }
        if (user.role === 'vendor') {
          const v = db.vendors.find(ven => ven.owner_user_id === user.id);
          if (v) {
            if (data.store_name) v.store_name = data.store_name.trim();
            if (data.whatsapp_number) v.whatsapp_number = data.whatsapp_number.trim();
            if (data.city !== undefined) v.city = (data.city || '').trim();
            if (data.specialty !== undefined) v.specialty = (data.specialty || '').trim();
            if (data.description !== undefined) v.description = data.description.trim();
            user.store_name = v.store_name;
          }
        }
        this.saveData(db);
        return { success: true, message: 'Profil akun berhasil diperbarui.', user: this.getCurrentUser() };
      }
      if (action === 'logout') {
        this.setCurrentUser(null);
        return { success: true, message: 'Berhasil keluar.' };
      }
    }

    // 2. Products API
    if (urlPath.includes('products.php')) {
      if (action === 'list') {
        const search = (params.get('search') || '').toLowerCase();
        const category = params.get('category') || '';
        const sort = params.get('sort') || 'newest';

        let list = db.products.filter(p => {
          if (p.status !== 'aktif') return false;
          const vendor = db.vendors.find(v => v.id == p.vendor_id);
          if (!vendor || vendor.status !== 'aktif') return false;
          if (category && category !== 'Semua' && p.category !== category) return false;
          if (search) {
            const haystack = [
              p.name || '',
              p.description || '',
              p.condition_desc || '',
              p.category || '',
              vendor.store_name || ''
            ].join(' ').toLowerCase();
            if (!haystack.includes(search)) return false;
          }
          return true;
        });

        const vendorCities = {
          1: 'Kota Bandung',
          2: 'Jakarta Selatan',
          3: 'Kota Surabaya'
        };

        // Add store name & primary image & ratings & retail metrics (Shopee/Tokopedia style)
        list = list.map(p => {
          const vendor = db.vendors.find(v => v.id == p.vendor_id);
          const img = db.product_images.find(pi => pi.product_id == p.id && pi.is_primary) ||
                      db.product_images.find(pi => pi.product_id == p.id) ||
                      { image_path: 'assets/images/denim-jacket.svg' };
          const pReviews = db.reviews.filter(r => r.product_id == p.id && r.moderation_status === 'disetujui');
          const avgRating = pReviews.length ? (pReviews.reduce((sum, r) => sum + r.rating, 0) / pReviews.length) : 0;

          // Curated promotional discounts on selected highlight items (not every item)
          const curatedPromoRates = { 1: 0.25, 4: 0.20, 6: 0.25, 8: 0.18, 11: 0.22, 14: 0.20 };
          const promoRate = curatedPromoRates[p.id] || 0;
          const origPrice = p.original_price || (promoRate > 0 ? Math.round((p.price / (1 - promoRate)) / 5000) * 5000 : null);
          const discountPct = origPrice && origPrice > p.price ? Math.round(((origPrice - p.price) / origPrice) * 100) : 0;
          const completedOrderIds = new Set((db.orders || []).filter(o => o.order_status === 'selesai').map(o => o.id));
          const soldCount = (db.order_items || [])
            .filter(oi => oi.product_id == p.id && completedOrderIds.has(oi.order_id))
            .reduce((sum, oi) => sum + (parseInt(oi.quantity, 10) || 0), 0);

          return {
            ...p,
            store_name: vendor ? vendor.store_name : 'Toko',
            store_city: vendorCities[p.vendor_id] || 'Indonesia',
            whatsapp_number: vendor ? vendor.whatsapp_number : '',
            primary_image: img.image_path,
            avg_rating: avgRating,
            review_count: pReviews.length,
            original_price: origPrice,
            discount_percent: discountPct,
            sold_count: soldCount
          };
        });

        if (sort === 'price_asc') list.sort((a, b) => a.price - b.price);
        else if (sort === 'price_desc') list.sort((a, b) => b.price - a.price);
        else if (sort === 'name_asc') list.sort((a, b) => a.name.localeCompare(b.name));
        else if (sort === 'sold_desc') list.sort((a, b) => (b.sold_count || 0) - (a.sold_count || 0));
        else if (sort === 'rating_desc') list.sort((a, b) => (b.avg_rating || 0) - (a.avg_rating || 0));
        else list.sort((a, b) => b.id - a.id);

        const categories = [...new Set(db.products.map(p => p.category))];
        return { success: true, products: list, categories };
      }

      if (action === 'vendor_list') {
        if (!currentUser || currentUser.role !== 'vendor') throw new Error('Akses ditolak.');
        const vid = currentUser.vendor_id;
        const list = db.products.filter(p => p.vendor_id == vid).map(p => {
          const img = db.product_images.find(pi => pi.product_id == p.id && pi.is_primary) ||
                      db.product_images.find(pi => pi.product_id == p.id) ||
                      { image_path: 'assets/images/denim-jacket.svg' };
          return {
            ...p,
            primary_image: img.image_path
          };
        }).sort((a, b) => b.id - a.id);
        return { success: true, products: list };
      }

      if (action === 'detail') {
        const pid = parseInt(params.get('id') || 0);
        const prod = db.products.find(p => p.id == pid);
        if (!prod) throw new Error('Produk tidak ditemukan.');
        const vendor = db.vendors.find(v => v.id == prod.vendor_id);
        const images = db.product_images.filter(pi => pi.product_id == pid);
        const reviews = db.reviews.filter(r => r.product_id == pid && r.moderation_status === 'disetujui').map(r => {
          const b = db.users.find(u => u.id == r.buyer_user_id);
          return { ...r, buyer_name: b ? b.name : 'Pembeli' };
        });

        const isFav = currentUser ? db.favorites.some(f => f.buyer_user_id == currentUser.id && f.product_id == pid) : false;

        const vendorCities = { 1: 'Kota Bandung', 2: 'Jakarta Selatan', 3: 'Kota Surabaya' };
        const curatedPromoRates = { 1: 0.25, 4: 0.20, 6: 0.25, 8: 0.18, 11: 0.22, 14: 0.20 };
        const promoRate = curatedPromoRates[prod.id] || 0;
        const origPrice = prod.original_price || (promoRate > 0 ? Math.round((prod.price / (1 - promoRate)) / 5000) * 5000 : null);
        const discountPct = origPrice && origPrice > prod.price ? Math.round(((origPrice - prod.price) / origPrice) * 100) : 0;
        const completedOrderIds = new Set((db.orders || []).filter(o => o.order_status === 'selesai').map(o => o.id));
        const soldCount = (db.order_items || [])
          .filter(oi => oi.product_id == pid && completedOrderIds.has(oi.order_id))
          .reduce((sum, oi) => sum + (parseInt(oi.quantity, 10) || 0), 0);
        const avgRating = reviews.length ? (reviews.reduce((sum, r) => sum + r.rating, 0) / reviews.length) : 0;

        return {
          success: true,
          product: {
            ...prod,
            store_name: vendor ? vendor.store_name : 'Toko',
            store_city: vendorCities[prod.vendor_id] || 'Indonesia',
            store_description: vendor ? vendor.description : '',
            whatsapp_number: vendor ? vendor.whatsapp_number : '',
            images: images.length ? images : [{ id: 0, image_path: 'assets/images/denim-jacket.svg', is_primary: 1 }],
            reviews,
            is_favorite: isFav,
            original_price: origPrice,
            discount_percent: discountPct,
            sold_count: soldCount,
            avg_rating: avgRating
          }
        };
      }

      if (action === 'save') {
        if (!currentUser || currentUser.role !== 'vendor') throw new Error('Hanya penjual yang dapat menyimpan produk.');
        const vid = currentUser.vendor_id;
        let pid = parseInt(data.id || 0);

        if (pid > 0) {
          const idx = db.products.findIndex(p => p.id == pid && p.vendor_id == vid);
          if (idx === -1) throw new Error('Produk tidak ditemukan.');
          const oldStock = db.products[idx].stock_quantity;
          db.products[idx] = {
            ...db.products[idx],
            name: data.name,
            category: data.category,
            condition_desc: data.condition_desc,
            price: parseFloat(data.price),
            stock_quantity: parseInt(data.stock_quantity),
            low_stock_alert: Boolean(data.low_stock_alert),
            status: data.status,
            description: data.description,
            has_variants: !!data.has_variants,
            variant_name: data.variant_name || '',
            variants: Array.isArray(data.variants) ? data.variants : []
          };
          if (data.stock_quantity !== oldStock) {
            db.stock_movements.push({
              id: (Math.max(0, ...db.stock_movements.map(s => s.id)) || 0) + 1,
              vendor_id: vid,
              product_id: pid,
              movement_type: 'penyesuaian',
              quantity: parseInt(data.stock_quantity) - oldStock,
              reference_type: 'product_form',
              reference_id: null,
              reason: 'Penyesuaian stok form produk',
              created_by: currentUser.id,
              created_at: new Date().toISOString()
            });
          }
        } else {
          pid = (Math.max(0, ...db.products.map(p => p.id)) || 0) + 1;
          db.products.push({
            id: pid,
            vendor_id: vid,
            name: data.name,
            category: data.category,
            condition_desc: data.condition_desc,
            price: parseFloat(data.price),
            stock_quantity: parseInt(data.stock_quantity),
            low_stock_alert: Boolean(data.low_stock_alert),
            status: data.status,
            description: data.description,
            has_variants: !!data.has_variants,
            variant_name: data.variant_name || '',
            variants: Array.isArray(data.variants) ? data.variants : [],
            created_at: new Date().toISOString()
          });

          if (parseInt(data.stock_quantity) > 0) {
            db.stock_movements.push({
              id: (Math.max(0, ...db.stock_movements.map(s => s.id)) || 0) + 1,
              vendor_id: vid,
              product_id: pid,
              movement_type: 'stok_awal',
              quantity: parseInt(data.stock_quantity),
              reference_type: 'initial_stock',
              reference_id: null,
              reason: 'Pemasukan stok awal produk baru',
              created_by: currentUser.id,
              created_at: new Date().toISOString()
            });
          }
        }

        // Save images
        if (data.images && Array.isArray(data.images)) {
          db.product_images = db.product_images.filter(pi => pi.product_id != pid);
          let imgId = (Math.max(0, ...db.product_images.map(pi => pi.id)) || 0) + 1;
          data.images.forEach((img, idx) => {
            const path = typeof img === 'string' ? img : (img.path || '');
            const isPrim = typeof img === 'object' ? (img.is_primary ? 1 : 0) : (idx === 0 ? 1 : 0);
            if (path) {
              db.product_images.push({
                id: imgId++,
                product_id: pid,
                image_path: path,
                sort_order: idx + 1,
                is_primary: isPrim
              });
            }
          });
        }

        this.saveData(db);
        return { success: true, message: 'Produk berhasil disimpan.', product_id: pid };
      }

      if (action === 'archive') {
        if (!currentUser || currentUser.role !== 'vendor') {
          throw new Error('Hanya penjual yang dapat mengarsipkan produk.');
        }
        const pid = parseInt(data.id);
        const p = db.products.find(prod => prod.id == pid);
        if (!p) throw new Error('Produk tidak ditemukan.');

        if (p.vendor_id !== currentUser.vendor_id) {
          throw new Error('Anda tidak memiliki hak untuk mengarsipkan produk ini.');
        }

        p.status = 'diarsipkan';
        this.saveData(db);
        return { success: true, message: 'Produk berhasil diarsipkan.' };
      }

      if (action === 'upload_cropped_image') {
        // Return base64 data directly as image path for pure HTML/JS local storage!
        return { success: true, image_path: data.image_data };
      }
    }

    // 3. Orders API
    if (urlPath.includes('orders.php')) {
      if (action === 'create') {
        if (!currentUser) throw new Error('Silakan masuk terlebih dahulu untuk checkout.');
        if (currentUser.role === 'admin' || currentUser.role === 'vendor') {
          throw new Error('Akun Penjual/Admin tidak diizinkan melakukan pemesanan pembelian.');
        }
        const rawItems = data.items || [];
        if (!rawItems.length) throw new Error('Keranjang belanja kosong.');

        // Konsolidasikan item dengan product_id dan selected_variant yang sama
        const consolidatedMap = new Map();
        rawItems.forEach(it => {
          const pid = parseInt(it.product_id);
          const vName = it.selected_variant || '';
          const key = `${pid}_${vName}`;
          const qty = parseInt(it.quantity) || 1;
          const uPrice = it.unit_price ? parseFloat(it.unit_price) : null;
          if (consolidatedMap.has(key)) {
            consolidatedMap.get(key).quantity += qty;
          } else {
            consolidatedMap.set(key, { 
              product_id: pid, 
              quantity: qty, 
              selected_variant: vName,
              selected_variant_id: it.selected_variant_id || null,
              unit_price: uPrice 
            });
          }
        });
        const items = Array.from(consolidatedMap.values());

        const commRate = db.marketplace_config.commission_value || 5.0;
        let vendorId = null;
        let subtotal = 0;
        const verifiedItems = [];

        items.forEach(it => {
          const prod = db.products.find(p => p.id == it.product_id);
          if (!prod || prod.status !== 'aktif') throw new Error('Produk tidak tersedia.');
          if (vendorId === null) vendorId = prod.vendor_id;
          else if (vendorId !== prod.vendor_id) throw new Error('Pesanan hanya boleh dari satu toko yang sama.');

          // Compute unit price including variant differential if any
          let unitPrice = prod.price;
          if (it.selected_variant && prod.has_variants && Array.isArray(prod.variants)) {
            const vObj = prod.variants.find(v => v.name === it.selected_variant || v.id == it.selected_variant_id);
            if (vObj) {
              unitPrice = (vObj.price !== undefined ? parseFloat(vObj.price) : (prod.price + (parseFloat(vObj.price_diff) || 0)));
              if (vObj.stock < it.quantity) {
                throw new Error(`Stok varian "${it.selected_variant}" tersisa ${vObj.stock}.`);
              }
            }
          } else if (it.unit_price && !isNaN(it.unit_price)) {
            unitPrice = it.unit_price;
          }

          if (prod.stock_quantity < it.quantity) throw new Error(`Stok "${prod.name}" tersisa ${prod.stock_quantity}.`);

          const lineTotal = unitPrice * it.quantity;
          subtotal += lineTotal;
          verifiedItems.push({
            product: prod,
            unit_price: unitPrice,
            selected_variant: it.selected_variant || '',
            selected_variant_id: it.selected_variant_id || null,
            quantity: it.quantity,
            line_total: lineTotal
          });
        });

        const commAmount = Math.round(subtotal * (commRate / 100));
        const newOrderId = (Math.max(0, ...db.orders.map(o => o.id)) || 0) + 1;
        const orderNumber = 'ORD-' + new Date().toISOString().slice(0, 10).replace(/-/g, '') + '-' + String(newOrderId).padStart(3, '0');

        const newOrder = {
          id: newOrderId,
          order_number: orderNumber,
          buyer_user_id: currentUser.id,
          vendor_id: vendorId,
          recipient_name: data.recipient_name,
          recipient_phone: data.recipient_phone,
          shipping_address: data.shipping_address,
          shipping_notes: data.shipping_notes,
          subtotal: subtotal,
          commission_rate_snapshot: commRate,
          commission_amount: commAmount,
          total: subtotal,
          order_status: 'menunggu_pembayaran',
          payment_status: 'belum_dibayar',
          courier_name: null,
          tracking_number: null,
          created_at: new Date().toISOString()
        };

        db.orders.push(newOrder);

        // Deduct stock & record movement
        let nextItemId = (Math.max(0, ...db.order_items.map(oi => oi.id)) || 0) + 1;
        let nextSmId = (Math.max(0, ...db.stock_movements.map(sm => sm.id)) || 0) + 1;

        verifiedItems.forEach(vi => {
          db.order_items.push({
            id: nextItemId++,
            order_id: newOrderId,
            product_id: vi.product.id,
            product_name_snapshot: vi.product.name,
            unit_price_snapshot: vi.unit_price,
            variant_name_snapshot: vi.selected_variant || null,
            quantity: vi.quantity,
            line_total: vi.line_total
          });

          // Stock reduction on main product & variant
          vi.product.stock_quantity -= vi.quantity;
          if (vi.selected_variant && vi.product.has_variants && Array.isArray(vi.product.variants)) {
            const vObj = vi.product.variants.find(v => v.name === vi.selected_variant || v.id == vi.selected_variant_id);
            if (vObj && vObj.stock >= vi.quantity) {
              vObj.stock -= vi.quantity;
            }
          }

          db.stock_movements.push({
            id: nextSmId++,
            vendor_id: vendorId,
            product_id: vi.product.id,
            movement_type: 'penjualan',
            quantity: -vi.quantity,
            reference_type: 'order',
            reference_id: newOrderId,
            reason: `Penjualan pesanan #${orderNumber}${vi.selected_variant ? ` (${vi.selected_variant})` : ''}`,
            created_by: currentUser.id,
            created_at: new Date().toISOString()
          });
        });

        // Notify vendor
        const vendor = db.vendors.find(v => v.id == vendorId);
        if (vendor) {
          db.notifications.push({
            id: (Math.max(0, ...db.notifications.map(n => n.id)) || 0) + 1,
            user_id: vendor.owner_user_id,
            type: 'order_new',
            title: 'Pesanan Baru Dibuat',
            body: `Pesanan #${orderNumber} dibuat oleh ${data.recipient_name}.`,
            target_type: 'order',
            target_id: newOrderId,
            is_read: 0,
            created_at: new Date().toISOString()
          });
        }

        this.saveData(db);
        return {
          success: true,
          message: 'Pesanan berhasil dibuat. Silakan transfer sesuai instruksi.',
          order_id: newOrderId,
          order_number: orderNumber
        };
      }

      if (action === 'list') {
        if (!currentUser) throw new Error('Silakan masuk terlebih dahulu.');

        // Auto-complete check: Pesanan dikirim yang melewati 48 jam otomatis selesai
        const nowMs = Date.now();
        const FORTY_EIGHT_HOURS_MS = 48 * 60 * 60 * 1000;
        let dbChanged = false;
        db.orders.forEach(o => {
          if (o.order_status === 'dikirim' && o.shipped_at) {
            const shipTime = new Date(o.shipped_at).getTime();
            if (!isNaN(shipTime) && (nowMs - shipTime) >= FORTY_EIGHT_HOURS_MS) {
              o.order_status = 'selesai';
              o.completed_at = o.completed_at || new Date().toISOString();
              o.auto_completed = true;
              dbChanged = true;
            }
          }
        });
        if (dbChanged) this.saveData(db);

        let list = [...db.orders];
        if (currentUser.role === 'buyer') {
          list = list.filter(o => o.buyer_user_id == currentUser.id);
        } else if (currentUser.role === 'vendor') {
          list = list.filter(o => o.vendor_id == currentUser.vendor_id);
        }

        list = list.map(o => {
          const vendor = db.vendors.find(v => v.id == o.vendor_id);
          const buyer = db.users.find(u => u.id == o.buyer_user_id);
          const items = db.order_items.filter(oi => oi.order_id == o.id);
          const totalQty = items.reduce((sum, oi) => sum + (parseInt(oi.quantity) || 1), 0);
          return {
            ...o,
            store_name: vendor ? vendor.store_name : 'Toko',
            buyer_name: buyer ? buyer.name : 'Pembeli',
            item_count: totalQty,
            total_quantity: totalQty,
            distinct_item_count: items.length,
            first_item_name: items[0] ? items[0].product_name_snapshot : 'Barang',
            items: items.map(oi => ({
              product_id: oi.product_id,
              product_name: oi.product_name_snapshot,
              quantity: oi.quantity,
              unit_price: oi.unit_price_snapshot,
              line_total: oi.line_total
            }))
          };
        }).sort((a, b) => b.id - a.id);

        return { success: true, orders: list };
      }

      if (action === 'detail') {
        const oid = parseInt(params.get('id') || 0);
        const order = db.orders.find(o => o.id == oid);
        if (!order) throw new Error('Pesanan tidak ditemukan.');

        // Auto-complete check per pesanan
        if (order.order_status === 'dikirim' && order.shipped_at) {
          const shipTime = new Date(order.shipped_at).getTime();
          if (!isNaN(shipTime) && (Date.now() - shipTime) >= (48 * 60 * 60 * 1000)) {
            order.order_status = 'selesai';
            order.completed_at = order.completed_at || new Date().toISOString();
            order.auto_completed = true;
            this.saveData(db);
          }
        }

        const vendor = db.vendors.find(v => v.id == order.vendor_id);
        const buyer = db.users.find(u => u.id == order.buyer_user_id);
        const items = db.order_items.filter(oi => oi.order_id == oid).map(oi => {
          const img = db.product_images.find(pi => pi.product_id == oi.product_id) || { image_path: 'assets/images/denim-jacket.svg' };
          return { ...oi, image_path: img.image_path };
        });
        const payments = db.payment_submissions.filter(p => p.order_id == oid).sort((a, b) => b.id - a.id);
        const pMethods = db.vendor_payment_methods.filter(pm => pm.vendor_id == order.vendor_id && pm.is_active);

        return {
          success: true,
          order: {
            ...order,
            store_name: vendor ? vendor.store_name : 'Toko',
            whatsapp_number: vendor ? vendor.whatsapp_number : '',
            buyer_name: buyer ? buyer.name : 'Pembeli',
            buyer_email: buyer ? buyer.email : '',
            items,
            payment_submissions: payments,
            vendor_payment_methods: pMethods,
            net_vendor_amount: order.subtotal - order.commission_amount
          }
        };
      }

      // Tandai Lunas Langsung oleh Penjual
      if (action === 'mark_paid') {
        if (!currentUser) throw new Error('Silakan masuk terlebih dahulu.');
        const oid = parseInt(data.id);
        const order = db.orders.find(o => o.id == oid);
        if (!order) throw new Error('Pesanan tidak ditemukan.');

        if (currentUser.role !== 'vendor' || order.vendor_id !== currentUser.vendor_id) {
          if (currentUser.role !== 'admin') {
            throw new Error('Hanya penjual pemilik toko yang dapat menandai pesanan lunas.');
          }
        }

        order.payment_status = 'diterima';
        order.order_status = 'diproses';
        order.paid_at = new Date().toISOString();

        // Tambahkan record payment_submissions otomatis untuk bukti audit
        const newSubId = (Math.max(0, ...db.payment_submissions.map(ps => ps.id)) || 0) + 1;
        db.payment_submissions.push({
          id: newSubId,
          order_id: oid,
          method_snapshot: 'Verifikasi Langsung Penjual (Lunas)',
          proof_path: 'assets/images/proof-sample.svg',
          notes: data.note || 'Pembayaran diverifikasi lunas secara langsung oleh toko.',
          status: 'diterima',
          reviewed_by: currentUser.id,
          reviewed_at: new Date().toISOString(),
          review_note: 'Dikonfirmasi lunas oleh penjual.',
          created_at: new Date().toISOString()
        });

        this.saveData(db);
        return { success: true, message: `Pesanan #${order.order_number} berhasil ditandai Lunas dan siap diproses.` };
      }

      // Simulasi Auto-Complete Sesuai Batas Hari Konfigurasi
      if (action === 'simulate_auto_complete') {
        if (!currentUser) throw new Error('Silakan masuk terlebih dahulu.');
        const oid = parseInt(data.id || data.order_id);
        const order = db.orders.find(o => o.id == oid);
        if (!order) throw new Error('Pesanan tidak ditemukan.');

        if (currentUser.role === 'vendor' && order.vendor_id !== currentUser.vendor_id && currentUser.role !== 'admin') {
          throw new Error('Pesanan ini bukan milik toko Anda.');
        }

        const autoDays = (db.marketplace_config && db.marketplace_config.auto_complete_days) ? parseInt(db.marketplace_config.auto_complete_days) : 2;
        const pastHours = (autoDays * 24) + 1;
        const pastDate = new Date(Date.now() - (pastHours * 60 * 60 * 1000)).toISOString();
        order.shipped_at = pastDate;
        order.order_status = 'selesai';
        order.completed_at = new Date().toISOString();
        order.auto_completed = true;

        this.saveData(db);
        return {
          success: true,
          message: `Simulasi berhasil! Pesanan #${order.order_number} telah melewati batas ${autoDays} hari (${pastHours} jam) dan otomatis selesai.`
        };
      }

      // Pengajuan Retur oleh Pembeli
      if (action === 'request_return') {
        if (!currentUser || currentUser.role !== 'buyer') {
          throw new Error('Hanya pembeli yang dapat mengajukan retur.');
        }
        const oid = parseInt(data.id || data.order_id);
        const order = db.orders.find(o => o.id == oid);
        if (!order) throw new Error('Pesanan tidak ditemukan.');
        if (order.buyer_user_id !== currentUser.id) {
          throw new Error('Anda tidak memiliki akses ke pesanan ini.');
        }

        const returnDays = (db.marketplace_config && db.marketplace_config.return_window_days) ? parseInt(db.marketplace_config.return_window_days) : 2;
        const RETURN_WINDOW_MS = returnDays * 24 * 60 * 60 * 1000;

        if (order.order_status !== 'dikirim' && order.order_status !== 'selesai') {
          throw new Error(`Pengajuan retur hanya dapat dilakukan saat barang dikirim atau dalam masa garansi ${returnDays} hari setelah selesai.`);
        }

        if (order.order_status === 'selesai' && order.completed_at) {
          const compTime = new Date(order.completed_at).getTime();
          if (!isNaN(compTime) && (Date.now() - compTime) > RETURN_WINDOW_MS) {
            throw new Error(`Batas waktu pengajuan retur telah kadaluarsa (maksimal ${returnDays} hari setelah pesanan selesai).`);
          }
        }

        order.previous_status = order.order_status;
        order.order_status = 'mengajukan_retur';
        order.return_request = {
          requested_at: new Date().toISOString(),
          reason: data.reason || 'Barang rusak / tidak sesuai',
          notes: data.notes || '',
          status: 'menunggu_persetujuan',
          reviewed_at: null,
          review_notes: null
        };

        this.saveData(db);
        return {
          success: true,
          message: 'Pengajuan retur berhasil dikirim. Menunggu persetujuan dari penjual toko.'
        };
      }

      // Review / Tanggapan Retur oleh Penjual (Setujui / Tolak)
      if (action === 'review_return') {
        if (!currentUser || currentUser.role !== 'vendor') {
          if (currentUser.role !== 'admin') {
            throw new Error('Hanya penjual toko yang dapat menyetujui atau menolak retur.');
          }
        }
        const oid = parseInt(data.id || data.order_id);
        const order = db.orders.find(o => o.id == oid);
        if (!order) throw new Error('Pesanan tidak ditemukan.');
        if (currentUser.role === 'vendor' && order.vendor_id !== currentUser.vendor_id) {
          throw new Error('Pesanan ini bukan milik toko Anda.');
        }
        if (order.order_status !== 'mengajukan_retur' && order.order_status !== 'retur_diajukan') {
          throw new Error('Pesanan ini tidak sedang dalam status pengajuan retur.');
        }

        const decision = (data.decision || '').toLowerCase(); // 'disetujui' / 'setuju' atau 'ditolak'
        order.return_request = order.return_request || {};
        order.return_request.reviewed_at = new Date().toISOString();
        order.return_request.review_notes = data.notes || '';

        if (decision === 'disetujui' || decision === 'setuju') {
          order.order_status = 'retur';
          order.return_request.status = 'disetujui';

          // Pulihkan stok barang ke inventaris toko
          const oItems = db.order_items.filter(oi => oi.order_id == oid);
          let nextSmId = (Math.max(0, ...db.stock_movements.map(sm => sm.id)) || 0) + 1;
          oItems.forEach(it => {
            const p = db.products.find(prod => prod.id == it.product_id);
            if (p) {
              p.stock_quantity += it.quantity;
              db.stock_movements.push({
                id: nextSmId++,
                vendor_id: order.vendor_id,
                product_id: it.product_id,
                movement_type: 'retur',
                quantity: it.quantity,
                reference_type: 'order',
                reference_id: oid,
                reason: `Pengembalian stok pesanan #${order.order_number} (Retur disetujui)`,
                created_by: currentUser.id,
                created_at: new Date().toISOString()
              });
            }
          });

          this.saveData(db);
          return { success: true, message: `Retur pesanan #${order.order_number} disetujui. Stok barang otomatis dipulihkan ke toko.` };
        } else {
          // Ditolak: kembalikan ke status sebelumnya (selesai atau dikirim)
          order.order_status = order.previous_status || 'selesai';
          order.return_request.status = 'ditolak';

          this.saveData(db);
          return { success: true, message: `Pengajuan retur ditolak. Status pesanan dikembalikan ke ${order.order_status}.` };
        }
      }

      if (action === 'update_status') {
        if (!currentUser) throw new Error('Silakan masuk terlebih dahulu.');
        const oid = parseInt(data.id || data.order_id);
        const order = db.orders.find(o => o.id == oid);
        if (!order) throw new Error('Pesanan tidak ditemukan.');
        const newStatus = data.order_status || data.status;

        if (currentUser.role === 'buyer') {
          if (order.buyer_user_id !== currentUser.id) {
            throw new Error('Anda tidak memiliki akses ke pesanan ini.');
          }
          if (newStatus === 'selesai') {
            if (order.order_status !== 'dikirim') {
              throw new Error('Pesanan hanya bisa dikonfirmasi selesai setelah berstatus dikirim.');
            }
            order.completed_at = new Date().toISOString();
          } else if (newStatus === 'dibatalkan') {
            if (order.order_status !== 'menunggu_pembayaran' && order.order_status !== 'menunggu_konfirmasi') {
              throw new Error('Pesanan yang sudah diproses atau dikirim tidak dapat dibatalkan.');
            }
          } else {
            throw new Error('Aksi status ini tidak diizinkan untuk pembeli.');
          }
        } else if (currentUser.role === 'vendor') {
          if (order.vendor_id !== currentUser.vendor_id) {
            throw new Error('Pesanan ini bukan milik toko Anda.');
          }
          const allowedStatuses = ['dikirim', 'dibatalkan'];
          if (!allowedStatuses.includes(newStatus)) {
            throw new Error('Status tidak diizinkan untuk penjual secara langsung.');
          }
          if (newStatus === 'dikirim') {
            order.shipped_at = new Date().toISOString();
          }
        } else if (currentUser.role !== 'admin') {
          throw new Error('Akses ditolak.');
        }

        order.order_status = newStatus;
        if (data.courier_name) order.courier_name = data.courier_name;
        if (data.tracking_number) order.tracking_number = data.tracking_number;

        if (newStatus === 'dibatalkan') {
          order.payment_status = 'dibatalkan';
          order.cancellation_reason = data.reason || 'Dibatalkan oleh ' + (currentUser.role === 'buyer' ? 'Pembeli' : 'Penjual');

          // Restore stock
          const oItems = db.order_items.filter(oi => oi.order_id == oid);
          let nextSmId = (Math.max(0, ...db.stock_movements.map(sm => sm.id)) || 0) + 1;
          oItems.forEach(it => {
            const p = db.products.find(prod => prod.id == it.product_id);
            if (p) {
              p.stock_quantity += it.quantity;
              db.stock_movements.push({
                id: nextSmId++,
                vendor_id: order.vendor_id,
                product_id: it.product_id,
                movement_type: 'pembatalan',
                quantity: it.quantity,
                reference_type: 'order',
                reference_id: oid,
                reason: `Pemulihan stok pesanan #${order.order_number} dibatalkan`,
                created_by: currentUser.id,
                created_at: new Date().toISOString()
              });
            }
          });
        }

        this.saveData(db);
        return { success: true, message: `Status pesanan berhasil diubah menjadi ${newStatus}.` };
      }
    }

    // 4. Payments API
    if (urlPath.includes('payments.php')) {
      if (action === 'submit_proof') {
        if (!currentUser) throw new Error('Silakan masuk terlebih dahulu.');
        const oid = parseInt(data.order_id);
        const order = db.orders.find(o => o.id == oid);
        if (!order) throw new Error('Pesanan tidak ditemukan.');

        if (order.buyer_user_id !== currentUser.id) {
          throw new Error('Anda tidak memiliki akses untuk mengunggah bukti bayar pesanan ini.');
        }

        if (order.order_status !== 'menunggu_pembayaran' && order.payment_status !== 'ditolak') {
          throw new Error('Bukti pembayaran tidak dapat diunggah pada status pesanan saat ini.');
        }

        const proofPath = data.proof_path || 'assets/images/proof-sample.svg';
        const newSubId = (Math.max(0, ...db.payment_submissions.map(ps => ps.id)) || 0) + 1;
        db.payment_submissions.push({
          id: newSubId,
          order_id: oid,
          method_snapshot: data.method_snapshot || 'Transfer Bank / QRIS',
          proof_path: proofPath,
          notes: data.notes || '',
          status: 'menunggu_verifikasi',
          reviewed_by: null,
          reviewed_at: null,
          review_note: null,
          created_at: new Date().toISOString()
        });

        order.order_status = 'menunggu_konfirmasi';
        order.payment_status = 'menunggu_verifikasi';

        this.saveData(db);
        return { success: true, message: 'Bukti pembayaran berhasil diunggah. Menunggu verifikasi toko.' };
      }

      if (action === 'review_payment') {
        if (!currentUser || currentUser.role !== 'vendor') {
          throw new Error('Hanya penjual yang dapat memverifikasi pembayaran.');
        }
        const oid = parseInt(data.order_id);
        const order = db.orders.find(o => o.id == oid);
        if (!order) throw new Error('Pesanan tidak ditemukan.');

        if (order.vendor_id !== currentUser.vendor_id) {
          throw new Error('Pesanan ini bukan milik toko Anda.');
        }

        const sub = db.payment_submissions.filter(p => p.order_id == oid).sort((a, b) => b.id - a.id)[0];
        if (sub) {
          sub.status = data.decision;
          sub.reviewed_by = currentUser.id;
          sub.reviewed_at = new Date().toISOString();
          sub.review_note = data.note || '';
        }

        if (data.decision === 'diterima') {
          order.payment_status = 'diterima';
          order.order_status = 'diproses';
        } else {
          order.payment_status = 'ditolak';
          order.order_status = 'menunggu_pembayaran';
        }

        this.saveData(db);
        return { success: true, message: data.decision === 'diterima' ? 'Pembayaran diterima dan pesanan diproses.' : 'Bukti pembayaran ditolak.' };
      }
    }

    // 5. Inventory API
    if (urlPath.includes('inventory.php')) {
      if (action === 'stocks') {
        const vid = currentUser.vendor_id;
        const stocks = db.products.filter(p => p.vendor_id == vid).map(p => {
          const img = db.product_images.find(pi => pi.product_id == p.id) || { image_path: 'assets/images/denim-jacket.svg' };
          const soldMovements = db.stock_movements.filter(sm => sm.product_id == p.id && sm.movement_type === 'penjualan');
          const totalSold = soldMovements.reduce((sum, sm) => sum + Math.abs(sm.quantity), 0);
          return {
            ...p,
            image_path: img.image_path,
            total_sold: totalSold
          };
        });
        return { success: true, stocks };
      }

      if (action === 'movements') {
        const vid = currentUser.vendor_id;
        const moves = db.stock_movements.filter(sm => sm.vendor_id == vid).map(sm => {
          const p = db.products.find(prod => prod.id == sm.product_id);
          return {
            ...sm,
            product_name: p ? p.name : 'Produk'
          };
        }).sort((a, b) => b.id - a.id);
        return { success: true, movements: moves };
      }

      if (action === 'adjust_stock') {
        const vid = currentUser.vendor_id;
        const pid = parseInt(data.product_id);
        const qty = parseInt(data.quantity);
        const p = db.products.find(prod => prod.id == pid && prod.vendor_id == vid);
        if (!p) throw new Error('Produk tidak ditemukan.');

        // Validasi stok tidak boleh negatif (A6)
        if (p.stock_quantity + qty < 0) {
          throw new Error(`Penyesuaian ditolak: stok saat ini ${p.stock_quantity} unit, pengurangan ${Math.abs(qty)} unit akan menghasilkan stok negatif.`);
        }

        p.stock_quantity += qty;
        db.stock_movements.push({
          id: (Math.max(0, ...db.stock_movements.map(s => s.id)) || 0) + 1,
          vendor_id: vid,
          product_id: pid,
          movement_type: 'penyesuaian',
          quantity: qty,
          reference_type: 'manual_adjustment',
          reference_id: null,
          reason: data.reason || 'Penyesuaian stok manual',
          created_by: currentUser.id,
          created_at: new Date().toISOString()
        });

        this.saveData(db);
        return { success: true, message: `Stok produk "${p.name}" berhasil diubah menjadi ${p.stock_quantity}.`, new_stock: p.stock_quantity };
      }
    }

    // 6. Accounting ME API (Strict Privacy: Vendor Only)
    if (urlPath.includes('accounting.php')) {
      if (!currentUser || currentUser.role !== 'vendor') {
        throw new Error('Akses diblokir: Hanya penjual toko yang dapat mengakses pembukuan akuntansi ME.');
      }
      const vid = currentUser.vendor_id;

      if (action === 'accounts') {
        const accs = db.accounts.filter(a => a.vendor_id == vid).map(a => {
          const txCount = db.journal_lines.filter(jl => jl.account_id == a.id).length;
          return { ...a, transaction_count: txCount };
        }).sort((a, b) => a.code.localeCompare(b.code));
        return { success: true, accounts: accs };
      }

      if (action === 'save_account') {
        const newCode = (data.code || '').trim();
        if (db.accounts.some(a => a.vendor_id == vid && a.code === newCode)) {
          throw new Error(`Kode akun "${newCode}" sudah digunakan.`);
        }
        const newAccId = (Math.max(0, ...db.accounts.map(a => a.id)) || 0) + 1;
        db.accounts.push({
          id: newAccId,
          vendor_id: vid,
          code: newCode,
          name: data.name,
          account_type: data.account_type,
          is_active: 1
        });
        this.saveData(db);
        return { success: true, message: `Akun baru "${data.name}" berhasil ditambahkan.` };
      }

      if (action === 'toggle_account_status') {
        const aid = parseInt(data.id);
        const acc = db.accounts.find(a => a.id == aid && a.vendor_id == vid);
        if (acc) acc.is_active = acc.is_active ? 0 : 1;
        this.saveData(db);
        return { success: true, message: 'Status akun berhasil diperbarui.' };
      }

      if (action === 'journal_entries') {
        const entries = db.journal_entries.filter(j => j.vendor_id == vid).map(j => {
          const lines = db.journal_lines.filter(jl => jl.journal_entry_id == j.id).map(jl => {
            const acc = db.accounts.find(a => a.id == jl.account_id);
            return {
              ...jl,
              code: acc ? acc.code : '',
              account_name: acc ? acc.name : '',
              account_type: acc ? acc.account_type : ''
            };
          });
          const totalAmt = lines.reduce((sum, l) => sum + parseFloat(l.debit || 0), 0);
          return {
            ...j,
            total_amount: totalAmt,
            lines: lines
          };
        }).sort((a, b) => b.id - a.id);

        return { success: true, entries };
      }

      if (action === 'create_journal_entry') {
        const lines = data.lines || [];
        if (lines.length < 2) throw new Error('Jurnal minimal memiliki 2 baris akun.');

        let totDeb = 0;
        let totCrd = 0;
        lines.forEach(l => {
          totDeb += parseFloat(l.debit || 0);
          totCrd += parseFloat(l.credit || 0);
        });

        if (Math.abs(totDeb - totCrd) > 0.01 || totDeb <= 0) {
          throw new Error(`Debit dan kredit harus seimbang sebelum transaksi diposting. (Debit: Rp ${totDeb.toLocaleString('id-ID')} | Kredit: Rp ${totCrd.toLocaleString('id-ID')})`);
        }

        const newJrnId = (Math.max(0, ...db.journal_entries.map(j => j.id)) || 0) + 1;
        const entryNum = 'JRN-' + new Date().toISOString().slice(0, 7).replace('-', '') + '-' + String(newJrnId).padStart(3, '0');

        db.journal_entries.push({
          id: newJrnId,
          vendor_id: vid,
          entry_number: entryNum,
          entry_date: data.entry_date || new Date().toISOString().slice(0, 10),
          description: data.description,
          source_type: data.order_reference_number ? 'order_ref' : 'manual',
          order_reference_number: data.order_reference_number || null,
          status: 'posted',
          created_by: currentUser.id,
          created_at: new Date().toISOString()
        });

        let nextLineId = (Math.max(0, ...db.journal_lines.map(jl => jl.id)) || 0) + 1;
        lines.forEach(l => {
          db.journal_lines.push({
            id: nextLineId++,
            journal_entry_id: newJrnId,
            account_id: parseInt(l.account_id),
            debit: parseFloat(l.debit || 0),
            credit: parseFloat(l.credit || 0)
          });
        });

        this.saveData(db);
        return { success: true, message: `Transaksi berhasil diposting ke jurnal (#${entryNum}).` };
      }

      if (action === 'general_ledger_overview' || (action === 'general_ledger' && params.get('overview') === '1')) {
        const vAccs = db.accounts.filter(a => a.vendor_id == vid && a.is_active).sort((a, b) => a.code.localeCompare(b.code));
        const overview = vAccs.map(acc => {
          const isDebitNormal = ['aset', 'beban', 'hpp'].includes(acc.account_type);
          const jLines = db.journal_lines.filter(jl => jl.account_id == acc.id);
          let runningBalance = 0;
          let totDeb = 0;
          let totCrd = 0;
          let validMutations = 0;

          jLines.forEach(jl => {
            const j = db.journal_entries.find(entry => entry.id == jl.journal_entry_id && entry.status === 'posted');
            if (!j) return;
            validMutations++;
            const deb = parseFloat(jl.debit || 0);
            const crd = parseFloat(jl.credit || 0);
            totDeb += deb;
            totCrd += crd;

            if (isDebitNormal) runningBalance += (deb - crd);
            else runningBalance += (crd - deb);
          });

          return {
            id: acc.id,
            code: acc.code,
            name: acc.name,
            account_type: acc.account_type,
            is_active: acc.is_active,
            is_debit_normal: isDebitNormal,
            mutation_count: validMutations,
            total_debit: totDeb,
            total_credit: totCrd,
            closing_balance: runningBalance
          };
        });

        return {
          success: true,
          overview: overview,
          total_accounts: overview.length,
          total_mutations: overview.reduce((sum, a) => sum + a.mutation_count, 0)
        };
      }

      if (action === 'general_ledger') {
        let aid = parseInt(params.get('account_id') || 0);
        if (!aid) {
          const firstAcc = db.accounts.find(a => a.vendor_id == vid && a.is_active);
          aid = firstAcc ? firstAcc.id : 1;
        }

        const acc = db.accounts.find(a => a.id == aid && a.vendor_id == vid);
        if (!acc) throw new Error('Akun tidak ditemukan.');

        const startDate = params.get('start_date') || '';
        const endDate = params.get('end_date') || '';

        const isDebitNormal = ['aset', 'beban', 'hpp'].includes(acc.account_type);

        const jLines = db.journal_lines.filter(jl => jl.account_id == aid);

        // Sort entries chronologically
        const matchedEntries = jLines.map(jl => {
          const j = db.journal_entries.find(entry => entry.id == jl.journal_entry_id && entry.status === 'posted');
          if (!j) return null;
          return {
            id: j.id,
            entry_number: j.entry_number,
            entry_date: j.entry_date,
            description: j.description,
            debit: parseFloat(jl.debit || 0),
            credit: parseFloat(jl.credit || 0)
          };
        }).filter(Boolean).sort((a, b) => (a.entry_date || '').localeCompare(b.entry_date || '') || (a.id - b.id));

        let openingBalance = 0;
        let totDeb = 0;
        let totCrd = 0;
        const periodEntries = [];

        matchedEntries.forEach(item => {
          const itemDate = (item.entry_date || '').substring(0, 10);
          if (startDate && itemDate < startDate) {
            // Pre-period movements contribute to opening balance
            if (isDebitNormal) openingBalance += (item.debit - item.credit);
            else openingBalance += (item.credit - item.debit);
          } else if (!endDate || itemDate <= endDate) {
            periodEntries.push(item);
          }
        });

        let runningBalance = openingBalance;
        const finalEntries = periodEntries.map(e => {
          totDeb += e.debit;
          totCrd += e.credit;
          if (isDebitNormal) runningBalance += (e.debit - e.credit);
          else runningBalance += (e.credit - e.debit);
          return {
            ...e,
            running_balance: runningBalance
          };
        });

        return {
          success: true,
          account: acc,
          is_debit_normal: isDebitNormal,
          opening_balance: openingBalance,
          total_period_debit: totDeb,
          total_period_credit: totCrd,
          closing_balance: runningBalance,
          entries: finalEntries,
          filter_start_date: startDate,
          filter_end_date: endDate
        };
      }

      if (action === 'trial_balance') {
        const vAccs = db.accounts.filter(a => a.vendor_id == vid).sort((a, b) => a.code.localeCompare(b.code));
        let grandDeb = 0;
        let grandCrd = 0;

        const rows = vAccs.map(acc => {
          const lines = db.journal_lines.filter(jl => jl.account_id == acc.id);
          const debSum = lines.reduce((s, l) => s + parseFloat(l.debit || 0), 0);
          const crdSum = lines.reduce((s, l) => s + parseFloat(l.credit || 0), 0);
          const isDebitNormal = ['aset', 'beban', 'hpp'].includes(acc.account_type);

          let balDeb = 0;
          let balCrd = 0;
          if (isDebitNormal) {
            const net = debSum - crdSum;
            if (net >= 0) balDeb = net;
            else balCrd = Math.abs(net);
          } else {
            const net = crdSum - debSum;
            if (net >= 0) balCrd = net;
            else balDeb = Math.abs(net);
          }

          grandDeb += balDeb;
          grandCrd += balCrd;

          return {
            ...acc,
            balance_debit: balDeb,
            balance_credit: balCrd
          };
        });

        return {
          success: true,
          as_of_date: new Date().toISOString().slice(0, 10),
          is_balanced: Math.abs(grandDeb - grandCrd) < 0.01,
          grand_debit: grandDeb,
          grand_credit: grandCrd,
          rows: rows
        };
      }

      if (action === 'income_statement') {
        const revAccs = db.accounts.filter(a => a.vendor_id == vid && a.account_type === 'pendapatan');
        const cogsAccs = db.accounts.filter(a => a.vendor_id == vid && a.account_type === 'hpp');
        const expAccs = db.accounts.filter(a => a.vendor_id == vid && a.account_type === 'beban');

        const mapAmount = (accs, isCreditNormal = true) => accs.map(a => {
          const lines = db.journal_lines.filter(jl => jl.account_id == a.id);
          const deb = lines.reduce((s, l) => s + parseFloat(l.debit || 0), 0);
          const crd = lines.reduce((s, l) => s + parseFloat(l.credit || 0), 0);
          return { code: a.code, name: a.name, amount: isCreditNormal ? (crd - deb) : (deb - crd) };
        });

        const revenues = mapAmount(revAccs, true);
        const cogs = mapAmount(cogsAccs, false);
        const expenses = mapAmount(expAccs, false);

        const totRev = revenues.reduce((s, r) => s + r.amount, 0);
        const totCogs = cogs.reduce((s, c) => s + c.amount, 0);
        const grossProfit = totRev - totCogs;
        const totExp = expenses.reduce((s, e) => s + e.amount, 0);
        const netIncome = grossProfit - totExp;

        return {
          success: true,
          start_date: new Date().toISOString().slice(0, 7) + '-01',
          end_date: new Date().toISOString().slice(0, 10),
          revenues, total_revenue: totRev,
          cogs, total_cogs: totCogs,
          gross_profit: grossProfit,
          expenses, total_expense: totExp,
          net_income: netIncome
        };
      }

      if (action === 'balance_sheet') {
        const assetAccs = db.accounts.filter(a => a.vendor_id == vid && a.account_type === 'aset');
        const liabAccs = db.accounts.filter(a => a.vendor_id == vid && a.account_type === 'liabilitas');
        const eqAccs = db.accounts.filter(a => a.vendor_id == vid && a.account_type === 'ekuitas');

        const mapAmount = (accs, isDebitNormal = true) => accs.map(a => {
          const lines = db.journal_lines.filter(jl => jl.account_id == a.id);
          const deb = lines.reduce((s, l) => s + parseFloat(l.debit || 0), 0);
          const crd = lines.reduce((s, l) => s + parseFloat(l.credit || 0), 0);
          return { code: a.code, name: a.name, amount: isDebitNormal ? (deb - crd) : (crd - deb) };
        });

        const assets = mapAmount(assetAccs, true);
        const liabilities = mapAmount(liabAccs, false);
        const equities = mapAmount(eqAccs, false);

        // Earnings
        const revLines = db.journal_lines.filter(jl => {
          const a = db.accounts.find(acc => acc.id == jl.account_id && acc.vendor_id == vid);
          return a && a.account_type === 'pendapatan';
        });
        const expLines = db.journal_lines.filter(jl => {
          const a = db.accounts.find(acc => acc.id == jl.account_id && acc.vendor_id == vid);
          return a && ['beban', 'hpp'].includes(a.account_type);
        });

        const netRev = revLines.reduce((s, l) => s + (l.credit - l.debit), 0);
        const netExp = expLines.reduce((s, l) => s + (l.debit - l.credit), 0);
        const currentPeriodEarnings = netRev - netExp;

        const totAssets = assets.reduce((s, a) => s + a.amount, 0);
        const totLiab = liabilities.reduce((s, l) => s + l.amount, 0);
        const totEqBase = equities.reduce((s, e) => s + e.amount, 0);
        const totEquity = totEqBase + currentPeriodEarnings;

        return {
          success: true,
          as_of_date: new Date().toISOString().slice(0, 10),
          assets, total_assets: totAssets,
          liabilities, total_liabilities: totLiab,
          equities, total_equity_base: totEqBase,
          current_period_earnings: currentPeriodEarnings,
          total_equity: totEquity,
          total_liab_equity: totLiab + totEquity,
          is_balanced: Math.abs(totAssets - (totLiab + totEquity)) < 0.01
        };
      }
    }

    // 7. Vendor Profile API
    if (urlPath.includes('vendor.php')) {
      if (action === 'profile') {
        const vid = currentUser.vendor_id;
        const vendor = db.vendors.find(v => v.id == vid);
        const pms = db.vendor_payment_methods.filter(pm => pm.vendor_id == vid);
        return { 
          success: true, 
          vendor, 
          payment_methods: pms,
          order_rules: {
            auto_complete_days: (db.marketplace_config && db.marketplace_config.auto_complete_days) || 2,
            return_window_days: (db.marketplace_config && db.marketplace_config.return_window_days) || 2
          }
        };
      }
      if (action === 'update_profile') {
        const vid = currentUser.vendor_id;
        const vendor = db.vendors.find(v => v.id == vid);
        if (vendor) {
          if (vendor.status === 'ditangguhkan') {
            throw new Error('Toko Anda sedang ditangguhkan oleh administrator. Hubungi admin untuk mengaktifkan kembali.');
          }

          vendor.store_name = data.store_name;
          vendor.description = data.description;
          vendor.whatsapp_number = data.whatsapp_number;

          const allowedStatuses = ['aktif', 'cuti', 'tutup'];
          if (allowedStatuses.includes(data.status)) {
            vendor.status = data.status;
          }

          this.saveData(db);
        }
        return { success: true, message: 'Profil toko berhasil diperbarui.' };
      }
      if (action === 'save_payment_method') {
        const vid = currentUser.vendor_id;
        const newPmId = (Math.max(0, ...db.vendor_payment_methods.map(m => m.id)) || 0) + 1;
        db.vendor_payment_methods.push({
          id: newPmId,
          vendor_id: vid,
          type: data.type,
          display_name: data.display_name,
          account_name: data.account_name,
          account_number: data.account_number,
          instructions: data.instructions || '',
          qr_image_path: data.qr_image_path || null,
          is_active: 1
        });
        this.saveData(db);
        return { success: true, message: 'Metode pembayaran berhasil ditambahkan.' };
      }
      if (action === 'delete_payment_method') {
        const pmid = parseInt(data.id);
        db.vendor_payment_methods = db.vendor_payment_methods.filter(m => m.id != pmid);
        this.saveData(db);
        return { success: true, message: 'Metode pembayaran dihapus.' };
      }
    }

    // 8. Favorites & Reviews & Notifications
    if (urlPath.includes('favorites.php')) {
      if (currentUser && (currentUser.role === 'admin' || currentUser.role === 'vendor')) {
        if (action === 'toggle') {
          throw new Error('Akun Penjual/Admin tidak diizinkan menyimpan barang favorit.');
        }
        if (action === 'list') {
          return { success: true, favorites: [] };
        }
      }
      if (action === 'list') {
        const list = db.favorites.filter(f => f.buyer_user_id == currentUser.id).map(f => {
          const p = db.products.find(prod => prod.id == f.product_id);
          const v = p ? db.vendors.find(ven => ven.id == p.vendor_id) : null;
          const img = p ? (db.product_images.find(pi => pi.product_id == p.id) || { image_path: 'assets/images/denim-jacket.svg' }) : {};
          return {
            ...p,
            store_name: v ? v.store_name : '',
            primary_image: img.image_path
          };
        }).filter(p => Boolean(p.id));
        return { success: true, favorites: list };
      }
      if (action === 'toggle') {
        const pid = parseInt(data.product_id);
        const existingIdx = db.favorites.findIndex(f => f.buyer_user_id == currentUser.id && f.product_id == pid);
        let isFav = false;
        if (existingIdx !== -1) {
          db.favorites.splice(existingIdx, 1);
        } else {
          db.favorites.push({
            id: (Math.max(0, ...db.favorites.map(f => f.id)) || 0) + 1,
            buyer_user_id: currentUser.id,
            product_id: pid,
            created_at: new Date().toISOString()
          });
          isFav = true;
        }
        this.saveData(db);
        return { success: true, is_favorite: isFav, message: isFav ? 'Disimpan ke favorit.' : 'Dihapus dari favorit.' };
      }
    }

    if (urlPath.includes('reviews.php')) {
      if (action === 'create') {
        if (!currentUser) throw new Error('Silakan masuk terlebih dahulu.');

        const orderId = parseInt(data.order_id);
        const productId = parseInt(data.product_id);

        const order = db.orders.find(o => o.id == orderId);
        if (!order) throw new Error('Pesanan tidak ditemukan.');
        if (order.buyer_user_id !== currentUser.id) {
          throw new Error('Anda tidak dapat mengulas pesanan ini.');
        }

        if (order.order_status !== 'selesai') {
          throw new Error('Ulasan hanya dapat diberikan setelah pesanan selesai.');
        }

        const existingReview = db.reviews.find(r =>
          r.buyer_user_id === currentUser.id &&
          r.order_id === orderId &&
          r.product_id === productId
        );
        if (existingReview) {
          throw new Error('Anda sudah memberikan ulasan untuk barang ini pada pesanan ini.');
        }

        db.reviews.push({
          id: (Math.max(0, ...db.reviews.map(r => r.id)) || 0) + 1,
          buyer_user_id: currentUser.id,
          product_id: productId,
          order_id: orderId,
          rating: parseInt(data.rating),
          comment: data.comment,
          moderation_status: 'disetujui',
          created_at: new Date().toISOString()
        });
        this.saveData(db);
        return { success: true, message: 'Ulasan Anda berhasil disimpan.' };
      }
    }

    if (urlPath.includes('notifications.php')) {
      if (action === 'list') {
        const notifs = db.notifications.filter(n => n.user_id == currentUser.id);
        const unread = notifs.filter(n => !n.is_read).length;
        return { success: true, notifications: notifs, unread_count: unread };
      }
    }

    // 9. Admin API
    if (urlPath.includes('admin.php')) {
      if (!currentUser || currentUser.role !== 'admin') throw new Error('Akses ditolak.');
      if (action === 'overview') {
        const buyers = db.users.filter(u => u.role === 'buyer').length;
        const vendors = db.vendors.length;
        const prods = db.products.filter(p => p.status === 'aktif').length;
        const orders = db.orders.length;
        const completed = db.orders.filter(o => o.payment_status === 'diterima' && o.order_status !== 'dibatalkan');
        const totalGmv = completed.reduce((s, o) => s + o.subtotal, 0);
        const totalComm = completed.reduce((s, o) => s + o.commission_amount, 0);

        return {
          success: true,
          kpi: {
            total_buyers: buyers,
            total_vendors: vendors,
            active_products: prods,
            total_orders: orders,
            total_gmv: totalGmv,
            total_commission: totalComm,
            commission_rate: db.marketplace_config.commission_value || 5.0,
            auto_complete_days: db.marketplace_config.auto_complete_days || 2,
            return_window_days: db.marketplace_config.return_window_days || 2,
            login_showcase_image: db.marketplace_config.login_showcase_image || 'mascot:rotate'
          }
        };
      }

      if (action === 'vendors') {
        const list = db.vendors.map(v => {
          const owner = db.users.find(u => u.id == v.owner_user_id);
          const pCount = db.products.filter(p => p.vendor_id == v.id).length;
          const oCount = db.orders.filter(o => o.vendor_id == v.id).length;
          return {
            ...v,
            owner_name: owner ? owner.name : '',
            owner_email: owner ? owner.email : '',
            total_products: pCount,
            total_orders: oCount
          };
        });
        return { success: true, vendors: list };
      }

      if (action === 'update_vendor_status') {
        const vid = parseInt(data.vendor_id);
        const v = db.vendors.find(ven => ven.id == vid);
        if (v) v.status = data.status;
        this.saveData(db);
        return { success: true, message: `Status toko diubah menjadi ${data.status}.` };
      }

      if (action === 'update_commission') {
        db.marketplace_config.commission_value = parseFloat(data.commission_value);
        this.saveData(db);
        return { success: true, message: `Tarif komisi diubah menjadi ${data.commission_value}%.` };
      }

      if (action === 'update_order_rules') {
        const autoDays = Math.max(1, parseInt(data.auto_complete_days) || 2);
        const retDays = Math.max(1, parseInt(data.return_window_days) || 2);
        if (!db.marketplace_config) db.marketplace_config = {};
        db.marketplace_config.auto_complete_days = autoDays;
        db.marketplace_config.return_window_days = retDays;
        this.saveData(db);
        return { 
          success: true, 
          message: `Kebijakan pesanan berhasil disimpan: Otomatis selesai dalam ${autoDays} hari, masa garansi retur ${retDays} hari.`,
          order_rules: {
            auto_complete_days: autoDays,
            return_window_days: retDays
          }
        };
      }

      if (action === 'update_login_image') {
        if (!currentUser || currentUser.role !== 'admin') throw new Error('Akses ditolak.');
        const imgUrl = (data.login_showcase_image || '').trim();
        if (!imgUrl) throw new Error('URL foto showcase tidak boleh kosong.');
        if (!db.marketplace_config) db.marketplace_config = {};
        db.marketplace_config.login_showcase_image = imgUrl;
        this.saveData(db);
        return { 
          success: true, 
          message: 'Foto showcase halaman login berhasil diperbarui.',
          login_showcase_image: imgUrl
        };
      }
    }

    // 10. Banners API
    if (urlPath.includes('banners.php')) {
      if (!db.banners) db.banners = [];
      if (action === 'list') {
        const isAdmin = currentUser && currentUser.role === 'admin';
        const placementFilter = params.get('placement');
        let list = isAdmin ? db.banners : db.banners.filter(b => b.is_active);
        if (placementFilter && !isAdmin) {
          list = list.filter(b => (b.placement || 'home') === placementFilter);
        }
        return { success: true, banners: list };
      }
      if (action === 'save') {
        if (!currentUser || currentUser.role !== 'admin') throw new Error('Akses ditolak.');
        const bId = data.id ? parseInt(data.id) : null;
        let banner = bId ? db.banners.find(b => b.id === bId) : null;
        if (!banner) {
          const newId = (Math.max(0, ...db.banners.map(b => b.id)) || 0) + 1;
          banner = { id: newId, is_active: 1, placement: 'home' };
          db.banners.push(banner);
        }
        banner.title = data.title || 'Kurasi Preloved Unggulan';
        banner.subtitle = data.subtitle || '';
        banner.image_url = data.image_url || 'https://images.unsplash.com/photo-1526170375885-4d8ecf77b99f?auto=format&fit=crop&w=1200&h=600&q=80';
        banner.cta_text = data.cta_text || 'Jelajahi Sekarang';
        banner.target_action = data.target_action || 'category:Pakaian';
        banner.placement = data.placement || 'home';
        if (data.is_active !== undefined) banner.is_active = data.is_active ? 1 : 0;
        this.saveData(db);
        return { success: true, message: 'Banner berhasil disimpan.', banner };
      }
      if (action === 'delete') {
        if (!currentUser || currentUser.role !== 'admin') throw new Error('Akses ditolak.');
        const bId = parseInt(data.id);
        db.banners = db.banners.filter(b => b.id !== bId);
        this.saveData(db);
        return { success: true, message: 'Banner berhasil dihapus.' };
      }
      if (action === 'toggle') {
        if (!currentUser || currentUser.role !== 'admin') throw new Error('Akses ditolak.');
        const bId = parseInt(data.id);
        const b = db.banners.find(x => x.id === bId);
        if (b) {
          b.is_active = b.is_active ? 0 : 1;
          this.saveData(db);
        }
        return { success: true, message: 'Status banner berhasil diubah.', banner: b };
      }
    }

    return { success: true };
  }
};

window.DB = DB;
