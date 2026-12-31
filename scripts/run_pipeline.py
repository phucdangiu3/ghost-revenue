"""Ghost Revenue | Step 18 | python scripts/run_pipeline.py

Run the fixed Olist snapshot locally with the existing .env and nine CSVs.
SQL files own their transactions. A failure stops subsequent stages, leaving
completed stages committed. Fix the problem and rerun the same command.
No psql executable, new packages, or permanent result files are required.
"""
import csv
import sqlite3
import sys
import tempfile
import unittest
from contextlib import closing, contextmanager
from getpass import GetPassWarning
from pathlib import Path
from time import perf_counter

import psycopg
from psycopg.pq import TransactionStatus

ROOT = Path(__file__).resolve().parents[1]
sys.path.insert(0, str(ROOT))
import run  # noqa: E402
from scripts import check_quality, load_raw  # noqa: E402

SQL_DIR = ROOT / "sql" / "postgresql"
SCRIPTS = (
    "01_create_schemas.sql", "02_verify_schema_privileges.sql",
    "03_create_raw_tables.sql", "04_staging.sql", "05_warehouse.sql",
    "06_revenue_mart.sql", "07_business_analysis.sql",
)
# Session lock spans the individual SQL commits and is released on disconnect.
LOCK_ID = 1847330061


def log(message):
    print(message, flush=True)


@contextmanager
def step(name):
    log(f"\n[RUN] {name}")
    started = perf_counter()
    try:
        yield
    except Exception:
        log(f"[FAILED] {name}")
        raise
    log(f"[OK] {name} | {perf_counter() - started:.1f}s")


def preflight():
    scripts = {}
    for name in SCRIPTS:
        text = (SQL_DIR / name).read_text(encoding="utf-8-sig")
        if not text.strip():
            raise ValueError(f"Empty SQL file: {name}")
        scripts[name] = text
    snapshot = {}
    for table in load_raw.SOURCES:
        try:
            snapshot[table] = load_raw.inspect_csv(table)
        except (OSError, ValueError, csv.Error) as exc:
            raise ValueError(f"Check data/raw for {table}: {exc}") from exc
    log(f"CSV PASS {len(snapshot)}/9 | {sum(row[1] for row in snapshot.values()):,} rows")
    return scripts, snapshot


def check_connection(pg, port):
    identity = pg.execute("""
        SELECT current_database(), current_user, inet_server_port(), pg_get_userbyid(datdba)
        FROM pg_database WHERE datname = current_database()
    """).fetchone()
    if identity != ("ghost_revenue", "ghost_owner", port, "ghost_owner"):
        raise ValueError("Check local database, role, port and owner.")
    if not pg.execute("SELECT pg_try_advisory_lock(%s)", (LOCK_ID,)).fetchone()[0]:
        raise ValueError("Another Ghost Revenue pipeline is running. Wait for it to finish.")
    pg.execute("SET lock_timeout = '10s'")
    pg.execute("SET statement_timeout = '180s'")


def execute_sql(pg, name, text):
    """Send complete files, including dollar-quoted DO blocks, without splitting on ';'."""
    analysis = name == SCRIPTS[-1]
    sections = []
    current = None
    committed = False
    with step(name), pg.cursor() as cur:
        cur.execute(text, prepare=False)
        while True:
            if cur.statusmessage == "COMMIT":
                committed = True
            if cur.description:
                fields = [c.name for c in cur.description]
                if analysis and fields == ["section"]:
                    if current:
                        raise ValueError(f"No result for {current}")
                    current = cur.fetchone()[0].split(" | ")[0]
                elif analysis and current:
                    rows = cur.fetchall()
                    if not rows:
                        raise ValueError(f"{current} returned no rows")
                    if current == "Q10" and (len(rows) != 1 or
                                             rows[0][fields.index("verified")] is not True):
                        raise ValueError("Q10 join example failed verification")
                    log(f"{current}: {len(rows)} rows")
                    if current == "Q01":
                        log(" | ".join(f"{k}={v}" for k, v in zip(fields, rows[0])))
                    sections.append(current)
                    current = None
                elif len(fields) == 1 and (fields[0].endswith("_result") or
                                             fields[0] in ("schema_privileges", "raw_tables", "result")):
                    log(cur.fetchone()[0])
            if not cur.nextset():
                break
        if not committed or pg.info.transaction_status != TransactionStatus.IDLE:
            raise ValueError(f"Missing COMMIT in {name}")
        if analysis and (current or sections != [f"Q{i:02}" for i in range(1, 11)]):
            raise ValueError("Expected all ten analysis results, Q01 through Q10")


def ingest(pg, snapshot):
    # Same validated COPY and multiset comparison as the step 11 loader.
    with pg.transaction(), pg.cursor() as cur:
        cur.execute("SET LOCAL search_path = pg_catalog")
        for table, source in snapshot.items():
            status, rows = load_raw.load_table(cur, table, source)
            log(f"{status:9} raw.{table} | {rows:,}")


def quality(pg, snapshot):
    # Build a fresh independent reference without replacing outputs/olist.
    with tempfile.TemporaryDirectory() as work:
        target = Path(work) / "ref"
        run.build(load_raw.RAW, target, "olist")
        uri = (target / "ghost.sqlite").as_uri() + "?mode=ro"
        with closing(sqlite3.connect(uri, uri=True)) as ref, pg.transaction():
            pg.execute("SET TRANSACTION ISOLATION LEVEL REPEATABLE READ, READ ONLY")
            pg.execute("SET LOCAL search_path = pg_catalog")
            pg.execute("SET LOCAL datestyle = 'ISO, YMD'")
            check_quality.check_sources(pg)
            check_quality.check_warehouse(pg)
            check_quality.check_mart(pg, ref)
    for table, (_, _, stamp) in snapshot.items():
        if load_raw.signature(load_raw.file_for(table)) != stamp:
            raise ValueError(f"Source changed during the run: {table}. Rerun with stable CSVs.")


def main():
    start = perf_counter()
    with step("Unit tests"):
        suite = unittest.defaultTestLoader.discover(str(ROOT / "tests"))
        result = unittest.TextTestRunner().run(suite)
        if not result.testsRun or not result.wasSuccessful():
            raise ValueError("Unit tests failed or missing")
    with step("Configuration, SQL files and CSVs"):
        options = load_raw.connection_options()
        options["application_name"] = "ghost_revenue_pipeline"
        scripts, snapshot = preflight()
    with psycopg.connect(**options, autocommit=True) as pg:
        with step("Database identity and pipeline lock"):
            check_connection(pg, options["port"])
        for name in SCRIPTS[:3]:
            execute_sql(pg, name, scripts[name])
        with step("Raw ingestion"):
            ingest(pg, snapshot)
        for name in SCRIPTS[3:6]:
            execute_sql(pg, name, scripts[name])
        with step("Data quality and SQLite reconciliation"):
            quality(pg, snapshot)
        execute_sql(pg, SCRIPTS[-1], scripts[SCRIPTS[-1]])
    log(f"STEP 18 PASS | {result.testsRun} unit tests | 9 CSVs | 10 KPIs | Q01-Q10 | "
        f"{perf_counter() - start:.1f}s")


if __name__ == "__main__":
    try:
        main()
    except (KeyboardInterrupt, EOFError, GetPassWarning):
        sys.exit("STEP 18 CANCELLED | use an interactive terminal or configure .env")
    except psycopg.Error as exc:
        message = exc.diag.message_primary or "Check the PostgreSQL service and local .env"
        sys.exit(f"STEP 18 FAIL | {exc.sqlstate or 'connection'} | {message}")
    except (ValueError, OSError, csv.Error, sqlite3.Error) as exc:
        sys.exit(f"STEP 18 FAIL | {exc}")
