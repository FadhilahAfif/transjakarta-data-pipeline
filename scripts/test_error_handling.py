import argparse
import json
import os
import subprocess
import sys
import tempfile
import threading
import time
from datetime import datetime
from pathlib import Path
import psycopg
from test_safety import load_test_config, test_sslmode

# =============================================================================
# MILESTONE 5 - SUITE PENGUJIAN ERROR HANDLING, RETRY & ALERTING (ANGGOTA C)
# Target WAJIB branch testing Neon (m5-testing-c), dilarang menyentuh main!
# =============================================================================

ROOT = Path(__file__).resolve().parents[1]
RUNNER = ROOT / "runner.py"
TEST_CFG_PATH = ROOT / "config.testing.json"
EVIDENCE_DIR = ROOT / "evidence" / "integration" / (datetime.now().strftime("%Y-%m-%d_%H%M%S_%f") + "_test_error_handling")
ALERT_LOG_PATH = ROOT / "logs" / "alerts_testing.jsonl"


def load_test_cfg() -> dict:
    return load_test_config(TEST_CFG_PATH)


def connect_db(cfg: dict):
    return psycopg.connect(
        host=cfg["host"],
        port=cfg["port"],
        dbname=cfg["dbname"],
        user=cfg["user"],
        password=cfg["password"],
        sslmode=test_sslmode(cfg),
        connect_timeout=15,
    )


def run_runner(cfg_path: Path, extra_args: list[str]) -> dict:
    cmd = [
        sys.executable,
        str(RUNNER),
        "--config", str(cfg_path),
        "--engine", "direct",
        "--alert-log", str(ALERT_LOG_PATH),
        *extra_args,
    ]
    t0 = time.perf_counter()
    res = subprocess.run(cmd, cwd=str(ROOT), capture_output=True, text=True)
    elapsed = round(time.perf_counter() - t0, 3)
    return {
        "cmd": " ".join(cmd),
        "returncode": res.returncode,
        "elapsed_sec": elapsed,
        "stdout": res.stdout,
        "stderr": res.stderr,
    }


def extract_run_id(stdout: str) -> str:
    for line in stdout.splitlines():
        if "RUN_ID:" in line:
            part = line.split("RUN_ID:")[1].strip()
            return part.split("|")[0].strip()
    return ""


def fetch_db_evidence(cfg: dict, run_id: str) -> dict:
    if not run_id:
        return {"orchestration_logs": [], "pipeline_alerts": []}
    with connect_db(cfg) as conn:
        with conn.cursor() as cur:
            cur.execute(
                """
                SELECT log_id, task_name, status, row_count,
                       ROUND(EXTRACT(EPOCH FROM (end_time - start_time))::NUMERIC, 3)::FLOAT AS dur_sec,
                       notes
                FROM transjakarta_landing.orchestration_logs
                WHERE run_id = %s
                ORDER BY log_id ASC
                """,
                (run_id,),
            )
            orch = [
                {
                    "log_id": r[0], "task_name": r[1], "status": r[2],
                    "row_count": r[3], "dur_sec": r[4], "notes": r[5],
                }
                for r in cur.fetchall()
            ]
            cur.execute(
                """
                SELECT alert_id, task_name, severity, error_type, attempt, max_attempts, webhook_status, message
                FROM transjakarta_landing.pipeline_alerts
                WHERE run_id = %s
                ORDER BY alert_id ASC
                """,
                (run_id,),
            )
            alerts = [
                {
                    "alert_id": r[0], "task_name": r[1], "severity": r[2], "error_type": r[3],
                    "attempt": r[4], "max_attempts": r[5], "webhook_status": r[6], "message": r[7],
                }
                for r in cur.fetchall()
            ]
    return {"orchestration_logs": orch, "pipeline_alerts": alerts}


def main():
    global TEST_CFG_PATH
    parser = argparse.ArgumentParser(description="Pengujian destruktif: hanya target testing yang diizinkan.")
    parser.add_argument('--config', type=Path, default=TEST_CFG_PATH)
    args = parser.parse_args()
    TEST_CFG_PATH = args.config.resolve()
    EVIDENCE_DIR.mkdir(parents=True, exist_ok=True)
    if ALERT_LOG_PATH.exists():
        ALERT_LOG_PATH.unlink()

    cfg = load_test_cfg()
    results = []

    print("=" * 80)
    print("MULAI SUITE PENGUJIAN ERROR HANDLING MILESTONE 5 (ANGGOTA C)")
    print(f"Target Neon Branch Host: {cfg['host']}")
    print("=" * 80)

    # -------------------------------------------------------------------------
    # S1: Transient Connection Failure -> 3x Retry + Exponential Backoff + CRITICAL Alert
    # -------------------------------------------------------------------------
    print("\n[S1] Uji Transient Connection Failure (host tidak valid, max_retries=3, base_delay=1s)...")
    bad_host_cfg = dict(cfg)
    bad_host_cfg["host"] = "invalid-neon-host-m5test.example.invalid"
    with tempfile.NamedTemporaryFile("w", suffix=".json", delete=False, encoding="utf-8") as tf:
        json.dump(bad_host_cfg, tf)
        bad_host_path = Path(tf.name)
    try:
        r1 = run_runner(bad_host_path, ["--max-retries", "3", "--retry-base-delay", "1", "--connect-timeout", "2"])
    finally:
        bad_host_path.unlink(missing_ok=True)
    run_id_1 = extract_run_id(r1["stdout"])
    s1_alerts = [
        json.loads(line) for line in ALERT_LOG_PATH.read_text(encoding="utf-8").splitlines()
        if line.strip() and json.loads(line)["run_id"] == run_id_1
    ]
    s1_pass = (
        r1["returncode"] == 1
        and len(s1_alerts) == 4  # 3 WARNING (retry) + 1 CRITICAL (exhausted)
        and [a["severity"] for a in s1_alerts] == ["WARNING", "WARNING", "WARNING", "CRITICAL"]
        and all(a["error_type"] == "TRANSIENT" for a in s1_alerts)
    )
    print(f"   -> ReturnCode={r1['returncode']} | Elapsed={r1['elapsed_sec']}s | Alerts={len(s1_alerts)} | PASS={s1_pass}")
    results.append({
        "scenario_id": "S1",
        "title": "Transient Connection Failure (Retry Exhausted -> CRITICAL Alert)",
        "run_id": run_id_1,
        "passed": s1_pass,
        "returncode": r1["returncode"],
        "elapsed_sec": r1["elapsed_sec"],
        "jsonl_alerts": s1_alerts,
        "db_evidence": {"orchestration_logs": [], "pipeline_alerts": []},
        "stdout_excerpt": r1["stdout"],
    })

    # -------------------------------------------------------------------------
    # S2: Transient Lock Contention -> Auto-Recovery pada Attempt ke-2
    # -------------------------------------------------------------------------
    print("\n[S2] Uji Transient Advisory Lock Contention (Auto-Recovery pada Attempt ke-2)...")
    lock_acquired = threading.Event()
    lock_error = []

    def hold_lock():
        try:
            with connect_db(cfg) as c_lock:
                got = c_lock.execute("SELECT pg_try_advisory_xact_lock(205251025);").fetchone()[0]
                if not got:
                    lock_error.append("Gagal mengambil advisory lock awal")
                lock_acquired.set()
                time.sleep(3.5)  # Tahan lock agar Attempt 1 terkena contention, lalu lepas sebelum Attempt 2
                c_lock.commit()
        except Exception as exc:
            lock_error.append(str(exc))
            lock_acquired.set()

    t_lock = threading.Thread(target=hold_lock, daemon=True)
    t_lock.start()
    lock_acquired.wait(timeout=10)
    r2 = run_runner(TEST_CFG_PATH, ["--max-retries", "3", "--retry-base-delay", "2.5"])
    t_lock.join(timeout=10)
    run_id_2 = extract_run_id(r2["stdout"])
    db2 = fetch_db_evidence(cfg, run_id_2)
    s2_retry_logs = [x for x in db2["orchestration_logs"] if x["task_name"] == "2_INGESTION" and x["status"] == "RETRY"]
    s2_recovery_alerts = [x for x in db2["pipeline_alerts"] if x["error_type"] == "RECOVERY"]
    s2_pass = (
        not lock_error
        and r2["returncode"] == 0
        and len(s2_retry_logs) >= 1
        and len(s2_recovery_alerts) >= 1
    )
    print(f"   -> ReturnCode={r2['returncode']} | Elapsed={r2['elapsed_sec']}s | Retries={len(s2_retry_logs)} | RecoveryAlerts={len(s2_recovery_alerts)} | PASS={s2_pass}")
    results.append({
        "scenario_id": "S2",
        "title": "Transient Advisory Lock Contention (Retry & Auto-Recovery)",
        "run_id": run_id_2,
        "passed": s2_pass,
        "returncode": r2["returncode"],
        "elapsed_sec": r2["elapsed_sec"],
        "db_evidence": db2,
        "stdout_excerpt": r2["stdout"],
    })

    # -------------------------------------------------------------------------
    # S3: Non-Transient Quality Gate Failure (DQ_METRIC_RECONCILIATION Mismatch) -> Fail-Fast
    # -------------------------------------------------------------------------
    print("\n[S3] Uji Non-Transient Quality Gate Failure (Injeksi 1 baris tarif 3500->20000, Fail-Fast)...")
    target_transid = None
    with connect_db(cfg) as conn:
        with conn.cursor() as cur:
            cur.execute(
                """
                SELECT transid FROM transjakarta_staging.clean_transaksi
                WHERE payamount = 3500
                ORDER BY transid ASC
                LIMIT 1;
                """
            )
            target_transid = cur.fetchone()[0]
            cur.execute(
                "UPDATE transjakarta_oltp.transaksi_operasional SET payamount = 20000 WHERE transid = %s;",
                (target_transid,),
            )
        conn.commit()
    try:
        r3 = run_runner(TEST_CFG_PATH, ["--max-retries", "3", "--retry-base-delay", "1"])
    finally:
        with connect_db(cfg) as conn:
            with conn.cursor() as cur:
                cur.execute(
                    "UPDATE transjakarta_oltp.transaksi_operasional SET payamount = 3500 WHERE transid = %s;",
                    (target_transid,),
                )
            conn.commit()
    run_id_3 = extract_run_id(r3["stdout"])
    db3 = fetch_db_evidence(cfg, run_id_3)
    s3_retries = [x for x in db3["orchestration_logs"] if x["status"] == "RETRY"]
    s3_dq_fail = [x for x in db3["orchestration_logs"] if x["task_name"] == "5_QUALITY_GATE" and x["status"] == "FAILED"]
    s3_crit = [x for x in db3["pipeline_alerts"] if x["severity"] == "CRITICAL" and x["error_type"] == "NON_TRANSIENT"]
    s3_pass = (r3["returncode"] == 1 and len(s3_retries) == 0 and len(s3_dq_fail) == 1 and len(s3_crit) == 1)
    print(f"   -> ReturnCode={r3['returncode']} | Elapsed={r3['elapsed_sec']}s | Retries={len(s3_retries)} | DQFail={len(s3_dq_fail)} | PASS={s3_pass}")
    results.append({
        "scenario_id": "S3",
        "title": "Non-Transient Quality Gate Failure (DQ Metric Mismatch -> Fail-Fast 0 Retry)",
        "injected_transid": target_transid,
        "run_id": run_id_3,
        "passed": s3_pass,
        "returncode": r3["returncode"],
        "elapsed_sec": r3["elapsed_sec"],
        "db_evidence": db3,
        "stdout_excerpt": r3["stdout"],
    })

    # -------------------------------------------------------------------------
    # S4: Non-Transient Row-Count / Config Contract Mismatch -> Fail-Fast di Task 1
    # -------------------------------------------------------------------------
    print("\n[S4] Uji Non-Transient Source Contract Mismatch (expected_rows=100000 -> Fail-Fast di Task 1)...")
    wrong_exp_cfg = dict(cfg)
    wrong_exp_cfg["expected_rows"] = 100000
    with tempfile.NamedTemporaryFile("w", suffix=".json", delete=False, encoding="utf-8") as tf:
        json.dump(wrong_exp_cfg, tf)
        wrong_exp_path = Path(tf.name)
    try:
        r4 = run_runner(wrong_exp_path, ["--max-retries", "3", "--retry-base-delay", "1"])
    finally:
        wrong_exp_path.unlink(missing_ok=True)
    run_id_4 = extract_run_id(r4["stdout"])
    db4 = fetch_db_evidence(cfg, run_id_4)
    s4_retries = [x for x in db4["orchestration_logs"] if x["status"] == "RETRY"]
    s4_fail = [x for x in db4["orchestration_logs"] if x["task_name"] == "1_CHECK_SOURCE" and x["status"] == "FAILED"]
    s4_crit = [x for x in db4["pipeline_alerts"] if x["severity"] == "CRITICAL" and x["error_type"] == "NON_TRANSIENT"]
    s4_pass = (r4["returncode"] == 1 and len(s4_retries) == 0 and len(s4_fail) == 1 and len(s4_crit) == 1)
    print(f"   -> ReturnCode={r4['returncode']} | Elapsed={r4['elapsed_sec']}s | Retries={len(s4_retries)} | Task1Fail={len(s4_fail)} | PASS={s4_pass}")
    results.append({
        "scenario_id": "S4",
        "title": "Non-Transient Source Contract Mismatch (Fail-Fast at 1_CHECK_SOURCE)",
        "run_id": run_id_4,
        "passed": s4_pass,
        "returncode": r4["returncode"],
        "elapsed_sec": r4["elapsed_sec"],
        "db_evidence": db4,
        "stdout_excerpt": r4["stdout"],
    })

    # -------------------------------------------------------------------------
    # S5: Post-Failure Clean Recovery Run (Verifikasi 6/6 Tahap & 5/5 DQ PASSED)
    # -------------------------------------------------------------------------
    print("\n[S5] Uji Post-Failure Clean Recovery Run (Full E2E pada data bersih)...")
    r5 = run_runner(TEST_CFG_PATH, ["--max-retries", "3", "--retry-base-delay", "2"])
    run_id_5 = extract_run_id(r5["stdout"])
    db5 = fetch_db_evidence(cfg, run_id_5)
    s5_ok_tasks = [x for x in db5["orchestration_logs"] if x["status"] == "SUCCESS"]
    s5_pass = (r5["returncode"] == 0 and len(s5_ok_tasks) == 6 and len(db5["pipeline_alerts"]) == 0)
    print(f"   -> ReturnCode={r5['returncode']} | Elapsed={r5['elapsed_sec']}s | TasksOK={len(s5_ok_tasks)}/6 | PASS={s5_pass}")
    results.append({
        "scenario_id": "S5",
        "title": "Post-Failure Clean Recovery Run (Full 6/6 Stages & 5/5 DQ PASSED)",
        "run_id": run_id_5,
        "passed": s5_pass,
        "returncode": r5["returncode"],
        "elapsed_sec": r5["elapsed_sec"],
        "db_evidence": db5,
        "stdout_excerpt": r5["stdout"],
    })

    out_path = EVIDENCE_DIR / "error_handling_results.json"
    summary = {
        "executed_at": datetime.now().isoformat(timespec="seconds"),
        "target_host": cfg["host"],
        "total_scenarios": len(results),
        "passed_scenarios": sum(1 for r in results if r["passed"]),
        "results": results,
    }
    out_path.write_text(json.dumps(summary, indent=2, ensure_ascii=False), encoding="utf-8")
    print("\n" + "=" * 80)
    print(f"RINGKASAN ERROR HANDLING: {summary['passed_scenarios']}/{summary['total_scenarios']} SKENARIO LULUS")
    print(f"Bukti JSON tersimpan di: {out_path}")
    print(f"Alert JSONL tersimpan di: {ALERT_LOG_PATH}")
    if summary["passed_scenarios"] != summary["total_scenarios"]:
        raise SystemExit(1)
    print("=" * 80)


if __name__ == "__main__":
    main()
