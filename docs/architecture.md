# Arsitektur pipeline Transjakarta

Keputusan sejak M1: Windows Task Scheduler sebagai scheduler dan Python sebagai
orchestrator. M5 menambahkan eksekusi berurutan, audit, retry, alert, dan
penguncian. Seluruh layer data berada di PostgreSQL/Neon; Looker Studio
mengakses view agregat.

```mermaid
flowchart TD
    S[Windows Task Scheduler] --> R[Python runner]
    M[Eksekusi manual] --> R
    R --> I[Ingestion Python atau Pentaho]
    I --> N[Layer data di Neon]
    R --> N
    R --> L[Log dan alert lokal]
    N --> A[Audit dan alert database]
    N --> V[View data mart]
    V --> B[Looker Studio]
```

| Tahap runner | Input dan operasi | Syarat berhasil |
|---|---|---|
| 1 CHECK_SOURCE | Hitung `transaksi_operasional` | Sama dengan `expected_rows` |
| 2 INGESTION | Full refresh landing melalui ingest.py atau Kitchen | 189.500 baris dengan metadata batch; raw direkonsiliasi ingest.py |
| 3 DATA_CLEANSING | Klasifikasi sesuai SQL operasi bersama | 160.840 clean; 28.660 quarantine |
| 4 DWH_TRANSFORM | Stored procedure memuat empat dimensi dan satu fakta | 160.840 fakta; jumlah sesuai clean |
| 5 QUALITY_GATE | Baca empat view dan lima audit pada `dm_data_quality` | Tepat lima nama audit yang diharapkan, seluruh status lulus |
| 6 DASHBOARD_VERIFY | Jumlahkan transaksi dan pendapatan view tarif | 160.840 transaksi dan Rp429.444.500 |

Angka tersebut merupakan kontrak dataset historis proyek. Jika dataset berubah,
revisi baseline runner, rekonsiliasi SQL, dan bukti uji bersama-sama; mengganti
`expected_rows` saja belum cukup.

| Layer | Objek utama |
|---|---|
| Source | `transjakarta_oltp.transaksi_operasional` |
| Landing | `transjakarta_landing.stg_transaksi_landing`, metadata extraction_timestamp/batch_id/source_system |
| Staging | `transjakarta_staging.clean_transaksi`, `quarantine_transaksi` |
| DWH | `transjakarta_dwh.fact_transaksi`, `dim_kartu`, `dim_koridor`, `dim_halte`, `dim_waktu` |
| Serving | `public.dm_kpi_koridor_halte`, `dm_kpi_waktu`, `dm_kpi_tarif`, `dm_kpi_bank` |
| DQ | `public.dm_data_quality` untuk audit; `dm_kpi_data_quality` untuk rasio karantina |
| Operasional | `ingestion_runs`, `orchestration_logs`, `pipeline_alerts`, `v_pipeline_health_summary` |

```mermaid
erDiagram
    dim_kartu ||--o{ fact_transaksi : kartu_key
    dim_koridor ||--o{ fact_transaksi : koridor_key
    dim_halte ||--o{ fact_transaksi : tap_in_dan_tap_out
    dim_waktu ||--o{ fact_transaksi : tap_in_dan_tap_out
```

Grain fakta adalah satu transaksi. `trans_id` merupakan primary key;
enam foreign key mengarah pada empat dimensi. Nomor kartu di DWH diubah menjadi
hash SHA-256, nama penumpang tidak dimuat. Hash tanpa salt merupakan
pseudonimisasi, sehingga akses ke layer raw tetap dibatasi. Kelompok usia
menggunakan tahun referensi 2023 sesuai transformasi asal.

## Pengendalian kegagalan

Transient error mendapat maksimal tiga retry setelah percobaan pertama,
dengan jeda dasar 2, 4, 8 detik, dibatasi 30 detik per jeda. DQ/schema/kontrak
source yang tidak sesuai berhenti tanpa retry. Lock `205251026` melindungi
rentang ingestion sampai verifikasi; `205251025` digunakan ingestion.
Penguncian mengoordinasikan proses yang mengikuti protokol yang sama;
penulisan SQL manual dan hilangnya koneksi lock tetap merupakan batasannya.

Setiap tahap commit terpisah. Cleansing dan transform memeriksa jumlah sebelum
commit; retry membatalkan transaksi tahap yang gagal. Ingestion mengosongkan
landing sebelum subprocess dimulai, sehingga kegagalan proses berikutnya
dapat meninggalkan landing kosong. Ini bukan publikasi seluruh pipeline
dalam satu transaksi. Perbaikan atomic publication menyeluruh memerlukan
perubahan arsitektur berikutnya.

Alert disimpan ke JSONL agar kegagalan koneksi database tetap dapat dilacak.
Pencatatan database dilakukan jika koneksi tersedia. Webhook tidak dikonfigurasi;
jika nanti diaktifkan, pengiriman bersifat sinkron dengan timeout lima detik.

## Setup dan akses dashboard

SQL 01–04 menyiapkan kontrol ingestion, staging, DWH, dan procedure; 05
menyiapkan view serving; 06 audit orkestrasi/DQ; 07 alert; 08 role BI; 09 rasio
karantina. Setup tidak melakukan DROP TABLE atau memuat ulang transaksi.
View serving yang sudah ada dipertahankan dan kolom minimumnya diperiksa.
Ini melindungi view aktif yang lebih lengkap daripada paket M4 asal.

Role `bi_viewer` mendapat USAGE schema public dan SELECT pada view terkait.
Pada database baru, role ini NOLOGIN sampai kredensial konektor disiapkan
terpisah. Setup tidak mencabut hak lama yang mungkin telah diberikan admin;
verifikasi privilege tetap diperlukan pada database yang sudah beroperasi.
