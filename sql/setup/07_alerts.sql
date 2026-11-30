-- =============================================================================
-- MILESTONE 5 - SETUP TABEL ALERT & MONITORING ERROR HANDLING (ANGGOTA C)
-- Database : transjakarta_oltp (PostgreSQL 17 / Neon)
-- Prasyarat: sql/setup/06_orchestration_quality_gate.sql sudah dijalankan
-- =============================================================================

CREATE SCHEMA IF NOT EXISTS transjakarta_landing;

-- 1. Tabel Pencatatan Alert Pipeline (Retry, Failure, Recovery)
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

CREATE INDEX IF NOT EXISTS idx_alerts_run_id
    ON transjakarta_landing.pipeline_alerts(run_id);

CREATE INDEX IF NOT EXISTS idx_alerts_severity_created
    ON transjakarta_landing.pipeline_alerts(severity, created_at DESC);

-- 2. View Ringkasan Kesehatan Eksekusi & Alert per Run ID
CREATE OR REPLACE VIEW transjakarta_landing.v_pipeline_health_summary AS
SELECT
    o.run_id,
    MIN(o.start_time) AS run_start,
    MAX(o.end_time) AS run_end,
    ROUND(EXTRACT(EPOCH FROM (MAX(o.end_time) - MIN(o.start_time)))::NUMERIC, 3) AS total_duration_sec,
    COUNT(*) FILTER (WHERE o.status = 'SUCCESS') AS tasks_succeeded,
    COUNT(*) FILTER (WHERE o.status = 'RETRY') AS retry_events,
    COUNT(*) FILTER (WHERE o.status = 'FAILED') AS tasks_failed,
    COALESCE(a.total_alerts, 0) AS total_alerts,
    COALESCE(a.critical_alerts, 0) AS critical_alerts,
    CASE
        WHEN COUNT(*) FILTER (WHERE o.status = 'FAILED') > 0 THEN 'FAILED'
        WHEN COUNT(*) FILTER (WHERE o.status = 'SUCCESS') >= 6 THEN 'SUCCESS'
        ELSE 'INCOMPLETE'
    END AS overall_status
FROM transjakarta_landing.orchestration_logs o
LEFT JOIN (
    SELECT
        run_id,
        COUNT(*) AS total_alerts,
        COUNT(*) FILTER (WHERE severity = 'CRITICAL') AS critical_alerts
    FROM transjakarta_landing.pipeline_alerts
    GROUP BY run_id
) a ON a.run_id = o.run_id
GROUP BY o.run_id, a.total_alerts, a.critical_alerts
ORDER BY run_start DESC;
