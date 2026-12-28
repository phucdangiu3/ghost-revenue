"""Build a local SQLite audit from Olist CSVs or eight handcrafted orders."""
import argparse
import csv
from datetime import datetime
from decimal import Decimal, InvalidOperation
import hashlib
import json
from pathlib import Path
import sqlite3
import sys
import tempfile

ROOT = Path(__file__).resolve().parent
SOURCES = {
    "orders": ("olist_orders_dataset.csv", "order_id order_status order_purchase_timestamp"),
    "items": ("olist_order_items_dataset.csv", "order_id order_item_id price freight_value"),
    "payments": ("olist_order_payments_dataset.csv",
                 "order_id payment_sequential payment_type payment_installments payment_value"),
}


def cents(text):
    amount = Decimal(text)
    if not amount.is_finite() or amount < 0 or amount > Decimal("9999999999.99"):
        raise ValueError("invalid non-negative BRL amount")
    scaled = amount * 100
    if scaled != scaled.to_integral_value():
        raise ValueError("more than two decimal places")
    return int(scaled)


def parse_row(table, values):
    if not all(values):
        raise ValueError("blank required value")
    order_id, *v = values
    if table == "orders":
        dt = datetime.strptime(v[1], "%Y-%m-%d %H:%M:%S")
        return order_id, v[0], dt.isoformat(sep=" ")
    if table == "items":
        return order_id, int(v[0]), cents(v[1]), cents(v[2])
    return order_id, int(v[0]), v[1], int(v[2]), cents(v[3])


def load_table(con, table, directory):
    name, columns = SOURCES[table]
    path = directory / name
    fields = columns.split()
    statement = f"INSERT INTO {table} VALUES ({','.join('?' for _ in fields)})"
    count = 0
    with path.open(encoding="utf-8-sig", newline="") as source:
        records = csv.DictReader(source)
        missing = set(fields) - set(records.fieldnames or [])
        if missing:
            raise ValueError(f"{name}: missing columns {sorted(missing)}")
        for index, record in enumerate(records, start=2):
            try:
                values = [(record[key] or "").strip() for key in fields]
                con.execute(statement, parse_row(table, values))
                count += 1
            except (ValueError, InvalidOperation, sqlite3.Error, OverflowError) as exc:
                raise ValueError(f"{name}, row {index}: {exc}") from exc
    if not count:
        raise ValueError(f"{name}: no records")
    return {"file": name, "rows": count, "sha256": hashlib.sha256(path.read_bytes()).hexdigest()}


def validate(con):
    def scalar(query):
        return con.execute(query).fetchone()[0]
    checks = {
        "one_row_per_order": scalar("SELECT COUNT(*) FROM audit") == scalar("SELECT COUNT(*) FROM orders"),
        "same_basket": scalar("""SELECT COUNT(*) FROM audit WHERE in_scope=1""") ==
            scalar("""SELECT COUNT(*) FROM orders o WHERE order_status='delivered'
                   AND EXISTS (SELECT 1 FROM items i WHERE i.order_id=o.order_id)
                   AND EXISTS (SELECT 1 FROM payments p WHERE p.order_id=o.order_id)"""),
        "payment_control": scalar("SELECT paid_cents FROM kpis") ==
            scalar("""SELECT SUM(p.payment_cents) FROM payments p JOIN orders o USING(order_id)
                   WHERE o.order_status='delivered' AND EXISTS
                   (SELECT 1 FROM items i WHERE i.order_id=p.order_id)"""),
        "item_control": scalar("SELECT expected_cents FROM kpis") ==
            scalar("""SELECT SUM(i.price_cents+i.freight_cents) FROM items i JOIN orders o USING(order_id)
                   WHERE o.order_status='delivered' AND EXISTS
                   (SELECT 1 FROM payments p WHERE p.order_id=i.order_id)"""),
        "join_math": scalar("""SELECT COUNT(*) FROM audit WHERE in_scope=1 AND
            (naive_cents IS NULL OR joined_rows<>n_items*n_payments OR
             inflation_cents<>(n_items-1)*paid_cents)""") == 0,
        "no_leakage": scalar("""SELECT COUNT(*) FROM audit WHERE in_scope=0 AND
            (gap_cents IS NOT NULL OR inflation_cents IS NOT NULL OR abs_gap_cents IS NOT NULL)""") == 0,
        "monthly_tie_out": scalar("SELECT SUM(paid_cents) FROM monthly") == scalar("SELECT paid_cents FROM kpis"),
    }
    failed = [key for key, passed in checks.items() if not passed]
    if failed:
        raise ValueError(f"Control checks failed: {failed}")
    return checks


def build(source, destination, label):
    """Build from scratch. Only replace previous output files after validation."""
    destination = Path(destination)
    destination.parent.mkdir(parents=True, exist_ok=True)
    with tempfile.TemporaryDirectory(dir=destination.parent) as temp:
        work = Path(temp)
        con = sqlite3.connect(work / "ghost.sqlite")
        con.row_factory = sqlite3.Row
        try:
            def execute(file):
                con.executescript((ROOT / "sql" / file).read_text(encoding="utf-8"))
            execute("01_schema.sql")
            with con:
                inputs = [load_table(con, table, Path(source)) for table in SOURCES]
            execute("02_reconcile.sql")
            execute("03_metrics.sql")
            checks = validate(con)
            kpis = dict(con.execute("SELECT * FROM kpis").fetchone())
            reasons = dict(con.execute("SELECT reason,COUNT(*) FROM audit GROUP BY reason"))
            dates = list(con.execute("SELECT MIN(purchase_date),MAX(purchase_date) FROM audit").fetchone())
            summary = {"source": label, "currency": "BRL", "scale": "integer cents",
                       "purchase_dates": dates, "inputs": inputs, "reasons": reasons,
                       "checks": checks, "kpis": kpis}
            for name, order in [("audit","order_id"), ("kpis","eligible_orders"), ("monthly","purchase_month")]:
                result = con.execute(f"SELECT * FROM {name} ORDER BY {order}")
                with (work / f"{name}.csv").open("w", newline="", encoding="utf-8-sig") as out:
                    writer = csv.writer(out)
                    writer.writerow([field[0] for field in result.description])
                    writer.writerows(result)
            (work / "summary.json").write_text(json.dumps(summary, indent=2)+"\n", encoding="utf-8")
        finally:
            con.close()
        destination.mkdir(exist_ok=True)
        for path in work.iterdir():
            path.replace(destination / path.name)
    return summary


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--source", required=True, choices=("demo", "olist"))
    mode = parser.parse_args().source
    folder = ROOT / "data" / ("demo" if mode == "demo" else "raw")
    output = ROOT / "outputs" / mode
    try:
        report = build(folder, output, mode)
    except (OSError, ValueError, sqlite3.Error, csv.Error) as exc:
        sys.exit(f"Build failed. Check input files or close open output files.\n{exc}")
    print(f"{mode.upper()} | BRL in cents | {len(report['checks'])} controls passed")
    print(json.dumps(report["kpis"], indent=2))
    print(f"Results: {output}")
