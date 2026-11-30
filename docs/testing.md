# Pengujian dan batas kesimpulan

## Bukti asli anggota C — 23 November 2026

Bukti asli disimpan tanpa perubahan isi pada
`evidence/testing/2026-11-23/`. Nama screenshot disederhanakan; checksum asal
ada pada file_manifest.md. Laporan asli disimpan pada arsip paket C.

| Kelompok uji | Hasil yang tercatat |
|---|---|
| Error handling | 5/5 skenario lulus: retry koneksi, recovery lock, fail-fast DQ, fail-fast source, recovery penuh |
| Volume 1x | 189.500 source; 18,105 detik |
| Volume 2x | 379.000 source; 32,707 detik |
| Volume 3x | 568.500 source; 53,669 detik |
| Endurance | 3/3 sukses; rata-rata 28,919 detik |
| Concurrency setelah patch | 1 worker sukses, 2 gagal terkendali; fakta akhir 160.840, lima audit lulus |

Benchmark volume memakai SQL insert langsung dan empat pemeriksaan struktural,
bukan seluruh ingestion Python dan bukan lima audit baseline tetap. Hasil
concurrency berarti integritas akhir terjaga pada skenario itu; bukan tiga
worker seluruhnya berhasil. Procedure transform memakai sekitar 72–76% durasi
benchmark; penyebab internalnya belum dibuktikan dengan profiling query.
Durasi worker concurrency mencakup cara pengukuran/waktu tunggu orchestrator
uji; jangan memperlakukannya sebagai pengukuran eksklusif proses server.

## Integrasi repo — 29 November 2026

SQL setup 01–09, cleansing, dan procedure diuji pada PostgreSQL 17.10 terisolasi
dengan dataset lengkap. Eksekusi menggunakan mode single-user tanpa TCP karena
koneksi jaringan database dari terminal ditolak oleh lingkungan eksekusi.
Ini memvalidasi SQL dan data, bukan keseluruhan runner subprocess atau Neon.

| Pemeriksaan | Hasil |
|---|---|
| Source / landing | 189.500 / 189.500 |
| Clean / quarantine / fact | 160.840 / 28.660 / 160.840 |
| Pendapatan | Rp429.444.500 |
| Audit DWH | 5/5 lulus |
| Rasio karantina | 15,12%; status FAILED terhadap ambang <1% |
| Setup ulang | Sembilan file dapat diulang; fakta tetap 160.840 |
| Akses role BI pada database baru | View tarif dan karantina terbaca; tidak mendapat USAGE schema raw/staging/DWH |
| Dataset | SHA-256 sama dengan paket A dan file asli |

JSON dan log SQL berada di `evidence/integration/2026-11-29/`.
Unit test baru memeriksa daftar audit yang tepat, penolakan status palsu,
guard target testing, kepemilikan transaksi cleansing, retry 2/4/8 detik,
serta fail-fast tanpa retry. Hasil suite lengkap dicatat pada unit_tests.txt.
Lima belas tes yang memerlukan koneksi database lama dilewati dan belum
dinyatakan lulus.

## Mengulang pengujian

1. Jalankan unit test dari README.
2. Untuk integration test ingestion lama, set M2_TEST_DSN ke database kosong
   bernama transjakarta_m2_test* yang bukan database aktif.
3. Siapkan testing branch atau database lokal khusus M5. Konfigurasi uji hanya
   menerima endpoint testing terverifikasi atau localhost dengan dbname
   transjakarta_m5_test_*. Perubahan allowlist harus ditinjau terhadap endpoint
   branch sebenarnya. Guard bukan pengganti pembatasan hak database.
4. Instal requirements-dev.txt untuk psutil, lalu jalankan dua suite C versi
   integrasi. Hasil baru memakai folder bertimestamp agar bukti asal tidak tertimpa.
5. Periksa ulang clean/fact, pendapatan, lima DQ, dan jumlah source setelah
   stress test. Pemulihan yang gagal harus diselesaikan sebelum demo.

Skrip uji mengubah source dan tabel turunan. Jangan menjalankannya pada main.
Webhook tetap nonaktif. Dependensi psutil belum diuji pada lingkungan integrasi
ini, sehingga stress test versi integrasi belum dinyatakan lulus ulang.

## Status operasional yang masih perlu diverifikasi

- Full runner gabungan melalui koneksi Neon, termasuk retry, lock, dan engine
  Kitchen belum dijalankan ulang; bukti C berasal dari versi handover.
- Definisi scheduler 05.00 WIB sudah diekspor. Pendaftaran task dibatasi sistem
  dan gagal; belum ada bukti eksekusi otomatis dari task terdaftar.
- Refresh Looker Studio dilakukan terpisah. Perbaikan kartu karantina sebelumnya
  sudah diamati; penataan repo tidak merupakan deployment ulang dashboard.

Selesaikan pemeriksaan tersebut di PowerShell biasa sebelum menyebut paket
siap demo end-to-end terjadwal.
