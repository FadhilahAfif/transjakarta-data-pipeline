-- Kontrak audit M5 anggota A; terpisah dari persentase karantina dashboard.
CREATE TABLE IF NOT EXISTS transjakarta_landing.orchestration_logs (
    log_id BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    run_id VARCHAR(50) NOT NULL,
    task_name VARCHAR(100) NOT NULL,
    start_time TIMESTAMP NOT NULL,
    end_time TIMESTAMP,
    status VARCHAR(20) NOT NULL,
    row_count BIGINT DEFAULT 0,
    notes TEXT
);
CREATE INDEX IF NOT EXISTS idx_orch_run_id ON transjakarta_landing.orchestration_logs(run_id);

CREATE OR REPLACE VIEW public.dm_data_quality AS
SELECT 'DQ_NULL_CHECK'::text AS test_name,
       'Kolom wajib fakta tidak boleh kosong'::text AS description,
       CASE WHEN COUNT(*) = 0 THEN 'PASSED' ELSE 'FAILED' END::text AS audit_status
FROM transjakarta_dwh.fact_transaksi
WHERE trans_id IS NULL OR waktu_tap_in_key IS NULL OR koridor_key IS NULL OR pay_amount IS NULL
UNION ALL
SELECT 'DQ_DUPLICATE_CHECK', 'Identitas transaksi fakta harus unik',
       CASE WHEN COUNT(*) = COUNT(DISTINCT trans_id) THEN 'PASSED' ELSE 'FAILED' END
FROM transjakarta_dwh.fact_transaksi
UNION ALL
SELECT 'DQ_RANGE_VALIDITY_CHECK', 'Nominal dan durasi tidak negatif',
       CASE WHEN COUNT(*) = 0 THEN 'PASSED' ELSE 'FAILED' END
FROM transjakarta_dwh.fact_transaksi WHERE pay_amount < 0 OR trip_duration_seconds < 0
UNION ALL
SELECT 'DQ_REFERENTIAL_INTEGRITY_CHECK', 'Referensi koridor dan halte tap-in tersedia',
       CASE WHEN COUNT(*) = 0 THEN 'PASSED' ELSE 'FAILED' END
FROM transjakarta_dwh.fact_transaksi f
LEFT JOIN transjakarta_dwh.dim_koridor k ON f.koridor_key = k.koridor_key
LEFT JOIN transjakarta_dwh.dim_halte h ON f.halte_tap_in_key = h.halte_key
WHERE k.koridor_key IS NULL OR h.halte_key IS NULL
UNION ALL
SELECT 'DQ_METRIC_RECONCILIATION', '160840 transaksi; pendapatan Rp429444500',
       CASE WHEN COUNT(*) = 160840 AND SUM(pay_amount) = 429444500
            THEN 'RECONCILED & PASSED' ELSE 'MISMATCH DETECTED' END
FROM transjakarta_dwh.fact_transaksi;
