"""Ghost Revenue | Load the nine Olist CSVs into PostgreSQL 19.

python scripts/load_raw.py --check   # validate the CSV snapshot offline
python scripts/load_raw.py           # validate, load empty tables, compare existing ones

Run after sql/postgresql/03_create_raw_tables.sql. Only raw tables are loaded.
Existing rows are never removed. All writes share one transaction.
"""
import argparse
import csv
import sys
import warnings
from getpass import GetPassWarning, getpass
from pathlib import Path
from time import perf_counter

ROOT = Path(__file__).resolve().parents[1]
RAW = ROOT / "data" / "raw"
# EDA snapshot row counts and source column names from 03_create_raw_tables.sql.
SOURCES = {
    "customers": (99_441,
        "customer_id customer_unique_id customer_zip_code_prefix customer_city customer_state"),
    "geolocation": (1_000_163,
        "geolocation_zip_code_prefix geolocation_lat geolocation_lng geolocation_city geolocation_state"),
    "orders": (99_441,
        "order_id customer_id order_status order_purchase_timestamp order_approved_at order_delivered_carrier_date order_delivered_customer_date order_estimated_delivery_date"),
    "order_items": (112_650,
        "order_id order_item_id product_id seller_id shipping_limit_date price freight_value"),
    "order_payments": (103_886,
        "order_id payment_sequential payment_type payment_installments payment_value"),
    "order_reviews": (99_224,
        "review_id order_id review_score review_comment_title review_comment_message review_creation_date review_answer_timestamp"),
    "products": (32_951,
        "product_id product_category_name product_name_lenght product_description_lenght product_photos_qty product_weight_g product_length_cm product_height_cm product_width_cm"),
    "sellers": (3_095,
        "seller_id seller_zip_code_prefix seller_city seller_state"),
    "product_category_name_translation": (71,
        "product_category_name product_category_name_english"),
}


def file_for(table):
    if table == "product_category_name_translation":
        return RAW / f"{table}.csv"
    return RAW / f"olist_{table}_dataset.csv"


def signature(path):
    stat = path.stat()
    return stat.st_size, stat.st_mtime_ns


def inspect_csv(table):
    """Count CSV records, not physical lines. Reviews may contain embedded newlines."""
    expected, names = SOURCES[table]
    path = file_for(table)
    stamp = signature(path)
    with path.open(encoding="utf-8-sig", newline="") as stream:
        reader = csv.reader(stream, strict=True)
        header = next(reader, [])
        columns = names.split()
        if sorted(header) != sorted(columns):
            raise ValueError(f"{path.name}: unexpected header. Expected {columns}, got {header}")
        count = 0
        for count, record in enumerate(reader, 1):
            if len(record) != len(header):
                raise ValueError(f"{path.name}: wrong field count at record {count}")
    if count != expected or signature(path) != stamp:
        raise ValueError(f"{path.name}: expected {expected:,} stable records, got {count:,}")
    return header, count, stamp


def connection_options():
    from dotenv import dotenv_values

    env = ROOT / ".env"
    if not env.is_file():
        raise ValueError("Missing .env at the project root.")
    cfg = dotenv_values(env, encoding="utf-8-sig", interpolate=False)
    host, port = cfg.get("DB_HOST"), int(cfg.get("DB_PORT") or 0)
    if host not in {"localhost", "127.0.0.1", "::1"} or not 1 <= port <= 65535:
        raise ValueError("Check DB_HOST and DB_PORT. This loader is for local PostgreSQL.")
    db, user = cfg.get("DB_NAME"), cfg.get("DB_USER")
    if (db, user) != ("ghost_revenue", "ghost_owner"):
        raise ValueError("Expected DB_NAME=ghost_revenue and DB_USER=ghost_owner.")
    with warnings.catch_warnings():
        warnings.simplefilter("error", GetPassWarning)
        password = cfg.get("DB_PASSWORD") or getpass("Password for ghost_owner: ")
    if not password:
        raise ValueError("Empty password.")
    return dict(host=host, port=port, dbname=db, user=user, password=password,
                connect_timeout=5, application_name="ghost_revenue_load_raw")


def load_table(cur, table, source):
    """Copy by validated CSV column name. Compare non-empty tables without appending."""
    from psycopg import sql

    header, count, stamp = source
    path = file_for(table)
    target = sql.Identifier("raw", table)
    cur.execute(sql.SQL("LOCK TABLE {} IN SHARE ROW EXCLUSIVE MODE").format(target))
    cur.execute("""
        SELECT a.attname FROM pg_attribute a
        JOIN pg_class c ON c.oid = a.attrelid
        JOIN pg_namespace n ON n.oid = c.relnamespace
        WHERE n.nspname = 'raw' AND c.relname = %s AND c.relkind = 'r'
          AND c.relowner = 'ghost_owner'::regrole
          AND a.attnum > 0 AND NOT a.attisdropped
          AND a.atttypid = 'text'::regtype
        ORDER BY a.attnum
    """, (table,))
    if [row[0] for row in cur.fetchall()] != SOURCES[table][1].split():
        raise ValueError(f"Unexpected raw.{table} layout or owner. Check step 10.")
    count_sql = sql.SQL("SELECT count(*) FROM {}")
    before = cur.execute(count_sql.format(target)).fetchone()[0]
    if before not in (0, count):
        raise ValueError(f"raw.{table} already has {before:,} rows. No overwrite.")
    dest = target
    if before:
        # Use a session-local copy so an identical rerun never appends to raw.
        name = sql.Identifier("incoming_" + table)
        cur.execute(sql.SQL("CREATE TEMP TABLE {} (LIKE {}) ON COMMIT DROP").format(name, target))
        dest = sql.Identifier("pg_temp", "incoming_" + table)

    columns = sql.SQL(", ").join(map(sql.Identifier, header))
    command = sql.SQL(
        "COPY {} ({}) FROM STDIN WITH (FORMAT CSV, HEADER MATCH, ENCODING 'UTF8')"
    ).format(dest, columns)
    if signature(path) != stamp:
        raise ValueError(f"{path.name} changed since validation.")
    with path.open("rb") as stream:
        if stream.read(3) != b"\xef\xbb\xbf":
            stream.seek(0)
        with cur.copy(command) as copy:
            while block := stream.read(1024 * 1024):
                copy.write(block)

    copied = cur.execute(count_sql.format(dest)).fetchone()[0]
    if copied != count or signature(path) != stamp:
        raise ValueError(f"{path.name}: check source changes or COPY count ({copied:,}).")
    if before:
        # Equal counts + one multiset difference prove equality including duplicates.
        diff = sql.SQL("SELECT EXISTS (SELECT * FROM {} EXCEPT ALL SELECT * FROM {})")
        if cur.execute(diff.format(dest, target)).fetchone()[0]:
            raise ValueError(f"raw.{table}: same count, different data. No overwrite.")
        return "UNCHANGED", before
    return "LOADED", copied


def load(snapshot):
    import psycopg

    options = connection_options()
    with psycopg.connect(**options) as conn, conn.cursor() as cur:
        cur.execute("SET LOCAL search_path = pg_catalog")
        cur.execute("SET LOCAL lock_timeout = '10s'")
        cur.execute("""
            SELECT current_database(), current_user, inet_server_port(),
                   pg_get_userbyid(datdba)
            FROM pg_database WHERE datname = current_database()
        """)
        if cur.fetchone() != ("ghost_revenue", "ghost_owner", options["port"], "ghost_owner"):
            raise ValueError("Unexpected database, account, port or database owner.")
        for table, source in snapshot.items():
            start = perf_counter()
            print(f"Loading raw.{table} ...", flush=True)
            status, actual = load_table(cur, table, source)
            print(f"  {status} | CSV={source[1]:,} | DB={actual:,} | {perf_counter()-start:.2f}s")
    # Connection context commits on success and rolls back on exceptions.
    print("COMMIT | PASS 9/9")


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--check", action="store_true", help="Check all CSVs without PostgreSQL")
    args = parser.parse_args()
    start = perf_counter()
    snapshot = {}
    for table in SOURCES:
        try:
            snapshot[table] = inspect_csv(table)
        except (ValueError, OSError, csv.Error) as exc:
            raise ValueError(f"CSV check failed for {table}: {exc}") from exc
        print(f"[CSV] {table:<35} {snapshot[table][1]:>10,}", flush=True)
    total = sum(info[1] for info in snapshot.values())
    print(f"CSV PASS 9/9 | {total:,} rows", flush=True)
    if not args.check:
        load(snapshot)
    print(f"Elapsed: {perf_counter()-start:.2f}s")


if __name__ == "__main__":
    try:
        main()
    except (KeyboardInterrupt, EOFError, GetPassWarning):
        sys.exit("Cancelled or hidden password input unavailable. Use an interactive terminal.")
    except Exception as exc:
        # Do not print DSNs, passwords or COPY error context containing review data.
        if hasattr(exc, "diag"):
            detail = exc.diag.message_primary or "Check the server, login and database."
        else:
            detail = str(exc)
        sys.exit(f"FAIL [{type(exc).__name__}] {detail}")
