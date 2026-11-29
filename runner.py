import argparse
import json
import os
import secrets
import shutil
import subprocess
import sys
import time
import urllib.error
import urllib.request
from datetime import datetime
from pathlib import Path
import psycopg

PIPELINE_LOCK_ID = 205251026  # Exclusive E2E lock (terpisah dari lock ingest.py 205251025)

# =============================================================================
# ORCHESTRATOR RUNNER END-TO-END (NEON CLOUD) - MILESTONE 5
# Base Orkestrasi : Anggota A (6 Tahapan E2E + orchestration_logs)
# Error Handling  : Anggota C (Retry Policy, Exponential Backoff, & Alerting)
# Kompatibel penuh dengan scripts/ingest.py & pentaho/ingestion.kjb (Anggota D)
# =============================================================================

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

ALERT_TABLE_DDL = """
CREATE TABLE IF NOT EXISTS transjakarta_landing.pipeline_alerts (
    alert_id BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    run_id VARCHAR(50) NOT NULL,
    task_name VARCHAR(100) NOT NULL,
    severity VARCHAR(20) NOT NULL CHECK (severity IN ('INFO', 'WARNING', 'CRITICAL')),
    error_type VARCHAR(30) NOT NULL CHECK (error_type IN ('TRANSIENT', 'NON_TRANSIENT', 'RECOVERY', 'SYSTEM')),
    attempt INT NOT NULL DEFAULT 1,
    max_attempts INT NOT NULL DEFAULT 1,
    message TEXT NOT NULL,
    webhook_status VARCHAR(50) NOT NULL DEFAULT 'DISABLED',
    created_at TIMESTAMP NOT NULL DEFAULT (clock_timestamp() AT TIME ZONE 'Asia/Jakarta')
);
"""

TRANSIENT_SQLSTATES = {
    "08000", "08003", "08006", "08001", "08004",  # connection exceptions
    "40001", "40P01",                              # serialization failure / deadlock
    "53300", "55P03", "57014", "57P01", "57P02", "57P03",  # too_many_connections, lock_not_available, query_canceled, admin/crash shutdown
}

TRANSIENT_KEYWORDS = (
    "pipeline lain masih aktif",
    "operationalerror",
    "connection refused",
    "could not translate host name",
    "timeout expired",
    "timed out",
    "server closed the connection",
    "ssl syscall error",
    "connection reset",
    "deadlock detected",
    "lock timeout",
    "sqlstate 55p03",
    "sqlstate 40p01",
    "sqlstate 57014",
    "sqlstate 08",
)


class TransientPipelineError(RuntimeError):
    """Error sementara (jaringan, timeout, advisory lock) yang layak di-retry."""


class NonTransientPipelineError(RuntimeError):
    """Error deterministik (config, schema, rekonsiliasi, DQ Gate) -> fail-fast."""


def is_transient_exception(exc: Exception) -> bool:
    if isinstance(exc, TransientPipelineError):
        return True
    if isinstance(exc, NonTransientPipelineError):
        return False
    if isinstance(exc, (psycopg.OperationalError, psycopg.InterfaceError, TimeoutError, ConnectionError)):
        return True
    sqlstate = getattr(exc, "sqlstate", None)
    if sqlstate and str(sqlstate).upper() in TRANSIENT_SQLSTATES:
        return True
    msg = str(exc).lower()
    return any(kw in msg for kw in TRANSIENT_KEYWORDS)


def load_config(config_path: Path) -> dict:
    if not config_path.exists():
        raise NonTransientPipelineError(f"File konfigurasi tidak ditemukan: {config_path}")
    try:
        cfg = json.loads(config_path.read_text(encoding="utf-8-sig"))
    except json.JSONDecodeError as exc:
        raise NonTransientPipelineError(f"Format JSON konfigurasi tidak valid: {exc}") from exc
    required = {"host", "port", "dbname", "user", "expected_rows"}
    missing = required - set(cfg)
    if missing:
        raise NonTransientPipelineError(f"Key konfigurasi wajib tidak lengkap: {sorted(missing)}")
    return cfg


def find_kitchen_bat(pdi_home_arg: str = "") -> Path | None:
    candidates = []
    if pdi_home_arg:
        candidates.append(Path(pdi_home_arg) / "Kitchen.bat")
    if os.environ.get("PDI_HOME"):
        candidates.append(Path(os.environ["PDI_HOME"]) / "Kitchen.bat")
    for default_dir in [
        Path("C:/data-integration"),
        Path("D:/data-integration"),
        Path("C:/Pentaho/design-tools/data-integration"),
        Path("D:/Pentaho/design-tools/data-integration"),
    ]:
        candidates.append(default_dir / "Kitchen.bat")
    which_kitchen = shutil.which("Kitchen.bat") or shutil.which("kitchen.sh")
    if which_kitchen:
        candidates.append(Path(which_kitchen))
    for c in candidates:
        if c.is_file():
            return c.resolve()
    return None


def open_db_connection(conn_params: dict):
    conn = psycopg.connect(**conn_params)
    with conn.cursor() as cur:
        cur.execute(ALERT_TABLE_DDL)
    conn.commit()
    return conn


def log_step(conn, run_id: str, task_name: str, start_time: datetime, status: str, row_count: int = 0, notes: str = ""):
    end_time = datetime.now()
    if conn is not None and not conn.closed:
        try:
            with conn.cursor() as cur:
                cur.execute(
                    """
                    INSERT INTO transjakarta_landing.orchestration_logs
                    (run_id, task_name, start_time, end_time, status, row_count, notes)
                    VALUES (%s, %s, %s, %s, %s, %s, %s)
                    """,
                    (run_id, task_name, start_time, end_time, status, row_count, notes[:500]),
                )
            conn.commit()
        except Exception as db_err:
            print(f"[WARN] Gagal menulis orchestration_logs ke DB: {db_err}")
    print(f"[{end_time.strftime('%Y-%m-%d %H:%M:%S')}] [{run_id}] {task_name:<22} -> {status:<8} (Rows: {row_count}) | {notes}")


def send_webhook_alert(webhook_url: str, payload: dict) -> str:
    if not webhook_url:
        return "DISABLED"
    body = json.dumps(
        {
            "content": (
                f"**[{payload['severity']}] Transjakarta Pipeline Alert**\n"
                f"- Run ID: `{payload['run_id']}`\n"
                f"- Task: `{payload['task_name']}`\n"
                f"- Type: `{payload['error_type']}` (Attempt {payload['attempt']}/{payload['max_attempts']})\n"
                f"- Detail: {payload['message']}"
            ),
            "alert": payload,
        },
        ensure_ascii=False,
    ).encode("utf-8")
    req = urllib.request.Request(
        webhook_url,
        data=body,
        headers={"Content-Type": "application/json", "User-Agent": "Transjakarta-Pipeline-Runner/M5"},
        method="POST",
    )
    try:
        with urllib.request.urlopen(req, timeout=5) as resp:
            return f"SENT_HTTP_{resp.status}"
    except (urllib.error.URLError, TimeoutError, OSError) as exc:
        return f"FAILED:{type(exc).__name__}"[:50]


def emit_alert(
    conn,
    alert_log_path: Path,
    webhook_url: str,
    run_id: str,
    task_name: str,
    severity: str,
    error_type: str,
    attempt: int,
    max_attempts: int,
    message: str,
):
    now_str = datetime.now().isoformat(timespec="seconds")
    payload = {
        "timestamp": now_str,
        "run_id": run_id,
        "task_name": task_name,
        "severity": severity,
        "error_type": error_type,
        "attempt": attempt,
        "max_attempts": max_attempts,
        "message": message[:500],
    }
    webhook_status = send_webhook_alert(webhook_url, payload)
    payload["webhook_status"] = webhook_status

    # 1. Selalu catat ke file JSONL lokal (tetap aman meski DB tidak terjangkau)
    alert_log_path.parent.mkdir(parents=True, exist_ok=True)
    with alert_log_path.open("a", encoding="utf-8") as fh:
        fh.write(json.dumps(payload, ensure_ascii=False) + "\n")

    # 2. Catat ke tabel transjakarta_landing.pipeline_alerts jika DB aktif
    db_status = "SKIPPED_NO_CONN"
    if conn is not None and not conn.closed:
        try:
            with conn.cursor() as cur:
                cur.execute(
                    """
                    INSERT INTO transjakarta_landing.pipeline_alerts
                    (run_id, task_name, severity, error_type, attempt, max_attempts, message, webhook_status)
                    VALUES (%s, %s, %s, %s, %s, %s, %s, %s)
                    """,
                    (run_id, task_name, severity, error_type, attempt, max_attempts, message[:500], webhook_status),
                )
            conn.commit()
            db_status = "RECORDED"
        except Exception as db_err:
            db_status = f"DB_ERR:{type(db_err).__name__}"
            try:
                conn.rollback()
            except Exception:
                pass

    print(
        f"[ALERT][{severity}] [{run_id}] {task_name} ({error_type}, attempt {attempt}/{max_attempts}) "
        f"| DB={db_status} | JSONL=OK | Webhook={webhook_status} | {message[:250]}"
    )


def execute_with_retry(
    task_name: str,
    fn,
    state: dict,
    conn_params: dict,
    run_id: str,
    max_retries: int,
    retry_base_delay: float,
    alert_log_path: Path,
    webhook_url: str,
):
    max_attempts = max_retries + 1
    for attempt in range(1, max_attempts + 1):
        t_start = datetime.now()
        try:
            if state["conn"] is None or state["conn"].closed:
                state["conn"] = open_db_connection(conn_params)
            result = fn(state["conn"], attempt)
            if attempt > 1:
                emit_alert(
                    state["conn"],
                    alert_log_path,
                    webhook_url,
                    run_id,
                    task_name,
                    severity="INFO",
                    error_type="RECOVERY",
                    attempt=attempt,
                    max_attempts=max_attempts,
                    message=f"Task {task_name} berhasil pulih (RECOVERED) pada percobaan ke-{attempt}/{max_attempts}.",
                )
            return t_start, result
        except Exception as exc:
            transient = is_transient_exception(exc)
            # Pastikan transaksi bersih sebelum logging/retry
            if state["conn"] is not None and not state["conn"].closed:
                try:
                    state["conn"].rollback()
                except Exception:
                    try:
                        state["conn"].close()
                    except Exception:
                        pass
                    state["conn"] = None

            if transient and attempt < max_attempts:
                delay = min(retry_base_delay * (2 ** (attempt - 1)), 30.0)
                note = f"Transient error (attempt {attempt}/{max_attempts}), retry dalam {delay:.1f}s: {str(exc)[:220]}"
                log_step(state["conn"], run_id, task_name, t_start, "RETRY", 0, note)
                emit_alert(
                    state["conn"],
                    alert_log_path,
                    webhook_url,
                    run_id,
                    task_name,
                    severity="WARNING",
                    error_type="TRANSIENT",
                    attempt=attempt,
                    max_attempts=max_attempts,
                    message=note,
                )
                time.sleep(delay)
                # Buka koneksi baru bila koneksi sebelumnya putus
                if state["conn"] is None or state["conn"].closed:
                    try:
                        state["conn"] = open_db_connection(conn_params)
                    except Exception:
                        state["conn"] = None
                continue

            # Exhausted retries (transient) atau fail-fast (non-transient)
            err_type = "TRANSIENT" if transient else "NON_TRANSIENT"
            reason_prefix = (
                f"Retry habis ({attempt}/{max_attempts})"
                if transient
                else "Fail-fast (error non-transient, 0 retry)"
            )
            full_msg = f"{reason_prefix}: {exc}"
            log_step(state["conn"], run_id, task_name, t_start, "FAILED", 0, full_msg[:250])
            emit_alert(
                state["conn"],
                alert_log_path,
                webhook_url,
                run_id,
                task_name,
                severity="CRITICAL",
                error_type=err_type,
                attempt=attempt,
                max_attempts=max_attempts,
                message=full_msg,
            )
            raise


def run_pipeline(
    config_path: Path,
    mode: str = "manual",
    ingestion_engine: str = "auto",
    pdi_home: str = "",
    max_retries: int = 3,
    retry_base_delay: float = 2.0,
    alert_webhook: str = "",
    alert_log_path: Path | None = None,
    connect_timeout: int = 15,
):
    project_root = Path(__file__).resolve().parent
    alert_log = alert_log_path or (project_root / "logs" / "alerts.jsonl")
    now = datetime.now()
    uid = secrets.token_hex(2)
    run_id = f"RUN_{now.strftime('%Y%m%d_%H%M%S')}_{uid}"
    batch_id = f"M5_{now.strftime('%Y%m%d_%H%M%S')}_{uid}"

    print("=" * 88)
    print(f"PIPELINE END-TO-END TRANSJAKARTA (NEON) | RUN_ID: {run_id} | MODE: {mode.upper()}")
    print(f"RETRY POLICY: max_retries={max_retries} | base_delay={retry_base_delay}s (exp backoff) | WEBHOOK={'ON' if alert_webhook else 'OFF'}")
    print("=" * 88)

    state = {"conn": None, "lock_conn": None}
    current_task = "0_INIT_CONFIG"

    try:
        cfg = load_config(config_path)

        # Set PGSSLMODE=require agar scripts/ingest.py otomatis memakai SSL Neon
        os.environ["PGSSLMODE"] = "require"

        conn_params = {
            "host": cfg["host"],
            "port": cfg["port"],
            "dbname": cfg["dbname"],
            "user": cfg["user"],
            "password": cfg.get("password", ""),
            "sslmode": "require",
            "connect_timeout": connect_timeout,
        }

        # ---------------------------------------------------------------------
        # TASK 1: CEK KONEKSI SOURCE (NEON)
        # ---------------------------------------------------------------------
        current_task = "1_CHECK_SOURCE"

        def task_check_source(conn, _attempt):
            with conn.cursor() as cur:
                cur.execute("SELECT COUNT(*) FROM transjakarta_oltp.transaksi_operasional;")
                src_count = cur.fetchone()[0]
            if src_count != cfg["expected_rows"]:
                raise NonTransientPipelineError(
                    f"Jumlah baris source ({src_count}) != expected ({cfg['expected_rows']})"
                )
            return src_count

        t_start, src_count = execute_with_retry(
            current_task, task_check_source, state, conn_params,
            run_id, max_retries, retry_base_delay, alert_log, alert_webhook
        )
        log_step(state["conn"], run_id, current_task, t_start, "SUCCESS", src_count, "Koneksi Neon OLTP valid")

        # ---------------------------------------------------------------------
        # TASK 2: INGESTION (TRUNCATE LANDING + PENTAHO KITCHEN / PYTHON INGEST)
        # ---------------------------------------------------------------------
        current_task = "2_INGESTION"

        def task_ingestion(conn, attempt):
            attempt_batch_id = batch_id if attempt == 1 else f"{batch_id}_R{attempt}"
            ingest_script = (project_root / "scripts" / "ingest.py").resolve()
            kjb_file = (project_root / "pentaho" / "ingestion.kjb").resolve()
            kitchen_bat = find_kitchen_bat(pdi_home)
            use_kitchen = (ingestion_engine == "kitchen") or (
                ingestion_engine == "auto" and kitchen_bat is not None and kjb_file.is_file()
            )

            # 1. Ambil Pipeline-Level Exclusive Lock (205251026) pada koneksi khusus agar
            #    tidak ada runner lain yang men-TRUNCATE landing saat pipeline masih berjalan (cegah TOCTOU)
            if state["lock_conn"] is None or state["lock_conn"].closed:
                lc = psycopg.connect(**conn_params)
                got_pipe_lock = lc.execute(
                    "SELECT pg_try_advisory_xact_lock(%s);", (PIPELINE_LOCK_ID,)
                ).fetchone()[0]
                if not got_pipe_lock:
                    lc.rollback()
                    lc.close()
                    raise TransientPipelineError(
                        f"Pipeline lock {PIPELINE_LOCK_ID} sedang dipakai proses lain (Pipeline lain masih aktif)."
                    )
                state["lock_conn"] = lc

            # 2. Jalankan TRUNCATE dalam transaksi terproteksi xact advisory lock ingest.py (205251025)
            with conn.cursor() as cur:
                cur.execute("SELECT pg_try_advisory_xact_lock(205251025);")
                got_lock = cur.fetchone()[0]
                if not got_lock:
                    conn.rollback()
                    raise TransientPipelineError(
                        "Advisory lock 205251025 sedang dipakai proses lain (Pipeline lain masih aktif)."
                    )
                cur.execute("TRUNCATE TABLE transjakarta_landing.stg_transaksi_landing;")
            conn.commit()

            if use_kitchen:
                if not kitchen_bat or not kjb_file.is_file():
                    raise NonTransientPipelineError(
                        f"Kitchen.bat ({kitchen_bat}) atau ingestion.kjb ({kjb_file}) tidak ditemukan."
                    )
                cmd = [
                    str(kitchen_bat),
                    f"/file:{kjb_file}",
                    f"/param:BATCH_ID={attempt_batch_id}",
                    f"/param:CONFIG_PATH={config_path.resolve()}",
                    f"/param:PYTHON_EXE={sys.executable}",
                    "/level:Basic",
                ]
                engine_label = f"Pentaho Kitchen ({kitchen_bat.name})"
                res = subprocess.run(cmd, cwd=str(kitchen_bat.parent), capture_output=True, text=True)
            else:
                if not ingest_script.is_file():
                    raise NonTransientPipelineError(f"Skrip ingestion tidak ditemukan: {ingest_script}")
                cmd = [
                    sys.executable,
                    str(ingest_script),
                    "--config", str(config_path.resolve()),
                    "--batch-id", attempt_batch_id,
                ]
                engine_label = "Python ingest.py (Direct)"
                res = subprocess.run(cmd, cwd=str(project_root), capture_output=True, text=True)

            if res.returncode != 0:
                combined = ((res.stderr or "") + "\n" + (res.stdout or "")).strip()
                lines = [ln for ln in combined.splitlines() if ln.strip()]
                last_lines = " | ".join(lines[-3:]) if lines else f"Exit code {res.returncode}"
                if res.returncode == 2:
                    raise NonTransientPipelineError(f"Config error ingestion ({engine_label}): {last_lines}")
                if any(kw in combined.lower() for kw in TRANSIENT_KEYWORDS):
                    raise TransientPipelineError(f"Transient ingestion error ({engine_label}): {last_lines}")
                raise NonTransientPipelineError(f"Ingestion gagal ({engine_label}): {last_lines}")

            with conn.cursor() as cur:
                cur.execute(
                    "SELECT COUNT(*) FROM transjakarta_landing.stg_transaksi_landing WHERE batch_id = %s;",
                    (attempt_batch_id,),
                )
                landing_count = cur.fetchone()[0]
            if landing_count != cfg["expected_rows"]:
                raise NonTransientPipelineError(f"Landing rows ({landing_count}) != {cfg['expected_rows']}")
            return landing_count, attempt_batch_id, engine_label

        t_start, (landing_count, used_batch_id, engine_label) = execute_with_retry(
            current_task, task_ingestion, state, conn_params,
            run_id, max_retries, retry_base_delay, alert_log, alert_webhook
        )
        log_step(
            state["conn"], run_id, current_task, t_start, "SUCCESS",
            landing_count, f"Batch {used_batch_id} via {engine_label}"
        )

        # ---------------------------------------------------------------------
        # TASK 3: CLEANSING (STAGING CLEAN & QUARANTINE)
        # ---------------------------------------------------------------------
        current_task = "3_DATA_CLEANSING"

        def task_cleansing(conn, _attempt):
            with conn.cursor() as cur:
                cur.execute(CLEANSING_SQL)
                cur.execute("SELECT COUNT(*) FROM transjakarta_staging.clean_transaksi;")
                clean_count = cur.fetchone()[0]
                cur.execute("SELECT COUNT(*) FROM transjakarta_staging.quarantine_transaksi;")
                quarantine_count = cur.fetchone()[0]
            conn.commit()
            if clean_count != 160840 or quarantine_count != 28660:
                raise NonTransientPipelineError(
                    f"Hasil cleansing tidak sesuai: clean={clean_count}, quarantine={quarantine_count}"
                )
            return clean_count, quarantine_count

        t_start, (clean_count, quarantine_count) = execute_with_retry(
            current_task, task_cleansing, state, conn_params,
            run_id, max_retries, retry_base_delay, alert_log, alert_webhook
        )
        log_step(state["conn"], run_id, current_task, t_start, "SUCCESS", clean_count, f"Quarantine: {quarantine_count}")

        # ---------------------------------------------------------------------
        # TASK 4: TRANSFORMATION TO DATA WAREHOUSE
        # ---------------------------------------------------------------------
        current_task = "4_DWH_TRANSFORM"

        def task_dwh_transform(conn, _attempt):
            with conn.cursor() as cur:
                cur.execute("CALL transjakarta_dwh.sp_transform_to_dwh();")
                cur.execute("SELECT COUNT(*) FROM transjakarta_dwh.fact_transaksi;")
                dwh_count = cur.fetchone()[0]
            conn.commit()
            if dwh_count != 160840:
                raise NonTransientPipelineError(f"Jumlah fakta DWH ({dwh_count}) != 160840")
            return dwh_count

        t_start, dwh_count = execute_with_retry(
            current_task, task_dwh_transform, state, conn_params,
            run_id, max_retries, retry_base_delay, alert_log, alert_webhook
        )
        log_step(state["conn"], run_id, current_task, t_start, "SUCCESS", dwh_count, "sp_transform_to_dwh() sukses")

        # ---------------------------------------------------------------------
        # TASK 5: DATA MART VIEWS & QUALITY GATE (5 DQ CHECKS)
        # ---------------------------------------------------------------------
        current_task = "5_QUALITY_GATE"

        def task_quality_gate(conn, _attempt):
            with conn.cursor() as cur:
                for v_name in ("dm_kpi_koridor_halte", "dm_kpi_waktu", "dm_kpi_tarif", "dm_kpi_bank"):
                    cur.execute(f"SELECT 1 FROM public.{v_name} LIMIT 1;")
                cur.execute("SELECT test_name, audit_status FROM public.dm_data_quality;")
                dq_results = cur.fetchall()
            conn.commit()
            failed_dq = [r for r in dq_results if "PASSED" not in r[1]]
            if len(dq_results) < 5 or failed_dq:
                raise NonTransientPipelineError(f"Quality Gate GAGAL pada: {failed_dq}")
            return len(dq_results)

        t_start, dq_count = execute_with_retry(
            current_task, task_quality_gate, state, conn_params,
            run_id, max_retries, retry_base_delay, alert_log, alert_webhook
        )
        log_step(state["conn"], run_id, current_task, t_start, "SUCCESS", dq_count, "5/5 DQ Checks PASSED")

        # ---------------------------------------------------------------------
        # TASK 6: VERIFIKASI AKHIR DASHBOARD (BI_VIEWER VIEW CHECK)
        # ---------------------------------------------------------------------
        current_task = "6_DASHBOARD_VERIFY"

        def task_dashboard_verify(conn, _attempt):
            with conn.cursor() as cur:
                cur.execute("SELECT * FROM public.dm_kpi_tarif;")
                cols = [desc[0] for desc in cur.description]
                rows = cur.fetchall()
                trx_idx = cols.index("total_transaksi")
                rev_col = "total_pendapatan_rp" if "total_pendapatan_rp" in cols else "total_pendapatan"
                rev_idx = cols.index(rev_col)
                dash_trx = sum(r[trx_idx] or 0 for r in rows)
                dash_rev = sum(r[rev_idx] or 0 for r in rows)
            if int(dash_trx) != 160840:
                raise NonTransientPipelineError(f"Verifikasi dashboard gagal: total_transaksi={dash_trx}")
            return int(dash_trx), dash_rev

        t_start, (dash_trx, dash_rev) = execute_with_retry(
            current_task, task_dashboard_verify, state, conn_params,
            run_id, max_retries, retry_base_delay, alert_log, alert_webhook
        )
        log_step(
            state["conn"], run_id, current_task, t_start, "SUCCESS",
            dash_trx, f"Pendapatan Rp {dash_rev:,.2f} terverifikasi"
        )

        print("=" * 88)
        print(f"SELESAI: Seluruh siklus pipeline ({run_id}) SUKSES 100% di Neon!")
        print("Catatan: Klik 'Refresh data' pada Looker Studio untuk memperbarui tampilan dashboard.")
        print("=" * 88)

    except Exception as e:
        print(f"\n[ERROR KRITIS] Pipeline terhenti pada {current_task}: {e}")
        # Jika error terjadi sebelum execute_with_retry (misal 0_INIT_CONFIG), tetap kirim alert
        if current_task == "0_INIT_CONFIG":
            emit_alert(
                state["conn"], alert_log, alert_webhook, run_id, current_task,
                severity="CRITICAL", error_type="NON_TRANSIENT", attempt=1, max_attempts=1,
                message=str(e),
            )
        if state["conn"] is not None and not state["conn"].closed:
            try:
                state["conn"].rollback()
                log_step(state["conn"], run_id, "PIPELINE_ABORT", datetime.now(), "FAILED", 0, f"[{current_task}] {str(e)[:220]}")
            except Exception:
                pass
        sys.exit(1)
    finally:
        if state.get("lock_conn") is not None and not state["lock_conn"].closed:
            try:
                state["lock_conn"].commit()
                state["lock_conn"].close()
            except Exception:
                pass
        if state["conn"] is not None and not state["conn"].closed:
            state["conn"].close()


if __name__ == "__main__":
    default_cfg = Path(__file__).resolve().parent / "config.json"
    parser = argparse.ArgumentParser(
        description="Runner Orkestrasi Pipeline End-to-End Transjakarta (Neon) + Retry & Alerting (M5)"
    )
    parser.add_argument("--config", default=str(default_cfg), help="Path ke file config.json")
    parser.add_argument("--mode", default="manual", choices=["manual", "scheduled"], help="Mode eksekusi runner")
    parser.add_argument("--engine", default="direct", choices=["direct", "auto", "kitchen"], help="Engine ingestion: auto, kitchen, atau direct")
    parser.add_argument("--pdi-home", default="", help="Folder instalasi Pentaho data-integration (opsional)")
    parser.add_argument("--max-retries", type=int, default=3, help="Jumlah maksimal retry untuk transient error (default: 3)")
    parser.add_argument("--retry-base-delay", type=float, default=2.0, help="Delay awal exponential backoff dalam detik (default: 2.0)")
    parser.add_argument("--alert-webhook", default=os.environ.get("ALERT_WEBHOOK_URL", ""), help="URL webhook opsional (Discord/HTTP) untuk alert")
    parser.add_argument("--alert-log", default="", help="Path file JSONL alert log (default: logs/alerts.jsonl)")
    parser.add_argument("--connect-timeout", type=int, default=15, help="Timeout koneksi PostgreSQL dalam detik (default: 15)")
    args = parser.parse_args()
    run_pipeline(
        config_path=Path(args.config),
        mode=args.mode,
        ingestion_engine=args.engine,
        pdi_home=args.pdi_home,
        max_retries=args.max_retries,
        retry_base_delay=args.retry_base_delay,
        alert_webhook=args.alert_webhook,
        alert_log_path=Path(args.alert_log) if args.alert_log else None,
        connect_timeout=args.connect_timeout,
    )
