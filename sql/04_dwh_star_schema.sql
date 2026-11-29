-- =============================================================================
-- PIPELINE GABUNGAN MILESTONE 3: PEMBERSIHAN DATA & DDL STAR SCHEMA
-- Basis Data : transjakarta_oltp (PostgreSQL 17)
-- Kontribusi : 
--   1. Bagian Anggota A : Pembersihan Data & Pemisahan Anomali (transjakarta_staging)
--   2. Bagian Anggota B : Perancangan Skema Data Warehouse (transjakarta_dwh)
-- =============================================================================

-- =============================================================================
-- BAGIAN 1: PEMBERSIHAN DATA & PEMISAHAN ANOMALI (ANGGOTA A)
-- Sumber : transjakarta_landing.stg_transaksi_landing (189.500 baris)
-- Target : clean_transaksi (data bersih) & quarantine_transaksi (data anomali)
-- =============================================================================

CREATE SCHEMA IF NOT EXISTS transjakarta_staging;

-- 1. Tabel Penampung Data Bersih Lolos Validasi (18 Kolom Analitik)
DROP TABLE IF EXISTS transjakarta_staging.clean_transaksi;
CREATE TABLE transjakarta_staging.clean_transaksi (
    transid VARCHAR(50) PRIMARY KEY,
    paycardid BIGINT,
    paycardbank VARCHAR(50),
    paycardsex VARCHAR(10),
    paycardbirthdate INT,
    corridorid VARCHAR(50),
    corridorname VARCHAR(150),
    tapinstops VARCHAR(50),
    tapinstopsname VARCHAR(150),
    tapinstopslat DOUBLE PRECISION,
    tapinstopslon DOUBLE PRECISION,
    tapintime TIMESTAMP,
    tapoutstops VARCHAR(50),
    tapoutstopsname VARCHAR(150),
    tapoutstopslat DOUBLE PRECISION,
    tapoutstopslon DOUBLE PRECISION,
    tapouttime TIMESTAMP,
    payamount NUMERIC(10, 2)
);

-- 2. Tabel Karantina Anomali (22 Kolom Mentah + Alasan Penolakan)
DROP TABLE IF EXISTS transjakarta_staging.quarantine_transaksi;
CREATE TABLE transjakarta_staging.quarantine_transaksi (
    transid VARCHAR(50),
    paycardid BIGINT,
    paycardbank VARCHAR(50),
    paycardname VARCHAR(100),
    paycardsex VARCHAR(10),
    paycardbirthdate INT,
    corridorid VARCHAR(50),
    corridorname VARCHAR(150),
    direction NUMERIC(3, 1),
    tapinstops VARCHAR(50),
    tapinstopsname VARCHAR(150),
    tapinstopslat DOUBLE PRECISION,
    tapinstopslon DOUBLE PRECISION,
    stopstartseq INT,
    tapintime TIMESTAMP,
    tapoutstops VARCHAR(50),
    tapoutstopsname VARCHAR(150),
    tapoutstopslat DOUBLE PRECISION,
    tapoutstopslon DOUBLE PRECISION,
    stopendseq NUMERIC(5, 1),
    tapouttime TIMESTAMP,
    payamount NUMERIC(10, 2),
    error_reason TEXT
);

-- 3. Eksekusi Klasifikasi & Pemisahan Data Atomik (Chained CTE)
BEGIN;

TRUNCATE TABLE transjakarta_staging.clean_transaksi;
TRUNCATE TABLE transjakarta_staging.quarantine_transaksi;

WITH classified_data AS (
    SELECT 
        *,
        NULLIF(
            array_to_string(
                ARRAY[
                    CASE WHEN NULLIF(TRIM(transid), '') IS NULL THEN 'transID kosong' END,
                    CASE WHEN NULLIF(TRIM(corridorid), '') IS NULL THEN 'corridorID kosong' END,
                    CASE WHEN NULLIF(TRIM(tapinstops), '') IS NULL THEN 'tapInStops kosong' END,
                    CASE WHEN NULLIF(TRIM(tapoutstops), '') IS NULL THEN 'tapOutStops kosong' END,
                    CASE WHEN tapintime IS NULL THEN 'tapInTime kosong' END,
                    CASE WHEN tapouttime IS NULL THEN 'tapOutTime kosong' END,
                    CASE WHEN payamount IS NULL THEN 'payAmount kosong' END,
                    CASE WHEN tapintime IS NOT NULL AND tapouttime IS NOT NULL 
                              AND tapouttime <= tapintime THEN 'tapOut tidak setelah tapIn' END,
                    CASE WHEN payamount IS NOT NULL 
                              AND payamount NOT IN (0, 3500, 20000) THEN 'payAmount nominal tidak sah' END,
                    CASE WHEN COUNT(*) OVER (PARTITION BY transid) > 1 THEN 'transID duplikat' END
                ], '; '
            ), ''
        ) AS error_reason
    FROM transjakarta_landing.stg_transaksi_landing
),
insert_clean AS (
    INSERT INTO transjakarta_staging.clean_transaksi (
        transid, paycardid, paycardbank, paycardsex, paycardbirthdate,
        corridorid, corridorname, tapinstops, tapinstopsname, tapinstopslat, tapinstopslon,
        tapintime, tapoutstops, tapoutstopsname, tapoutstopslat, tapoutstopslon, tapouttime, payamount
    )
    SELECT 
        transid, paycardid, paycardbank, paycardsex, paycardbirthdate,
        corridorid, corridorname, tapinstops, tapinstopsname, tapinstopslat, tapinstopslon,
        tapintime, tapoutstops, tapoutstopsname, tapoutstopslat, tapoutstopslon, tapouttime, payamount
    FROM classified_data 
    WHERE error_reason IS NULL
)
INSERT INTO transjakarta_staging.quarantine_transaksi (
    transid, paycardid, paycardbank, paycardname,
    paycardsex, paycardbirthdate, corridorid, corridorname,
    direction, tapinstops, tapinstopsname,
    tapinstopslat, tapinstopslon, stopstartseq, tapintime,
    tapoutstops, tapoutstopsname, tapoutstopslat,
    tapoutstopslon, stopendseq, tapouttime, payamount,
    error_reason
)
SELECT
    transid, paycardid, paycardbank, paycardname,
    paycardsex, paycardbirthdate, corridorid, corridorname,
    direction, tapinstops, tapinstopsname,
    tapinstopslat, tapinstopslon, stopstartseq, tapintime,
    tapoutstops, tapoutstopsname, tapoutstopslat,
    tapoutstopslon, stopendseq, tapouttime, payamount,
    error_reason
FROM classified_data
WHERE error_reason IS NOT NULL;

COMMIT;


-- =============================================================================
-- BAGIAN 2: PERANCANGAN SKEMA DATA WAREHOUSE / STAR SCHEMA (ANGGOTA B)
-- Sumber : transjakarta_staging.clean_transaksi (160.840 baris bersih)
-- Target : Skema transjakarta_dwh (1 Tabel Fakta + 4 Tabel Dimensi)
-- =============================================================================

CREATE SCHEMA IF NOT EXISTS transjakarta_dwh;

-- 1. Dimensi Koridor
DROP TABLE IF EXISTS transjakarta_dwh.fact_transaksi CASCADE;
DROP TABLE IF EXISTS transjakarta_dwh.dim_koridor CASCADE;
CREATE TABLE transjakarta_dwh.dim_koridor (
    koridor_key BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    corridor_id VARCHAR(50) NOT NULL,
    corridor_name VARCHAR(150),
    CONSTRAINT uq_dim_koridor UNIQUE (corridor_id)
);

-- 2. Dimensi Halte (Mencakup Halte Tap-In dan Tap-Out)
DROP TABLE IF EXISTS transjakarta_dwh.dim_halte CASCADE;
CREATE TABLE transjakarta_dwh.dim_halte (
    halte_key BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    stop_id VARCHAR(50) NOT NULL,
    stop_name VARCHAR(150),
    stop_lat DOUBLE PRECISION,
    stop_lon DOUBLE PRECISION,
    CONSTRAINT uq_dim_halte UNIQUE (stop_id)
);

-- 3. Dimensi Kartu & Demografi Penumpang (Privasi Aman via Hash SHA-256)
DROP TABLE IF EXISTS transjakarta_dwh.dim_kartu CASCADE;
CREATE TABLE transjakarta_dwh.dim_kartu (
    kartu_key BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    card_hash CHAR(64) NOT NULL,
    card_bank VARCHAR(50),
    card_sex VARCHAR(10),
    age_group VARCHAR(20),
    CONSTRAINT uq_dim_kartu UNIQUE (card_hash)
);

-- 4. Dimensi Waktu
DROP TABLE IF EXISTS transjakarta_dwh.dim_waktu CASCADE;
CREATE TABLE transjakarta_dwh.dim_waktu (
    waktu_key BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    full_timestamp TIMESTAMP NOT NULL,
    tanggal DATE NOT NULL,
    jam INT NOT NULL,
    hari VARCHAR(20) NOT NULL,
    minggu_ke INT NOT NULL,
    bulan INT NOT NULL,
    tahun INT NOT NULL,
    CONSTRAINT uq_dim_waktu UNIQUE (full_timestamp)
);

-- 5. Tabel Fakta Transaksi Perjalanan
CREATE TABLE transjakarta_dwh.fact_transaksi (
    trans_id VARCHAR(50) PRIMARY KEY, -- Degenerate Dimension
    kartu_key BIGINT NOT NULL,
    koridor_key BIGINT NOT NULL,
    halte_tap_in_key BIGINT NOT NULL,
    halte_tap_out_key BIGINT NOT NULL,
    waktu_tap_in_key BIGINT NOT NULL,
    waktu_tap_out_key BIGINT NOT NULL,
    trip_duration_seconds BIGINT NOT NULL,
    pay_amount NUMERIC(10, 2) NOT NULL,
    tariff_category VARCHAR(20) NOT NULL,

    -- Integritas Referensial Foreign Key
    CONSTRAINT fk_fact_kartu FOREIGN KEY (kartu_key) 
        REFERENCES transjakarta_dwh.dim_kartu(kartu_key),
    CONSTRAINT fk_fact_koridor FOREIGN KEY (koridor_key) 
        REFERENCES transjakarta_dwh.dim_koridor(koridor_key),
    CONSTRAINT fk_fact_halte_in FOREIGN KEY (halte_tap_in_key) 
        REFERENCES transjakarta_dwh.dim_halte(halte_key),
    CONSTRAINT fk_fact_halte_out FOREIGN KEY (halte_tap_out_key) 
        REFERENCES transjakarta_dwh.dim_halte(halte_key),
    CONSTRAINT fk_fact_waktu_in FOREIGN KEY (waktu_tap_in_key) 
        REFERENCES transjakarta_dwh.dim_waktu(waktu_key),
    CONSTRAINT fk_fact_waktu_out FOREIGN KEY (waktu_tap_out_key) 
        REFERENCES transjakarta_dwh.dim_waktu(waktu_key)
);

-- 6. Indeks Foreign Key untuk Akselerasi Kueri Analitik BI
CREATE INDEX idx_fk_fact_kartu ON transjakarta_dwh.fact_transaksi(kartu_key);
CREATE INDEX idx_fk_fact_koridor ON transjakarta_dwh.fact_transaksi(koridor_key);
CREATE INDEX idx_fk_fact_halte_in ON transjakarta_dwh.fact_transaksi(halte_tap_in_key);
CREATE INDEX idx_fk_fact_halte_out ON transjakarta_dwh.fact_transaksi(halte_tap_out_key);
CREATE INDEX idx_fk_fact_waktu_in ON transjakarta_dwh.fact_transaksi(waktu_tap_in_key);
CREATE INDEX idx_fk_fact_waktu_out ON transjakarta_dwh.fact_transaksi(waktu_tap_out_key);


-- =============================================================================
-- REKONSILIASI HASIL PEMROSESAN
-- =============================================================================
SELECT 
    (SELECT COUNT(*) FROM transjakarta_landing.stg_transaksi_landing) AS total_data_landing,
    (SELECT COUNT(*) FROM transjakarta_staging.clean_transaksi) AS total_data_bersih,
    (SELECT COUNT(*) FROM transjakarta_staging.quarantine_transaksi) AS total_data_karantina;

SELECT table_name
FROM information_schema.tables
WHERE table_schema = 'transjakarta_dwh'
ORDER BY table_name;