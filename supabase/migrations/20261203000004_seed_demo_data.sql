-- =====================================================================

-- Prelovedia PostgreSQL Migration 004: Demo Seed Data

-- =====================================================================

INSERT INTO public.marketplace_config (id, commission_type, commission_value, auto_complete_days, return_window_days, login_showcase_image)

VALUES (1, 'percentage', 5, 2, 2, 'mascot:rotate') ON CONFLICT (id) DO NOTHING;

INSERT INTO public.banners (id, title, subtitle, image_url, cta_text, target_action, placement, is_active, created_at) VALUES

  (1, 'Koleksi Preloved Pilihan', 'Terawat, jujur sesuai kondisi.', 'https://images.unsplash.com/photo-1526170375885-4d8ecf77b99f?auto=format&fit=crop&w=1200&h=600&q=80', 'Belanja Sekarang', 'category:Pakaian', 'home', true, '2026-12-03T08:12:00.007Z'::timestamptz),
  (2, 'Diskon Pilihan s/d 25%', 'Harga spesial stok terbatas.', 'https://images.unsplash.com/photo-1524805444758-089113d48a6d?auto=format&fit=crop&w=1200&h=600&q=80', 'Lihat Promo', 'deals', 'deals', true, '2026-12-03T08:12:00.013Z'::timestamptz),
  (3, 'Tas Kulit & Aksesori Klasik', 'Pilihan kulit asli dan detail terawat.', 'https://images.unsplash.com/photo-1548036328-c9fa89d128fa?auto=format&fit=crop&w=1200&h=600&q=80', 'Lihat Koleksi', 'category:Tas & Aksesori', 'home', true, '2026-12-03T08:12:00.013Z'::timestamptz)
ON CONFLICT (id) DO NOTHING;

INSERT INTO public.users (id, name, email, phone, password_hash, role, status, city, shipping_address, created_at) VALUES

  (1, 'Administrator Platform', 'admin@shopme.test', '', extensions.crypt('password123', extensions.gen_salt('bf')), 'admin'::public.user_role, 'active'::public.user_status, '', '', '2026-10-01 08:00:00'::timestamptz),
  (2, 'Dina Kartika', 'dina@shopme.test', '6281234567890', extensions.crypt('password123', extensions.gen_salt('bf')), 'vendor'::public.user_role, 'active'::public.user_status, 'Bandung', '', '2026-10-01 09:00:00'::timestamptz),
  (3, 'Budi Santoso', 'budi@shopme.test', '6289876543210', extensions.crypt('password123', extensions.gen_salt('bf')), 'vendor'::public.user_role, 'active'::public.user_status, 'Yogyakarta', '', '2026-10-01 10:00:00'::timestamptz),
  (4, 'Anita Wijaya', 'anita@shopme.test', '6281122334455', extensions.crypt('password123', extensions.gen_salt('bf')), 'vendor'::public.user_role, 'active'::public.user_status, 'Jakarta Pusat', '', '2026-10-01 10:30:00'::timestamptz),
  (5, 'Raka Pratama', 'raka@shopme.test', '081355667788', extensions.crypt('password123', extensions.gen_salt('bf')), 'buyer'::public.user_role, 'active'::public.user_status, 'Jakarta Selatan', 'Jl. Kemang Timur No. 28, Kemang, Jakarta Selatan', '2026-10-01 11:00:00'::timestamptz),
  (6, 'Siti Rahma', 'siti@shopme.test', '081299887766', extensions.crypt('password123', extensions.gen_salt('bf')), 'buyer'::public.user_role, 'active'::public.user_status, 'Bandung', 'Jl. Riau No. 114, Citarum, Kota Bandung', '2026-10-01 12:00:00'::timestamptz),
  (7, 'Dimas Aditya', 'dimas@shopme.test', '081744556677', extensions.crypt('password123', extensions.gen_salt('bf')), 'buyer'::public.user_role, 'active'::public.user_status, 'Surabaya', 'Jl. Darmo Permai Selatan No. 9, Dukuh Pakis, Surabaya', '2026-10-01 13:00:00'::timestamptz)
ON CONFLICT (id) DO NOTHING;

INSERT INTO public.vendors (id, owner_user_id, store_name, specialty, city, description, whatsapp_number, status, created_at) VALUES

  (1, 2, 'Dina Vintage Wardrobe', 'Fashion Kurasi', 'Bandung', 'Pakaian, tas, sweater, dan aksesori preloved kurasi istimewa dengan kejujuran kondisi terawat.', '6281234567890', 'aktif'::public.vendor_status, '2026-10-01 09:00:00'::timestamptz),
  (2, 3, 'Retro Budi Corner', 'Audio & Kamera', 'Yogyakarta', 'Koleksi audio vintage, kamera analog 35mm, piringan hitam klasik, dan pernak-pernik retro siap pakai.', '6289876543210', 'aktif'::public.vendor_status, '2026-10-01 10:00:00'::timestamptz),
  (3, 4, 'Langkah Klasik & Co.', 'Sepatu & Jam', 'Jakarta Pusat', 'Spesialis sepatu boots kulit, sneakers suede vintage terawat, serta jam tangan mekanik legendaris.', '6281122334455', 'aktif'::public.vendor_status, '2026-10-01 10:30:00'::timestamptz)
ON CONFLICT (id) DO NOTHING;

INSERT INTO public.vendor_payment_methods (id, vendor_id, type, display_name, account_name, account_number, instructions, qr_image_path, is_active) VALUES

  (1, 1, 'bank_transfer'::public.payment_method_type, 'BCA Virtual / Rekening', 'Dina Kartika', '8820129381', 'Transfer sesuai total tagihan dan simpan screenshot resi untuk diunggah.', NULL, true),
  (2, 1, 'qris'::public.payment_method_type, 'QRIS Toko Dina Wardrobe', 'Dina Vintage', 'NMID: ID1029384756', 'Scan barcode QRIS menggunakan m-Banking atau E-Wallet apa saja.', 'assets/images/qris-dina.svg', true),
  (3, 2, 'bank_transfer'::public.payment_method_type, 'Bank Mandiri', 'Budi Santoso', '140009876543', 'Kirim bukti pembayaran dengan mencantumkan nomor order pada catatan transfer.', NULL, true),
  (4, 2, 'ewallet'::public.payment_method_type, 'GoPay / OVO', 'Budi Santoso', '089876543210', 'Transfer ke nomor e-wallet Budi Santoso.', NULL, true),
  (5, 3, 'bank_transfer'::public.payment_method_type, 'Bank BRI', 'Anita Wijaya', '012301098765501', 'Transfer ke rekening BRI dan upload bukti transfer resmi.', NULL, true),
  (6, 3, 'qris'::public.payment_method_type, 'QRIS Langkah Klasik', 'Langkah Klasik Co', 'NMID: ID2039485761', 'Scan barcode QRIS dari aplikasi dompet digital atau m-Banking Anda.', 'assets/images/qris-dina.svg', true)
ON CONFLICT (id) DO NOTHING;

INSERT INTO public.products (id, vendor_id, name, category, description, condition_desc, price, original_price, stock_quantity, has_variants, variant_name, variants, status, is_active, created_at) VALUES

  (1, 1, 'Jaket Denim Vintage 90s Oversized', 'Pakaian', 'Jaket jeans tebal khas era 90-an dengan cutting relaxed oversized. Kancing kuningan original lengkap, jahitan rantai masih sangat kokoh.', 'Bekas wajar (fading alami di bagian siku, tidak ada robek)', 185000, NULL, 2, true, 'Pilihan Model & Ukuran', '[{"id":1,"name":"Vintage Oversized L","price":185000,"price_diff":0,"stock":1,"sku":"JKT-01-L"},{"id":2,"name":"Distressed Collar XL","price":205000,"price_diff":20000,"stock":1,"sku":"JKT-01-XL"}]'::jsonb, 'aktif'::public.product_status, true, '2026-10-01 10:00:00'::timestamptz),
  (2, 1, 'Tas Kulit Sling Bag Preloved Asli', 'Tas & Aksesori', 'Tas selempang kulit sapi asli warna cokelat karamel (tan). Tali adjustable, resleting lancar, muat dompet panjang dan HP ukuran besar.', 'Mulus 92% (ada goresan halus khas kulit vintage, tanpa kelupas)', 275000, NULL, 2, true, 'Warna Kulit', '[{"id":1,"name":"Vintage Caramel Tan","price":275000,"price_diff":0,"stock":1,"sku":"BAG-02-TAN"},{"id":2,"name":"Dark Mocha Brown","price":290000,"price_diff":15000,"stock":1,"sku":"BAG-02-BRN"}]'::jsonb, 'aktif'::public.product_status, true, '2026-10-01 10:30:00'::timestamptz),
  (3, 1, 'Kemeja Linen Santai Lengan Panjang', 'Pakaian', 'Kemeja bahan katun linen premium warna sage green. Adem dipakai harian, kancing batok kelapa lengkap dan rapi.', 'Seperti Baru (hanya dipakai 2x untuk acara wisuda keluarga)', 95000, NULL, 4, false, NULL, '[]'::jsonb, 'aktif'::public.product_status, true, '2026-10-02 09:00:00'::timestamptz),
  (4, 1, 'Sweater Rajut Wool Cable Vintage', 'Pakaian', 'Sweater rajut tebal motif cable knit warna cokelat hangat (terracotta). Bahan wool lembut tidak gatal, karet pergelangan tangan elastis.', 'Sangat Baik (serat wol rapi, tidak melar, bebas noda)', 135000, NULL, 3, false, NULL, '[]'::jsonb, 'aktif'::public.product_status, true, '2026-10-02 09:30:00'::timestamptz),
  (5, 1, 'Tote Bag Kanvas Tebal Heavyweight', 'Tas & Aksesori', 'Tote bag kanvas katun tebal 16 oz warna broken white dengan kantong saku depan. Muat laptop 14 inch dan buku tebal.', 'Mulus 95% (sablon utuh, tali jinjing kuat teruji)', 65000, NULL, 5, false, NULL, '[]'::jsonb, 'aktif'::public.product_status, true, '2026-10-02 10:00:00'::timestamptz),
  (6, 1, 'Kacamata Aviator Vintage Gold Frame', 'Tas & Aksesori', 'Kacamata gaya aviator klasik dengan frame metal lapis emas dan lensa dark green berproteksi UV. Nose pad nyaman.', 'Mulus (engsel kencang, lensa bersih bebas goresan dalam)', 85000, NULL, 2, false, NULL, '[]'::jsonb, 'aktif'::public.product_status, true, '2026-10-02 10:30:00'::timestamptz),
  (7, 2, 'Kamera Analog Canon Canonet QL17', 'Elektronik & Gadget', 'Kamera rangefinder klasik legendaris era 70-an dengan lensa 40mm f/1.7 tajam. Mekanikal shutter berfungsi di semua speed, viewfinder jernih patch fokus kontras.', 'Berfungsi Normal (body bersih minor brassing di sudut bawah)', 1450000, NULL, 2, true, 'Paket Kelengkapan', '[{"id":1,"name":"Body Saja (Siap Pakai)","price":1450000,"price_diff":0,"stock":1,"sku":"CAM-07-BODY"},{"id":2,"name":"Paket Lensa 40mm + Leather Case","price":1600000,"price_diff":150000,"stock":1,"sku":"CAM-07-KIT"}]'::jsonb, 'aktif'::public.product_status, true, '2026-10-02 13:00:00'::timestamptz),
  (8, 2, 'Piringan Hitam Vinyl Chrisye - Badai Pasti Berlalu', 'Hobi & Koleksi', 'Vinyl reissue 180 gram album mahakarya musik Indonesia. Kondisi piringan kinclong bebas baret dalam, suara jernih tanpa skip.', 'Sangat Baik (VG+ to NM, cover luar terbungkus sleeve plastik tebal)', 350000, NULL, 1, false, NULL, '[]'::jsonb, 'aktif'::public.product_status, true, '2026-10-03 14:00:00'::timestamptz),
  (9, 2, 'Sony Walkman Cassette Player Retro', 'Elektronik & Gadget', 'Walkman pemutar kaset pita klasik dengan fitur auto-reverse dan Mega Bass. Karet belt baru diganti, play, fast-forward dan rewind lancar.', 'Baik (body lecet pemakaian wajar, mekanik 100% normal)', 420000, NULL, 2, false, NULL, '[]'::jsonb, 'aktif'::public.product_status, true, '2026-10-03 15:30:00'::timestamptz),
  (10, 2, 'Radio Tabung Kayu Vintage Wood AM/FM', 'Elektronik & Gadget', 'Radio meja berbalut kabinet kayu jati solid klasik. Penerimaan frekuensi AM/FM sangat sensitif dan suara tabung hangat khas analog.', 'Normal (suara jernih, tombol putar volume lancar tanpa kresek)', 580000, NULL, 1, false, NULL, '[]'::jsonb, 'aktif'::public.product_status, true, '2026-10-03 16:00:00'::timestamptz),
  (11, 2, 'Mesin Tik Manual Portable Brother 70s', 'Hobi & Koleksi', 'Mesin tik manual portabel lengkap dengan koper hardcase asli. Tuts ketik empuk responsif, pita ribbon hitam-merah baru diganti.', 'Sangat Baik (mekanisme lancar, bell denting berfungsi nyaring)', 650000, NULL, 1, false, NULL, '[]'::jsonb, 'aktif'::public.product_status, true, '2026-10-04 11:00:00'::timestamptz),
  (12, 3, 'Sepatu Boots Chunky Kulit Sintetis', 'Sepatu', 'Sepatu boots hitam sol tebal 4cm. Sangat nyaman untuk jalan kaki dan gaya streetwear preloved stylish.', 'Baik (bekas pemakaian di lipatan depan, tapak sol masih sangat tebal)', 210000, NULL, 3, true, 'Pilihan Ukuran Sepatu', '[{"id":1,"name":"Size 38 (Insole 24cm)","price":210000,"price_diff":0,"stock":1,"sku":"BOT-12-38"},{"id":2,"name":"Size 39 (Insole 24.5cm)","price":210000,"price_diff":0,"stock":1,"sku":"BOT-12-39"},{"id":3,"name":"Size 40 (Insole 25cm)","price":220000,"price_diff":10000,"stock":1,"sku":"BOT-12-40"}]'::jsonb, 'aktif'::public.product_status, true, '2026-10-04 14:00:00'::timestamptz),
  (13, 3, 'Sneakers Retro Court Suede Grey Size 42', 'Sepatu', 'Sneakers klasik bahan suede abu-abu kombinasi kulit putih. Insole empuk original, cocok untuk outfit kasual harian.', 'Mulus 88% (suede bersih terawat, outsole karet cengkeram kuat)', 290000, NULL, 1, false, NULL, '[]'::jsonb, 'aktif'::public.product_status, true, '2026-10-04 15:00:00'::timestamptz),
  (14, 3, 'Jam Tangan Seiko 5 Vintage Automatic', 'Tas & Aksesori', 'Jam tangan mekanik otomatis legendaris 21 jewels cal. 7S26. Dial putih bersih, jarum glow in the dark, rantai stainless steel original.', 'Akurasi Bagus (power reserve 36 jam normal, baret halus di bezel)', 750000, NULL, 2, true, 'Pilihan Tipe Strap', '[{"id":1,"name":"Rantai Stainless Original","price":750000,"price_diff":0,"stock":1,"sku":"WAT-14-SS"},{"id":2,"name":"Bonus Kulit Vintage Tan","price":795000,"price_diff":45000,"stock":1,"sku":"WAT-14-LEA"}]'::jsonb, 'aktif'::public.product_status, true, '2026-10-05 09:00:00'::timestamptz)
ON CONFLICT (id) DO NOTHING;

INSERT INTO public.product_images (id, product_id, image_path, sort_order, is_primary, is_active) VALUES

  (1, 1, 'https://images.unsplash.com/photo-1576995853123-5a10305d93c0?auto=format&fit=crop&w=800&h=800&q=80', 1, true, true),
  (2, 1, 'https://images.unsplash.com/photo-1551537482-f2075a1d41f2?auto=format&fit=crop&w=800&h=800&q=80', 2, false, true),
  (3, 2, 'https://images.unsplash.com/photo-1548036328-c9fa89d128fa?auto=format&fit=crop&w=800&h=800&q=80', 1, true, true),
  (4, 2, 'https://images.unsplash.com/photo-1590874103328-eac38a683ce7?auto=format&fit=crop&w=800&h=800&q=80', 2, false, true),
  (5, 3, 'https://images.unsplash.com/photo-1596755094514-f87e34085b2c?auto=format&fit=crop&w=800&h=800&q=80', 1, true, true),
  (6, 3, 'https://images.unsplash.com/photo-1602810318383-e386cc2a3ccf?auto=format&fit=crop&w=800&h=800&q=80', 2, false, true),
  (7, 4, 'https://images.unsplash.com/photo-1576871337632-b9aef4c17ab9?auto=format&fit=crop&w=800&h=800&q=80', 1, true, true),
  (8, 4, 'https://images.unsplash.com/photo-1620799140408-edc6dcb6d633?auto=format&fit=crop&w=800&h=800&q=80', 2, false, true),
  (9, 5, 'https://images.unsplash.com/photo-1597484662317-9bd7bdda2907?auto=format&fit=crop&w=800&h=800&q=80', 1, true, true),
  (10, 5, 'https://images.unsplash.com/photo-1544816155-12df9643f363?auto=format&fit=crop&w=800&h=800&q=80', 2, false, true),
  (11, 6, 'https://images.unsplash.com/photo-1511499767150-a48a237f0083?auto=format&fit=crop&w=800&h=800&q=80', 1, true, true),
  (12, 6, 'https://images.unsplash.com/photo-1572635196237-14b3f281503f?auto=format&fit=crop&w=800&h=800&q=80', 2, false, true),
  (13, 7, 'https://images.unsplash.com/photo-1526170375885-4d8ecf77b99f?auto=format&fit=crop&w=800&h=800&q=80', 1, true, true),
  (14, 7, 'https://images.unsplash.com/photo-1502920917128-1aa500764cbd?auto=format&fit=crop&w=800&h=800&q=80', 2, false, true),
  (15, 8, 'https://images.unsplash.com/photo-1539185441755-769473a23570?auto=format&fit=crop&w=800&h=800&q=80', 1, true, true),
  (16, 8, 'https://images.unsplash.com/photo-1603048588665-791ca8aea617?auto=format&fit=crop&w=800&h=800&q=80', 2, false, true),
  (17, 9, 'https://images.unsplash.com/photo-1611186871348-b1ce696e52c9?auto=format&fit=crop&w=800&h=800&q=80', 1, true, true),
  (18, 9, 'https://images.unsplash.com/photo-1508700115892-45ecd05ae2ad?auto=format&fit=crop&w=800&h=800&q=80', 2, false, true),
  (19, 10, 'https://images.unsplash.com/photo-1545454675-3531b543be5d?auto=format&fit=crop&w=800&h=800&q=80', 1, true, true),
  (20, 10, 'https://images.unsplash.com/photo-1593078166039-c9878df5c520?auto=format&fit=crop&w=800&h=800&q=80', 2, false, true),
  (21, 11, 'https://images.unsplash.com/photo-1587829741301-dc798b83add3?auto=format&fit=crop&w=800&h=800&q=80', 1, true, true),
  (22, 11, 'https://images.unsplash.com/photo-1505740420928-5e560c06d30e?auto=format&fit=crop&w=800&h=800&q=80', 2, false, true),
  (23, 12, 'https://images.unsplash.com/photo-1520639888713-7851133b1ed0?auto=format&fit=crop&w=800&h=800&q=80', 1, true, true),
  (24, 12, 'https://images.unsplash.com/photo-1542291026-7eec264c27ff?auto=format&fit=crop&w=800&h=800&q=80', 2, false, true),
  (25, 13, 'https://images.unsplash.com/photo-1595950653106-6c9ebd614d3a?auto=format&fit=crop&w=800&h=800&q=80', 1, true, true),
  (26, 13, 'https://images.unsplash.com/photo-1552346154-21d32810aba3?auto=format&fit=crop&w=800&h=800&q=80', 2, false, true),
  (27, 14, 'https://images.unsplash.com/photo-1524805444758-089113d48a6d?auto=format&fit=crop&w=800&h=800&q=80', 1, true, true),
  (28, 14, 'https://images.unsplash.com/photo-1522335789203-aabd1fc54bc9?auto=format&fit=crop&w=800&h=800&q=80', 2, false, true)
ON CONFLICT (id) DO NOTHING;

INSERT INTO public.orders (id, order_number, buyer_user_id, vendor_id, recipient_name, recipient_phone, shipping_address, shipping_notes, subtotal, commission_rate_snapshot, commission_amount, total, order_status, payment_status, previous_status, courier_name, tracking_number, cancellation_reason, rejection_reason, return_request, auto_completed, paid_at, shipped_at, completed_at, created_at) VALUES

  (1, 'ORD-20261001-001', 5, 1, 'Raka Pratama', '081299887766', 'Jl. Sukajadi No. 42, Sukajadi, Kota Bandung 40161', 'Tolong packing bubble wrap rapi ya kak.', 185000, 5, 9250, 185000, 'selesai'::public.order_status_type, 'diterima'::public.payment_status_type, NULL, 'JNE Regular', 'JNE-BDG-99882233', NULL, NULL, NULL, false, NULL, NULL, NULL, '2026-10-01 14:00:00'::timestamptz),
  (2, 'ORD-20261005-002', 6, 1, 'Siti Rahma', '085711223344', 'Jl. Tebet Raya No. 18, Jakarta Selatan 12820', 'Jangan ditekuk saat packing.', 275000, 5, 13750, 275000, 'menunggu_konfirmasi'::public.order_status_type, 'menunggu_verifikasi'::public.payment_status_type, NULL, NULL, NULL, NULL, NULL, NULL, false, NULL, NULL, NULL, '2026-10-05 10:30:00'::timestamptz),
  (3, 'ORD-20261006-003', 7, 1, 'Dimas Aditya', '081377889900', 'Jl. Kaliurang KM 5.5 No. 12, Sleman, DI Yogyakarta 55281', 'Mohon dicek kembali kancingnya sebelum dikirim.', 95000, 5, 4750, 95000, 'diproses'::public.order_status_type, 'diterima'::public.payment_status_type, NULL, NULL, NULL, NULL, NULL, NULL, false, NULL, NULL, NULL, '2026-10-06 11:15:00'::timestamptz),
  (4, 'ORD-20261007-004', 5, 2, 'Raka Pratama', '081299887766', 'Jl. Sukajadi No. 42, Sukajadi, Kota Bandung 40161', 'Walkman mohon dilapisi kardus tebal.', 420000, 5, 21000, 420000, 'dikirim'::public.order_status_type, 'diterima'::public.payment_status_type, NULL, 'SiCepat REG', 'SICEPAT-0012938192', NULL, NULL, NULL, false, NULL, NULL, NULL, '2026-10-07 09:20:00'::timestamptz),
  (5, 'ORD-20261008-005', 6, 3, 'Siti Rahma', '085711223344', 'Jl. Tebet Raya No. 18, Jakarta Selatan 12820', 'Pastikan size 39 ya kak.', 210000, 5, 10500, 210000, 'menunggu_pembayaran'::public.order_status_type, 'belum_dibayar'::public.payment_status_type, NULL, NULL, NULL, NULL, NULL, NULL, false, NULL, NULL, NULL, '2026-10-08 14:00:00'::timestamptz),
  (6, 'ORD-20261008-006', 7, 2, 'Dimas Aditya', '081377889900', 'Jl. Kaliurang KM 5.5 No. 12, Sleman, DI Yogyakarta 55281', 'Packing vinyl pakai kardus pizza box.', 350000, 5, 17500, 350000, 'dibatalkan'::public.order_status_type, 'ditolak'::public.payment_status_type, NULL, NULL, NULL, NULL, NULL, NULL, false, NULL, NULL, NULL, '2026-10-08 15:30:00'::timestamptz)
ON CONFLICT (id) DO NOTHING;

INSERT INTO public.order_items (id, order_id, product_id, product_name_snapshot, unit_price_snapshot, variant_name_snapshot, quantity, line_total) VALUES

  (1, 1, 1, 'Jaket Denim Vintage 90s Oversized', 185000, NULL, 1, 185000),
  (2, 2, 2, 'Tas Kulit Sling Bag Preloved Asli', 275000, NULL, 1, 275000),
  (3, 3, 3, 'Kemeja Linen Santai Lengan Panjang', 95000, NULL, 1, 95000),
  (4, 4, 9, 'Sony Walkman Cassette Player Retro', 420000, NULL, 1, 420000),
  (5, 5, 12, 'Sepatu Boots Chunky Kulit Sintetis', 210000, NULL, 1, 210000),
  (6, 6, 8, 'Piringan Hitam Vinyl Chrisye - Badai Pasti Berlalu', 350000, NULL, 1, 350000)
ON CONFLICT (id) DO NOTHING;

INSERT INTO public.payment_submissions (id, order_id, method_snapshot, proof_path, notes, status, reviewed_by, reviewed_at, review_note, created_at) VALUES

  (1, 1, 'BCA Virtual / Rekening (8820129381)', 'assets/images/proof-sample.svg', 'Transfer via BCA Mobile ref: 9021983', 'diterima'::public.payment_status_type, 2, '2026-10-01 15:00:00'::timestamptz, 'Pembayaran sebesar Rp 185.000 sudah masuk rekening BCA toko.', '2026-10-01 14:22:10'::timestamptz),
  (2, 2, 'QRIS Toko Dina Wardrobe', 'assets/images/proof-qris.svg', 'Sudah bayar via QRIS Gopay atas nama Siti Rahma', 'menunggu_verifikasi'::public.payment_status_type, NULL, NULL, NULL, '2026-10-05 11:00:00'::timestamptz),
  (3, 3, 'BCA Virtual / Rekening (8820129381)', 'assets/images/proof-sample.svg', 'Transfer m-BCA ref: 88192019', 'diterima'::public.payment_status_type, 2, '2026-10-06 12:00:00'::timestamptz, 'Dana Rp 95.000 telah masuk. Segera dikemas.', '2026-10-06 11:30:00'::timestamptz),
  (4, 4, 'Bank Mandiri (140009876543)', 'assets/images/proof-sample.svg', 'Transfer Mandiri Livin ref: 772819', 'diterima'::public.payment_status_type, 3, '2026-10-07 10:00:00'::timestamptz, 'Pembayaran Rp 420.000 valid dan diterima.', '2026-10-07 09:40:00'::timestamptz),
  (5, 6, 'Bank Mandiri (140009876543)', 'assets/images/proof-sample.svg', 'Transfer ATM Mandiri', 'ditolak'::public.payment_status_type, 3, '2026-10-08 16:00:00'::timestamptz, 'Nominal pada resi (Rp 300.000) kurang dari total tagihan pesanan Rp 350.000. Hubungi via WA toko untuk pengembalian dana atau transfer kekurangan.', '2026-10-08 15:45:00'::timestamptz)
ON CONFLICT (id) DO NOTHING;

INSERT INTO public.stock_movements (id, vendor_id, product_id, movement_type, quantity, reference_type, reference_id, reason, created_by, created_at) VALUES

  (1, 1, 1, 'stok_awal'::public.stock_movement_type, 3, 'initial_stock', NULL, 'Pemasukan stok awal jaket denim kurasi vintage', 2, '2026-10-01 09:30:00'::timestamptz),
  (2, 1, 1, 'penjualan'::public.stock_movement_type, -1, 'order', 1, 'Pengurangan stok order ORD-20261001-001', 2, '2026-10-01 14:00:00'::timestamptz),
  (3, 1, 2, 'stok_awal'::public.stock_movement_type, 2, 'initial_stock', NULL, 'Pemasukan stok awal tas kulit kurasi', 2, '2026-10-01 09:30:00'::timestamptz),
  (4, 1, 2, 'penjualan'::public.stock_movement_type, -1, 'order', 2, 'Pengurangan stok order ORD-20261005-002', 2, '2026-10-05 10:30:00'::timestamptz),
  (5, 1, 3, 'stok_awal'::public.stock_movement_type, 5, 'initial_stock', NULL, 'Stok awal kemeja linen', 2, '2026-10-02 09:00:00'::timestamptz),
  (6, 1, 3, 'penjualan'::public.stock_movement_type, -1, 'order', 3, 'Pengurangan stok order ORD-20261006-003', 2, '2026-10-06 11:15:00'::timestamptz),
  (7, 1, 4, 'stok_awal'::public.stock_movement_type, 3, 'initial_stock', NULL, 'Stok awal sweater rajut', 2, '2026-10-02 09:30:00'::timestamptz),
  (8, 1, 5, 'stok_awal'::public.stock_movement_type, 5, 'initial_stock', NULL, 'Stok awal tote bag kanvas', 2, '2026-10-02 10:00:00'::timestamptz),
  (9, 1, 6, 'stok_awal'::public.stock_movement_type, 2, 'initial_stock', NULL, 'Stok awal kacamata aviator', 2, '2026-10-02 10:30:00'::timestamptz),
  (10, 2, 7, 'stok_awal'::public.stock_movement_type, 1, 'initial_stock', NULL, 'Koleksi kamera siap jual', 3, '2026-10-02 12:00:00'::timestamptz),
  (11, 2, 8, 'stok_awal'::public.stock_movement_type, 1, 'initial_stock', NULL, 'Koleksi vinyl siap jual', 3, '2026-10-02 12:00:00'::timestamptz),
  (12, 2, 9, 'stok_awal'::public.stock_movement_type, 3, 'initial_stock', NULL, 'Stok awal Sony Walkman retro', 3, '2026-10-02 12:00:00'::timestamptz),
  (13, 2, 9, 'penjualan'::public.stock_movement_type, -1, 'order', 4, 'Pengurangan stok order ORD-20261007-004', 3, '2026-10-07 09:20:00'::timestamptz),
  (14, 2, 10, 'stok_awal'::public.stock_movement_type, 1, 'initial_stock', NULL, 'Stok awal radio tabung vintage', 3, '2026-10-03 16:00:00'::timestamptz),
  (15, 2, 11, 'stok_awal'::public.stock_movement_type, 1, 'initial_stock', NULL, 'Stok awal mesin tik portable Brother', 3, '2026-10-04 11:00:00'::timestamptz),
  (16, 3, 12, 'stok_awal'::public.stock_movement_type, 2, 'initial_stock', NULL, 'Stok awal sepatu boots', 4, '2026-10-04 14:00:00'::timestamptz),
  (17, 3, 13, 'stok_awal'::public.stock_movement_type, 1, 'initial_stock', NULL, 'Stok awal sneakers suede', 4, '2026-10-04 15:00:00'::timestamptz),
  (18, 3, 14, 'stok_awal'::public.stock_movement_type, 1, 'initial_stock', NULL, 'Stok awal jam tangan Seiko 5', 4, '2026-10-05 09:00:00'::timestamptz)
ON CONFLICT (id) DO NOTHING;

INSERT INTO public.accounts (id, vendor_id, code, name, account_type, is_active) VALUES

  (1, 1, '1101', 'Kas & Rekening Bank', 'aset'::public.coa_type, true),
  (2, 1, '1101-BCA', 'Bank BCA Operasional Toko', 'aset'::public.coa_type, true),
  (3, 1, '1102', 'Piutang Usaha (Pesanan Pending)', 'aset'::public.coa_type, true),
  (4, 1, '1103', 'Persediaan Barang Dagang', 'aset'::public.coa_type, true),
  (5, 1, '2101', 'Utang Usaha / Supplier', 'liabilitas'::public.coa_type, true),
  (6, 1, '2102', 'Utang Komisi Marketplace Prelovedia', 'liabilitas'::public.coa_type, true),
  (7, 1, '3101', 'Modal Pemilik Toko', 'ekuitas'::public.coa_type, true),
  (8, 1, '4101', 'Pendapatan Penjualan Produk', 'pendapatan'::public.coa_type, true),
  (9, 1, '5101', 'Harga Pokok Penjualan (HPP)', 'hpp'::public.coa_type, true),
  (10, 1, '6101', 'Beban Komisi Marketplace', 'beban'::public.coa_type, true),
  (11, 1, '6102', 'Beban Pengemasan & Pengiriman', 'beban'::public.coa_type, true),
  (12, 1, '6103', 'Beban Listrik, Air & Internet Toko', 'beban'::public.coa_type, true),
  (13, 2, '1101', 'Kas & Rekening Bank', 'aset'::public.coa_type, true),
  (14, 2, '1101-BCA', 'Bank BCA Operasional Toko', 'aset'::public.coa_type, true),
  (15, 2, '1102', 'Piutang Usaha (Pesanan Pending)', 'aset'::public.coa_type, true),
  (16, 2, '1103', 'Persediaan Barang Dagang', 'aset'::public.coa_type, true),
  (17, 2, '2101', 'Utang Usaha / Supplier', 'liabilitas'::public.coa_type, true),
  (18, 2, '2102', 'Utang Komisi Marketplace Prelovedia', 'liabilitas'::public.coa_type, true),
  (19, 2, '3101', 'Modal Pemilik Toko', 'ekuitas'::public.coa_type, true),
  (20, 2, '4101', 'Pendapatan Penjualan Produk', 'pendapatan'::public.coa_type, true),
  (21, 2, '5101', 'Harga Pokok Penjualan (HPP)', 'hpp'::public.coa_type, true),
  (22, 2, '6101', 'Beban Komisi Marketplace', 'beban'::public.coa_type, true),
  (23, 2, '6102', 'Beban Pengemasan & Pengiriman', 'beban'::public.coa_type, true),
  (24, 3, '1101', 'Kas & Rekening Bank', 'aset'::public.coa_type, true),
  (25, 3, '1101-BCA', 'Bank BCA Operasional Toko', 'aset'::public.coa_type, true),
  (26, 3, '1102', 'Piutang Usaha (Pesanan Pending)', 'aset'::public.coa_type, true),
  (27, 3, '1103', 'Persediaan Barang Dagang', 'aset'::public.coa_type, true),
  (28, 3, '2101', 'Utang Usaha / Supplier', 'liabilitas'::public.coa_type, true),
  (29, 3, '2102', 'Utang Komisi Marketplace Prelovedia', 'liabilitas'::public.coa_type, true),
  (30, 3, '3101', 'Modal Pemilik Toko', 'ekuitas'::public.coa_type, true),
  (31, 3, '4101', 'Pendapatan Penjualan Produk', 'pendapatan'::public.coa_type, true),
  (32, 3, '5101', 'Harga Pokok Penjualan (HPP)', 'hpp'::public.coa_type, true),
  (33, 3, '6101', 'Beban Komisi Marketplace', 'beban'::public.coa_type, true),
  (34, 1, '1201', 'Peralatan & Perlengkapan Toko', 'aset'::public.coa_type, true),
  (35, 2, '1201', 'Peralatan & Perlengkapan Toko', 'aset'::public.coa_type, true),
  (36, 3, '1201', 'Peralatan & Perlengkapan Toko', 'aset'::public.coa_type, true)
ON CONFLICT (vendor_id, code) DO NOTHING;

INSERT INTO public.journal_entries (id, vendor_id, entry_number, entry_date, description, source_type, order_reference_number, status, created_by, created_at) VALUES

  (1, 1, 'JRN-202610-001', '2026-10-01'::date, 'Penyetoran modal awal tunai dan rekening bank BCA pemilik', 'manual'::public.journal_source_type, NULL, 'posted'::public.journal_status_type, 2, '2026-10-01 09:15:00'::timestamptz),
  (2, 1, 'JRN-202610-002', '2026-10-01'::date, 'Pembelian persediaan stok pakaian dan tas preloved kurasi awal', 'manual'::public.journal_source_type, NULL, 'posted'::public.journal_status_type, 2, '2026-10-01 10:00:00'::timestamptz),
  (3, 1, 'JRN-202610-003', '2026-10-02'::date, 'Penjualan Jaket Denim Vintage ref order ORD-20261001-001', 'order_ref'::public.journal_source_type, 'ORD-20261001-001', 'posted'::public.journal_status_type, 2, '2026-10-02 10:00:00'::timestamptz),
  (4, 1, 'JRN-202610-004', '2026-10-02'::date, 'Pengakuan HPP Jaket Denim Vintage ref order ORD-20261001-001', 'manual'::public.journal_source_type, 'ORD-20261001-001', 'posted'::public.journal_status_type, 2, '2026-10-02 10:15:00'::timestamptz),
  (5, 1, 'JRN-202610-005', '2026-10-03'::date, 'Pembelian perlengkapan kemasan (kardus, bubble wrap, lakban cokelat)', 'manual'::public.journal_source_type, NULL, 'posted'::public.journal_status_type, 2, '2026-10-03 11:00:00'::timestamptz),
  (6, 1, 'JRN-202610-006', '2026-10-06'::date, 'Penjualan Kemeja Linen Santai ref order ORD-20261006-003', 'order_ref'::public.journal_source_type, 'ORD-20261006-003', 'posted'::public.journal_status_type, 2, '2026-10-06 12:00:00'::timestamptz),
  (7, 1, 'JRN-202610-007', '2026-10-06'::date, 'Pengakuan HPP Kemeja Linen Santai ref order ORD-20261006-003', 'manual'::public.journal_source_type, 'ORD-20261006-003', 'posted'::public.journal_status_type, 2, '2026-10-06 12:15:00'::timestamptz),
  (8, 2, 'JRN-202610-008', '2026-10-01'::date, 'Penyetoran modal awal tunai dan rekening Bank Mandiri pemilik Budi', 'manual'::public.journal_source_type, NULL, 'posted'::public.journal_status_type, 3, '2026-10-01 10:00:00'::timestamptz),
  (9, 2, 'JRN-202610-009', '2026-10-07'::date, 'Penjualan Sony Walkman Cassette Player ref order ORD-20261007-004', 'order_ref'::public.journal_source_type, 'ORD-20261007-004', 'posted'::public.journal_status_type, 3, '2026-10-07 10:15:00'::timestamptz)
ON CONFLICT (id) DO NOTHING;

INSERT INTO public.journal_lines (id, journal_entry_id, account_id, debit, credit) VALUES

  (1, 1, 2, 2500000, 0),
  (2, 1, 7, 0, 2500000),
  (3, 2, 4, 1200000, 0),
  (4, 2, 2, 0, 1200000),
  (5, 3, 2, 185000, 0),
  (6, 3, 8, 0, 185000),
  (7, 3, 10, 9250, 0),
  (8, 3, 6, 0, 9250),
  (9, 4, 9, 110000, 0),
  (10, 4, 4, 0, 110000),
  (11, 5, 11, 75000, 0),
  (12, 5, 1, 0, 75000),
  (13, 6, 2, 95000, 0),
  (14, 6, 8, 0, 95000),
  (15, 6, 10, 4750, 0),
  (16, 6, 6, 0, 4750),
  (17, 7, 9, 55000, 0),
  (18, 7, 4, 0, 55000),
  (19, 8, 14, 3000000, 0),
  (20, 8, 19, 0, 3000000),
  (21, 9, 14, 420000, 0),
  (22, 9, 20, 0, 420000),
  (23, 9, 22, 21000, 0),
  (24, 9, 18, 0, 21000)
ON CONFLICT (id) DO NOTHING;

INSERT INTO public.favorites (id, buyer_user_id, product_id, is_active, created_at) VALUES

  (1, 5, 7, true, '2026-10-03 16:00:00'::timestamptz),
  (2, 5, 14, true, '2026-10-04 10:00:00'::timestamptz),
  (3, 6, 1, true, '2026-10-04 11:00:00'::timestamptz),
  (4, 6, 4, true, '2026-10-05 14:00:00'::timestamptz),
  (5, 7, 10, true, '2026-10-06 08:30:00'::timestamptz),
  (6, 7, 6, true, '2026-10-06 09:00:00'::timestamptz)
ON CONFLICT (buyer_user_id, product_id) DO NOTHING;

INSERT INTO public.reviews (id, buyer_user_id, product_id, order_id, rating, comment, moderation_status, created_at) VALUES

  (1, 5, 1, 1, 5, 'Kondisi barang persis sesuai foto dan deskripsi! Wanginya bersih, kancing vintage utuh, jahitan rantai rapi. Terima kasih Dina Wardrobe!', 'disetujui'::public.review_mod_status, '2026-10-02 15:00:00'::timestamptz),
  (2, 7, 9, 4, 5, 'Mekanik walkman berfungsi normal tanpa kendala! Auto-reverse responsif dan Mega Bass-nya mantap. Nostalgia kaset analog jadi hidup lagi.', 'disetujui'::public.review_mod_status, '2026-10-07 15:30:00'::timestamptz),
  (3, 6, 3, 3, 5, 'Bahan linen sejuk dan nyaman dipakai cuaca tropis. Warna sage green vintage-nya sangat estetik. Pengemasan sangat aman.', 'disetujui'::public.review_mod_status, '2026-10-06 17:00:00'::timestamptz),
  (4, 5, 8, 6, 5, 'Vinyl mulus, suara jernih bebas baret dalam maupun skipping. Seller Budi sangat ramah dan paham betul audio vintage.', 'disetujui'::public.review_mod_status, '2026-10-08 17:30:00'::timestamptz)
ON CONFLICT (id) DO NOTHING;

INSERT INTO public.notifications (id, user_id, type, title, body, target_type, target_id, is_read, created_at) VALUES

  (1, 2, 'order_new', 'Pesanan Baru Masuk', 'Pesanan #ORD-20261005-002 baru saja dibuat oleh Siti Rahma.', 'order', 2, false, '2026-10-05 10:30:00'::timestamptz),
  (2, 2, 'payment_submitted', 'Bukti Bayar Diunggah', 'Siti Rahma telah mengunggah bukti pembayaran QRIS untuk #ORD-20261005-002. Silakan verifikasi.', 'order', 2, false, '2026-10-05 11:00:00'::timestamptz),
  (3, 5, 'order_shipped', 'Pesanan Telah Dikirim', 'Pesanan #ORD-20261001-001 telah dikirim via JNE Regular (Resi: JNE-BDG-99882233).', 'order', 1, true, '2026-10-01 16:00:00'::timestamptz),
  (4, 2, 'order_paid', 'Pembayaran Diterima', 'Pesanan #ORD-20261006-003 telah diverifikasi dan siap dikemas.', 'order', 3, true, '2026-10-06 12:05:00'::timestamptz),
  (5, 5, 'order_shipped', 'Pesanan Dikirim Kurir', 'Pesanan Sony Walkman #ORD-20261007-004 telah dikirim via SiCepat REG (Resi: SICEPAT-0012938192).', 'order', 4, false, '2026-10-07 11:00:00'::timestamptz)
ON CONFLICT (id) DO NOTHING;

SELECT setval(pg_get_serial_sequence('public.banners', 'id'), COALESCE((SELECT MAX(id) FROM public.banners), 1), true);

SELECT setval(pg_get_serial_sequence('public.users', 'id'), COALESCE((SELECT MAX(id) FROM public.users), 1), true);

SELECT setval(pg_get_serial_sequence('public.vendors', 'id'), COALESCE((SELECT MAX(id) FROM public.vendors), 1), true);

SELECT setval(pg_get_serial_sequence('public.vendor_payment_methods', 'id'), COALESCE((SELECT MAX(id) FROM public.vendor_payment_methods), 1), true);

SELECT setval(pg_get_serial_sequence('public.products', 'id'), COALESCE((SELECT MAX(id) FROM public.products), 1), true);

SELECT setval(pg_get_serial_sequence('public.product_images', 'id'), COALESCE((SELECT MAX(id) FROM public.product_images), 1), true);

SELECT setval(pg_get_serial_sequence('public.orders', 'id'), COALESCE((SELECT MAX(id) FROM public.orders), 1), true);

SELECT setval(pg_get_serial_sequence('public.order_items', 'id'), COALESCE((SELECT MAX(id) FROM public.order_items), 1), true);

SELECT setval(pg_get_serial_sequence('public.payment_submissions', 'id'), COALESCE((SELECT MAX(id) FROM public.payment_submissions), 1), true);

SELECT setval(pg_get_serial_sequence('public.stock_movements', 'id'), COALESCE((SELECT MAX(id) FROM public.stock_movements), 1), true);

SELECT setval(pg_get_serial_sequence('public.accounts', 'id'), COALESCE((SELECT MAX(id) FROM public.accounts), 1), true);

SELECT setval(pg_get_serial_sequence('public.journal_entries', 'id'), COALESCE((SELECT MAX(id) FROM public.journal_entries), 1), true);

SELECT setval(pg_get_serial_sequence('public.journal_lines', 'id'), COALESCE((SELECT MAX(id) FROM public.journal_lines), 1), true);

SELECT setval(pg_get_serial_sequence('public.favorites', 'id'), COALESCE((SELECT MAX(id) FROM public.favorites), 1), true);

SELECT setval(pg_get_serial_sequence('public.reviews', 'id'), COALESCE((SELECT MAX(id) FROM public.reviews), 1), true);

SELECT setval(pg_get_serial_sequence('public.notifications', 'id'), COALESCE((SELECT MAX(id) FROM public.notifications), 1), true);
