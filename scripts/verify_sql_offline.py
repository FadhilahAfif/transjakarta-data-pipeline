"""Check real SQL/data on an isolated PostgreSQL cluster without TCP."""
import argparse
import tempfile
import hashlib
import json
import os
import subprocess
import sys
from datetime import datetime, timezone
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
sys.path.insert(0, str(ROOT / 'scripts'))
from ingest import SOURCE_COLUMNS, METADATA

parser = argparse.ArgumentParser(description=__doc__)
parser.add_argument('--postgres-bin', type=Path, default=Path('C:/Program Files/PostgreSQL/17/bin'))
parser.add_argument('--csv', type=Path, default=ROOT / 'Raw Data/dfTransjakarta180kRows.csv')
parser.add_argument('--output', type=Path, default=ROOT / 'evidence/integration' / datetime.now().strftime('%Y-%m-%d_%H%M%S_offline_sql'))
args = parser.parse_args()
POSTGRES = args.postgres_bin / 'postgres.exe'
work_parent = ROOT / 'logs'
work_parent.mkdir(exist_ok=True)
DATA = Path(tempfile.mkdtemp(prefix='offline_postgres_', dir=work_parent)) / 'data'
OUT = args.output.resolve()
OUT.mkdir(parents=True, exist_ok=True)
DB = 'transjakarta_m5_test_integration'

def execute(database, text, label):
    # -j uses a blank line to end a query; preserve multiline SQL and $$ bodies.
    text = '\n'.join(line for line in text.splitlines() if line.strip() and not line.startswith('\\'))
    result = subprocess.run([str(POSTGRES), '--single', '-j', '-D', str(DATA), database],
                            input=text + '\n\n', text=True, capture_output=True, encoding='utf-8')
    (OUT / (label + '.txt')).write_text(result.stdout + result.stderr, encoding='utf-8')
    if result.returncode or 'ERROR:' in result.stderr or 'FATAL:' in result.stderr:
        raise RuntimeError(f'{label} failed; inspect its evidence log.')
    return result

init = subprocess.run([str(args.postgres_bin / 'initdb.exe'), '-D', str(DATA), '-U', 'postgres', '-A', 'trust', '--encoding=UTF8', '--no-locale'], capture_output=True, text=True)
(OUT / 'initialize_cluster.txt').write_text(init.stdout + init.stderr, encoding='utf-8')
if init.returncode:
    raise RuntimeError('Isolated cluster initialization failed.')
execute('postgres', 'CREATE DATABASE ' + DB + ';', 'create_database')
columns = ', '.join(f'{name} {kind}' for name, kind in SOURCE_COLUMNS)
metadata = ', '.join(f'{name} {kind}' for name, kind in METADATA)
csv = args.csv.resolve()
if not csv.is_file():
    raise FileNotFoundError(csv)
execute(DB, f'''
CREATE SCHEMA transjakarta_oltp;
CREATE SCHEMA transjakarta_landing;
CREATE TABLE transjakarta_oltp.transaksi_operasional ({columns}, PRIMARY KEY(transid));
CREATE TABLE transjakarta_landing.stg_transaksi_landing (LIKE transjakarta_oltp.transaksi_operasional, {metadata});
COPY transjakarta_oltp.transaksi_operasional FROM '{csv.as_posix().replace(chr(39), chr(39)*2)}' WITH (FORMAT CSV, HEADER TRUE, ENCODING 'UTF8');
''', 'bootstrap_source')
for path in sorted((ROOT / 'sql/setup').glob('*.sql')):
    execute(DB, path.read_text(encoding='utf-8-sig'), path.stem)

pipeline_sql = '''
BEGIN;
INSERT INTO transjakarta_landing.stg_transaksi_landing
SELECT *, CURRENT_TIMESTAMP, 'OFFLINE_SQL_VALIDATION', 'TRANSJAKARTA_OLTP' FROM transjakarta_oltp.transaksi_operasional;
''' + (ROOT / 'sql/operations/cleanse_transactions.sql').read_text(encoding='utf-8') + '''
CALL transjakarta_dwh.sp_transform_to_dwh();
DO $$ BEGIN
 IF (SELECT COUNT(*) FROM transjakarta_oltp.transaksi_operasional) <> 189500
 OR (SELECT COUNT(*) FROM transjakarta_landing.stg_transaksi_landing) <> 189500
 OR (SELECT COUNT(*) FROM transjakarta_staging.clean_transaksi) <> 160840
 OR (SELECT COUNT(*) FROM transjakarta_staging.quarantine_transaksi) <> 28660
 OR (SELECT COUNT(*) FROM transjakarta_dwh.fact_transaksi) <> 160840
 OR (SELECT SUM(pay_amount) FROM transjakarta_dwh.fact_transaksi) <> 429444500
 OR (SELECT COUNT(*) FROM public.dm_data_quality WHERE audit_status IN ('PASSED','RECONCILED & PASSED')) <> 5
 OR (SELECT persentase FROM public.dm_kpi_data_quality) <> 15.12
 THEN RAISE EXCEPTION 'Integration reconciliation mismatch'; END IF;
END $$;
COMMIT;
'''
execute(DB, pipeline_sql, 'sql_pipeline')
# Repeat setup and prove it retains all facts and existing view definitions.
for path in sorted((ROOT / 'sql/setup').glob('*.sql')):
    execute(DB, path.read_text(encoding='utf-8-sig'), 'repeat_' + path.stem)
verify = (ROOT / 'sql/verify/verify_pipeline.sql').read_text(encoding='utf-8')
verify += '''
DO $$ BEGIN
 IF (SELECT COUNT(*) FROM transjakarta_dwh.fact_transaksi) <> 160840 THEN
  RAISE EXCEPTION 'Repeated setup modified facts'; END IF;
 IF has_schema_privilege('bi_viewer','transjakarta_oltp','USAGE')
 OR has_schema_privilege('bi_viewer','transjakarta_landing','USAGE')
 OR has_schema_privilege('bi_viewer','transjakarta_staging','USAGE')
 OR has_schema_privilege('bi_viewer','transjakarta_dwh','USAGE') THEN
  RAISE EXCEPTION 'Unexpected raw schema privileges'; END IF;
END $$;
SET ROLE bi_viewer;
SELECT SUM(total_transaksi), SUM(total_pendapatan_rp) FROM public.dm_kpi_tarif;
SELECT persentase FROM public.dm_kpi_data_quality;
RESET ROLE;
'''
execute(DB, verify, 'verification')
summary = {'executed_at': datetime.now(timezone.utc).isoformat(),
 'scope': 'PostgreSQL 17 single-user SQL integration; not a network runner or Neon execution',
 'result':'PASSED', 'source_rows':189500,'landing_rows':189500,'clean_rows':160840,
 'quarantine_rows':28660,'fact_rows':160840,'revenue_rp':429444500,'dq_passed':5,
 'quarantine_percentage':15.12,'repeat_setup_preserves_facts':True,
 'bi_role_views_readable':True,'bi_role_raw_schema_usage':False,
 'dataset_sha256':hashlib.sha256(csv.read_bytes()).hexdigest(),
 'validation_script_sha256':hashlib.sha256(Path(__file__).read_bytes()).hexdigest(),
 'sql_sha256':{p.relative_to(ROOT).as_posix(): hashlib.sha256(p.read_bytes()).hexdigest()
               for p in sorted((ROOT/'sql').rglob('*.sql')) if '/setup/' in p.as_posix() or '/operations/' in p.as_posix()}}
(OUT/'sql_integration_results.json').write_text(json.dumps(summary,indent=2),encoding='utf-8')
print(json.dumps(summary,indent=2))
