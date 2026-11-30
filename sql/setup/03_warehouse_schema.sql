CREATE SCHEMA IF NOT EXISTS transjakarta_dwh;

-- 1. Dimensi Koridor
CREATE TABLE IF NOT EXISTS transjakarta_dwh.dim_koridor (
    koridor_key BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    corridor_id VARCHAR(50) NOT NULL,
    corridor_name VARCHAR(150),
    CONSTRAINT uq_dim_koridor UNIQUE (corridor_id)
);

-- 2. Dimensi Halte (Mencakup Halte Tap-In dan Tap-Out)
CREATE TABLE IF NOT EXISTS transjakarta_dwh.dim_halte (
    halte_key BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    stop_id VARCHAR(50) NOT NULL,
    stop_name VARCHAR(150),
    stop_lat DOUBLE PRECISION,
    stop_lon DOUBLE PRECISION,
    CONSTRAINT uq_dim_halte UNIQUE (stop_id)
);

-- 3. Dimensi Kartu & Demografi Penumpang (Privasi Aman via Hash SHA-256)
CREATE TABLE IF NOT EXISTS transjakarta_dwh.dim_kartu (
    kartu_key BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    card_hash CHAR(64) NOT NULL,
    card_bank VARCHAR(50),
    card_sex VARCHAR(10),
    age_group VARCHAR(20),
    CONSTRAINT uq_dim_kartu UNIQUE (card_hash)
);

-- 4. Dimensi Waktu
CREATE TABLE IF NOT EXISTS transjakarta_dwh.dim_waktu (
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
CREATE TABLE IF NOT EXISTS transjakarta_dwh.fact_transaksi (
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
CREATE INDEX IF NOT EXISTS idx_fk_fact_kartu ON transjakarta_dwh.fact_transaksi(kartu_key);
CREATE INDEX IF NOT EXISTS idx_fk_fact_koridor ON transjakarta_dwh.fact_transaksi(koridor_key);
CREATE INDEX IF NOT EXISTS idx_fk_fact_halte_in ON transjakarta_dwh.fact_transaksi(halte_tap_in_key);
CREATE INDEX IF NOT EXISTS idx_fk_fact_halte_out ON transjakarta_dwh.fact_transaksi(halte_tap_out_key);
CREATE INDEX IF NOT EXISTS idx_fk_fact_waktu_in ON transjakarta_dwh.fact_transaksi(waktu_tap_in_key);
CREATE INDEX IF NOT EXISTS idx_fk_fact_waktu_out ON transjakarta_dwh.fact_transaksi(waktu_tap_out_key);


-- =============================================================================
