-- Transaction controlled by the caller.
TRUNCATE TABLE transjakarta_staging.clean_transaksi;
TRUNCATE TABLE transjakarta_staging.quarantine_transaksi;

WITH classified_data AS (
    SELECT *,
        NULLIF(array_to_string(ARRAY[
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
        ], '; '), '') AS error_reason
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
    FROM classified_data WHERE error_reason IS NULL
)
INSERT INTO transjakarta_staging.quarantine_transaksi (
    transid, paycardid, paycardbank, paycardname, paycardsex, paycardbirthdate,
    corridorid, corridorname, direction, tapinstops, tapinstopsname, tapinstopslat,
    tapinstopslon, stopstartseq, tapintime, tapoutstops, tapoutstopsname,
    tapoutstopslat, tapoutstopslon, stopendseq, tapouttime, payamount, error_reason
)
SELECT
    transid, paycardid, paycardbank, paycardname, paycardsex, paycardbirthdate,
    corridorid, corridorname, direction, tapinstops, tapinstopsname, tapinstopslat,
    tapinstopslon, stopstartseq, tapintime, tapoutstops, tapoutstopsname,
    tapoutstopslat, tapoutstopslon, stopendseq, tapouttime, payamount, error_reason
FROM classified_data WHERE error_reason IS NOT NULL;
