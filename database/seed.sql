-- =====================================================================
-- ShopME & ME Rich Demo Seed Data
-- =====================================================================

USE `shopme_db`;

-- Password hash for 'password123'
-- Generated using password_hash('password123', PASSWORD_BCRYPT)
SET @PW_HASH = '$2y$10$wN1qRkWkC6tM7kI3b7B/IeY7z3P8FhJkL0Q4qM0qL5lZ9zY0wO2aK';

-- 1. Insert Users (Admin, 3 Vendors, 3 Buyers)
INSERT INTO `users` (`id`, `name`, `email`, `password_hash`, `role`, `status`) VALUES
(1, 'Administrator Platform', 'admin@shopme.test', @PW_HASH, 'admin', 'active'),
(2, 'Dina Kartika', 'dina@shopme.test', @PW_HASH, 'vendor', 'active'),
(3, 'Budi Santoso', 'budi@shopme.test', @PW_HASH, 'vendor', 'active'),
(4, 'Anita Wijaya', 'anita@shopme.test', @PW_HASH, 'vendor', 'active'),
(5, 'Raka Pratama', 'raka@shopme.test', @PW_HASH, 'buyer', 'active'),
(6, 'Siti Rahma', 'siti@shopme.test', @PW_HASH, 'buyer', 'active'),
(7, 'Dimas Aditya', 'dimas@shopme.test', @PW_HASH, 'buyer', 'active')
ON DUPLICATE KEY UPDATE `name`=VALUES(`name`);

-- 2. Insert Vendors
INSERT INTO `vendors` (`id`, `owner_user_id`, `store_name`, `description`, `whatsapp_number`, `status`) VALUES
(1, 2, 'Dina Vintage Wardrobe', 'Pakaian, tas, sweater, dan aksesori preloved kurasi istimewa dengan kejujuran kondisi terawat.', '6281234567890', 'aktif'),
(2, 3, 'Retro Budi Corner', 'Koleksi audio vintage, kamera analog 35mm, piringan hitam klasik, dan pernak-pernik retro siap pakai.', '6289876543210', 'aktif'),
(3, 4, 'Langkah Klasik & Co.', 'Spesialis sepatu boots kulit, sneakers suede vintage terawat, serta jam tangan mekanik legendaris.', '6281122334455', 'aktif')
ON DUPLICATE KEY UPDATE `store_name`=VALUES(`store_name`);

-- 3. Insert Marketplace Config
INSERT INTO `marketplace_config` (`id`, `commission_type`, `commission_value`, `updated_by`) VALUES
(1, 'percentage', 5.00, 1)
ON DUPLICATE KEY UPDATE `commission_value`=VALUES(`commission_value`);

-- 4. Insert Vendor Payment Methods
INSERT INTO `vendor_payment_methods` (`id`, `vendor_id`, `type`, `display_name`, `account_name`, `account_number`, `instructions`, `qr_image_path`, `is_active`) VALUES
(1, 1, 'bank_transfer', 'BCA Virtual / Rekening', 'Dina Kartika', '8820129381', 'Silakan transfer sesuai total tagihan dan simpan screenshot resi untuk diunggah.', NULL, 1),
(2, 1, 'qris', 'QRIS Toko Dina Wardrobe', 'Dina Vintage', 'NMID: ID1029384756', 'Scan barcode QRIS menggunakan m-Banking atau E-Wallet apa saja.', 'assets/images/qris-dina.svg', 1),
(3, 2, 'bank_transfer', 'Bank Mandiri', 'Budi Santoso', '140009876543', 'Kirim bukti pembayaran dengan mencantumkan nomor order pada catatan transfer.', NULL, 1),
(4, 2, 'ewallet', 'GoPay / OVO', 'Budi Santoso', '089876543210', 'Transfer ke nomor e-wallet Budi Santoso.', NULL, 1),
(5, 3, 'bank_transfer', 'Bank BRI', 'Anita Wijaya', '012301098765501', 'Transfer ke rekening BRI dan upload bukti transfer resmi.', NULL, 1),
(6, 3, 'qris', 'QRIS Langkah Klasik', 'Langkah Klasik Co', 'NMID: ID2039485761', 'Scan barcode QRIS dari aplikasi dompet digital atau m-Banking Anda.', 'assets/images/qris-dina.svg', 1)
ON DUPLICATE KEY UPDATE `display_name`=VALUES(`display_name`);

-- 5. Insert Products (14 Curated Preloved Products)
INSERT INTO `products` (`id`, `vendor_id`, `name`, `category`, `description`, `condition_desc`, `price`, `stock_quantity`, `status`) VALUES
-- Toko Dina
(1, 1, 'Jaket Denim Vintage 90s Oversized', 'Pakaian', 'Jaket jeans tebal khas era 90-an dengan cutting relaxed oversized. Kancing kuningan original lengkap, jahitan rantai masih sangat kokoh.', 'Bekas wajar (fading alami di bagian siku, tidak ada robek)', 185000.00, 2, 'aktif'),
(2, 1, 'Tas Kulit Sling Bag Preloved Asli', 'Tas & Aksesori', 'Tas selempang kulit sapi asli warna cokelat karamel (tan). Tali adjustable, resleting lancar, muat dompet panjang dan HP ukuran besar.', 'Mulus 92% (ada goresan halus khas kulit vintage, tanpa kelupas)', 275000.00, 1, 'aktif'),
(3, 1, 'Kemeja Linen Santai Lengan Panjang', 'Pakaian', 'Kemeja bahan katun linen premium warna sage green. Adem dipakai harian, kancing batok kelapa lengkap dan rapi.', 'Seperti Baru (hanya dipakai 2x untuk acara wisuda keluarga)', 95000.00, 4, 'aktif'),
(4, 1, 'Sweater Rajut Wool Cable Vintage', 'Pakaian', 'Sweater rajut tebal motif cable knit warna cokelat hangat (terracotta). Bahan wool lembut tidak gatal, karet pergelangan tangan elastis.', 'Sangat Baik (serat wol rapi, tidak melar, bebas noda)', 135000.00, 3, 'aktif'),
(5, 1, 'Tote Bag Kanvas Tebal Heavyweight', 'Tas & Aksesori', 'Tote bag kanvas katun tebal 16 oz warna broken white dengan kantong saku depan. Muat laptop 14 inch dan buku tebal.', 'Mulus 95% (sablon utuh, tali jinjing kuat teruji)', 65000.00, 5, 'aktif'),
(6, 1, 'Kacamata Aviator Vintage Gold Frame', 'Tas & Aksesori', 'Kacamata gaya aviator klasik dengan frame metal lapis emas dan lensa dark green berproteksi UV. Nose pad nyaman.', 'Mulus (engsel kencang, lensa bersih bebas goresan dalam)', 85000.00, 2, 'aktif'),
-- Toko Budi
(7, 2, 'Kamera Analog Canon Canonet QL17', 'Elektronik & Gadget', 'Kamera rangefinder klasik legendaris era 70-an dengan lensa 40mm f/1.7 tajam. Mekanikal shutter berfungsi di semua speed, viewfinder jernih patch fokus kontras.', 'Berfungsi Normal (body bersih minor brassing di sudut bawah)', 1450000.00, 1, 'aktif'),
(8, 2, 'Piringan Hitam Vinyl Chrisye - Badai Pasti Berlalu', 'Hobi & Koleksi', 'Vinyl reissue 180 gram album mahakarya musik Indonesia. Kondisi piringan kinclong bebas baret dalam, suara jernih tanpa skip.', 'Sangat Baik (VG+ to NM, cover luar terbungkus sleeve plastik tebal)', 350000.00, 1, 'aktif'),
(9, 2, 'Sony Walkman Cassette Player Retro', 'Elektronik & Gadget', 'Walkman pemutar kaset pita klasik dengan fitur auto-reverse dan Mega Bass. Karet belt baru diganti, play, fast-forward dan rewind lancar.', 'Baik (body lecet pemakaian wajar, mekanik 100% normal)', 420000.00, 2, 'aktif'),
(10, 2, 'Radio Tabung Kayu Vintage Wood AM/FM', 'Elektronik & Gadget', 'Radio meja berbalut kabinet kayu jati solid klasik. Penerimaan frekuensi AM/FM sangat sensitif dan suara tabung hangat khas analog.', 'Normal (suara jernih, tombol putar volume lancar tanpa kresek)', 580000.00, 1, 'aktif'),
(11, 2, 'Mesin Tik Manual Portable Brother 70s', 'Hobi & Koleksi', 'Mesin tik manual portabel lengkap dengan koper hardcase asli. Tuts ketik empuk responsif, pita ribbon hitam-merah baru diganti.', 'Sangat Baik (mekanisme lancar, bell denting berfungsi nyaring)', 650000.00, 1, 'aktif'),
-- Toko Anita
(12, 3, 'Sepatu Boots Chunky Kulit Sintetis', 'Sepatu', 'Sepatu boots hitam sol tebal 4cm, size 39. Sangat nyaman untuk jalan kaki dan gaya streetwear preloved stylish.', 'Baik (bekas pemakaian di lipatan depan, tapak sol masih sangat tebal)', 210000.00, 2, 'aktif'),
(13, 3, 'Sneakers Retro Court Suede Grey Size 42', 'Sepatu', 'Sneakers klasik bahan suede abu-abu kombinasi kulit putih. Insole empuk original, cocok untuk outfit kasual harian.', 'Mulus 88% (suede bersih terawat, outsole karet cengkeram kuat)', 290000.00, 1, 'aktif'),
(14, 3, 'Jam Tangan Seiko 5 Vintage Automatic', 'Tas & Aksesori', 'Jam tangan mekanik otomatis legendaris 21 jewels cal. 7S26. Dial putih bersih, jarum glow in the dark, rantai stainless steel original.', 'Akurasi Bagus (power reserve 36 jam normal, baret halus di bezel)', 750000.00, 1, 'aktif')
ON DUPLICATE KEY UPDATE `name`=VALUES(`name`);

-- 6. Insert Product Images (Curated High-Res Vintage Photos from Unsplash - Primary & Gallery)
INSERT INTO `product_images` (`id`, `product_id`, `image_path`, `sort_order`, `is_primary`) VALUES
(1, 1, 'https://images.unsplash.com/photo-1576995853123-5a10305d93c0?auto=format&fit=crop&w=800&h=800&q=80', 1, 1),
(2, 1, 'https://images.unsplash.com/photo-1551537482-f2075a1d41f2?auto=format&fit=crop&w=800&h=800&q=80', 2, 0),
(3, 2, 'https://images.unsplash.com/photo-1548036328-c9fa89d128fa?auto=format&fit=crop&w=800&h=800&q=80', 1, 1),
(4, 2, 'https://images.unsplash.com/photo-1590874103328-eac38a683ce7?auto=format&fit=crop&w=800&h=800&q=80', 2, 0),
(5, 3, 'https://images.unsplash.com/photo-1596755094514-f87e34085b2c?auto=format&fit=crop&w=800&h=800&q=80', 1, 1),
(6, 3, 'https://images.unsplash.com/photo-1602810318383-e386cc2a3ccf?auto=format&fit=crop&w=800&h=800&q=80', 2, 0),
(7, 4, 'https://images.unsplash.com/photo-1576871337632-b9aef4c17ab9?auto=format&fit=crop&w=800&h=800&q=80', 1, 1),
(8, 4, 'https://images.unsplash.com/photo-1620799140408-edc6dcb6d633?auto=format&fit=crop&w=800&h=800&q=80', 2, 0),
(9, 5, 'https://images.unsplash.com/photo-1597484662317-9bd7bdda2907?auto=format&fit=crop&w=800&h=800&q=80', 1, 1),
(10, 5, 'https://images.unsplash.com/photo-1544816155-12df9643f363?auto=format&fit=crop&w=800&h=800&q=80', 2, 0),
(11, 6, 'https://images.unsplash.com/photo-1511499767150-a48a237f0083?auto=format&fit=crop&w=800&h=800&q=80', 1, 1),
(12, 6, 'https://images.unsplash.com/photo-1572635196237-14b3f281503f?auto=format&fit=crop&w=800&h=800&q=80', 2, 0),
(13, 7, 'https://images.unsplash.com/photo-1526170375885-4d8ecf77b99f?auto=format&fit=crop&w=800&h=800&q=80', 1, 1),
(14, 7, 'https://images.unsplash.com/photo-1502920917128-1aa500764cbd?auto=format&fit=crop&w=800&h=800&q=80', 2, 0),
(15, 8, 'https://images.unsplash.com/photo-1539185441755-769473a23570?auto=format&fit=crop&w=800&h=800&q=80', 1, 1),
(16, 8, 'https://images.unsplash.com/photo-1603048588665-791ca8aea617?auto=format&fit=crop&w=800&h=800&q=80', 2, 0),
(17, 9, 'https://images.unsplash.com/photo-1611186871348-b1ce696e52c9?auto=format&fit=crop&w=800&h=800&q=80', 1, 1),
(18, 9, 'https://images.unsplash.com/photo-1508700115892-45ecd05ae2ad?auto=format&fit=crop&w=800&h=800&q=80', 2, 0),
(19, 10, 'https://images.unsplash.com/photo-1545454675-3531b543be5d?auto=format&fit=crop&w=800&h=800&q=80', 1, 1),
(20, 10, 'https://images.unsplash.com/photo-1593078166039-c9878df5c520?auto=format&fit=crop&w=800&h=800&q=80', 2, 0),
(21, 11, 'https://images.unsplash.com/photo-1587829741301-dc798b83add3?auto=format&fit=crop&w=800&h=800&q=80', 1, 1),
(22, 11, 'https://images.unsplash.com/photo-1505740420928-5e560c06d30e?auto=format&fit=crop&w=800&h=800&q=80', 2, 0),
(23, 12, 'https://images.unsplash.com/photo-1520639888713-7851133b1ed0?auto=format&fit=crop&w=800&h=800&q=80', 1, 1),
(24, 12, 'https://images.unsplash.com/photo-1542291026-7eec264c27ff?auto=format&fit=crop&w=800&h=800&q=80', 2, 0),
(25, 13, 'https://images.unsplash.com/photo-1595950653106-6c9ebd614d3a?auto=format&fit=crop&w=800&h=800&q=80', 1, 1),
(26, 13, 'https://images.unsplash.com/photo-1552346154-21d32810aba3?auto=format&fit=crop&w=800&h=800&q=80', 2, 0),
(27, 14, 'https://images.unsplash.com/photo-1524805444758-089113d48a6d?auto=format&fit=crop&w=800&h=800&q=80', 1, 1),
(28, 14, 'https://images.unsplash.com/photo-1522335789203-aabd1fc54bc9?auto=format&fit=crop&w=800&h=800&q=80', 2, 0)
ON DUPLICATE KEY UPDATE `image_path`=VALUES(`image_path`);

-- 7. Insert Chart of Accounts (COA) for Vendors (Template ME)
-- Toko Dina (Vendor 1)
INSERT INTO `accounts` (`id`, `vendor_id`, `code`, `name`, `account_type`, `parent_account_id`, `is_active`) VALUES
(1, 1, '1-1001', 'Kas Tunai Toko', 'aset', NULL, 1),
(2, 1, '1-1002', 'Bank BCA Toko', 'aset', NULL, 1),
(3, 1, '1-1003', 'Piutang Pembeli', 'aset', NULL, 1),
(4, 1, '1-1004', 'Persediaan Barang Dagang Preloved', 'aset', NULL, 1),
(5, 1, '2-2001', 'Hutang Usaha', 'liabilitas', NULL, 1),
(6, 1, '2-2002', 'Hutang Komisi Marketplace ShopME', 'liabilitas', NULL, 1),
(7, 1, '3-3001', 'Modal Awal Pemilik', 'ekuitas', NULL, 1),
(8, 1, '4-4001', 'Pendapatan Penjualan Barang', 'pendapatan', NULL, 1),
(9, 1, '5-5001', 'Harga Pokok Penjualan (HPP)', 'hpp', NULL, 1),
(10, 1, '6-6001', 'Beban Komisi Marketplace', 'beban', NULL, 1),
(11, 1, '6-6002', 'Beban Pengemasan & Pengiriman', 'beban', NULL, 1),
(12, 1, '6-6003', 'Beban Listrik & Internet Toko', 'beban', NULL, 1),
-- Toko Budi (Vendor 2)
(13, 2, '1-1001', 'Kas Tunai Toko', 'aset', NULL, 1),
(14, 2, '1-1002', 'Bank Mandiri Toko', 'aset', NULL, 1),
(15, 2, '1-1003', 'Piutang Pembeli', 'aset', NULL, 1),
(16, 2, '1-1004', 'Persediaan Koleksi Retro', 'aset', NULL, 1),
(17, 2, '2-2001', 'Hutang Usaha', 'liabilitas', NULL, 1),
(18, 2, '2-2002', 'Hutang Komisi Marketplace ShopME', 'liabilitas', NULL, 1),
(19, 2, '3-3001', 'Modal Awal Budi', 'ekuitas', NULL, 1),
(20, 2, '4-4001', 'Pendapatan Penjualan Hobi', 'pendapatan', NULL, 1),
(21, 2, '5-5001', 'Harga Pokok Penjualan (HPP)', 'hpp', NULL, 1),
(22, 2, '6-6001', 'Beban Komisi Marketplace', 'beban', NULL, 1),
(23, 2, '6-6002', 'Beban Pengemasan & Pengiriman', 'beban', NULL, 1),
-- Toko Anita (Vendor 3)
(24, 3, '1-1001', 'Kas Tunai Toko', 'aset', NULL, 1),
(25, 3, '1-1002', 'Bank BRI Toko', 'aset', NULL, 1),
(26, 3, '1-1003', 'Piutang Pembeli', 'aset', NULL, 1),
(27, 3, '1-1004', 'Persediaan Sepatu & Aksesori', 'aset', NULL, 1),
(28, 3, '2-2001', 'Hutang Usaha', 'liabilitas', NULL, 1),
(29, 3, '2-2002', 'Hutang Komisi Marketplace ShopME', 'liabilitas', NULL, 1),
(30, 3, '3-3001', 'Modal Awal Anita', 'ekuitas', NULL, 1),
(31, 3, '4-4001', 'Pendapatan Penjualan Sepatu', 'pendapatan', NULL, 1),
(32, 3, '5-5001', 'Harga Pokok Penjualan (HPP)', 'hpp', NULL, 1),
(33, 3, '6-6001', 'Beban Komisi Marketplace', 'beban', NULL, 1)
ON DUPLICATE KEY UPDATE `name`=VALUES(`name`);

-- 8. Insert Orders Covering All Real States
-- Order 1: Selesai
INSERT INTO `orders` (`id`, `order_number`, `buyer_user_id`, `vendor_id`, `recipient_name`, `recipient_phone`, `shipping_address`, `shipping_notes`, `subtotal`, `commission_rate_snapshot`, `commission_amount`, `total`, `order_status`, `payment_status`, `courier_name`, `tracking_number`) VALUES
(1, 'ORD-20261001-001', 5, 1, 'Raka Pratama', '081299887766', 'Jl. Sukajadi No. 42, Sukajadi, Kota Bandung 40161', 'Tolong packing bubble wrap rapi ya kak.', 185000.00, 5.00, 9250.00, 185000.00, 'selesai', 'diterima', 'JNE Regular', 'JNE-BDG-99882233'),
(2, 'ORD-20261005-002', 6, 1, 'Siti Rahma', '085711223344', 'Jl. Tebet Raya No. 18, Jakarta Selatan 12820', 'Jangan ditekuk saat packing.', 275000.00, 5.00, 13750.00, 275000.00, 'menunggu_konfirmasi', 'menunggu_verifikasi', NULL, NULL),
(3, 'ORD-20261006-003', 7, 1, 'Dimas Aditya', '081377889900', 'Jl. Kaliurang KM 5.5 No. 12, Sleman, DI Yogyakarta 55281', 'Mohon dicek kancingnya sebelum dikirim.', 95000.00, 5.00, 4750.00, 95000.00, 'diproses', 'diterima', NULL, NULL),
(4, 'ORD-20261007-004', 5, 2, 'Raka Pratama', '081299887766', 'Jl. Sukajadi No. 42, Sukajadi, Kota Bandung 40161', 'Walkman mohon dilapisi kardus tebal.', 420000.00, 5.00, 21000.00, 420000.00, 'dikirim', 'diterima', 'SiCepat REG', 'SICEPAT-0012938192'),
(5, 'ORD-20261008-005', 6, 3, 'Siti Rahma', '085711223344', 'Jl. Tebet Raya No. 18, Jakarta Selatan 12820', 'Pastikan size 39 ya kak.', 210000.00, 5.00, 10500.00, 210000.00, 'menunggu_pembayaran', 'belum_dibayar', NULL, NULL),
(6, 'ORD-20261008-006', 7, 2, 'Dimas Aditya', '081377889900', 'Jl. Kaliurang KM 5.5 No. 12, Sleman, DI Yogyakarta 55281', 'Packing vinyl pakai pizza box.', 350000.00, 5.00, 17500.00, 350000.00, 'dibatalkan', 'ditolak', NULL, NULL);

-- Order Items
INSERT INTO `order_items` (`id`, `order_id`, `product_id`, `product_name_snapshot`, `unit_price_snapshot`, `quantity`, `line_total`) VALUES
(1, 1, 1, 'Jaket Denim Vintage 90s Oversized', 185000.00, 1, 185000.00),
(2, 2, 2, 'Tas Kulit Sling Bag Preloved Asli', 275000.00, 1, 275000.00),
(3, 3, 3, 'Kemeja Linen Santai Lengan Panjang', 95000.00, 1, 95000.00),
(4, 4, 9, 'Sony Walkman Cassette Player Retro', 420000.00, 1, 420000.00),
(5, 5, 12, 'Sepatu Boots Chunky Kulit Sintetis', 210000.00, 1, 210000.00),
(6, 6, 8, 'Piringan Hitam Vinyl Chrisye - Badai Pasti Berlalu', 350000.00, 1, 350000.00);

-- Payment Submissions
INSERT INTO `payment_submissions` (`id`, `order_id`, `method_snapshot`, `proof_path`, `notes`, `status`, `reviewed_by`, `reviewed_at`, `review_note`) VALUES
(1, 1, 'BCA Virtual / Rekening (8820129381)', 'assets/images/proof-sample.svg', 'Transfer via BCA Mobile ref: 9021983', 'diterima', 2, NOW(), 'Pembayaran sebesar Rp 185.000 sudah masuk rekening BCA toko.'),
(2, 2, 'QRIS Toko Dina Wardrobe', 'assets/images/proof-qris.svg', 'Sudah bayar via QRIS Gopay atas nama Siti Rahma', 'menunggu_verifikasi', NULL, NULL, NULL),
(3, 3, 'BCA Virtual / Rekening (8820129381)', 'assets/images/proof-sample.svg', 'Transfer m-BCA ref: 88192019', 'diterima', 2, NOW(), 'Dana Rp 95.000 telah masuk. Segera dikemas.'),
(4, 4, 'Bank Mandiri (140009876543)', 'assets/images/proof-sample.svg', 'Transfer Mandiri Livin ref: 772819', 'diterima', 3, NOW(), 'Pembayaran Rp 420.000 valid dan diterima.'),
(5, 6, 'Bank Mandiri (140009876543)', 'assets/images/proof-sample.svg', 'Transfer ATM Mandiri', 'ditolak', 3, NOW(), 'Nominal pada resi (Rp 300.000) kurang dari total tagihan pesanan Rp 350.000. Hubungi via WA toko untuk pengembalian dana.');

-- 9. Insert Stock Movements
INSERT INTO `stock_movements` (`id`, `vendor_id`, `product_id`, `movement_type`, `quantity`, `reference_type`, `reference_id`, `reason`, `created_by`) VALUES
(1, 1, 1, 'stok_awal', 3, 'initial_stock', NULL, 'Pemasukan stok awal jaket denim kurasi vintage', 2),
(2, 1, 1, 'penjualan', -1, 'order', 1, 'Pengurangan stok order ORD-20261001-001', 2),
(3, 1, 2, 'stok_awal', 2, 'initial_stock', NULL, 'Pemasukan stok awal tas kulit kurasi', 2),
(4, 1, 2, 'penjualan', -1, 'order', 2, 'Pengurangan stok order ORD-20261005-002', 2),
(5, 1, 3, 'stok_awal', 5, 'initial_stock', NULL, 'Stok awal kemeja linen', 2),
(6, 1, 3, 'penjualan', -1, 'order', 3, 'Pengurangan stok order ORD-20261006-003', 2),
(7, 1, 4, 'stok_awal', 3, 'initial_stock', NULL, 'Stok awal sweater rajut', 2),
(8, 1, 5, 'stok_awal', 5, 'initial_stock', NULL, 'Stok awal tote bag kanvas', 2),
(9, 1, 6, 'stok_awal', 2, 'initial_stock', NULL, 'Stok awal kacamata aviator', 2),
(10, 2, 7, 'stok_awal', 1, 'initial_stock', NULL, 'Koleksi kamera siap jual', 3),
(11, 2, 8, 'stok_awal', 1, 'initial_stock', NULL, 'Koleksi vinyl siap jual', 3),
(12, 2, 9, 'stok_awal', 3, 'initial_stock', NULL, 'Stok awal Sony Walkman retro', 3),
(13, 2, 9, 'penjualan', -1, 'order', 4, 'Pengurangan stok order ORD-20261007-004', 3),
(14, 2, 10, 'stok_awal', 1, 'initial_stock', NULL, 'Stok awal radio tabung vintage', 3),
(15, 2, 11, 'stok_awal', 1, 'initial_stock', NULL, 'Stok awal mesin tik portable Brother', 3),
(16, 3, 12, 'stok_awal', 2, 'initial_stock', NULL, 'Stok awal sepatu boots', 4),
(17, 3, 13, 'stok_awal', 1, 'initial_stock', NULL, 'Stok awal sneakers suede', 4),
(18, 3, 14, 'stok_awal', 1, 'initial_stock', NULL, 'Stok awal jam tangan Seiko 5', 4);

-- 10. Insert ME Journal Entries (Seimbang Debit = Kredit)
INSERT INTO `journal_entries` (`id`, `vendor_id`, `entry_number`, `entry_date`, `description`, `source_type`, `order_reference_number`, `status`, `created_by`) VALUES
(1, 1, 'JRN-202610-001', '2026-10-01', 'Penyetoran modal awal tunai dan rekening bank BCA pemilik', 'manual', NULL, 'posted', 2),
(2, 1, 'JRN-202610-002', '2026-10-01', 'Pembelian persediaan stok pakaian dan tas preloved kurasi awal', 'manual', NULL, 'posted', 2),
(3, 1, 'JRN-202610-003', '2026-10-02', 'Penjualan Jaket Denim Vintage ref order ORD-20261001-001', 'order_ref', 'ORD-20261001-001', 'posted', 2),
(4, 1, 'JRN-202610-004', '2026-10-02', 'Pengakuan HPP Jaket Denim Vintage ref order ORD-20261001-001', 'manual', 'ORD-20261001-001', 'posted', 2),
(5, 1, 'JRN-202610-005', '2026-10-03', 'Pembelian perlengkapan kemasan (kardus, bubble wrap, lakban cokelat)', 'manual', NULL, 'posted', 2),
(6, 1, 'JRN-202610-006', '2026-10-06', 'Penjualan Kemeja Linen Santai ref order ORD-20261006-003', 'order_ref', 'ORD-20261006-003', 'posted', 2),
(7, 1, 'JRN-202610-007', '2026-10-06', 'Pengakuan HPP Kemeja Linen Santai ref order ORD-20261006-003', 'manual', 'ORD-20261006-003', 'posted', 2),
(8, 2, 'JRN-202610-008', '2026-10-01', 'Penyetoran modal awal tunai dan rekening Bank Mandiri pemilik Budi', 'manual', NULL, 'posted', 3),
(9, 2, 'JRN-202610-009', '2026-10-07', 'Penjualan Sony Walkman Cassette Player ref order ORD-20261007-004', 'order_ref', 'ORD-20261007-004', 'posted', 3);

INSERT INTO `journal_lines` (`id`, `journal_entry_id`, `account_id`, `debit`, `credit`) VALUES
(1, 1, 2, 2500000.00, 0.00),
(2, 1, 7, 0.00, 2500000.00),
(3, 2, 4, 1200000.00, 0.00),
(4, 2, 2, 0.00, 1200000.00),
(5, 3, 2, 185000.00, 0.00),
(6, 3, 8, 0.00, 185000.00),
(7, 3, 10, 9250.00, 0.00),
(8, 3, 6, 0.00, 9250.00),
(9, 4, 9, 110000.00, 0.00),
(10, 4, 4, 0.00, 110000.00),
(11, 5, 11, 75000.00, 0.00),
(12, 5, 1, 0.00, 75000.00),
(13, 6, 2, 95000.00, 0.00),
(14, 6, 8, 0.00, 95000.00),
(15, 6, 10, 4750.00, 0.00),
(16, 6, 6, 0.00, 4750.00),
(17, 7, 9, 55000.00, 0.00),
(18, 7, 4, 0.00, 55000.00),
(19, 8, 14, 3000000.00, 0.00),
(20, 8, 19, 0.00, 3000000.00),
(21, 9, 14, 420000.00, 0.00),
(22, 9, 20, 0.00, 420000.00),
(23, 9, 22, 21000.00, 0.00),
(24, 9, 18, 0.00, 21000.00);

-- 11. Insert Favorites & Reviews
INSERT INTO `favorites` (`id`, `buyer_user_id`, `product_id`) VALUES
(1, 5, 7),
(2, 5, 14),
(3, 6, 1),
(4, 6, 4),
(5, 7, 10),
(6, 7, 6);

INSERT INTO `reviews` (`id`, `buyer_user_id`, `product_id`, `order_id`, `rating`, `comment`, `moderation_status`) VALUES
(1, 5, 1, 1, 5, 'Kondisi barang persis sesuai foto dan deskripsi! Wanginya bersih, kancing vintage utuh, jahitan rantai rapi. Terima kasih Dina Wardrobe!', 'disetujui'),
(2, 7, 9, 4, 5, 'Mekanik walkman berfungsi normal tanpa kendala! Auto-reverse responsif dan Mega Bass-nya mantap. Nostalgia kaset analog jadi hidup lagi.', 'disetujui'),
(3, 6, 3, 3, 5, 'Bahan linen sejuk dan nyaman dipakai cuaca tropis. Warna sage green vintage-nya sangat estetik. Pengemasan sangat aman.', 'disetujui'),
(4, 5, 8, 6, 5, 'Vinyl mulus, suara jernih bebas baret dalam maupun skipping. Seller Budi sangat ramah dan paham betul audio vintage.', 'disetujui');

-- 12. Insert In-App Notifications
INSERT INTO `notifications` (`id`, `user_id`, `type`, `title`, `body`, `target_type`, `target_id`) VALUES
(1, 2, 'order_new', 'Pesanan Baru Masuk', 'Pesanan #ORD-20261005-002 baru saja dibuat oleh Siti Rahma.', 'order', 2),
(2, 2, 'payment_submitted', 'Bukti Bayar Diunggah', 'Siti Rahma telah mengunggah bukti pembayaran QRIS untuk #ORD-20261005-002. Silakan verifikasi.', 'order', 2),
(3, 5, 'order_shipped', 'Pesanan Telah Dikirim', 'Pesanan #ORD-20261001-001 telah dikirim via JNE Regular (Resi: JNE-BDG-99882233).', 'order', 1),
(4, 2, 'order_paid', 'Pembayaran Diterima', 'Pesanan #ORD-20261006-003 telah diverifikasi dan siap dikemas.', 'order', 3),
(5, 5, 'order_shipped', 'Pesanan Dikirim Kurir', 'Pesanan Sony Walkman #ORD-20261007-004 telah dikirim via SiCepat REG (Resi: SICEPAT-0012938192).', 'order', 4);
