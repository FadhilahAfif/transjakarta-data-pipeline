CREATE SCHEMA IF NOT EXISTS transjakarta_staging;

-- 1. Tabel Penampung Data Bersih Lolos Validasi (18 Kolom Analitik)
CREATE TABLE IF NOT EXISTS transjakarta_staging.clean_transaksi (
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
CREATE TABLE IF NOT EXISTS transjakarta_staging.quarantine_transaksi (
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
