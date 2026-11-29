-- =============================================================================
-- SKRIP PEMBERSIHAN DATA DAN PEMISAHAN ANOMALI (ANGGOTA A)
-- Database : transjakarta_oltp
-- Schema   : transjakarta_staging
-- =============================================================================

CREATE SCHEMA IF NOT EXISTS transjakarta_staging;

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
                    CASE WHEN tapintime IS NOT NULL AND tapouttime IS NOT NULL AND tapouttime <= tapintime THEN 'tapOut tidak setelah tapIn' END,
                    CASE WHEN payamount IS NOT NULL AND payamount NOT IN (0, 3500, 20000) THEN 'payAmount nominal tidak sah' END,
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
SELECT * FROM classified_data WHERE error_reason IS NOT NULL;

COMMIT;

SELECT 
    (SELECT COUNT(*) FROM transjakarta_landing.stg_transaksi_landing) AS total_landing,
    (SELECT COUNT(*) FROM transjakarta_staging.clean_transaksi) AS total_bersih,
    (SELECT COUNT(*) FROM transjakarta_staging.quarantine_transaksi) AS total_karantina;