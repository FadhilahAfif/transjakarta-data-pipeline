SELECT 'source' AS layer, COUNT(*) AS row_count FROM transjakarta_oltp.transaksi_operasional
UNION ALL SELECT 'landing', COUNT(*) FROM transjakarta_landing.stg_transaksi_landing
UNION ALL SELECT 'clean', COUNT(*) FROM transjakarta_staging.clean_transaksi
UNION ALL SELECT 'quarantine', COUNT(*) FROM transjakarta_staging.quarantine_transaksi
UNION ALL SELECT 'fact', COUNT(*) FROM transjakarta_dwh.fact_transaksi;
SELECT test_name, audit_status FROM public.dm_data_quality ORDER BY test_name;
SELECT SUM(total_transaksi) AS total_transaksi, SUM(total_pendapatan_rp) AS pendapatan_rp
FROM public.dm_kpi_tarif;
SELECT ROUND(SUM(total_durasi_detik)::numeric / NULLIF(SUM(total_penumpang),0) / 60, 2)
 AS rata_rata_durasi_menit FROM public.dm_kpi_koridor_halte;
SELECT * FROM public.dm_kpi_data_quality;
SELECT * FROM transjakarta_landing.v_pipeline_health_summary LIMIT 10;
