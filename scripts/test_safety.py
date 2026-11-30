"""Explicit test targets; unknown hosts and production aliases are rejected."""
from pathlib import Path
from ingest import load_config

TEST_ENDPOINT = "ep-calm-boat-azm9t4qn"
DOMAIN = ".c-3.ap-southeast-1.aws.neon.tech"
ALLOWED_HOSTS = {TEST_ENDPOINT + DOMAIN, TEST_ENDPOINT + "-pooler" + DOMAIN}


def validate_test_target(cfg):
    host = cfg.get("host", "").lower().rstrip(".")
    local = host in {"localhost", "127.0.0.1", "::1"}
    if local and cfg.get("dbname", "").startswith("transjakarta_m5_test_"):
        return
    if host in ALLOWED_HOSTS and cfg.get("dbname") == "transjakarta_oltp":
        return
    raise ValueError("DIBLOKIR: gunakan endpoint testing terverifikasi atau database lokal transjakarta_m5_test_*.")


def load_test_config(path: Path):
    cfg = load_config(path)
    validate_test_target(cfg)
    return cfg


def test_sslmode(cfg):
    return "disable" if cfg["host"] in {"localhost", "127.0.0.1", "::1"} else "require"
