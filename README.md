# Transjakarta Data Pipeline

Proyek akhir Data Engineering: ingestion transaksi Transjakarta, cleansing dan
karantina, data warehouse berbentuk star schema, data mart, dashboard, serta
orkestrasi dan pengujian Milestone 5.

Mulai dari [arsitektur](docs/architecture.md), [perubahan arsitektur](docs/architecture_changes.md),
[hasil pengujian](docs/testing.md), dan [indeks bukti](evidence/README.md).
[Manifest berkas](docs/file_manifest.md) menjelaskan asal berkas proyek.

| Komponen | Fungsi |
|---|---|
| Windows Task Scheduler | Pemicu harian, rancangan pukul 05.00 WIB |
| `runner.py` | Satu entry point untuk enam tahap pipeline |
| Python / Pentaho Kitchen | Ingestion dari tabel source ke landing |
| PostgreSQL 17 / Neon | Source, landing, staging, DWH, view, dan audit |
| Looker Studio | Membaca view agregat dengan akun BI terbatas |

## Struktur utama

| Lokasi | Isi |
|---|---|
| `scripts/` | Ingestion, setup, verifikasi, scheduler, dan pengujian operasional |
| `sql/setup/` | Sembilan SQL berurutan untuk menyiapkan objek database |
| `sql/operations/` | SQL cleansing yang digunakan bersama oleh runner dan benchmark |
| `sql/verify/` | Query verifikasi ingestion dan pipeline |
| `tests/` | Unit test dan integration test yang membutuhkan database uji |
| `pentaho/` | Template job; `ingestion.kjb` dibuat di komputer masing-masing |
| `docs/` | Panduan arsitektur, pengujian, dashboard, dan kontribusi |
| `evidence/` | Bukti asli pengujian C serta bukti integrasi baru yang terpisah |
| `data/README.md` | Identitas dan checksum dataset |
| `Raw Data/` | Dataset lokal dengan nama asli, tidak dimasukkan ke Git |

Arsip paket anggota berada di `archive/handover/` pada komputer integrasi dan
tidak masuk Git. Hanya kode pada root, `scripts/`, dan `sql/` yang menjadi versi aktif.

## Persiapan

Gunakan Windows, Python 3.10 atau lebih baru, dan PostgreSQL 17 atau Neon.
Versi integrasi yang diuji: Python 3.14 dan PostgreSQL 17.10. Pentaho bersifat
opsional untuk `--engine kitchen`; jalur `direct` hanya memerlukan Python.

```powershell
py -m venv .venv
.\.venv\Scripts\python.exe -m pip install -r requirements.txt
Copy-Item config.example.json config.json
```

Isi konfigurasi privat dengan `host`, `port`, `dbname`, `user`, `password`, dan
`expected_rows` sebesar `189500`. Jangan masukkan password ke Git. Koneksi Neon
memakai SSL; koneksi loopback lokal memakai koneksi tanpa SSL. Jangan mengubah
konfigurasi yang sudah benar hanya untuk mengikuti contoh.

Pada komputer integrasi, konfigurasi lokal lama tetap `config.json`; salinan
konfigurasi Neon paket A tersedia sebagai **`config.neon.json`**, diabaikan Git.
Contoh Neon di bawah memakai berkas tersebut. Di komputer lain, buat berkas itu
dari contoh dan isi kredensial sendiri.

Database baru harus dibuat terlebih dahulu. Jika source dan landing belum ada,
muat dataset asli tepat satu kali:

```powershell
.\prepare.ps1 -ConfigPath .\config.neon.json -InitializeSourceCsv '.\Raw Data\dfTransjakarta180kRows.csv'
```

Jika source dan landing sudah tersedia, jalankan setup tanpa impor CSV:

```powershell
.\.venv\Scripts\python.exe scripts\setup_pipeline.py --config config.neon.json
```

Setup menjalankan `sql/setup/01` sampai `09`, lalu membuat job Pentaho. Setup
tidak menjalankan cleansing maupun transformasi. Impor awal menolak menimpa
tabel source/landing yang sudah ada. Setup ulang mempertahankan isi tabel;
perbedaan struktur lama memerlukan migrasi yang ditinjau terlebih dahulu.
Role baru `bi_viewer` dibuat `NOLOGIN`: aktifkan login dan atur password secara
terpisah jika akan menjadi akun konektor. Role yang sudah ada tidak direset.

## Menjalankan pipeline

```powershell
.\.venv\Scripts\python.exe runner.py --config config.neon.json --mode manual --engine direct
```

Urutannya adalah cek source, ingestion, cleansing, `sp_transform_to_dwh()`,
lima pemeriksaan DQ, lalu rekonsiliasi view dashboard. Tahap berikutnya hanya
dijalankan setelah tahap sebelumnya berhasil. Status dicatat di
`transjakarta_landing.orchestration_logs`; alert tersimpan di tabel
`pipeline_alerts` dan `logs/alerts.jsonl`. Webhook opsional dan tidak diaktifkan.

Alternatif Pentaho: buat job dengan `prepare.ps1 -JobOnly`, lalu gunakan
`--engine kitchen --pdi-home 'C:\path\data-integration'`. Runner meneruskan
konfigurasi yang dipilih sebagai parameter job. `run_ingestion.ps1` hanya
menjalankan ingestion, bukan keenam tahap.

Pipeline melakukan **full refresh** landing, staging, dan DWH. Gunakan saat
tidak ada proses lain yang menulis tabel tersebut. Setiap tahap memiliki batas
transaksi sendiri; kegagalan quality gate tidak membatalkan seluruh tahap yang
sudah commit. Tahap terakhir memeriksa metrik view melalui akun runner;
rendering atau refresh Looker Studio tetap diperiksa terpisah.

## Penjadwalan harian

```powershell
.\scripts\register_scheduler.ps1 -ConfigPath .\config.neon.json -DailyTime '05:00'
.\scripts\register_scheduler.ps1 -ConfigPath .\config.neon.json -DailyTime '05:00' -Register
```

Perintah pertama mengekspor definisi XML; perintah kedua mendaftarkan
`Transjakarta_E2E_Pipeline_M5`. Task memakai Python `.venv`, working directory
root proyek, dan `--mode scheduled --engine direct`. Task memerlukan sesi
pengguna Windows yang login dan internet; instance yang bertumpuk diabaikan.
Jadwal memakai zona waktu Windows `SE Asia Standard Time` (WIB).

**Status integrasi:** XML sudah dibuat. Pendaftaran task dari lingkungan ini
gagal dengan `The network address is invalid`; task belum terkonfirmasi
terdaftar. Jalankan perintah `-Register` di PowerShell Windows biasa, lalu
periksa Next Run Time dan History. Bukti kegagalan ada di `evidence/scheduler/`.

## Verifikasi dan pengujian

```powershell
.\.venv\Scripts\python.exe -m unittest discover -s tests -v
.\.venv\Scripts\python.exe -m pip install -r requirements-dev.txt
.\.venv\Scripts\python.exe scripts\test_error_handling.py --config config.testing.json
.\.venv\Scripts\python.exe scripts\stress_test.py --config config.testing.json
```

Dua perintah terakhir mengubah data dan hanya boleh menggunakan target testing
yang diizinkan; mulai dari `config.testing.example.json`. Unit test database
lama memakai `M2_TEST_DSN` dengan database kosong `transjakarta_m2_test*`.
Tanpa variabel tersebut, 15 tes database ditandai skipped, bukan lulus.
Lihat [cakupan dan batas verifikasi](docs/testing.md) sebelum menyimpulkan
hasil untuk produksi.

Hasil SQL integrasi pada dataset lengkap: source/landing **189.500** baris,
clean/fact **160.840**, karantina **28.660**, pendapatan **Rp429.444.500**,
dan **5/5 audit DWH PASSED**. Setup diulang tanpa mengubah jumlah fakta.
Persentase karantina **15,12%** berstatus `FAILED` terhadap target di bawah
1%; ini metrik sumber yang terpisah dari kelulusan lima audit DWH.

Dashboard: [Laporan Looker Studio kelompok](https://datastudio.google.com/reporting/0a03087d-fb8a-4cb5-984c-5f9ef20144df).
Petunjuk field dan agregasi ada di [panduan dashboard](docs/dashboard.md).
