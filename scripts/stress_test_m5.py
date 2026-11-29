import json
import os
import statistics
import subprocess
import sys
import time
from datetime import datetime
from pathlib import Path
import psutil
import psycopg

# =============================================================================
# MILESTONE 5 - SUITE STRESS TESTING & BENCHMARK PERFORMA (ANGGOTA C)
# Target WAJIB branch testing Neon (m5-testing-c), dilarang menyentuh main!
# =============================================================================

ROOT = Path(__file__).resolve().parents[1]
RUNNER = ROOT / "runner.py"
TEST_CFG_PATH = ROOT / "config.testing.json"
EVIDENCE_DIR = ROOT / "evidence" / "error_handling_stress_test"
MAIN_HOST_GUARD = "ep-prod-endpoint-placeholder"

SOURCE_COLS = (
    "transid, paycardid, paycardbank, paycardname, paycardsex, paycardbirthdate, "
    "corridorid, corridorname, direction, tapinstops, tapinstopsname, tapinstopslat, "
    "tapinstopslon, stopstartseq, tapintime, tapoutstops, tapoutstopsname, "
    "tapoutstopslat, tapoutstopslon, stopendseq, tapouttime, payamount"
)

CLEANSING_SQL = """
BEGIN;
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
COMMIT;
"""


def load_test_cfg() -> dict:
    cfg = json.loads(TEST_CFG_PATH.read_text(encoding="utf-8-sig"))
    if MAIN_HOST_GUARD in cfg.get("host", ""):
        raise RuntimeError("DIBLOKIR: config.testing.json mengarah ke branch MAIN produksi!")
    return cfg


def connect_db(cfg: dict):
    return psycopg.connect(
        host=cfg["host"],
        port=cfg["port"],
        dbname=cfg["dbname"],
        user=cfg["user"],
        password=cfg["password"],
        sslmode="require",
        connect_timeout=20,
    )


def get_db_size_mb(conn) -> float:
    val = conn.execute("SELECT pg_database_size(current_database()) / 1048576.0;").fetchone()[0]
    return round(float(val), 2)


def cleanup_synthetic_rows(cfg: dict):
    with connect_db(cfg) as conn:
        with conn.cursor() as cur:
            cur.execute("DELETE FROM transjakarta_oltp.transaksi_operasional WHERE paycardname LIKE '__STRESS_CLONE_%';")
            deleted = cur.rowcount
        conn.commit()
    return deleted


def add_synthetic_clone(cfg: dict, tag: str):
    """Gandakan 1x baris asli dengan transid unik berawalan tag & penanda paycardname untuk cleanup bersih."""
    with connect_db(cfg) as conn:
        with conn.cursor() as cur:
            cur.execute("SET LOCAL statement_timeout = '5min';")
            cur.execute(
                f"""
                INSERT INTO transjakarta_oltp.transaksi_operasional ({SOURCE_COLS})
                SELECT
                    CASE WHEN NULLIF(TRIM(transid), '') IS NULL THEN transid ELSE %s || '_' || transid END,
                    paycardid, paycardbank, %s, paycardsex, paycardbirthdate,
                    corridorid, corridorname, direction, tapinstops, tapinstopsname, tapinstopslat,
                    tapinstopslon, stopstartseq, tapintime, tapoutstops, tapoutstopsname,
                    tapoutstopslat, tapoutstopslon, stopendseq, tapouttime, payamount
                FROM transjakarta_oltp.transaksi_operasional
                WHERE COALESCE(paycardname, '') NOT LIKE '__STRESS_CLONE_%%';
                """,
                (tag, f"__STRESS_CLONE_{tag}__"),
            )
            inserted = cur.rowcount
        conn.commit()
    return inserted


def benchmark_volume_scale(cfg: dict, scale_label: str) -> dict:
    proc = psutil.Process(os.getpid())
    psutil.cpu_percent(interval=None)
    batch_id = f"STRESS_{scale_label}_{datetime.now().strftime('%H%M%S')}"

    stages = {}
    with connect_db(cfg) as conn:
        conn.execute("SET statement_timeout = '10min';")
        conn.commit()

        # Stage 1: Check Source
        t0 = time.perf_counter()
        src_rows = conn.execute("SELECT COUNT(*) FROM transjakarta_oltp.transaksi_operasional;").fetchone()[0]
        stages["1_check_source_sec"] = round(time.perf_counter() - t0, 3)

        # Stage 2: Ingestion (TRUNCATE + Atomic INSERT + Count Check)
        t0 = time.perf_counter()
        with conn.cursor() as cur:
            cur.execute("TRUNCATE TABLE transjakarta_landing.stg_transaksi_landing;")
            cur.execute(
                f"""
                INSERT INTO transjakarta_landing.stg_transaksi_landing
                    ({SOURCE_COLS}, extraction_timestamp, batch_id, source_system)
                SELECT {SOURCE_COLS}, transaction_timestamp() AT TIME ZONE 'Asia/Jakarta',
                       %s, 'TRANSJAKARTA_OLTP'
                FROM transjakarta_oltp.transaksi_operasional;
                """,
                (batch_id,),
            )
            landing_rows = cur.execute(
                "SELECT COUNT(*) FROM transjakarta_landing.stg_transaksi_landing WHERE batch_id = %s;",
                (batch_id,),
            ).fetchone()[0]
        conn.commit()
        stages["2_ingestion_sec"] = round(time.perf_counter() - t0, 3)

        # Stage 3: Cleansing (Clean + Quarantine)
        t0 = time.perf_counter()
        with conn.cursor() as cur:
            cur.execute(CLEANSING_SQL)
            clean_rows = cur.execute("SELECT COUNT(*) FROM transjakarta_staging.clean_transaksi;").fetchone()[0]
            quarantine_rows = cur.execute("SELECT COUNT(*) FROM transjakarta_staging.quarantine_transaksi;").fetchone()[0]
        conn.commit()
        stages["3_cleansing_sec"] = round(time.perf_counter() - t0, 3)

        # Stage 4: DWH Transform (Stored Procedure)
        t0 = time.perf_counter()
        with conn.cursor() as cur:
            cur.execute("CALL transjakarta_dwh.sp_transform_to_dwh();")
            dwh_rows = cur.execute("SELECT COUNT(*) FROM transjakarta_dwh.fact_transaksi;").fetchone()[0]
        conn.commit()
        stages["4_dwh_transform_sec"] = round(time.perf_counter() - t0, 3)

        # Stage 5: DQ Structural Checks (4 checks + View Aggregations)
        t0 = time.perf_counter()
        with conn.cursor() as cur:
            dq_rows = cur.execute("SELECT test_name, audit_status FROM public.dm_data_quality;").fetchall()
            view_counts = {}
            for v in ("dm_kpi_koridor_halte", "dm_kpi_waktu", "dm_kpi_tarif", "dm_kpi_bank"):
                view_counts[v] = cur.execute(f"SELECT COUNT(*) FROM public.{v};").fetchone()[0]
        conn.commit()
        stages["5_dq_and_views_sec"] = round(time.perf_counter() - t0, 3)

        db_size_mb = get_db_size_mb(conn)

    total_sec = round(sum(stages.values()), 3)
    throughput = round(src_rows / total_sec, 1) if total_sec > 0 else 0.0
    dwh_share_pct = round((stages["4_dwh_transform_sec"] / total_sec) * 100, 1) if total_sec > 0 else 0.0
    structural_dq_passed = sum(
        1 for name, status in dq_rows
        if name != "DQ_METRIC_RECONCILIATION" and "PASSED" in status
    )

    return {
        "scale": scale_label,
        "source_rows": src_rows,
        "landing_rows": landing_rows,
        "clean_rows": clean_rows,
        "quarantine_rows": quarantine_rows,
        "dwh_fact_rows": dwh_rows,
        "structural_dq_passed": f"{structural_dq_passed}/4",
        "view_row_counts": view_counts,
        "stages_sec": stages,
        "total_duration_sec": total_sec,
        "throughput_rows_per_sec": throughput,
        "dwh_bottleneck_share_pct": dwh_share_pct,
        "db_size_mb": db_size_mb,
        "client_ram_mb": round(proc.memory_info().rss / 1048576.0, 2),
        "client_cpu_pct": round(psutil.cpu_percent(interval=None), 1),
    }


def run_endurance_test(cfg: dict, iterations: int = 3) -> dict:
    runs = []
    for idx in range(1, iterations + 1):
        t0 = time.perf_counter()
        res = subprocess.run(
            [
                sys.executable, str(RUNNER),
                "--config", str(TEST_CFG_PATH),
                "--engine", "direct",
                "--mode", "manual",
                "--max-retries", "3",
                "--retry-base-delay", "2",
            ],
            cwd=str(ROOT),
            capture_output=True,
            text=True,
        )
        dur = round(time.perf_counter() - t0, 3)
        run_id = ""
        for line in res.stdout.splitlines():
            if "RUN_ID:" in line:
                run_id = line.split("RUN_ID:")[1].split("|")[0].strip()
                break
        runs.append({
            "iteration": idx,
            "run_id": run_id,
            "returncode": res.returncode,
            "duration_sec": dur,
            "throughput_rows_per_sec": round(189500 / dur, 1) if dur > 0 else 0.0,
        })
        print(f"   [Endurance {idx}/{iterations}] run_id={run_id} rc={res.returncode} dur={dur}s")

    durs = [r["duration_sec"] for r in runs]
    return {
        "iterations": iterations,
        "all_succeeded": all(r["returncode"] == 0 for r in runs),
        "min_sec": round(min(durs), 3),
        "avg_sec": round(statistics.mean(durs), 3),
        "max_sec": round(max(durs), 3),
        "stdev_sec": round(statistics.stdev(durs), 3) if len(durs) > 1 else 0.0,
        "runs": runs,
    }


def run_concurrency_test(cfg: dict, workers: int = 3) -> dict:
    """Jalankan beberapa runner.py secara simultan untuk menguji lock contention & recovery."""
    procs = []
    t_all = time.perf_counter()
    for i in range(workers):
        p = subprocess.Popen(
            [
                sys.executable, str(RUNNER),
                "--config", str(TEST_CFG_PATH),
                "--engine", "direct",
                "--mode", "manual",
                "--max-retries", "3",
                "--retry-base-delay", "3",
            ],
            cwd=str(ROOT),
            stdout=subprocess.PIPE,
            stderr=subprocess.PIPE,
            text=True,
        )
        procs.append((i + 1, time.perf_counter(), p))

    worker_results = []
    for wid, t0, p in procs:
        out, err = p.communicate()
        dur = round(time.perf_counter() - t0, 3)
        run_id = ""
        retry_hits = 0
        for line in out.splitlines():
            if "RUN_ID:" in line:
                run_id = line.split("RUN_ID:")[1].split("|")[0].strip()
            if "-> RETRY" in line:
                retry_hits += 1
        worker_results.append({
            "worker": wid,
            "run_id": run_id,
            "returncode": p.returncode,
            "duration_sec": dur,
            "retry_events": retry_hits,
        })
        print(f"   [Concurrent W{wid}] run_id={run_id} rc={p.returncode} dur={dur}s retries={retry_hits}")

    wall_sec = round(time.perf_counter() - t_all, 3)

    # Verifikasi integritas akhir pasca eksekusi konkuren
    with connect_db(cfg) as conn:
        fact_rows = conn.execute("SELECT COUNT(*) FROM transjakarta_dwh.fact_transaksi;").fetchone()[0]
        dq = conn.execute("SELECT test_name, audit_status FROM public.dm_data_quality;").fetchall()
    dq_all_passed = all("PASSED" in status for _, status in dq)

    return {
        "concurrent_workers": workers,
        "total_wall_time_sec": wall_sec,
        "succeeded_workers": sum(1 for w in worker_results if w["returncode"] == 0),
        "failed_workers": sum(1 for w in worker_results if w["returncode"] != 0),
        "total_retry_events": sum(w["retry_events"] for w in worker_results),
        "post_test_fact_rows": fact_rows,
        "post_test_dq_all_passed": dq_all_passed,
        "workers": worker_results,
    }


def main():
    EVIDENCE_DIR.mkdir(parents=True, exist_ok=True)
    cfg = load_test_cfg()

    print("=" * 80)
    print("MULAI SUITE STRESS TESTING MILESTONE 5 (ANGGOTA C)")
    print(f"Target Neon Branch Host: {cfg['host']}")
    print("=" * 80)

    # Pastikan data awal bersih dari sisa synthetic clone sebelumnya
    cleaned = cleanup_synthetic_rows(cfg)
    if cleaned:
        print(f"[PRE-CLEAN] Menghapus {cleaned} baris sintetik sisa sebelumnya.")

    volume_results = []
    try:
        # 1. Volume Scaling 1x -> 2x -> 3x
        print("\n[A] VOLUME SCALING TEST (1x -> 2x -> 3x)...")
        r_1x = benchmark_volume_scale(cfg, "1x")
        volume_results.append(r_1x)
        print(f"   -> 1x ({r_1x['source_rows']:,} rows): total={r_1x['total_duration_sec']}s | DWH={r_1x['stages_sec']['4_dwh_transform_sec']}s ({r_1x['dwh_bottleneck_share_pct']}%) | {r_1x['throughput_rows_per_sec']} rows/s | DB={r_1x['db_size_mb']} MB")

        add_synthetic_clone(cfg, "S2")
        r_2x = benchmark_volume_scale(cfg, "2x")
        volume_results.append(r_2x)
        print(f"   -> 2x ({r_2x['source_rows']:,} rows): total={r_2x['total_duration_sec']}s | DWH={r_2x['stages_sec']['4_dwh_transform_sec']}s ({r_2x['dwh_bottleneck_share_pct']}%) | {r_2x['throughput_rows_per_sec']} rows/s | DB={r_2x['db_size_mb']} MB")

        add_synthetic_clone(cfg, "S3")
        r_3x = benchmark_volume_scale(cfg, "3x")
        volume_results.append(r_3x)
        print(f"   -> 3x ({r_3x['source_rows']:,} rows): total={r_3x['total_duration_sec']}s | DWH={r_3x['stages_sec']['4_dwh_transform_sec']}s ({r_3x['dwh_bottleneck_share_pct']}%) | {r_3x['throughput_rows_per_sec']} rows/s | DB={r_3x['db_size_mb']} MB")
    finally:
        # Selalu bersihkan baris sintetik sebelum lanjut ke endurance & concurrency!
        removed = cleanup_synthetic_rows(cfg)
        print(f"\n[CLEANUP] Menghapus {removed:,} baris sintetik agar OLTP kembali ke 189.500 baris asli.")

    # 2. Endurance / Repeated Burst Test (3x back-to-back full runner.py pada 1x)
    print("\n[B] ENDURANCE / REPEATED BURST TEST (3x Eksekusi Beruntun Full runner.py)...")
    endurance_res = run_endurance_test(cfg, iterations=3)
    print(f"   -> Min={endurance_res['min_sec']}s | Avg={endurance_res['avg_sec']}s | Max={endurance_res['max_sec']}s | Stdev={endurance_res['stdev_sec']}s")

    # 3. Concurrency / Lock Contention Stress Test (3 worker simultan)
    print("\n[C] CONCURRENCY & LOCK CONTENTION STRESS TEST (3 Proses Simultan)...")
    concurrency_res = run_concurrency_test(cfg, workers=3)
    print(f"   -> Wall={concurrency_res['total_wall_time_sec']}s | OK={concurrency_res['succeeded_workers']}/3 | Retries={concurrency_res['total_retry_events']} | FinalFact={concurrency_res['post_test_fact_rows']} | DQ_OK={concurrency_res['post_test_dq_all_passed']}")

    out_path = EVIDENCE_DIR / "stress_test_results.json"
    summary = {
        "executed_at": datetime.now().isoformat(timespec="seconds"),
        "target_host": cfg["host"],
        "volume_scaling": volume_results,
        "endurance_burst": endurance_res,
        "concurrency_contention": concurrency_res,
    }
    out_path.write_text(json.dumps(summary, indent=2, ensure_ascii=False), encoding="utf-8")
    print("\n" + "=" * 80)
    print(f"STRESS TEST SELESAI! Bukti tersimpan di: {out_path}")
    print("=" * 80)


if __name__ == "__main__":
    main()
