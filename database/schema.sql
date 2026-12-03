-- =====================================================================
-- ShopME & ME Database Schema
-- MySQL 5.7+ / 8.0+ Compatible
-- Character Set: utf8mb4, Collation: utf8mb4_unicode_ci
-- =====================================================================

CREATE DATABASE IF NOT EXISTS `shopme_db` CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci;
USE `shopme_db`;

-- 1. Tabel Users
CREATE TABLE IF NOT EXISTS `users` (
    `id` INT AUTO_INCREMENT PRIMARY KEY,
    `name` VARCHAR(100) NOT NULL,
    `email` VARCHAR(120) NOT NULL UNIQUE,
    `phone` VARCHAR(30) NULL,
    `password_hash` VARCHAR(255) NOT NULL,
    `role` ENUM('buyer', 'vendor', 'admin') NOT NULL DEFAULT 'buyer',
    `status` ENUM('active', 'suspended') NOT NULL DEFAULT 'active',
    `city` VARCHAR(80) NULL,
    `shipping_address` TEXT NULL,
    `created_at` TIMESTAMP DEFAULT CURRENT_TIMESTAMP,
    `updated_at` TIMESTAMP DEFAULT CURRENT_TIMESTAMP ON UPDATE CURRENT_TIMESTAMP,
    INDEX `idx_users_role` (`role`),
    INDEX `idx_users_status` (`status`),
    INDEX `idx_users_phone` (`phone`)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_unicode_ci;

-- 2. Tabel Vendors (Toko Penjual)
CREATE TABLE IF NOT EXISTS `vendors` (
    `id` INT AUTO_INCREMENT PRIMARY KEY,
    `owner_user_id` INT NOT NULL UNIQUE,
    `store_name` VARCHAR(100) NOT NULL,
    `specialty` VARCHAR(60) NULL,
    `description` TEXT NULL,
    `whatsapp_number` VARCHAR(30) NULL,
    `city` VARCHAR(80) NULL,
    `status` ENUM('aktif', 'cuti', 'tutup', 'ditangguhkan') NOT NULL DEFAULT 'aktif',
    `created_at` TIMESTAMP DEFAULT CURRENT_TIMESTAMP,
    `updated_at` TIMESTAMP DEFAULT CURRENT_TIMESTAMP ON UPDATE CURRENT_TIMESTAMP,
    FOREIGN KEY (`owner_user_id`) REFERENCES `users`(`id`) ON DELETE CASCADE,
    INDEX `idx_vendors_status` (`status`)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_unicode_ci;

-- 3. Tabel Vendor Payment Methods (Metode Pembayaran Manual)
CREATE TABLE IF NOT EXISTS `vendor_payment_methods` (
    `id` INT AUTO_INCREMENT PRIMARY KEY,
    `vendor_id` INT NOT NULL,
    `type` ENUM('bank_transfer', 'ewallet', 'qris') NOT NULL DEFAULT 'bank_transfer',
    `display_name` VARCHAR(100) NOT NULL, -- Contoh: Bank BCA, Gopay, QRIS Toko
    `account_name` VARCHAR(100) NOT NULL, -- Nama Pemilik Rekening
    `account_number` VARCHAR(100) NULL,   -- Nomor Rekening/No HP
    `instructions` TEXT NULL,             -- Catatan instruksi transfer
    `qr_image_path` VARCHAR(255) NULL,    -- Gambar QRIS jika ada
    `is_active` TINYINT(1) NOT NULL DEFAULT 1,
    `created_at` TIMESTAMP DEFAULT CURRENT_TIMESTAMP,
    FOREIGN KEY (`vendor_id`) REFERENCES `vendors`(`id`) ON DELETE CASCADE,
    INDEX `idx_payment_vendor` (`vendor_id`, `is_active`)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_unicode_ci;

-- 4. Tabel Products (Katalog Barang Preloved)
CREATE TABLE IF NOT EXISTS `products` (
    `id` INT AUTO_INCREMENT PRIMARY KEY,
    `vendor_id` INT NOT NULL,
    `name` VARCHAR(200) NOT NULL,
    `category` VARCHAR(50) NOT NULL DEFAULT 'Umum',
    `description` TEXT NOT NULL,
    `condition_desc` VARCHAR(100) NOT NULL DEFAULT 'Baik', -- Kondisi: Mulus 95%, Bekas Wajar, Seperti Baru
    `price` DECIMAL(12, 2) NOT NULL DEFAULT 0.00,
    `stock_quantity` INT NOT NULL DEFAULT 1,
    `has_variants` TINYINT(1) NOT NULL DEFAULT 0,
    `variant_name` VARCHAR(50) NULL, -- Contoh: Ukuran, Warna, Model Lensa, Edisi, dsb.
    `variants_json` TEXT NULL,       -- Array JSON [{id, name, price_diff, stock}]
    `status` ENUM('aktif', 'draft', 'diarsipkan') NOT NULL DEFAULT 'aktif',
    `created_at` TIMESTAMP DEFAULT CURRENT_TIMESTAMP,
    `updated_at` TIMESTAMP DEFAULT CURRENT_TIMESTAMP ON UPDATE CURRENT_TIMESTAMP,
    FOREIGN KEY (`vendor_id`) REFERENCES `vendors`(`id`) ON DELETE CASCADE,
    INDEX `idx_products_vendor` (`vendor_id`),
    INDEX `idx_products_status` (`status`),
    INDEX `idx_products_category` (`category`)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_unicode_ci;

-- 5. Tabel Product Images (Multi-Foto dengan Cropping)
CREATE TABLE IF NOT EXISTS `product_images` (
    `id` INT AUTO_INCREMENT PRIMARY KEY,
    `product_id` INT NOT NULL,
    `image_path` VARCHAR(255) NOT NULL,
    `sort_order` INT NOT NULL DEFAULT 0,
    `is_primary` TINYINT(1) NOT NULL DEFAULT 0,
    `created_at` TIMESTAMP DEFAULT CURRENT_TIMESTAMP,
    FOREIGN KEY (`product_id`) REFERENCES `products`(`id`) ON DELETE CASCADE,
    INDEX `idx_pimages_product` (`product_id`, `is_primary`)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_unicode_ci;

-- 6. Tabel Orders (Pesanan Single-Vendor)
CREATE TABLE IF NOT EXISTS `orders` (
    `id` INT AUTO_INCREMENT PRIMARY KEY,
    `order_number` VARCHAR(50) NOT NULL UNIQUE,
    `buyer_user_id` INT NOT NULL,
    `vendor_id` INT NOT NULL,
    `recipient_name` VARCHAR(100) NOT NULL,
    `recipient_phone` VARCHAR(30) NOT NULL,
    `shipping_address` TEXT NOT NULL,
    `shipping_notes` TEXT NULL,
    `subtotal` DECIMAL(12, 2) NOT NULL DEFAULT 0.00,
    `commission_rate_snapshot` DECIMAL(5, 2) NOT NULL DEFAULT 5.00, -- Persentase, misal 5.00%
    `commission_amount` DECIMAL(12, 2) NOT NULL DEFAULT 0.00,       -- Nilai komisi marketplace
    `total` DECIMAL(12, 2) NOT NULL DEFAULT 0.00,                  -- Total dibayar buyer
    `order_status` ENUM('menunggu_pembayaran', 'menunggu_konfirmasi', 'diproses', 'dikirim', 'mengajukan_retur', 'retur', 'selesai', 'dibatalkan') NOT NULL DEFAULT 'menunggu_pembayaran',
    `payment_status` ENUM('belum_dibayar', 'menunggu_verifikasi', 'diterima', 'ditolak') NOT NULL DEFAULT 'belum_dibayar',
    `courier_name` VARCHAR(50) NULL,
    `tracking_number` VARCHAR(100) NULL,
    `rejection_reason` TEXT NULL,
    `auto_completed` TINYINT(1) NOT NULL DEFAULT 0,
    `completed_at` TIMESTAMP NULL,
    `created_at` TIMESTAMP DEFAULT CURRENT_TIMESTAMP,
    `updated_at` TIMESTAMP DEFAULT CURRENT_TIMESTAMP ON UPDATE CURRENT_TIMESTAMP,
    FOREIGN KEY (`buyer_user_id`) REFERENCES `users`(`id`),
    FOREIGN KEY (`vendor_id`) REFERENCES `vendors`(`id`),
    INDEX `idx_orders_buyer` (`buyer_user_id`),
    INDEX `idx_orders_vendor` (`vendor_id`),
    INDEX `idx_orders_status` (`order_status`),
    INDEX `idx_orders_payment` (`payment_status`)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_unicode_ci;

-- 7. Tabel Order Items (Snapshot Produk & Harga Saat Transaksi)
CREATE TABLE IF NOT EXISTS `order_items` (
    `id` INT AUTO_INCREMENT PRIMARY KEY,
    `order_id` INT NOT NULL,
    `product_id` INT NOT NULL,
    `product_name_snapshot` VARCHAR(200) NOT NULL,
    `unit_price_snapshot` DECIMAL(12, 2) NOT NULL DEFAULT 0.00,
    `variant_name_snapshot` VARCHAR(100) NULL,
    `quantity` INT NOT NULL DEFAULT 1,
    `line_total` DECIMAL(12, 2) NOT NULL DEFAULT 0.00,
    FOREIGN KEY (`order_id`) REFERENCES `orders`(`id`) ON DELETE CASCADE,
    FOREIGN KEY (`product_id`) REFERENCES `products`(`id`),
    INDEX `idx_oitems_order` (`order_id`)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_unicode_ci;

-- 8. Tabel Payment Submissions (Unggah Bukti Bayar Manual)
CREATE TABLE IF NOT EXISTS `payment_submissions` (
    `id` INT AUTO_INCREMENT PRIMARY KEY,
    `order_id` INT NOT NULL,
    `method_snapshot` VARCHAR(150) NOT NULL,
    `proof_path` VARCHAR(255) NOT NULL,
    `notes` TEXT NULL,
    `status` ENUM('menunggu_verifikasi', 'diterima', 'ditolak') NOT NULL DEFAULT 'menunggu_verifikasi',
    `reviewed_by` INT NULL,
    `reviewed_at` DATETIME NULL,
    `review_note` TEXT NULL,
    `created_at` TIMESTAMP DEFAULT CURRENT_TIMESTAMP,
    FOREIGN KEY (`order_id`) REFERENCES `orders`(`id`) ON DELETE CASCADE,
    FOREIGN KEY (`reviewed_by`) REFERENCES `users`(`id`),
    INDEX `idx_psub_order` (`order_id`)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_unicode_ci;

-- 9. Tabel Stock Movements (Persediaan & Mutasi Stok)
CREATE TABLE IF NOT EXISTS `stock_movements` (
    `id` INT AUTO_INCREMENT PRIMARY KEY,
    `vendor_id` INT NOT NULL,
    `product_id` INT NOT NULL,
    `movement_type` ENUM('stok_awal', 'penjualan', 'pembatalan', 'penyesuaian') NOT NULL,
    `quantity` INT NOT NULL, -- Positif untuk penambahan, negatif untuk pengurangan
    `reference_type` VARCHAR(50) NULL, -- Misal: 'order', 'manual_adjustment'
    `reference_id` INT NULL,
    `reason` VARCHAR(255) NOT NULL,
    `created_by` INT NOT NULL,
    `created_at` TIMESTAMP DEFAULT CURRENT_TIMESTAMP,
    FOREIGN KEY (`vendor_id`) REFERENCES `vendors`(`id`) ON DELETE CASCADE,
    FOREIGN KEY (`product_id`) REFERENCES `products`(`id`) ON DELETE CASCADE,
    FOREIGN KEY (`created_by`) REFERENCES `users`(`id`),
    INDEX `idx_smove_vendor_prod` (`vendor_id`, `product_id`)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_unicode_ci;

-- 10. Tabel Accounts (COA - Chart of Accounts Terisolasi per Vendor)
CREATE TABLE IF NOT EXISTS `accounts` (
    `id` INT AUTO_INCREMENT PRIMARY KEY,
    `vendor_id` INT NOT NULL,
    `code` VARCHAR(20) NOT NULL,
    `name` VARCHAR(100) NOT NULL,
    `account_type` ENUM('aset', 'liabilitas', 'ekuitas', 'pendapatan', 'hpp', 'beban') NOT NULL,
    `parent_account_id` INT NULL,
    `is_active` TINYINT(1) NOT NULL DEFAULT 1,
    `created_at` TIMESTAMP DEFAULT CURRENT_TIMESTAMP,
    FOREIGN KEY (`vendor_id`) REFERENCES `vendors`(`id`) ON DELETE CASCADE,
    FOREIGN KEY (`parent_account_id`) REFERENCES `accounts`(`id`) ON DELETE SET NULL,
    UNIQUE KEY `unique_vendor_code` (`vendor_id`, `code`),
    INDEX `idx_acc_vendor` (`vendor_id`, `account_type`, `is_active`)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_unicode_ci;

-- 11. Tabel Journal Entries (Jurnal Manual ME Vendor)
CREATE TABLE IF NOT EXISTS `journal_entries` (
    `id` INT AUTO_INCREMENT PRIMARY KEY,
    `vendor_id` INT NOT NULL,
    `entry_number` VARCHAR(50) NOT NULL,
    `entry_date` DATE NOT NULL,
    `description` VARCHAR(255) NOT NULL,
    `source_type` ENUM('manual', 'order_ref') NOT NULL DEFAULT 'manual',
    `order_reference_number` VARCHAR(50) NULL,
    `status` ENUM('posted', 'draft') NOT NULL DEFAULT 'posted',
    `posted_at` TIMESTAMP DEFAULT CURRENT_TIMESTAMP,
    `created_by` INT NOT NULL,
    `created_at` TIMESTAMP DEFAULT CURRENT_TIMESTAMP,
    FOREIGN KEY (`vendor_id`) REFERENCES `vendors`(`id`) ON DELETE CASCADE,
    FOREIGN KEY (`created_by`) REFERENCES `users`(`id`),
    UNIQUE KEY `unique_vendor_entry_num` (`vendor_id`, `entry_number`),
    INDEX `idx_journal_vendor_date` (`vendor_id`, `entry_date`)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_unicode_ci;

-- 12. Tabel Journal Lines (Baris Debit/Kredit Seimbang)
CREATE TABLE IF NOT EXISTS `journal_lines` (
    `id` INT AUTO_INCREMENT PRIMARY KEY,
    `journal_entry_id` INT NOT NULL,
    `account_id` INT NOT NULL,
    `debit` DECIMAL(12, 2) NOT NULL DEFAULT 0.00,
    `credit` DECIMAL(12, 2) NOT NULL DEFAULT 0.00,
    FOREIGN KEY (`journal_entry_id`) REFERENCES `journal_entries`(`id`) ON DELETE CASCADE,
    FOREIGN KEY (`account_id`) REFERENCES `accounts`(`id`),
    INDEX `idx_jlines_entry` (`journal_entry_id`),
    INDEX `idx_jlines_account` (`account_id`)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_unicode_ci;

-- 13. Tabel Favorites (Wishlist Pembeli)
CREATE TABLE IF NOT EXISTS `favorites` (
    `id` INT AUTO_INCREMENT PRIMARY KEY,
    `buyer_user_id` INT NOT NULL,
    `product_id` INT NOT NULL,
    `created_at` TIMESTAMP DEFAULT CURRENT_TIMESTAMP,
    FOREIGN KEY (`buyer_user_id`) REFERENCES `users`(`id`) ON DELETE CASCADE,
    FOREIGN KEY (`product_id`) REFERENCES `products`(`id`) ON DELETE CASCADE,
    UNIQUE KEY `unique_buyer_product` (`buyer_user_id`, `product_id`),
    INDEX `idx_fav_buyer` (`buyer_user_id`)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_unicode_ci;

-- 14. Tabel Reviews (Rating & Ulasan Order Selesai)
CREATE TABLE IF NOT EXISTS `reviews` (
    `id` INT AUTO_INCREMENT PRIMARY KEY,
    `buyer_user_id` INT NOT NULL,
    `product_id` INT NOT NULL,
    `order_id` INT NOT NULL,
    `rating` TINYINT(1) NOT NULL, -- Nilai 1 - 5
    `comment` TEXT NOT NULL,
    `moderation_status` ENUM('disetujui', 'menunggu', 'ditolak') NOT NULL DEFAULT 'disetujui',
    `created_at` TIMESTAMP DEFAULT CURRENT_TIMESTAMP,
    FOREIGN KEY (`buyer_user_id`) REFERENCES `users`(`id`) ON DELETE CASCADE,
    FOREIGN KEY (`product_id`) REFERENCES `products`(`id`) ON DELETE CASCADE,
    FOREIGN KEY (`order_id`) REFERENCES `orders`(`id`) ON DELETE CASCADE,
    UNIQUE KEY `unique_order_review` (`order_id`, `product_id`),
    INDEX `idx_reviews_product` (`product_id`, `moderation_status`)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_unicode_ci;

-- 15. Tabel Marketplace Config (Pengaturan Platform Admin)
CREATE TABLE IF NOT EXISTS `marketplace_config` (
    `id` INT AUTO_INCREMENT PRIMARY KEY,
    `commission_type` VARCHAR(20) NOT NULL DEFAULT 'percentage',
    `commission_value` DECIMAL(5, 2) NOT NULL DEFAULT 5.00,
    `updated_by` INT NULL,
    `updated_at` TIMESTAMP DEFAULT CURRENT_TIMESTAMP ON UPDATE CURRENT_TIMESTAMP,
    FOREIGN KEY (`updated_by`) REFERENCES `users`(`id`)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_unicode_ci;

-- 16. Tabel Notifications (In-App Notifications)
CREATE TABLE IF NOT EXISTS `notifications` (
    `id` INT AUTO_INCREMENT PRIMARY KEY,
    `user_id` INT NOT NULL,
    `type` VARCHAR(50) NOT NULL,
    `title` VARCHAR(150) NOT NULL,
    `body` TEXT NOT NULL,
    `target_type` VARCHAR(50) NULL,
    `target_id` INT NULL,
    `is_read` TINYINT(1) NOT NULL DEFAULT 0,
    `created_at` TIMESTAMP DEFAULT CURRENT_TIMESTAMP,
    FOREIGN KEY (`user_id`) REFERENCES `users`(`id`) ON DELETE CASCADE,
    INDEX `idx_notif_user` (`user_id`, `is_read`)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_unicode_ci;

-- 17. Tabel Audit Logs
CREATE TABLE IF NOT EXISTS `audit_logs` (
    `id` INT AUTO_INCREMENT PRIMARY KEY,
    `actor_user_id` INT NOT NULL,
    `vendor_id` INT NULL,
    `action` VARCHAR(100) NOT NULL,
    `entity_type` VARCHAR(50) NOT NULL,
    `entity_id` INT NULL,
    `details` TEXT NULL,
    `created_at` TIMESTAMP DEFAULT CURRENT_TIMESTAMP,
    FOREIGN KEY (`actor_user_id`) REFERENCES `users`(`id`),
    INDEX `idx_audit_actor` (`actor_user_id`),
    INDEX `idx_audit_vendor` (`vendor_id`)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_unicode_ci;
