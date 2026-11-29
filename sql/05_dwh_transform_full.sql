-- =============================================================================
-- PIPELINE LENGKAP END-TO-END MILESTONE 3: TRANSPORTASI TRANSJAKARTA
-- Basis Data : transjakarta_oltp (PostgreSQL 17)
-- Disusun Oleh Kelompok 5:
--   - Anggota A : Pembersihan Data & Karantina (transjakarta_staging)
--   - Anggota B : Perancangan Skema Star Schema (transjakarta_dwh DDL)
--   - Anggota C : Pipeline Stored Procedure Transformasi (transjakarta_dwh.sp_transform_to_dwh)
--   - Anggota D : Eksekusi Pipeline, Verifikasi Keterisian, & Rekonsiliasi
-- =============================================================================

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
INSERT INTO transjakarta_staging.quarantine_transaksi
SELECT * 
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


-- =============================================================================
-- TUGAS ANGGOTA C: STORED PROCEDURE TRANSFORMASI & PEMUATAN DATA WAREHOUSE
-- Basis Data : transjakarta_oltp (PostgreSQL 17)
-- Skema      : transjakarta_dwh
-- Input      : transjakarta_staging.clean_transaksi (160.840 baris)
-- Output     : 4 Tabel Dimensi & 1 Tabel Fakta (Star Schema)
-- =============================================================================

CREATE OR REPLACE PROCEDURE transjakarta_dwh.sp_transform_to_dwh()
LANGUAGE plpgsql
AS $$
DECLARE
    v_clean BIGINT;
    v_fakta BIGINT;
BEGIN
    RAISE NOTICE 'Memulai pipeline transformasi data ke Data Warehouse (transjakarta_dwh)...';

    -- -------------------------------------------------------------------------
    -- 1. Kosongkan Tabel DWH (Idempotent: Aman Dijalankan Berulang Kali)
    -- -------------------------------------------------------------------------
    TRUNCATE TABLE transjakarta_dwh.fact_transaksi CASCADE;
    TRUNCATE TABLE transjakarta_dwh.dim_kartu, 
                   transjakarta_dwh.dim_koridor, 
                   transjakarta_dwh.dim_halte, 
                   transjakarta_dwh.dim_waktu CASCADE;

    RAISE NOTICE 'Pembersihan tabel DWH selesai. Memulai pemuatan tabel dimensi...';

    -- -------------------------------------------------------------------------
    -- 2. Memuat Dimensi Koridor (dim_koridor)
    -- -------------------------------------------------------------------------
    INSERT INTO transjakarta_dwh.dim_koridor (corridor_id, corridor_name)
    SELECT DISTINCT ON (corridorid)
        corridorid,
        corridorname
    FROM transjakarta_staging.clean_transaksi
    ORDER BY corridorid;

    RAISE NOTICE '1/5 Dimensi Koridor berhasil dimuat.';

    -- -------------------------------------------------------------------------
    -- 3. Memuat Dimensi Halte (dim_halte: Konsolidasi Tap-In & Tap-Out)
    -- -------------------------------------------------------------------------
    INSERT INTO transjakarta_dwh.dim_halte (stop_id, stop_name, stop_lat, stop_lon)
    SELECT DISTINCT ON (stop_id)
        stop_id,
        stop_name,
        stop_lat,
        stop_lon
    FROM (
        SELECT tapinstops AS stop_id, tapinstopsname AS stop_name, tapinstopslat AS stop_lat, tapinstopslon AS stop_lon
        FROM transjakarta_staging.clean_transaksi
        UNION ALL
        SELECT tapoutstops AS stop_id, tapoutstopsname AS stop_name, tapoutstopslat AS stop_lat, tapoutstopslon AS stop_lon
        FROM transjakarta_staging.clean_transaksi
    ) all_stops
    ORDER BY stop_id;

    RAISE NOTICE '2/5 Dimensi Halte berhasil dimuat.';

    -- -------------------------------------------------------------------------
    -- 4. Memuat Dimensi Kartu (dim_kartu: Hashing SHA-256 & Kelompok Usia 2023)
    -- -------------------------------------------------------------------------
    INSERT INTO transjakarta_dwh.dim_kartu (card_hash, card_bank, card_sex, age_group)
    SELECT DISTINCT ON (card_hash)
        card_hash,
        paycardbank,
        paycardsex,
        CASE 
            WHEN paycardbirthdate IS NULL THEN 'Tidak Diketahui'
            WHEN 2023 - paycardbirthdate < 18 THEN '<18'
            WHEN 2023 - paycardbirthdate < 25 THEN '18-24'
            WHEN 2023 - paycardbirthdate < 35 THEN '25-34'
            WHEN 2023 - paycardbirthdate < 45 THEN '35-44'
            WHEN 2023 - paycardbirthdate < 55 THEN '45-54'
            ELSE '55+'
        END AS age_group
    FROM (
        SELECT 
            encode(sha256(convert_to(paycardid::text, 'UTF8')), 'hex') AS card_hash,
            paycardbank,
            paycardsex,
            paycardbirthdate
        FROM transjakarta_staging.clean_transaksi
    ) raw_kartu
    ORDER BY card_hash;

    RAISE NOTICE '3/5 Dimensi Kartu berhasil dimuat.';

    -- -------------------------------------------------------------------------
    -- 5. Memuat Dimensi Waktu (dim_waktu: Konsolidasi Timestamp Tap-In & Tap-Out)
    -- -------------------------------------------------------------------------
    INSERT INTO transjakarta_dwh.dim_waktu (full_timestamp, tanggal, jam, hari, minggu_ke, bulan, tahun)
    SELECT DISTINCT ON (ts)
        ts AS full_timestamp,
        ts::DATE AS tanggal,
        EXTRACT(HOUR FROM ts)::INT AS jam,
        CASE EXTRACT(DOW FROM ts)::INT
            WHEN 0 THEN 'Minggu'
            WHEN 1 THEN 'Senin'
            WHEN 2 THEN 'Selasa'
            WHEN 3 THEN 'Rabu'
            WHEN 4 THEN 'Kamis'
            WHEN 5 THEN 'Jumat'
            WHEN 6 THEN 'Sabtu'
        END AS hari,
        EXTRACT(WEEK FROM ts)::INT AS minggu_ke,
        EXTRACT(MONTH FROM ts)::INT AS bulan,
        EXTRACT(YEAR FROM ts)::INT AS tahun
    FROM (
        SELECT tapintime AS ts FROM transjakarta_staging.clean_transaksi
        UNION ALL
        SELECT tapouttime AS ts FROM transjakarta_staging.clean_transaksi
    ) all_timestamps
    ORDER BY ts;

    RAISE NOTICE '4/5 Dimensi Waktu berhasil dimuat.';

    -- -------------------------------------------------------------------------
    -- 6. Memuat Tabel Fakta Transaksi (fact_transaksi: Join FK & Hitung Metrik)
    -- -------------------------------------------------------------------------
    INSERT INTO transjakarta_dwh.fact_transaksi (
        trans_id,
        kartu_key,
        koridor_key,
        halte_tap_in_key,
        halte_tap_out_key,
        waktu_tap_in_key,
        waktu_tap_out_key,
        trip_duration_seconds,
        pay_amount,
        tariff_category
    )
    SELECT 
        c.transid AS trans_id,
        dk.kartu_key,
        dko.koridor_key,
        dh_in.halte_key AS halte_tap_in_key,
        dh_out.halte_key AS halte_tap_out_key,
        dw_in.waktu_key AS waktu_tap_in_key,
        dw_out.waktu_key AS waktu_tap_out_key,
        EXTRACT(EPOCH FROM (c.tapouttime - c.tapintime))::BIGINT AS trip_duration_seconds,
        c.payamount AS pay_amount,
        CASE c.payamount 
            WHEN 0 THEN 'GRATIS' 
            WHEN 3500 THEN 'REGULER' 
            WHEN 20000 THEN 'PENALTI' 
            ELSE 'LAINNYA' 
        END AS tariff_category
    FROM transjakarta_staging.clean_transaksi c
    INNER JOIN transjakarta_dwh.dim_kartu dk 
        ON dk.card_hash = encode(sha256(convert_to(c.paycardid::text, 'UTF8')), 'hex')
    INNER JOIN transjakarta_dwh.dim_koridor dko 
        ON dko.corridor_id = c.corridorid
    INNER JOIN transjakarta_dwh.dim_halte dh_in 
        ON dh_in.stop_id = c.tapinstops
    INNER JOIN transjakarta_dwh.dim_halte dh_out 
        ON dh_out.stop_id = c.tapoutstops
    INNER JOIN transjakarta_dwh.dim_waktu dw_in 
        ON dw_in.full_timestamp = c.tapintime
    INNER JOIN transjakarta_dwh.dim_waktu dw_out 
        ON dw_out.full_timestamp = c.tapouttime;

    -- -------------------------------------------------------------------------
    -- 7. Pemeriksaan Integritas & Rekonsiliasi Beban Data
    -- -------------------------------------------------------------------------
    SELECT COUNT(*) INTO v_clean FROM transjakarta_staging.clean_transaksi;
    SELECT COUNT(*) INTO v_fakta FROM transjakarta_dwh.fact_transaksi;

    IF v_clean <> v_fakta THEN
        RAISE EXCEPTION 'Kegagalan Integritas: Jumlah fakta (%) tidak cocok dengan data bersih (%)!', v_fakta, v_clean;
    END IF;

    RAISE NOTICE 'SUKSES: Seluruh % baris transaksi berhasil ditransformasi ke Data Warehouse.', v_fakta;
END;
$$;

-- =============================================================================
-- PANDUAN EKSEKUSI & KUERI PENGUJIAN BAB IV (UNTUK ANGGOTA D)
-- =============================================================================

-- 1. Eksekusi Stored Procedure
CALL transjakarta_dwh.sp_transform_to_dwh();

-- 2. Kueri Verifikasi Keterisian Baris (Tabel 4.1 Laporan)
SELECT 'clean_transaksi (sumber)' AS tabel, COUNT(*) AS jumlah_baris FROM transjakarta_staging.clean_transaksi
UNION ALL
SELECT 'dim_koridor', COUNT(*) FROM transjakarta_dwh.dim_koridor
UNION ALL
SELECT 'dim_halte', COUNT(*) FROM transjakarta_dwh.dim_halte
UNION ALL
SELECT 'dim_kartu', COUNT(*) FROM transjakarta_dwh.dim_kartu
UNION ALL
SELECT 'dim_waktu', COUNT(*) FROM transjakarta_dwh.dim_waktu
UNION ALL
SELECT 'fact_transaksi', COUNT(*) FROM transjakarta_dwh.fact_transaksi;

-- 3. Sampel 10 Baris Tabel Fakta
SELECT * FROM transjakarta_dwh.fact_transaksi LIMIT 10;

-- 4. Kueri Pengujian Integritas & Kualitas Data (Tabel 4.2 Laporan)
-- A. Cek Ketiadaan Pasangan Dimensi (Orphan Foreign Keys) - Harus 0 Baris
SELECT 
    COUNT(*) FILTER (WHERE k.kartu_key IS NULL) AS orphan_kartu,
    COUNT(*) FILTER (WHERE ko.koridor_key IS NULL) AS orphan_koridor,
    COUNT(*) FILTER (WHERE hi.halte_key IS NULL) AS orphan_halte_in,
    COUNT(*) FILTER (WHERE ho.halte_key IS NULL) AS orphan_halte_out,
    COUNT(*) FILTER (WHERE wi.waktu_key IS NULL) AS orphan_waktu_in,
    COUNT(*) FILTER (WHERE wo.waktu_key IS NULL) AS orphan_waktu_out
FROM transjakarta_dwh.fact_transaksi f
LEFT JOIN transjakarta_dwh.dim_kartu k ON f.kartu_key = k.kartu_key
LEFT JOIN transjakarta_dwh.dim_koridor ko ON f.koridor_key = ko.koridor_key
LEFT JOIN transjakarta_dwh.dim_halte hi ON f.halte_tap_in_key = hi.halte_key
LEFT JOIN transjakarta_dwh.dim_halte ho ON f.halte_tap_out_key = ho.halte_key
LEFT JOIN transjakarta_dwh.dim_waktu wi ON f.waktu_tap_in_key = wi.waktu_key
LEFT JOIN transjakarta_dwh.dim_waktu wo ON f.waktu_tap_out_key = wo.waktu_key;

-- B. Cek Total Nominal Pembayaran Fakta vs Bersih
SELECT 
    (SELECT SUM(pay_amount) FROM transjakarta_dwh.fact_transaksi) AS total_nominal_fakta,
    (SELECT SUM(payamount) FROM transjakarta_staging.clean_transaksi) AS total_nominal_bersih,
    CASE 
        WHEN (SELECT SUM(pay_amount) FROM transjakarta_dwh.fact_transaksi) = 
             (SELECT SUM(payamount) FROM transjakarta_staging.clean_transaksi) 
        THEN 'Valid: Nominal Identik' 
        ELSE 'Tidak Valid: Terjadi Selisih' 
    END AS status_nominal;

-- C. Cek Durasi Perjalanan Kosong atau <= 0 - Harus 0 Baris
SELECT COUNT(*) AS durasi_invalid 
FROM transjakarta_dwh.fact_transaksi 
WHERE trip_duration_seconds <= 0 OR trip_duration_seconds IS NULL;

