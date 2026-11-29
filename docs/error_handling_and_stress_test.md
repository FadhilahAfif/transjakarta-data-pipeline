# Laporan Milestone 5 — Anggota C: Error Handling, Alerting & Stress Testing

- **Proyek:** Pipeline Data Warehouse End-to-End Transjakarta (Neon PostgreSQL 17)
- **Peran:** Anggota C — Error Handling & Stress Testing (Tugas Nomor 2)
- **Penyusun:** Muhammad Bagas Farshaldy (NIM: 2410512136)
- **Lingkungan Pengujian:** Neon Cloud Branch Terisolasi `m5-testing-c` (`ep-test-endpoint-placeholder.c-3.ap-southeast-1.aws.neon.tech`) — klon penuh dari `main` agar database produksi & Looker Studio tetap steril.
- **Tanggal Eksekusi:** 23 November 2026

---

## 1. Kebijakan Error Handling, Retry, dan Alerting

Seluruh kebijakan ini diimplementasikan langsung ke orkestrator [runner.py](../runner.py) serta skema audit [10_pipeline_alerts_setup.sql](../sql/10_pipeline_alerts_setup.sql) tanpa mengubah struktur `config.json` (tetap 6 key agar 100% kompatibel dengan `scripts/ingest.py` dan Pentaho `ingestion.kjb` milik Anggota D).

### 1.1 Matriks Klasifikasi Error & Kebijakan Retry

| Kategori Error | Contoh Kondisi Nyata | Kebijakan Retry | Backoff | Status Log & Alert |
| :--- | :--- | :--- | :--- | :--- |
| **Transient Error** (`TransientPipelineError`) | Koneksi DB putus (`OperationalError`), DNS/timeout, Neon cold-start, deadlock (`40P01`), lock contention (`55P03`), atau advisory lock (`205251025` / `205251026`) sedang dipakai proses lain | **Retry hingga 3x** (total 4 percobaan: 1 awal + 3 retry) | **Exponential Backoff**: `base * 2^(attempt-1)` (default: `2s → 4s → 8s`, maksimum `30s`) | Tiap retry: `RETRY` + Alert `WARNING`; jika pulih: Alert `INFO (RECOVERY)`; jika habis: `FAILED` + Alert `CRITICAL` |
| **Non-Transient Error** (`NonTransientPipelineError`) | File `config.json` tidak ada/invalid, schema mismatch, jumlah baris source/landing/cleansing tidak sesuai kontrak, **Quality Gate (`dm_data_quality`) `FAILED`**, atau verifikasi dashboard gagal | **Fail-Fast (0 retry)** — percobaan ulang pada data/konfigurasi rusak tidak akan menyelesaikan masalah dan membuang compute | Tidak ada | Langsung rollback transaksi, catat `FAILED` + `PIPELINE_ABORT` di `orchestration_logs`, kirim Alert `CRITICAL` |

### 1.2 Mekanisme Alerting (Hybrid 3-Lapis)

1. **Tabel Audit Database (`transjakarta_landing.pipeline_alerts`) + View (`transjakarta_landing.v_pipeline_health_summary`):**
   Menyimpan setiap event `WARNING` (retry), `INFO` (recovery), dan `CRITICAL` (failure) beserta `run_id`, `task_name`, `error_type`, nomor percobaan (`attempt/max_attempts`), dan pesan error.
2. **Log Alert Lokal Terstruktur (`logs/alerts.jsonl`):**
   Format JSON Lines (*append-only*) yang **selalu tertulis meskipun database Neon tidak dapat dijangkau** (misal saat DNS/internet putus pada skenario S1).
3. **Support Opsional Webhook Eksternal (Discord / HTTP JSON):**
   Aktif otomatis apabila argumen `--alert-webhook <URL>` atau environment variable `ALERT_WEBHOOK_URL` diisi (timeout 5 detik, non-blocking). Jika tidak diisi, status dicatat sebagai `DISABLED` tanpa mengganggu jalannya pipeline.

### 1.3 Proteksi Konkurensi (Temuan & Patch dari Stress Test)

Saat pengujian beban paralel, ditemukan celah *race condition* (*TOCTOU*) antara jeda selesainya `ingest.py` dan proses `TRUNCATE` dari runner lain, serta tabrakan `run_id` jika 2 proses mulai di milidetik yang sama. Perbaikan yang diterapkan pada `runner.py`:
- **Pipeline-Level Exclusive Lock (`PIPELINE_LOCK_ID = 205251026`)** menggunakan `pg_try_advisory_xact_lock` pada koneksi khusus yang aman untuk PgBouncer Neon (terpisah dari lock `ingest.py` `205251025` agar tidak self-deadlock), ditahan mulai tahap `2_INGESTION` hingga `6_DASHBOARD_VERIFY` selesai.
- **Collision-Proof Identifier:** `run_id` dan `batch_id` menggunakan suffix 4-digit hex acak (`RUN_YYYYMMDD_HHMMSS_<hex>`).

---

## 2. Skenario Uji Error Handling & Hasil Aktual

Seluruh 5 skenario dijalankan otomatis menggunakan [test_error_handling_m5.py](../scripts/test_error_handling_m5.py) terhadap branch `m5-testing-c`. Bukti mentah tersimpan di [error_handling_results.json](../evidence/error_handling_stress_test/error_handling_results.json) dan [alerts_m5_test.jsonl](../logs/alerts_m5_test.jsonl).

| ID | Skenario Uji | Injeksi Gangguan | Run ID | Exit Code | Durasi | Retry | Alert Tercatat | Hasil |
| :--- | :--- | :--- | :--- | :---: | :---: | :---: | :--- | :---: |
| **S1** | Transient Connection Failure (Retry Exhausted) | Host DB diarahkan ke `invalid-neon-host-m5test.example.invalid` (`--max-retries 3 --retry-base-delay 1`) | `RUN_20261123_154555_900` | `1` | `7.828s` | 3x (`1s→2s→4s`) | 3 `WARNING` + 1 `CRITICAL` di `alerts.jsonl` (`DB=SKIPPED_NO_CONN`) | **LULUS** |
| **S2** | Transient Advisory Lock Contention (Auto-Recovery) | Thread terpisah menahan `pg_try_advisory_xact_lock(205251025)` selama `3.5s` lalu melepasnya | `RUN_20261123_154604_447` | `0` | `30.271s` | 1x (pulih di attempt 2/4) | `WARNING (TRANSIENT)` + `INFO (RECOVERY)` di DB & JSONL; 6/6 tahap `SUCCESS` | **LULUS** |
| **S3** | Non-Transient Quality Gate Failure (Fail-Fast) | Mengubah 1 baris bersih (`transid = AAAG186Z6T62AC`) dari `payamount = 3500` → `20000` (lolos cleansing & DWH, gagal di `DQ_METRIC_RECONCILIATION`) | `RUN_20261123_154636_784` | `1` | `25.698s` | **0x** (Fail-Fast) | 1 `CRITICAL (NON_TRANSIENT)` + `5_QUALITY_GATE FAILED` + `PIPELINE_ABORT` di DB & JSONL | **LULUS** |
| **S4** | Non-Transient Source Contract Mismatch (Fail-Fast) | Konfigurasi sementara `expected_rows = 100000` (aktual `189500`) | `RUN_20261123_154703_891` | `1` | `2.486s` | **0x** (Fail-Fast) | 1 `CRITICAL (NON_TRANSIENT)` di `1_CHECK_SOURCE` + `PIPELINE_ABORT`; tahap 2–6 tidak dijalankan | **LULUS** |
| **S5** | Post-Failure Clean Recovery Run | Restorasi tarif baris `AAAG186Z6T62AC` kembali ke `3500`, jalankan pipeline penuh | `RUN_20261123_154707_352` | `0` | `23.864s` | 0x | 0 alert; 6/6 tahap `SUCCESS`, 5/5 DQ `PASSED`, `160.840` trx & `Rp 429.444.500` terverifikasi | **LULUS** |

**Ringkasan:** **5/5 skenario error handling LULUS 100%.**

---

## 3. Hasil Stress Testing & Analisis Bottleneck

Pengujian beban dijalankan menggunakan [stress_test_m5.py](../scripts/stress_test_m5.py) pada branch `m5-testing-c`. Seluruh baris sintetik dibersihkan otomatis setelah pengujian selesai sehingga `m5-testing-c` kembali ke `189.500` baris OLTP & `160.840` baris fakta DWH. Bukti mentah tersimpan di [stress_test_results.json](../evidence/error_handling_stress_test/stress_test_results.json).

### 3.1 Uji Skalabilitas Volume (1x → 2x → 3x)

| Skala | Baris Sumber | Baris Bersih (DWH) | Karantina | Check Source | Ingestion | Cleansing | DWH Transform (`sp_transform_to_dwh`) | DQ & Views | Total Durasi | Throughput | Porsi Bottleneck DWH | Ukuran DB | RAM Klien |
| :---: | :---: | :---: | :---: | :---: | :---: | :---: | :---: | :---: | :---: | :---: | :---: | :---: | :---: |
| **1x** (Baseline) | `189.500` | `160.840` | `28.660` | `0.063s` | `1.786s` | `1.624s` | **`13.700s`** | `0.932s` | **`18.105s`** | `10.466,7 rows/s` | **75,7%** | `245,20 MB` | `46,48 MB` |
| **2x** | `379.000` | `321.680` | `57.320` | `0.173s` | `3.457s` | `3.066s` | **`24.002s`** | `2.009s` | **`32.707s`** | `11.587,7 rows/s` | **73,4%** | `459,29 MB` | `46,48 MB` |
| **3x** | `568.500` | `482.520` | `85.980` | `0.144s` | `5.907s` | `5.960s` | **`38.893s`** | `2.765s` | **`53.669s`** | `10.592,7 rows/s` | **72,5%** | `665,39 MB` | `46,44 MB` |

**Temuan Utama Volume Scaling:**
1. **Skalabilitas Linear & Stabil:** Kenaikan beban 3x (`189,5k → 568,5k` baris) menghasilkan kenaikan waktu yang hampir linear (`18,1s → 53,7s`, rasio `2,96x`) dengan throughput stabil di kisaran **10.466–11.588 baris/detik**. Seluruh 4 pemeriksaan DQ struktural (`NULL`, `Duplicate`, `Range Validity`, `Referential Integrity`) tetap **`4/4 PASSED`** pada semua skala.
2. **Bottleneck Tunggal Dominan (72,5%–75,7% total waktu):** Tahap `4_DWH_TRANSFORM` (`transjakarta_dwh.sp_transform_to_dwh()`) secara konsisten menyedot lebih dari 72% total durasi pipeline. Penyebab teknisnya:
   - Fungsi kriptografi `encode(sha256(convert_to(paycardid::text, 'UTF8')), 'hex')` dihitung **dua kali** pada setiap baris bersih (saat memuat `dim_kartu` dan kembali saat `INNER JOIN` memuat `fact_transaksi`).
   - Penyisipan massal (`INSERT INTO fact_transaksi`) dilakukan dengan **6 indeks B-tree FK + 1 PK aktif sekaligus** sehingga overhead pemeliharaan indeks meningkat seiring volume.
3. **Konsumsi Memori Klien Sangat Rendah (~46,5 MB konstan):** Karena seluruh pemrosesan ELT dieksekusi *in-database* (pushdown SQL di PostgreSQL Neon), beban RAM pada mesin orkestrator klien tetap datar meskipun volume data naik 3x.
4. **Batas Kapasitas Neon Free Tier:** Setiap 1x dataset penuh (OLTP + Landing + Staging + DWH) memakan ~`210–245 MB`. Pada skala 3x, total storage mencapai `665,39 MB` (masih aman di bawah sisa kuota `1,07 GB`, namun skala 5x ≈ `1,1+ GB` akan menyentuh batas kapasitas storage Neon Free Tier jika keempat layer tetap menampung full-refresh sekaligus).

### 3.2 Uji Ketahanan / Endurance Burst (3x Eksekusi Beruntun Full `runner.py`)

| Iterasi | Run ID | Status | Total Durasi E2E | Throughput Efektif | Catatan |
| :---: | :--- | :---: | :---: | :---: | :--- |
| **1** | `RUN_20261123_154955_498` | `SUCCESS` (6/6) | `32.082s` | `5.906,7 rows/s` | Cold/semi-warm Neon buffer cache + subprocess `ingest.py` |
| **2** | `RUN_20261123_155027_533` | `SUCCESS` (6/6) | `27.511s` | `6.888,2 rows/s` | Turun `14,2%` setelah cache Neon hangat |
| **3** | `RUN_20261123_155055_078` | `SUCCESS` (6/6) | `27.163s` | `6.976,4 rows/s` | Stabil (`Min=27.163s`, `Avg=28.919s`, `Max=32.082s`, `Stdev=2.745s`) |

*(Catatan: Total durasi full `runner.py` ~27–32s mencakup overhead subprocess `ingest.py`, validasi `EXCEPT ALL` dua arah pada `raw_difference()`, serta pencatatan `orchestration_logs`.)*

### 3.3 Uji Konkurensi / Lock Contention (3 Proses `runner.py` Simultan — Before vs After Fix)

| Kondisi Pengujian | Worker Sukses | Worker Gagal Terkontrol | Total Retry | Insiden Korupsi / Race Condition | Integritas Akhir DWH |
| :--- | :---: | :---: | :---: | :--- | :---: |
| **Before Fix** (hanya lock di `ingest.py` `205251025`, tanpa `run_id` unik) | `0/3` | `3/3` | `6` | **YA:** Tabrakan `run_id` (`_347` ganda) + *TOCTOU* (`Landing rows (0) != 189500` akibat `TRUNCATE` dari worker lain) | `160.840` (tertolong oleh gagalnya tahap awal) |
| **After Fix** (Pipeline Exclusive Lock `205251026` + hex `run_id`, `--retry-base-delay 10`) | **`1/3`** (`RUN_20261123_155352_42f2`, durasi DB `34.098s`, pulih di attempt 2) | `2/3` (`dc72`, `edb6` tertahan rapi oleh lock `205251026`, habis retry → `CRITICAL`) | `7` | **TIDAK ADA (0 korupsi, 0 tabrakan `run_id`)** | **`160.840` baris & 5/5 DQ `PASSED`** |

### 3.4 Rekomendasi Optimasi (Untuk Pengembangan Lanjutan)

1. **Hapus Komputasi SHA-256 Ganda di `sp_transform_to_dwh()`:** Simpan kolom `card_hash` hasil SHA-256 langsung di tabel `transjakarta_staging.clean_transaksi` atau CTE sementara agar `fact_transaksi` tidak menghitung ulang `sha256()` pada 160k–568k baris.
2. **Migrasi ke Incremental / Partitioned Load:** Jika volume harian menembus >500.000 baris per hari, ubah pola `TRUNCATE + Full Refresh` menjadi *incremental upsert* per `tanggal` agar tidak menyentuh limit storage cloud.
3. **Jadwal Anti-Overlap di Task Scheduler:** Aktifkan opsi *"Do not start a new instance if the task is already running"* pada Windows Task Scheduler sebagai lapisan pertahanan pertama di atas Pipeline Exclusive Lock `205251026`.

---

## 4. Query SQL Siap Pakai untuk Screenshot Bukti di Neon SQL Editor

Jalankan query berikut pada branch **`m5-testing-c`** di Neon SQL Editor untuk mengambil bukti screenshot laporan/presentasi:

```sql
-- 1. Ringkasan Kesehatan & Alert Seluruh Uji Coba (S2, S3, S4, S5, Endurance, Concurrency)
SELECT *
FROM transjakarta_landing.v_pipeline_health_summary
LIMIT 12;

-- 2. Daftar Lengkap Alert Error Handling & Recovery
SELECT alert_id, run_id, task_name, severity, error_type, attempt, max_attempts, webhook_status, LEFT(message, 110) AS message_preview, created_at
FROM transjakarta_landing.pipeline_alerts
ORDER BY alert_id ASC;

-- 3. Detail Bukti Auto-Recovery (S2) & Fail-Fast Quality Gate (S3)
SELECT log_id, run_id, task_name, status, row_count,
       ROUND(EXTRACT(EPOCH FROM (end_time - start_time))::NUMERIC, 3) AS dur_sec,
       notes
FROM transjakarta_landing.orchestration_logs
WHERE run_id IN ('RUN_20261123_154604_447', 'RUN_20261123_154636_784', 'RUN_20261123_154703_891', 'RUN_20261123_154707_352')
ORDER BY log_id ASC;

-- 4. Verifikasi Akhir Data Quality Gate 5/5 PASSED pada m5-testing-c
SELECT * FROM public.dm_data_quality;
```

---

## 5. Checklist Handover ke Anggota A, B, dan D

- **Untuk Anggota A & D (Kode Final untuk Demo & Produksi):**
  1. Jalankan [10_pipeline_alerts_setup.sql](../sql/10_pipeline_alerts_setup.sql) satu kali pada branch **`main`** Neon untuk membuat tabel `transjakarta_landing.pipeline_alerts` dan view `v_pipeline_health_summary`.
  2. Ganti file `runner.py` lama dengan [runner.py](../runner.py) versi terbaru (100% kompatibel dengan perintah lama `python runner.py --config config.json --mode manual` maupun Task Scheduler).
  3. **Jangan** mengunggah `config.json` atau `config.testing.json` ke GitHub publik karena berisi password Neon plaintext.
- **Untuk Anggota B (Dokumentasi Akhir & Architecture Guide):**
  - Ambil seluruh tabel kebijakan retry/alert (Bagian 1), hasil 5 skenario uji (Bagian 2), serta metrik stress test & analisis bottleneck (Bagian 3) dari dokumen ini untuk melengkapi `README.md`, Architecture Guide, dan Tabel Perubahan dari Milestone 1.
