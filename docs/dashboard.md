# Kontrak dashboard

[Dashboard kelompok](https://datastudio.google.com/reporting/0a03087d-fb8a-4cb5-984c-5f9ef20144df)
menggunakan konektor PostgreSQL dengan akses view untuk `bi_viewer`.

| Visual/metrik | View dan agregasi |
|---|---|
| Total transaksi | SUM(total_transaksi), `dm_kpi_tarif` |
| Pendapatan | SUM(total_pendapatan_rp), `dm_kpi_tarif` |
| Durasi perjalanan | SUM(total_durasi_detik) / SUM(total_penumpang) / 60, `dm_kpi_koridor_halte` |
| Koridor/halte dan peta | corridor_id/name, tap_in_halte, stop_id/lat/lon, total_penumpang |
| Waktu | tahun, bulan, tanggal, jam, total_transaksi, `dm_kpi_waktu` |
| Bank | card_bank, total_penggunaan, `dm_kpi_bank` |
| Data dikarantina | MAX(persentase), `dm_kpi_data_quality`, filter kode_metrik = QUARANTINE_RATE |

Durasi harus memakai rata-rata tertimbang, bukan rata-rata dari rata-rata
per halte. Nilai acuan yang sudah diamati pada dashboard: 160.840 transaksi,
Rp429.444.500, sekitar 72,14 menit, dan 15,12% karantina.

`persentase` menggunakan skala 0–100. Format Looker Studio yang dipakai adalah
`#,##0.00'%'` agar tanda persen ditambahkan tanpa mengalikan nilainya lagi.
`dihitung_pada` adalah waktu query, bukan timestamp ingestion terakhir.

Lima audit DWH pada `dm_data_quality` berisi test_name/description/audit_status.
Jangan gunakan view itu sebagai sumber field persentase. Riwayat perbaikannya
ada di [quarantine_metric_fix.md](quarantine_metric_fix.md).

Tahap keenam runner membaca view dengan kredensial runner. Ia tidak login
sebagai bi_viewer, tidak menjalankan browser, dan tidak memaksa cache Looker
Studio diperbarui. Untuk demo, refresh dashboard lalu periksa kartu, tabel,
peta, dan kesesuaian metrik secara terpisah.
