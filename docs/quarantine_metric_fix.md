# Perbaikan kartu Data dikarantina

Tanggal: 29 November 2026. Perubahan sudah diterapkan pada database Neon
branch `main` dan laporan Looker Studio yang digunakan kelompok.

## Penyebab

Kartu menggunakan sumber `dm_data_quality` yang masih menyimpan metadata
kolom M4, termasuk `persentase`. Pemeriksaan database langsung menunjukkan
bahwa `public.dm_data_quality` kini memiliki `test_name`, `description`, dan
`audit_status` untuk lima audit DWH M5. Query kartu gagal karena kolom
`persentase` tidak tersedia.

## Perubahan

- SQL: `sql/setup/09_quarantine_metrics.sql` membuat
  `public.dm_kpi_data_quality` dan memberikan SELECT kepada `bi_viewer`.
- View baru hanya mengeluarkan hitungan dan metadata agregat. Hak baca tabel
  mentah tidak ditambahkan.
- Sumber reusable yang dipakai kartu diubah dari tabel `dm_data_quality`
  menjadi custom query berikut, lalu dinamai `dm_kpi_data_quality`:

```sql
SELECT kode_metrik, nama_metrik, jumlah_kasus, total_data,
       persentase, ambang_persen, status, dihitung_pada
FROM public.dm_kpi_data_quality
```

- Filter kartu: include `kode_metrik = QUARANTINE_RATE`, menggantikan
  nilai lama `karantina`.
- Metrik kartu: MAX(persentase), dengan nama tampilan Data dikarantina.
- Format angka kustom: `#,##0.00'%'`. Simbol persen bersifat literal karena
  SQL sudah menghasilkan nilai pada skala 0-100.
- Quality gate runner tetap membaca `public.dm_data_quality`.

## Verifikasi

1. View diuji pada branch `m5-testing-c`. Saat itu landing kosong dan
   karantina masih berisi 28.660 baris: query menghasilkan persentase NULL
   dengan status NO_DATA, tanpa pembagian nol. Privilege SELECT bi_viewer
   terkonfirmasi melalui katalog.
2. Pada main: sumber dan landing 189.500, bersih dan fakta 160.840,
   karantina 28.660. View menghasilkan persentase 15,12 dan SELECT
   bi_viewer tersedia.
3. Koneksi Looker Studio memakai kredensial bi_viewer yang sudah tersimpan.
   Reconnect berhasil tanpa perubahan field. Nilai kartu tampil 15.12%
   dalam mode tampilan, termasuk setelah halaman dimuat ulang.
4. Kueri ulang quality gate main menghasilkan lima pemeriksaan lulus:
   duplicate, null, range, referential integrity, dan rekonsiliasi.

Status FAILED pada KPI karantina berarti rasio 15,12% belum memenuhi target
<1%; ini tidak sama dengan kegagalan konfigurasi maupun kegagalan audit
terhadap transaksi bersih di DWH. `dihitung_pada` adalah waktu kalkulasi kueri.
KPI merangkum snapshot landing/staging, bukan tren karantina per tanggal atau
per koridor. Tidak ada pipeline maupun stress test yang dijalankan ulang.

Laporan: https://datastudio.google.com/reporting/0a03087d-fb8a-4cb5-984c-5f9ef20144df
