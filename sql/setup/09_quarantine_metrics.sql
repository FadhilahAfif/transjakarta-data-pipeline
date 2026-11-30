-- KPI karantina untuk Looker Studio, terpisah dari quality gate runner M5.
-- Diterapkan pada main dan diuji pada m5-testing-c, 29 November 2026.
-- Jalankan sebagai pemilik tabel/view. Tidak mengubah tabel transaksi.
-- Prasyarat: landing, staging bersih/karantina, dan role bi_viewer tersedia.
BEGIN;

CREATE OR REPLACE VIEW public.dm_kpi_data_quality AS
WITH counts AS (
    SELECT
        (SELECT COUNT(*) FROM transjakarta_landing.stg_transaksi_landing) AS total_data,
        (SELECT COUNT(*) FROM transjakarta_staging.quarantine_transaksi) AS jumlah_kasus,
        (SELECT COUNT(*) FROM transjakarta_staging.clean_transaksi) AS jumlah_bersih
)
SELECT
    'QUARANTINE_RATE'::text AS kode_metrik,
    'Data dikarantina'::text AS nama_metrik,
    jumlah_kasus,
    total_data,
    ROUND(100.0 * jumlah_kasus / NULLIF(total_data, 0), 2) AS persentase,
    1.0::numeric AS ambang_persen,
    CASE
        WHEN total_data = 0 THEN 'NO_DATA'
        WHEN jumlah_bersih + jumlah_kasus <> total_data THEN 'MISMATCH'
        WHEN 100.0 * jumlah_kasus / total_data < 1.0 THEN 'PASSED'
        ELSE 'FAILED'
    END::text AS status,
    CURRENT_TIMESTAMP AT TIME ZONE 'Asia/Jakarta' AS dihitung_pada
FROM counts;

GRANT SELECT ON public.dm_kpi_data_quality TO bi_viewer;
COMMIT;

-- persentase memakai skala 0-100, bukan pecahan 0-1.
-- dihitung_pada adalah waktu kueri, bukan waktu ingestion terakhir.
-- Pada data acuan: 28.660 / 189.500 = 15,12%, sehingga status KPI FAILED
-- terhadap target <1%. Status ini berbeda dari lima audit DWH yang PASSED.
SELECT kode_metrik, jumlah_kasus, total_data, persentase, status,
       has_table_privilege('bi_viewer', 'public.dm_kpi_data_quality', 'SELECT') AS bi_viewer_select
FROM public.dm_kpi_data_quality;

-- Gerbang M5 tetap menggunakan view tersendiri yang tidak diubah skrip ini.
SELECT test_name, audit_status
FROM public.dm_data_quality
ORDER BY test_name;
