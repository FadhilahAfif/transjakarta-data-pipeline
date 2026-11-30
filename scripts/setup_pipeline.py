"""Install ordered schema definitions; never run cleansing/transform implicitly."""
import argparse
import sys
from pathlib import Path
import psycopg
from ingest import ROOT, load_config, check_schema, error_summary
from setup_project import initialize_source, configure_job


def install_pipeline(conn):
    check_schema(conn)
    for path in sorted((ROOT / 'sql/setup').glob('*.sql')):
        statement = path.read_text(encoding='utf-8-sig')
        statement = '\n'.join(line for line in statement.splitlines()
                              if not line.startswith('\\'))
        conn.execute(statement)
        print(f'INSTALLED {path.name}')


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--config', type=Path, default=ROOT / 'config.json')
    parser.add_argument('--initialize-source', type=Path)
    parser.add_argument('--job-only', action='store_true')
    args = parser.parse_args()
    try:
        if args.job_only and args.initialize_source:
            raise ValueError('Job-only tidak dapat digabung dengan initialize-source.')
        if not args.job_only:
            cfg = load_config(args.config)
            expected = cfg.pop('expected_rows')
            sslmode = 'disable' if cfg['host'] in {'localhost', '127.0.0.1', '::1'} else 'require'
            with psycopg.connect(**cfg, sslmode=sslmode, autocommit=True, connect_timeout=15) as conn:
                if args.initialize_source:
                    initialize_source(conn, args.initialize_source, expected)
                install_pipeline(conn)
        configure_job()
        print('Setup selesai. Pipeline belum dijalankan; gunakan runner.py.')
        return 0
    except Exception as exc:
        print('SETUP FAILED: ' + (str(exc) if isinstance(exc, ValueError) else error_summary(exc)), file=sys.stderr)
        return 1


if __name__ == '__main__':
    sys.exit(main())
