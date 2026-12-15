-- Migration: Replace off-topic/broken/branded product & banner photos and switch Escrow placeholder to simulation format
-- Fixes:
-- 1. Product #9 (Sony Walkman Cassette Player Retro): replace MacBook laptop photo with assets/images/sony-walkman.svg
-- 2. Product #5 (Tote Bag Kanvas Tebal Heavyweight): replace broken 404 Unsplash photo with verified canvas tote bag photo
-- 3. Banner #3 & Product #2: remove branded Gucci GG photo; align Banner #3 with real Jaket Denim Vintage photo
-- 4. Marketplace Escrow placeholder: change sample account 8820194500 to clearly labeled simulation format 0000-0000-00
-- 5. Demo Order #3 (dimas@shopme.test, Kemeja Linen): align recipient phone & address with buyer profile for consistency

UPDATE public.product_images
SET image_path = 'assets/images/sony-walkman.svg'
WHERE product_id = 9;

UPDATE public.product_images
SET image_path = 'https://images.unsplash.com/photo-1544816155-12df9643f363?auto=format&fit=crop&w=800&h=800&q=80'
WHERE id = 9
  AND product_id = 5;

UPDATE public.product_images
SET image_path = 'assets/images/leather-bag.svg'
WHERE product_id = 2;

UPDATE public.banners
SET title = 'Jaket Denim & Gaya Vintage',
    subtitle = 'Kurasi pakaian preloved terawat, kondisi jujur.',
    image_url = 'https://images.unsplash.com/photo-1576995853123-5a10305d93c0?auto=format&fit=crop&w=1200&h=600&q=80',
    cta_text = 'Lihat Koleksi',
    target_action = 'category:Pakaian'
WHERE id = 3;

UPDATE public.marketplace_config
SET escrow_bank_name = 'Bank Rekening Bersama Prelovedia (Simulasi)',
    escrow_account_number = '0000-0000-00 (Simulasi Escrow)',
    escrow_instructions = 'Rekening ini hanya simulasi untuk demonstrasi alur Rekening Bersama (Escrow) Prelovedia. Jangan transfer dana sungguhan.'
WHERE id = 1;

UPDATE public.orders
SET recipient_phone = '081744556677',
    shipping_address = 'Jl. Darmo Permai Selatan No. 9, Dukuh Pakis, Surabaya'
WHERE id = 3
  AND buyer_user_id = 7;

UPDATE public.payment_submissions
SET method_snapshot = 'Bank Rekening Bersama Prelovedia (Simulasi) (0000-0000-00)',
    notes = 'Simulasi Escrow ref: SIM-0003'
WHERE id = 3
  AND order_id = 3;
