"""Step 17. Run from the repository root with python scripts/check_quality.py.

Run the existing unit tests, build a temporary SQLite reference from source
CSVs and test one read-only PostgreSQL snapshot. Exit 0 = pass, 1 = failure.
The fixed counts and KPIs apply to this project's version of the Olist data.
"""
import sqlite3
import sys
import tempfile
import unittest
from contextlib import closing
from decimal import Decimal
from itertools import zip_longest
from pathlib import Path
from time import perf_counter

import psycopg
from psycopg import sql

ROOT = Path(__file__).resolve().parents[1]
sys.path.insert(0, str(ROOT))
import run  # noqa: E402
from scripts.load_raw import SOURCES, connection_options  # noqa: E402

# Each staging key identifies a record, not a customer, seller or payment amount.
KEYS = {
    "customers": ("customer_id",),
    "sellers": ("seller_id",),
    "products": ("product_id",),
    "orders": ("order_id",),
    "order_items": ("order_id", "order_item_id"),
    "order_payments": ("order_id", "payment_sequential"),
    "order_reviews": ("order_id", "review_id"),
    "product_category_name_translation": ("product_category_name",),
}
TARGETS = {
    "customers": "dim_customer", "products": "dim_product", "sellers": "dim_seller",
    "orders": "fact_orders", "order_items": "fact_order_items",
    "order_payments": "fact_payments", "order_reviews": "fact_reviews",
}
LINKS = [
    ("orders", "customer_id", "customers"),
    ("order_items", "order_id", "orders"),
    ("order_items", "product_id", "products"),
    ("order_items", "seller_id", "sellers"),
    ("order_payments", "order_id", "orders"),
    ("order_reviews", "order_id", "orders"),
]
KPI = {
    "eligible_orders": 96477, "inflated_orders": 9634, "mismatch_orders": 569,
    "expected_cents": 1541963029, "paid_cents": 1542246177,
    "naive_cents": 1977616044, "inflation_cents": 435369867,
    "inflation_pct": Decimal("28.23"), "net_gap_cents": 283148, "abs_gap_cents": 323300,
}


def require(ok, message):
    if not ok:
        raise ValueError(message)


def passed(message):
    print("[OK]", message, flush=True)


def fields(names):
    return sql.SQL(", ").join(map(sql.Identifier, names))


def count(pg, relation, expected):
    result = pg.execute(sql.SQL("SELECT count(*) FROM {}").format(relation)).fetchone()[0]
    require(result == expected, f"{relation.as_string()}: {result:,} rows, expected {expected:,}")


def stage(name):
    return sql.Identifier("staging", "stg_" + name)


def check_sources(pg):
    for name, (n, _) in SOURCES.items():
        count(pg, sql.Identifier("raw", name), n)
    passed("9 raw tables | 1,550,922 rows")
    for name, keys in KEYS.items():
        missing = sql.SQL(" OR ").join(
            sql.SQL("{} IS NULL").format(sql.Identifier(k)) for k in keys
        )
        result = pg.execute(sql.SQL("""
            SELECT count(*), count(*) FILTER (WHERE {}), count(DISTINCT ({}))
            FROM {}
        """).format(missing, fields(keys), stage(name))).fetchone()
        n, nulls, unique = result
        require(n == SOURCES[name][0] and nulls == 0 and unique == n,
                f"stg_{name}: rows={n}, null keys={nulls}, distinct keys={unique}")
    # Geography is deduplicated by point. ZIP prefixes need not be unique.
    count(pg, stage("geolocation"), 738332)
    passed("9 staging views | 8 unique non-null keys | 738,332 distinct locations")
    for child, key, parent in LINKS:
        bad = pg.execute(sql.SQL("""
            SELECT count(*) FROM {} c LEFT JOIN {} p USING ({}) WHERE p.{} IS NULL
        """).format(stage(child), stage(parent), sql.Identifier(key), sql.Identifier(key))).fetchone()[0]
        require(not bad, f"{child}.{key}: {bad} orphan rows")
    passed("6 relationships | 0 orphans")
    bad = pg.execute("""
        SELECT count(*) FROM (
            SELECT price AS amount FROM raw.order_items
            UNION ALL SELECT freight_value FROM raw.order_items
            UNION ALL SELECT payment_value FROM raw.order_payments
        ) amounts WHERE amount IS NULL OR btrim(amount) !~ '^[0-9]+([.][0-9]{1,2}0*)?$'
    """).fetchone()[0]
    require(not bad, f"{bad} missing, negative, malformed or fractional-cent amounts")
    passed("Prices, freight and payments | exact non-negative cents")


def check_warehouse(pg):
    for name, target in TARGETS.items():
        dest = sql.Identifier("warehouse", target)
        count(pg, dest, SOURCES[name][0])
        # Staging and target sizes are already equal. EXCEPT ALL keeps multiplicity.
        columns = fields(c.name for c in pg.execute(
            sql.SQL("SELECT * FROM {} LIMIT 0").format(dest)).description)
        differs = pg.execute(sql.SQL("""
            SELECT EXISTS(SELECT {0} FROM {1} EXCEPT ALL SELECT {0} FROM {2})
        """).format(columns, stage(name), dest)).fetchone()[0]
        require(not differs, f"warehouse.{target} differs from staging.stg_{name}")
    days, unique_days, span, errors = pg.execute("""
        SELECT count(*), count(DISTINCT calendar_date), max(calendar_date)-min(calendar_date)+1,
               count(*) FILTER (WHERE month_start IS DISTINCT FROM
                   date_trunc('month',calendar_date::timestamp)::date)
        FROM warehouse.dim_date
    """).fetchone()
    require(days == unique_days == span == 774 and not errors, "Invalid warehouse.dim_date")
    passed("8 warehouse tables | staging parity and continuous calendar")


def compare(label, expected, actual, size):
    rows = 0
    for rows, (left, right) in enumerate(zip_longest(expected, actual), 1):
        if left != right:
            key = (left or right)[0]
            if left is None or right is None or left[0] != right[0]:
                raise ValueError(f"{label}: missing or unexpected key near {key}")
            col = next(i for i, (a, b) in enumerate(zip(left, right), 1) if a != b)
            raise ValueError(f"{label}: key {key}, column {col} differs from SQLite")
    require(rows == size, f"{label}: {rows:,} rows, expected {size:,}")
    passed(f"{label} | {rows:,} rows match SQLite")


def check_mart(pg, ref):
    # The SQLite reference independently computes the actual item x payment join.
    columns = [c[0] for c in ref.execute("SELECT * FROM audit LIMIT 0").description]
    require(len(columns) == 16, "SQLite audit schema changed")
    select = sql.SQL(", ").join(
        sql.SQL("purchase_date::text") if c == "purchase_date" else sql.Identifier(c)
        for c in columns
    )
    with pg.cursor(name="quality_orders") as orders:
        orders.execute(sql.SQL("""
            SELECT {} FROM mart.order_reconciliation ORDER BY order_id COLLATE "C"
        """).format(select))
        compare("Order reconciliation (16 fields)", ref.execute(
            "SELECT * FROM audit ORDER BY order_id"), orders, 99441)

    rows = pg.execute(sql.SQL("SELECT {} FROM mart.revenue_kpis").format(fields(KPI))).fetchall()
    require(len(rows) == 1, "Expected one KPI row")
    actual = dict(zip(KPI, rows[0], strict=True))
    baseline = dict(zip(KPI, ref.execute("SELECT " + ", ".join(KPI) + " FROM kpis").fetchone(),
                        strict=True))
    for name, expected in KPI.items():
        require(actual[name] == expected == Decimal(str(baseline[name])),
                f"{name}: PostgreSQL={actual[name]}, SQLite={baseline[name]}, expected={expected}")
    passed("10 KPIs | 9,634 inflated orders | 569 payment gaps | 28.23% simulated excess")
    compare("Monthly totals", ref.execute("SELECT * FROM monthly ORDER BY purchase_month"),
            pg.execute("""
                SELECT to_char(purchase_month,'YYYY-MM'), eligible_orders, paid_cents,
                       naive_cents, inflation_cents, abs_gap_cents
                FROM mart.revenue_monthly ORDER BY purchase_month
            """), 22)
    compare("Basket groups", ref.execute("""
                SELECT CASE WHEN n_items >= 5 THEN '5+' ELSE CAST(n_items AS TEXT) END,
                       count(*), sum(paid_cents), sum(naive_cents), sum(inflation_cents)
                FROM audit WHERE in_scope=1 GROUP BY 1 ORDER BY 1
            """), pg.execute("""
                SELECT item_group, eligible_orders, paid_cents, naive_cents, inflation_cents
                FROM mart.fanout_by_item_count ORDER BY item_group
            """), 5)


def main():
    started = perf_counter()
    suite = unittest.defaultTestLoader.discover(str(ROOT / "tests"))
    result = unittest.TextTestRunner(verbosity=1).run(suite)
    require(result.testsRun > 0 and result.wasSuccessful(), "Unit tests failed or not found")
    options = connection_options()
    options["application_name"] = "ghost_revenue_quality"
    with tempfile.TemporaryDirectory() as work:
        # Recompute from three input CSVs so stale outputs cannot mask drift.
        run.build(ROOT / "data" / "raw", Path(work) / "ref", "olist")
        passed("Fresh SQLite reference | 7 reconciliation controls")
        uri = (Path(work) / "ref" / "ghost.sqlite").as_uri() + "?mode=ro"
        with closing(sqlite3.connect(uri, uri=True)) as ref, psycopg.connect(**options) as pg:
            pg.execute("SET TRANSACTION ISOLATION LEVEL REPEATABLE READ, READ ONLY")
            pg.execute("SET LOCAL search_path = pg_catalog")
            pg.execute("SET LOCAL datestyle = 'ISO, YMD'")
            pg.execute("SET LOCAL statement_timeout = '180s'")
            pg.execute("SET LOCAL lock_timeout = '10s'")
            identity = pg.execute("""
                SELECT current_database(), current_user, current_setting('transaction_read_only')
            """).fetchone()
            require(identity == ("ghost_revenue", "ghost_owner", "on"), "Unexpected connection")
            check_sources(pg)
            check_warehouse(pg)
            check_mart(pg, ref)
    print(f"STEP 17 PASS | {result.testsRun} unit tests | PostgreSQL read-only | "
          f"{perf_counter()-started:.1f}s")


if __name__ == "__main__":
    try:
        main()
    except psycopg.Error as exc:
        sys.exit("STEP 17 FAIL | " + (exc.diag.message_primary or "Check PostgreSQL and .env"))
    except (OSError, ValueError, sqlite3.Error, EOFError) as exc:
        sys.exit(f"STEP 17 FAIL | {exc}")
