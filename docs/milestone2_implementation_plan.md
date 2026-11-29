# Rencana Implementasi Milestone 2 Transjakarta

> Untuk pelaksana: gunakan alur executing-plans untuk mengerjakan dan memverifikasi setiap tahap secara berurutan. Dokumen ini adalah rencana, bukan bukti implementasi selesai.

**Tujuan:** Memindahkan seluruh transaksi dari OLTP PostgreSQL ke landing secara atomik, menambahkan metadata, memverifikasi kesamaan data, dan menyediakan job Pentaho yang siap disambungkan ke pengolahan berikutnya.

**Arsitektur:** Python dan Psycopg 3 mengendalikan ingestion di PostgreSQL. Pentaho menjalankan Python dan menentukan jalur sukses atau gagal. Landing menjadi batas akhir Milestone 2; proses validasi bisnis dan MySQL pada Milestone 1 tetap menjadi tujuan pengembangan berikutnya.

**Teknologi:** PostgreSQL 17 yang sudah terpasang, Python yang kompatibel dengan Psycopg 3, Pentaho PDI beserta Java yang cocok dengan instalasi aktual, SQL, dan PowerShell sebagai launcher Windows.

**Acuan:** Task 4 – Milestone 2; tab P9 dan Pembagian Tugas; rancangan serta prototipe pada tab P5 di dokumen kelompok Data Engineering. Sumber dokumen: https://docs.google.com/document/d/1b5ItziwU6u6iJlkdX6RIVO421NhKIyxEp-QXiBMI3Fw

## 1. Kondisi awal dan batas pekerjaan

Terbukti dari output eksekusi pengguna:
- Database transjakarta_oltp sudah dibuat.
- transjakarta_oltp.transaksi_operasional berisi 189.500 baris dan 22 kolom.
- transjakarta_landing.stg_transaksi_landing kosong dan memiliki 25 kolom.
- Sumber impor adalah D:/tugas-akhir-DatEng/Raw Data/dfTransjakarta180kRows.csv.
- Dataset kecil dfTransjakarta.csv tidak digabungkan.
- Tabel sumber memiliki primary key transid.

Belum dibuat: skrip ingestion, tabel kontrol eksekusi, job Pentaho, pengujian integrasi, dan laporan bagian D.

Batas Milestone 2:
- Tidak membersihkan, mengisi NULL, menghapus duplikat, atau menghitung atribut bisnis.
- Tidak membuat karantina, warehouse, data mart, dashboard, CDC, atau jadwal produksi.
- Tidak menjalankan ulang setup_transjakarta.sql pada tabel yang sudah ada.
- Tidak mengubah autentikasi PostgreSQL menjadi tanpa password.
- CSV asli dipertahankan sebagai arsip; landing adalah salinan nilai OLTP, bukan salinan byte CSV.
- Penambahan objek kontrol merupakan usulan teknis yang harus dijelaskan dalam dokumentasi kelompok.

## 2. Keputusan desain

| Aspek | Keputusan |
|---|---|
| Pola | Full snapshot batch, dijalankan sesuai kebutuhan |
| Pemindahan | Python menjalankan INSERT INTO ... SELECT dengan 22 kolom eksplisit |
| Alasan | Sumber dan landing berada pada database PostgreSQL yang sama; tidak perlu membawa seluruh data ke memori Python |
| Transaksi | Satu transaksi untuk penulisan landing, validasi, dan status SUCCESS |
| Konsistensi sumber | Snapshot REPEATABLE READ agar penghitungan, pemindahan, dan pembandingan membaca keadaan sumber yang sama |
| Identitas | batch_id diberikan dari luar skrip; retry memakai ID sama |
| Snapshot baru | ID baru hanya untuk pengambilan snapshot baru yang disengaja |
| Eksekusi bersamaan | Tolak run kedua dengan advisory lock; satu pipeline aktif pada satu waktu |
| Sukses ulang | Batch SUCCESS dikembalikan sebagai ALREADY_SUCCESS tanpa menambah landing |
| Kegagalan | Rollback batch, catat FAILED setelah rollback, kembalikan exit code bukan nol |
| Timezone | extraction_timestamp bertipe TIMESTAMP memakai waktu WIB secara eksplisit; 22 kolom asli tidak dikonversi timezone |
| Penggunaan berikutnya | Konsumen wajib memfilter batch_id yang statusnya SUCCESS |

ALREADY_SUCCESS berarti memakai snapshot yang sudah selesai, bukan mengambil perubahan terbaru dari sumber.

Penulisan ini termasuk batch ingestion meskipun bukan loop commit per 5.000 baris. Narasi C tentang batching perlu diselaraskan dengan implementasi final; tidak menjanjikan durasi hitungan detik atau RAM tertentu sebelum pengukuran.

## 3. Struktur berkas yang direncanakan

Folder proyek yang dituju: D:/tugas-akhir-DatEng/milestone-2/.
Jika sesi pelaksana tidak memiliki izin tulis ke folder tersebut, buat paket di workspace yang diizinkan dan berikan langkah penempatan ke folder tujuan. Jangan mengubah pembatasan akses.

| Berkas | Tanggung jawab |
|---|---|
| README.md | Prasyarat, konfigurasi, cara menjalankan, pemeriksaan, dan penanganan gagal |
| requirements.txt | Versi Psycopg yang telah diuji |
| config.example.json | Contoh host, port, nama database, user, expected_rows; tanpa password |
| sql/01_ingestion_control.sql | Membuat objek kontrol dan pengaman batch tanpa mengubah sumber |
| sql/02_verify_batch.sql | Pemeriksaan jumlah, metadata, dan kesamaan data untuk batch yang dipilih |
| scripts/ingest.py | Ingestion, transaksi, log, dan status proses |
| run_ingestion.ps1 | Memuat konfigurasi, meminta password bila diperlukan, menjalankan job, meneruskan exit code |
| pentaho/milestone2_ingestion.kjb | START → Shell Python → Success atau Abort |
| tests/test_ingestion_integration.py | Pengujian nyata menggunakan tabel khusus uji, terpisah dari sumber utama |
| logs/ | Log eksekusi tanpa password atau data pribadi per baris |
| evidence/ | Screenshot dan ringkasan verifikasi untuk laporan |

Nama folder baru adalah rencana; belum dibuat dalam tahap perencanaan ini.

## 4. Antarmuka yang dipakai bersama

Perintah skrip:
python scripts/ingest.py --config config.json --batch-id M2_001

- batch_id: 1–50 karakter huruf, angka, underscore, atau tanda minus.
- Semua nilai SQL dinamis diikat sebagai parameter, bukan dirangkai sebagai SQL.
- expected_rows awal: 189500. Pengubahan jumlah sumber di masa depan harus disertai pembaruan konfigurasi yang disengaja.
- Password diperoleh dari prompt launcher atau environment proses, bukan disimpan dalam config, .kjb, argumen command line, atau log.
- Konfigurasi dipisahkan dari kode. Python executable dan folder proyek menggunakan lokasi eksplisit yang telah diverifikasi.
- Exit code 0: SUCCESS atau ALREADY_SUCCESS. Exit code bukan nol: gagal atau input tidak valid.
- Ringkasan log: batch_id, status, jumlah sumber, jumlah landing, jumlah perbedaan, waktu mulai/selesai, dan durasi.
- Pentaho menerima parameter BATCH_ID, CONFIG_PATH, dan PYTHON_EXE.
- Shell entry dijalankan dengan working directory proyek. Launcher harus meneruskan exit code Python; uji ini secara nyata.
- Untuk tahap selanjutnya, BATCH_ID yang sama diteruskan ke transformasi pembaca landing. Jangan memilih batch terbaru hanya dari timestamp.

## 5. Objek kontrol

Usulan tabel transjakarta_landing.ingestion_runs:
- batch_id VARCHAR(50) PRIMARY KEY
- status: RUNNING, SUCCESS, FAILED
- started_at dan finished_at bertipe TIMESTAMPTZ
- source_rows, landing_rows, mismatch_rows bertipe BIGINT
- source_relation dan error_message untuk keterlacakan
- Status dibatasi dengan CHECK constraint.

Usulan indeks unik landing pada (batch_id, transid) sebagai perlindungan tambahan. Sebelum menambah indeks, periksa data aktual dan kesesuaiannya; jangan menghapus data untuk memaksa indeks berhasil dibuat.

Tiga kolom metadata yang sudah disepakati tetap dipertahankan. Kolom raw sumber tidak diubah. Data kontrol tidak dicampurkan menjadi kolom tambahan transaksi.

## 6. Tahap implementasi dan gerbang kelulusan

### Tahap 1 — Pemeriksaan lingkungan dan baseline

- [ ] Periksa executable Python sebenarnya, versi PDI/Java, serta kebutuhan driver.
- [ ] Verifikasi sumber dan staging melalui koneksi pengguna.
- [ ] Rekam schema, tipe kolom, primary key, jumlah baris, dan kondisi metadata.
- [ ] Pastikan nama fisik kolom PostgreSQL: DDL tanpa tanda kutip menghasilkan lowercase.
- [ ] Rekam checksum CSV sebagai identitas arsip impor; jangan menganggap checksum CSV membuktikan isi database tidak pernah berubah.
- [ ] Siapkan konfigurasi tanpa password dan koneksi database.

Lulus jika sumber 189500/22, landing 0/25, dan koneksi aplikasi dapat digunakan. Jika akses lokal agen diblokir, pengguna menjalankan pemeriksaan melalui terminal; status harus dilaporkan apa adanya.

### Tahap 2 — Menyiapkan kontrol batch

- [ ] Buat SQL migrasi tambahan yang tidak menyentuh isi sumber.
- [ ] Periksa objek yang sudah ada sebelum menjalankan migrasi.
- [ ] Buat ingestion_runs dan indeks pengaman.
- [ ] Verifikasi struktur kontrol serta staging tetap kosong.

Lulus jika kontrol tersedia, sumber tidak berubah, dan struktur landing tetap 25 kolom.

### Tahap 3 — Membuat dan menguji ingestion Python

- [ ] Tulis pengujian integrasi dengan sumber uji kecil: NULL, tarif 0/3500/20000, teks Unicode, timestamp, dan koordinat.
- [ ] Pastikan pengujian menangkap kegagalan implementasi yang belum tersedia.
- [ ] Implementasikan validasi konfigurasi dan batch_id.
- [ ] Ambil advisory lock; jika gagal, hentikan tanpa menimpa catatan run aktif.
- [ ] Jika batch SUCCESS, kembalikan ALREADY_SUCCESS tanpa INSERT.
- [ ] Catat RUNNING dalam transaksi terpisah yang sudah commit.
- [ ] Mulai transaksi REPEATABLE READ, periksa sumber tidak kosong dan jumlahnya sesuai.
- [ ] Sisipkan 22 kolom eksplisit dan metadata konstan untuk satu batch.
- [ ] Bandingkan jumlah dan seluruh nilai dengan EXCEPT ALL dua arah, tanpa menyertakan metadata.
- [ ] Verifikasi satu batch_id, satu extraction_timestamp, dan source_system yang benar.
- [ ] Tandai SUCCESS dalam transaksi yang sama, lalu commit.
- [ ] Jika terjadi error, rollback data dan catat FAILED setelahnya; log kegagalan tidak boleh ikut hilang karena rollback.
- [ ] Lepaskan lock dan tutup koneksi.

Jika proses mati mendadak, status dapat tertinggal RUNNING. Retry hanya dilakukan setelah lock dapat diperoleh; periksa dan pastikan tidak ada data parsial sebelum mencoba ulang. Jangan otomatis menghapus batch yang tidak konsisten.

Lulus jika seluruh tes integrasi lulus dan tidak ada konversi nilai raw yang tidak diperlukan.

### Tahap 4 — Membungkus dengan job Pentaho

- [ ] Buat job Milestone 2 baru; prototipe P5 tetap dipertahankan.
- [ ] Tambahkan START, Shell pemanggil Python, jalur sukses, dan Abort pada kegagalan.
- [ ] Pakai parameter lokasi dan batch_id; jangan hardcode lokasi laptop di job.
- [ ] Jalankan menggunakan Spoon.
- [ ] Jalankan job yang sama melalui Kitchen.
- [ ] Uji bahwa exit code Python gagal menghasilkan job gagal, bukan hijau semu.
- [ ] Pastikan kredensial tidak terlihat pada log.

Lulus jika perilaku Spoon dan Kitchen konsisten, serta jalur gagal benar-benar menghentikan job.

### Tahap 5 — Eksekusi dataset penuh

- [ ] Pastikan kontrol siap dan tidak ada proses aktif.
- [ ] Jalankan batch M2_001 melalui job Pentaho.
- [ ] Verifikasi 189500 baris landing untuk M2_001, bukan total seluruh landing.
- [ ] Pastikan mismatch_rows = 0 untuk seluruh 22 kolom.
- [ ] Pastikan metadata terisi dan sumber tetap 189500 baris.
- [ ] Jalankan ulang M2_001: ALREADY_SUCCESS dan jumlah landing tidak bertambah.
- [ ] Catat durasi aktual; jangan mengarang ukuran RAM atau performa.
- [ ] Lakukan kegagalan terkontrol dan retry pada tabel khusus uji, bukan menghapus data demonstrasi.

Lulus jika data penuh utuh, batch sukses dapat diulang tanpa duplikasi, dan kegagalan terkontrol teruji.

### Tahap 6 — Bukti dan laporan bagian D

- [ ] Screenshot job sukses.
- [ ] Log Python yang menampilkan batch, jumlah baris, status, dan durasi.
- [ ] Kueri perbandingan jumlah sumber dan landing per batch.
- [ ] Sampel metadata tanpa menampilkan nama/nomor kartu jika tidak diperlukan.
- [ ] Hasil kesamaan data dan pengujian retry.
- [ ] Naskah ringkas: alur, metadata, kontrol batch, hasil, kendala, batas pekerjaan.
- [ ] Paketkan skrip, .kjb, SQL validasi, requirements, contoh config, dan README tanpa password.
- [ ] Serahkan hasil ke A; selaraskan diagram dengan B dan alasan tools dengan C.

Lulus jika orang lain dapat mengikuti README dan bukti sesuai eksekusi nyata.

## 7. Matriks penerimaan

| Kasus | Hasil wajib |
|---|---|
| Dataset penuh | 189500 baris per batch; 0 perbedaan raw |
| NULL sumber | Tetap NULL di landing |
| Tarif 0 | Tetap 0, tidak menjadi NULL |
| Retry ID sukses | Tidak ada INSERT tambahan |
| Gagal setelah INSERT sebelum commit | Tidak ada baris batch yang tersimpan; FAILED tercatat |
| Dua run bersamaan | Run kedua ditolak dengan pesan jelas |
| Sumber kosong/jumlah tidak sesuai | Gagal sebelum publikasi; sumber tidak diubah |
| Struktur kolom berubah | Gagal dengan penjelasan, tidak memetakan kolom secara diam-diam |
| Metadata | Satu identitas/waktu batch, source_system konsisten |
| Python gagal | Pentaho ikut gagal |
| Login salah | Tidak ada mutasi data dan password tidak muncul di log |

## 8. Sambungan ke tahap berikutnya

Tidak dibangun pada Milestone 2, tetapi kontraknya ditetapkan:
- Pentaho Table Input membaca hanya batch SUCCESS yang dipilih.
- Pemetaan lowercase PostgreSQL ke nama field prototipe lama dilakukan eksplisit.
- Validasi bisnis, karantina, atribut turunan, dan publikasi tetap menjadi tahap terpisah.
- MySQL prototipe dipertahankan sampai kelompok memutuskan migrasi secara eksplisit.
- Audit pengolahan berikutnya harus menyimpan hubungan run_id dengan batch_id.
- source_row hasil database tidak boleh disebut posisi baris CSV asli.
- Batch landing tidak otomatis dijumlahkan sebagai transaksi baru; beberapa batch dapat memuat snapshot transaksi yang sama.
- MySQL lama memakai area kerja bersama, sehingga pipeline tetap dijalankan satu per satu.

## 9. Penyelarasan dokumen kelompok

A: mempertahankan sumber dan kamus data, menggabungkan hasil akhir.
B: memperlihatkan Python dipanggil Pentaho, sumber dan landing PostgreSQL, serta batas pengolahan berikutnya.
C: menjelaskan peran Python/Pentaho dan full snapshot; menyesuaikan klaim performa setelah pengukuran.
D: membuat dan menguji skrip, job, kontrol, metadata, serta bukti.

Perbaiki versi PostgreSQL berdasarkan instalasi aktual, bukan asumsi laporan: terminal pengguna menampilkan psql 17.10, sedangkan dokumen menyebut 17.11; versi server masih perlu diperiksa dengan SELECT version().

## 10. Referensi teknis yang sudah diperiksa

- Psycopg transactions: https://www.psycopg.org/psycopg3/docs/basic/transactions.html
- Pentaho Shell integration: https://academy.pentaho.com/pentaho-data-integration/data-integration/enrich-data/scripting
- Pentaho Kitchen/Pan: https://docs.pentaho.com/pdia-data-integration/10.2-data-integration/advanced-topics-pentaho-data-integration-overview/use-command-line-tools-to-run-transformations-and-jobs
- Pentaho Table Input: https://docs.pentaho.com/pdia-data-integration/pdi-transformation-steps-reference-overview/table-input

Dokumentasi lintas versi menjadi acuan konsep; parameter Shell, Java, dan driver harus diperiksa pada versi yang benar-benar terpasang.

## Definisi selesai

Milestone 2 selesai ketika job Pentaho berhasil menjalankan ingestion, satu batch penuh tersimpan utuh dengan metadata, retry tidak menggandakan batch, pengujian gagal terbukti aman, serta paket dan laporan bagian D tersedia. Dokumen ini belum membuktikan tahap-tahap tersebut telah dilaksanakan.

