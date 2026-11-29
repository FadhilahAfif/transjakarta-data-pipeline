-- =============================================================================
-- MILESTONE 5 - SETUP LOG ORKESTRASI & DATA QUALITY VIEW (ANGGOTA A)
-- Database: transjakarta_oltp (PostgreSQL 17)
-- =============================================================================

-- 1. Tabel Log Eksekusi Pipeline End-to-End
CREATE SCHEMA IF NOT EXISTS transjakarta_landing;

CREATE TABLE IF NOT EXISTS transjakarta_landing.orchestration_logs (
    log_id BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    run_id VARCHAR(50) NOT NULL,
    task_name VARCHAR(100) NOT NULL,
    start_time TIMESTAMP NOT NULL,
    end_time TIMESTAMP,
    status VARCHAR(20) NOT NULL, -- 'RUNNING', 'SUCCESS', 'FAILED'
    row_count BIGINT DEFAULT 0,
    notes TEXT
);

CREATE INDEX IF NOT EXISTS idx_orch_run_id ON transjakarta_landing.orchestration_logs(run_id);

-- 2. View Data Quality Gate (5 Pemeriksaan dari Milestone 4)
CREATE OR REPLACE VIEW public.dm_data_quality AS
-- 1. Completeness: Deteksi Nilai NULL pada Primary Key dan Kunci Dimensi
SELECT
    'DQ_NULL_CHECK'::TEXT AS test_name,
    'Completeness (Deteksi Nilai NULL PK & FK)'::TEXT AS description,
    CASE
        WHEN COUNT(CASE WHEN trans_id IS NULL OR waktu_tap_in_key IS NULL
            OR koridor_key IS NULL OR pay_amount IS NULL THEN 1 END) = 0
        THEN 'PASSED' ELSE 'FAILED'
    END AS audit_status
FROM transjakarta_dwh.fact_transaksi
UNION ALL
-- 2. Uniqueness: Deteksi Duplikasi Identifier Transaksi (trans_id)
SELECT
    'DQ_DUPLICATE_CHECK',
    'Uniqueness (Deteksi Duplikasi trans_id)',
    CASE
        WHEN COUNT(*) = COUNT(DISTINCT trans_id)
        THEN 'PASSED' ELSE 'FAILED'
    END
FROM transjakarta_dwh.fact_transaksi
UNION ALL
-- 3. Validity: Deteksi Nilai Tarif dan Durasi Tempuh Negatif
SELECT
    'DQ_RANGE_VALIDITY_CHECK',
    'Validity (Deteksi Nilai Tarif / Durasi Negatif)',
    CASE
        WHEN COUNT(CASE WHEN pay_amount < 0 OR trip_duration_seconds < 0
            THEN 1 END) = 0
        THEN 'PASSED' ELSE 'FAILED'
    END
FROM transjakarta_dwh.fact_transaksi
UNION ALL
-- 4. Consistency: Deteksi Transaksi Yatim / Orphan Foreign Key
SELECT
    'DQ_REFERENTIAL_INTEGRITY_CHECK',
    'Consistency (Deteksi Transaksi Yatim / Orphan FK)',
    CASE
        WHEN COUNT(f.trans_id) = 0
        THEN 'PASSED' ELSE 'FAILED'
    END
FROM transjakarta_dwh.fact_transaksi f
LEFT JOIN transjakarta_dwh.dim_koridor k ON f.koridor_key = k.koridor_key
LEFT JOIN transjakarta_dwh.dim_halte h ON f.halte_tap_in_key = h.halte_key
WHERE k.koridor_key IS NULL OR h.halte_key IS NULL
UNION ALL
-- 5. Accuracy: Rekonsiliasi Beban Data Bersih (160.840 Trx & Rp 429.444.500)
SELECT
    'DQ_METRIC_RECONCILIATION',
    'Accuracy (160.840 Transaksi & Rp 429.444.500)',
    CASE
        WHEN COUNT(trans_id) = 160840 AND SUM(pay_amount) = 429444500
        THEN 'RECONCILED & PASSED' ELSE 'MISMATCH DETECTED'
    END
FROM transjakarta_dwh.fact_transaksi;
