-- Anggota D | pgAdmin Query Tool | database transjakarta_oltp
-- Jalankan SATU blok yang dipilih, bukan seluruh file sekaligus.
-- Blok 0 bisa sekarang. Blok 1-3 setelah prosedur C berhasil dijalankan.
-- Evidence cleansing dan ERD sudah ada di P10, tidak perlu screenshot ulang.

-- 0. Kesiapan: NULL berarti objek belum tersedia, bukan jumlah baris nol.
SELECT current_database() AS database_aktif,
       (SELECT COUNT(*) FROM transjakarta_landing.stg_transaksi_landing) AS landing,
       to_regclass('transjakarta_staging.clean_transaksi') AS tabel_bersih,
       to_regclass('transjakarta_dwh.fact_transaksi') AS tabel_fakta,
       to_regprocedure('transjakarta_dwh.sp_transform_to_dwh()') AS prosedur_c;

-- EVIDENCE 1: setelah skrip prosedur C terpasang, jalankan sendiri dan
-- screenshot CALL beserta pesan sukses. Baris ini sengaja dinonaktifkan.
-- CALL transjakarta_dwh.sp_transform_to_dwh();

-- 1. EVIDENCE 2: keterisian DWH dan pembanding data bersih.
SELECT 'clean_transaksi' AS tabel, COUNT(*) AS jumlah FROM transjakarta_staging.clean_transaksi
UNION ALL SELECT 'dim_kartu', COUNT(*) FROM transjakarta_dwh.dim_kartu
UNION ALL SELECT 'dim_koridor', COUNT(*) FROM transjakarta_dwh.dim_koridor
UNION ALL SELECT 'dim_halte', COUNT(*) FROM transjakarta_dwh.dim_halte
UNION ALL SELECT 'dim_waktu', COUNT(*) FROM transjakarta_dwh.dim_waktu
UNION ALL SELECT 'fact_transaksi', COUNT(*) FROM transjakarta_dwh.fact_transaksi;

-- 2. EVIDENCE 3: contoh fakta, tanpa nomor kartu mentah atau nama penumpang.
SELECT * FROM transjakarta_dwh.fact_transaksi ORDER BY trans_id LIMIT 10;

-- 3. EVIDENCE 4: semua status harus LULUS. Data kosong tidak dianggap lulus.
WITH jumlah AS (
    SELECT
      (SELECT COUNT(*) FROM transjakarta_staging.clean_transaksi) AS bersih,
      (SELECT COUNT(*) FROM transjakarta_dwh.fact_transaksi) AS fakta,
      (SELECT COALESCE(SUM(payamount), 0) FROM transjakarta_staging.clean_transaksi) AS tarif_bersih,
      (SELECT COALESCE(SUM(pay_amount), 0) FROM transjakarta_dwh.fact_transaksi) AS tarif_fakta
), relasi AS (
    SELECT COUNT(*) FILTER (WHERE k.kartu_key IS NULL) AS kartu,
           COUNT(*) FILTER (WHERE r.koridor_key IS NULL) AS koridor,
           COUNT(*) FILTER (WHERE hi.halte_key IS NULL) AS halte_in,
           COUNT(*) FILTER (WHERE ho.halte_key IS NULL) AS halte_out,
           COUNT(*) FILTER (WHERE wi.waktu_key IS NULL) AS waktu_in,
           COUNT(*) FILTER (WHERE wo.waktu_key IS NULL) AS waktu_out
    FROM transjakarta_dwh.fact_transaksi f
    LEFT JOIN transjakarta_dwh.dim_kartu k ON k.kartu_key = f.kartu_key
    LEFT JOIN transjakarta_dwh.dim_koridor r ON r.koridor_key = f.koridor_key
    LEFT JOIN transjakarta_dwh.dim_halte hi ON hi.halte_key = f.halte_tap_in_key
    LEFT JOIN transjakarta_dwh.dim_halte ho ON ho.halte_key = f.halte_tap_out_key
    LEFT JOIN transjakarta_dwh.dim_waktu wi ON wi.waktu_key = f.waktu_tap_in_key
    LEFT JOIN transjakarta_dwh.dim_waktu wo ON wo.waktu_key = f.waktu_tap_out_key
), pemeriksaan AS (
    SELECT 'Jumlah fakta = bersih dan tidak kosong' AS pemeriksaan,
           fakta::TEXT AS aktual, bersih::TEXT AS harapan,
           fakta = bersih AND bersih > 0 AS sesuai FROM jumlah
    UNION ALL
    SELECT 'Total tarif fakta = bersih', tarif_fakta::TEXT, tarif_bersih::TEXT,
           tarif_fakta = tarif_bersih AND fakta > 0 FROM jumlah
    UNION ALL
    SELECT 'Durasi NULL atau <= 0', COUNT(*)::TEXT, '0', COUNT(*) = 0
    FROM transjakarta_dwh.fact_transaksi
    WHERE trip_duration_seconds IS NULL OR trip_duration_seconds <= 0
    UNION ALL SELECT 'FK kartu tanpa pasangan', kartu::TEXT, '0', kartu = 0 FROM relasi
    UNION ALL SELECT 'FK koridor tanpa pasangan', koridor::TEXT, '0', koridor = 0 FROM relasi
    UNION ALL SELECT 'FK halte tap-in tanpa pasangan', halte_in::TEXT, '0', halte_in = 0 FROM relasi
    UNION ALL SELECT 'FK halte tap-out tanpa pasangan', halte_out::TEXT, '0', halte_out = 0 FROM relasi
    UNION ALL SELECT 'FK waktu tap-in tanpa pasangan', waktu_in::TEXT, '0', waktu_in = 0 FROM relasi
    UNION ALL SELECT 'FK waktu tap-out tanpa pasangan', waktu_out::TEXT, '0', waktu_out = 0 FROM relasi
)
SELECT pemeriksaan, aktual, harapan,
       CASE WHEN sesuai AND (SELECT fakta > 0 FROM jumlah)
            THEN 'LULUS' ELSE 'GAGAL' END AS status
FROM pemeriksaan;

-- 4. EVIDENCE 5: setelah CALL pertama, jalankan blok berikut untuk menyimpan
-- jumlah awal. Gunakan tab dan koneksi Query Tool YANG SAMA sampai selesai.
-- Tabel sementara hanya hidup pada koneksi ini.
DROP TABLE IF EXISTS pg_temp.p10_sebelum;
CREATE TEMP TABLE p10_sebelum AS
SELECT 'dim_kartu' AS tabel, COUNT(*) AS jumlah FROM transjakarta_dwh.dim_kartu
UNION ALL SELECT 'dim_koridor', COUNT(*) FROM transjakarta_dwh.dim_koridor
UNION ALL SELECT 'dim_halte', COUNT(*) FROM transjakarta_dwh.dim_halte
UNION ALL SELECT 'dim_waktu', COUNT(*) FROM transjakarta_dwh.dim_waktu
UNION ALL SELECT 'fact_transaksi', COUNT(*) FROM transjakarta_dwh.fact_transaksi;

-- 5. Jalankan CALL kedua SECARA TERPISAH dan pastikan sukses sebelum blok 6.
-- CALL transjakarta_dwh.sp_transform_to_dwh();

-- 6. Screenshot perbandingan jumlah setelah CALL kedua sukses.
-- Ini menguji konsistensi jumlah, bukan kesamaan seluruh isi data.
WITH sesudah AS (
    SELECT 'dim_kartu' AS tabel, COUNT(*) AS jumlah FROM transjakarta_dwh.dim_kartu
    UNION ALL SELECT 'dim_koridor', COUNT(*) FROM transjakarta_dwh.dim_koridor
    UNION ALL SELECT 'dim_halte', COUNT(*) FROM transjakarta_dwh.dim_halte
    UNION ALL SELECT 'dim_waktu', COUNT(*) FROM transjakarta_dwh.dim_waktu
    UNION ALL SELECT 'fact_transaksi', COUNT(*) FROM transjakarta_dwh.fact_transaksi
)
SELECT b.tabel, b.jumlah AS eksekusi_pertama, s.jumlah AS eksekusi_kedua,
       CASE WHEN b.jumlah = s.jumlah AND b.jumlah > 0
            THEN 'LULUS' ELSE 'GAGAL' END AS status
FROM p10_sebelum b JOIN sesudah s USING (tabel)
ORDER BY b.tabel;
