-- 1. View KPI Koridor dan Halte
CREATE OR REPLACE VIEW public.dm_kpi_koridor_halte AS
SELECT 
    k.corridor_id,
    k.corridor_name,
    h_in.stop_name AS tap_in_halte,
    COUNT(f.trans_id) AS total_penumpang,
    AVG(f.trip_duration_seconds) AS rata_rata_durasi_detik
FROM transjakarta_dwh.fact_transaksi f
JOIN transjakarta_dwh.dim_koridor k ON f.koridor_key = k.koridor_key
JOIN transjakarta_dwh.dim_halte h_in ON f.halte_tap_in_key = h_in.halte_key
GROUP BY k.corridor_id, k.corridor_name, h_in.stop_name;

-- 2. View KPI Waktu (Jam Sibuk)
CREATE OR REPLACE VIEW public.dm_kpi_waktu AS
SELECT 
    w.tahun,
    w.bulan,
    w.tanggal,
    w.jam,
    COUNT(f.trans_id) AS total_transaksi
FROM transjakarta_dwh.fact_transaksi f
JOIN transjakarta_dwh.dim_waktu w ON f.waktu_tap_in_key = w.waktu_key
GROUP BY w.tahun, w.bulan, w.tanggal, w.jam;

-- 3. View KPI Tarif dan Pendapatan
CREATE OR REPLACE VIEW public.dm_kpi_tarif AS
SELECT 
    f.tariff_category,
    COUNT(f.trans_id) AS total_transaksi,
    SUM(f.pay_amount) AS total_pendapatan_rp
FROM transjakarta_dwh.fact_transaksi f
GROUP BY f.tariff_category;

-- 4. View KPI Demografi Bank Kartu
CREATE OR REPLACE VIEW public.dm_kpi_bank AS
SELECT 
    c.card_bank,
    COUNT(f.trans_id) AS total_penggunaan
FROM transjakarta_dwh.fact_transaksi f
JOIN transjakarta_dwh.dim_kartu c ON f.kartu_key = c.kartu_key
GROUP BY c.card_bank;