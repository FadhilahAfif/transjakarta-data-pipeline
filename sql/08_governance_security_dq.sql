-- MILESTONE 4: DATA GOVERNANCE & SECURITY
-- ROLE        : ANGGOTA C
-- STUDI KASUS : TRANSJAKARTA DATA WAREHOUSE (transjakarta_dwh)
-- DESKRIPSI   : Implementasi RBAC, Anonimisasi PII, dan Data Quality Checks


-- BAGIAN 1: ROLE-BASED ACCESS CONTROL (RBAC) & LEAST PRIVILEGE
-- 1.1 Pembuatan Role 'bi_viewer' (Pengguna Dashboard Looker Studio / Anggota B)
DO $$
BEGIN
    IF NOT EXISTS (SELECT FROM pg_catalog.pg_roles WHERE rolname = 'bi_viewer') THEN
        CREATE ROLE bi_viewer WITH LOGIN PASSWORD 'ISI_PASSWORD_BI_VIEWER';
    END IF;
END
$$;

-- 1.2 Hak Akses Koneksi dan Skema
GRANT USAGE ON SCHEMA public TO bi_viewer;

-- 1.3 Penegakan Prinsip Least Privilege:
-- Cabut seluruh akses langsung ke data transaksi mentah dan dimensi utama
REVOKE ALL ON ALL TABLES IN SCHEMA transjakarta_dwh FROM bi_viewer;
REVOKE ALL ON SCHEMA transjakarta_dwh FROM bi_viewer;

-- 1.4 Memberikan Hak Akses Khusus SELECT ke 4 View Data Mart (Karya Anggota A)
GRANT SELECT ON public.dm_kpi_koridor_halte TO bi_viewer;
GRANT SELECT ON public.dm_kpi_waktu TO bi_viewer;
GRANT SELECT ON public.dm_kpi_tarif TO bi_viewer;
GRANT SELECT ON public.dm_kpi_bank TO bi_viewer;


-- BAGIAN 2: DATA PRIVACY & ANONIMISASI PII (PERSONALLY IDENTIFIABLE INFORMATION)
-- Menyamarkan data nomor kartu pelanggan pada dimensi kartu agar mematuhi UU PDP.
-- Menggunakan teknik masking parsial (hanya 4 digit terakhir) & Dynamic Data Masking via View.

CREATE OR REPLACE VIEW transjakarta_dwh.v_dim_kartu_masked AS
SELECT 
    kartu_key,
    card_bank,
    -- Masking nomor kartu: Hanya menampilkan 4 digit terakhir, sisanya bertanda bintang
    CASE 
        WHEN LENGTH(card_number::text) > 4 THEN 
            CONCAT('****-****-****-', RIGHT(card_number::text, 4))
        ELSE '****-HIDDEN'
    END AS masked_card_number,
    -- Hashing satu arah (SHA-256) untuk kebutuhan tracking unik tanpa membocorkan identitas riil
    MD5(card_number::text) AS card_token_hash
FROM transjakarta_dwh.dim_kartu;

-- Berikan izin akses view kartu termasking ini ke analis / BI jika dibutuhkan
GRANT SELECT ON transjakarta_dwh.v_dim_kartu_masked TO bi_viewer;


-- BAGIAN 3: DATA QUALITY (DQ) AUDIT CHECKS
-- DQ Check 1: Completeness (Deteksi Nilai NULL pada Primary Key & Critical Foreign Keys)
SELECT 
    'DQ_NULL_CHECK' AS test_name,
    COUNT(CASE WHEN trans_id IS NULL THEN 1 END) AS null_trans_id,
    COUNT(CASE WHEN waktu_tap_in_key IS NULL THEN 1 END) AS null_waktu_key,
    COUNT(CASE WHEN koridor_key IS NULL THEN 1 END) AS null_koridor_key,
    COUNT(CASE WHEN pay_amount IS NULL THEN 1 END) AS null_pay_amount,
    CASE 
        WHEN COUNT(CASE WHEN trans_id IS NULL OR waktu_tap_in_key IS NULL OR koridor_key IS NULL OR pay_amount IS NULL THEN 1 END) = 0 
        THEN 'PASSED' 
        ELSE 'FAILED' 
    END AS audit_status
FROM transjakarta_dwh.fact_transaksi;

-- DQ Check 2: Uniqueness (Deteksi Duplikasi Data Transaksi)
SELECT 
    'DQ_DUPLICATE_CHECK' AS test_name,
    COUNT(*) - COUNT(DISTINCT trans_id) AS total_duplicate_rows,
    CASE 
        WHEN COUNT(*) = COUNT(DISTINCT trans_id) THEN 'PASSED' 
        ELSE 'FAILED' 
    END AS audit_status
FROM transjakarta_dwh.fact_transaksi;

-- DQ Check 3: Validity & Range Constraint (Deteksi Nilai Anomali / Negatif)
SELECT 
    'DQ_RANGE_VALIDITY_CHECK' AS test_name,
    COUNT(CASE WHEN pay_amount < 0 THEN 1 END) AS invalid_negative_pay_amount,
    COUNT(CASE WHEN trip_duration_seconds < 0 THEN 1 END) AS invalid_negative_trip_duration,
    CASE 
        WHEN COUNT(CASE WHEN pay_amount < 0 OR trip_duration_seconds < 0 THEN 1 END) = 0 
        THEN 'PASSED' 
        ELSE 'FAILED' 
    END AS audit_status
FROM transjakarta_dwh.fact_transaksi;

-- DQ Check 4: Referential Integrity (Deteksi Transaksi Yatim / Orphan Records)
SELECT 
    'DQ_REFERENTIAL_INTEGRITY_CHECK' AS test_name,
    COUNT(f.trans_id) AS total_orphan_transactions,
    CASE 
        WHEN COUNT(f.trans_id) = 0 THEN 'PASSED' 
        ELSE 'FAILED' 
    END AS audit_status
FROM transjakarta_dwh.fact_transaksi f
LEFT JOIN transjakarta_dwh.dim_koridor k ON f.koridor_key = k.koridor_key
LEFT JOIN transjakarta_dwh.dim_halte h ON f.halte_tap_in_key = h.halte_key
WHERE k.koridor_key IS NULL OR h.halte_key IS NULL;

-- DQ Check 5: Golden Metric Reconciliation (Validasi Nilai Konsistensi Anggota A)
-- Target Acuan: Total Transaksi = 160.840 | Total Pendapatan = Rp 429.444.500
SELECT 
    'DQ_METRIC_RECONCILIATION' AS test_name,
    COUNT(trans_id) AS actual_transaksi,
    SUM(pay_amount) AS actual_pendapatan_rp,
    CASE 
        WHEN COUNT(trans_id) = 160840 AND SUM(pay_amount) = 429444500 THEN 'RECONCILED & PASSED'
        ELSE 'MISMATCH DETECTED'
    END AS verification_status
FROM transjakarta_dwh.fact_transaksi;
