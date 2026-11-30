-- Bootstrap database baru. View yang sudah ada dipertahankan agar kontrak
-- kolom/urutan di dashboard produksi tidak ditimpa oleh definisi paket lama.
DO $setup$
BEGIN
 IF to_regclass('public.dm_kpi_koridor_halte') IS NULL THEN
  EXECUTE $view$
   CREATE VIEW public.dm_kpi_koridor_halte AS
   SELECT k.corridor_id, k.corridor_name, h.stop_name AS tap_in_halte,
          COUNT(*) AS total_penumpang,
          AVG(f.trip_duration_seconds) AS rata_rata_durasi_detik,
          h.stop_id, h.stop_lat, h.stop_lon,
          SUM(f.trip_duration_seconds) AS total_durasi_detik
   FROM transjakarta_dwh.fact_transaksi f
   JOIN transjakarta_dwh.dim_koridor k USING (koridor_key)
   JOIN transjakarta_dwh.dim_halte h ON f.halte_tap_in_key = h.halte_key
   GROUP BY k.corridor_id, k.corridor_name, h.stop_name, h.stop_id, h.stop_lat, h.stop_lon
  $view$;
 END IF;
 IF to_regclass('public.dm_kpi_waktu') IS NULL THEN
  EXECUTE $view$
   CREATE VIEW public.dm_kpi_waktu AS
   SELECT w.tahun, w.bulan, w.tanggal, w.jam, COUNT(*) AS total_transaksi
   FROM transjakarta_dwh.fact_transaksi f
   JOIN transjakarta_dwh.dim_waktu w ON f.waktu_tap_in_key = w.waktu_key
   GROUP BY w.tahun, w.bulan, w.tanggal, w.jam
  $view$;
 END IF;
 IF to_regclass('public.dm_kpi_tarif') IS NULL THEN
  EXECUTE $view$
   CREATE VIEW public.dm_kpi_tarif AS
   SELECT tariff_category, COUNT(*) AS total_transaksi, SUM(pay_amount) AS total_pendapatan_rp
   FROM transjakarta_dwh.fact_transaksi GROUP BY tariff_category
  $view$;
 END IF;
 IF to_regclass('public.dm_kpi_bank') IS NULL THEN
  EXECUTE $view$
   CREATE VIEW public.dm_kpi_bank AS
   SELECT k.card_bank, COUNT(*) AS total_penggunaan
   FROM transjakarta_dwh.fact_transaksi f
   JOIN transjakarta_dwh.dim_kartu k USING (kartu_key) GROUP BY k.card_bank
  $view$;
 END IF;
END $setup$;

-- SQL ini juga memverifikasi kontrak minimum view lama. Error berarti perlu
-- migrasi yang ditinjau tersendiri, bukan DROP CASCADE otomatis.
SELECT corridor_id, corridor_name, tap_in_halte, total_penumpang,
       rata_rata_durasi_detik, stop_id, stop_lat, stop_lon, total_durasi_detik
FROM public.dm_kpi_koridor_halte LIMIT 0;
SELECT tahun, bulan, tanggal, jam, total_transaksi FROM public.dm_kpi_waktu LIMIT 0;
SELECT tariff_category, total_transaksi, total_pendapatan_rp FROM public.dm_kpi_tarif LIMIT 0;
SELECT card_bank, total_penggunaan FROM public.dm_kpi_bank LIMIT 0;
