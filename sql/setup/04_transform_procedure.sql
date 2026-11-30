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
