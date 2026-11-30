# Perubahan dari paket asal ke repo terpadu

| Bagian | Perubahan dan alasan |
|---|---|
| Entry point | Runner C menjadi `runner.py`; dasar enam tahap A tetap diatribusikan |
| Penamaan | Nama berkas berdasarkan fungsi, bukan nama anggota atau pertemuan |
| Dataset | Nama, lokasi, dan isi `Raw Data/dfTransjakarta180kRows.csv` dipertahankan |
| SQL M3 | DDL staging, DWH, procedure, dan cleansing dipisahkan; DROP TABLE pada setup lama tidak disalin |
| Setup | `setup_pipeline.py` menjalankan sembilan file berurutan; mode impor awal menolak overwrite |
| View M4 | Bootstrap koridor/halte menambah stop_id, koordinat, dan total_durasi_detik; view lama yang sudah ada tidak ditimpa, kontrak kolom diperiksa |
| Governance | Query lama dengan kolom card_number yang tidak tersedia dan password literal tidak dijadikan setup aktif |
| KPI karantina | View tersendiri mempertahankan lima audit `dm_data_quality` milik runner |
| Konfigurasi | Validasi runner menggunakan validator ingest.py; konfigurasi Neon A disalin ke berkas privat terpisah tanpa menimpa config lokal |
| Cleansing | Runner dan stress test membaca satu SQL; caller memiliki transaksi |
| Commit | Rekonsiliasi jumlah cleansing/DWH dilakukan sebelum commit tahap tersebut |
| Quality gate | Memeriksa tepat lima nama audit; string seperti NOT PASSED tidak lagi lolos pencocokan substring |
| Verifikasi akhir | Memeriksa pendapatan sekaligus jumlah transaksi; label tidak lagi menyatakan pengujian kredensial BI |
| Ingestion | Keberadaan engine/file diperiksa sebelum truncate; subprocess dibatasi 30 menit |
| Run ID | Sufiks acak diperpanjang dari 4 menjadi 12 digit hex; mengurangi kemungkinan tabrakan, bukan jaminan matematis tanpa collision |
| Pengujian C | Guard memakai allowlist endpoint testing langsung/pooler; localhost wajib memakai nama database uji khusus |
| Bukti | Bukti C 23 November dipertahankan; hasil integrasi baru ditulis terpisah dengan tanggal dan cakupan |
| Pemulihan stress | Setelah menghapus data sintetik, runner pemulihan dipanggil juga pada jalur finally; kegagalan pemulihan dicatat |
| Scheduler | Skrip menghasilkan XML task harian 05.00 WIB, working directory dan interpreter eksplisit, instance bertumpuk diabaikan |

Arsitektur Windows Task Scheduler + Python tetap digunakan. Integrasi tidak
mengubah nama database, schema, tabel, procedure, atau task Windows.
Perubahan lokal ini belum dijalankan sebagai full runner di Neon; lihat testing.md.
