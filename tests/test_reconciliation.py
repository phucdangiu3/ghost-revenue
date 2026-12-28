import csv
from pathlib import Path
import shutil
import tempfile
import unittest

from run import ROOT, SOURCES, build, cents


class Reconciliation(unittest.TestCase):
    def setUp(self):
        workspace = tempfile.TemporaryDirectory()
        self.addCleanup(workspace.cleanup)
        self.source = Path(workspace.name) / "input"
        self.out = Path(workspace.name) / "out"
        shutil.copytree(ROOT / "data" / "demo", self.source)

    def append(self, table, line):
        with (self.source / SOURCES[table][0]).open("a", encoding="utf-8") as out:
            out.write(line + "\n")

    def audit(self):
        build(self.source, self.out, "demo")
        with (self.out / "audit.csv").open(encoding="utf-8-sig", newline="") as source:
            return {r["order_id"]: r for r in csv.DictReader(source)}

    def test_demo_and_controls(self):
        result = build(self.source, self.out, "demo")
        self.assertTrue(all(result["checks"].values()))
        self.assertEqual(result["kpis"], {
            "eligible_orders": 5, "inflated_orders": 1, "mismatch_orders": 2,
            "expected_cents": 46000, "paid_cents": 46000, "naive_cents": 58000,
            "inflation_cents": 12000, "inflation_pct": 26.09,
            "net_gap_cents": 0, "abs_gap_cents": 1000,
        })

    def test_two_by_two_fanout(self):
        row = self.audit()["D001"]
        self.assertEqual([row[k] for k in ("joined_rows","paid_cents","naive_cents","reason")],
                         ["4","12000","24000","MATCHED"])

    def test_one_item_two_payments(self):
        row = self.audit()["D003"]
        self.assertEqual(row["inflation_cents"], "0")
        self.assertEqual(row["paid_cents"], "9000")

    def test_equal_amounts_do_not_deduplicate_money(self):
        self.append("payments","D002,2,voucher,1,50.00")
        self.assertEqual(self.audit()["D002"]["paid_cents"], "10000")

    def test_missing_and_canceled(self):
        self.append("orders", "D009,delivered,2018-01-12 00:00:00")
        result = self.audit()
        for key, expected in {"D006":"OUT_OF_SCOPE","D007":"MISSING_PAYMENT",
                              "D008":"MISSING_ITEMS","D009":"MISSING_BOTH"}.items():
            self.assertEqual(result[key]["reason"], expected)
            self.assertEqual(result[key]["gap_cents"], "")
            self.assertEqual(result[key]["in_scope"], "0")

    def test_duplicate_keys_stop(self):
        self.append("payments", "D001,1,credit_card,3,90.00")
        with self.assertRaisesRegex(ValueError, "UNIQUE"):
            self.audit()

    def test_orphan_stops(self):
        self.append("items", "UNKNOWN,1,1.20,0")
        with self.assertRaisesRegex(ValueError, "FOREIGN KEY"):
            self.audit()

    def test_exact_cent(self):
        self.assertEqual(cents("0.29"), 29)
        with self.assertRaises(ValueError):
            cents("5.004")
        self.append("payments","D002,2,voucher,1,0.01")
        self.assertEqual(self.audit()["D002"]["gap_cents"], "1")

    def test_repeat_run(self):
        report = build(self.source, self.out, "demo")
        first = (self.out/"audit.csv").read_bytes()
        self.assertEqual(report,build(self.source, self.out, "demo"))
        self.assertEqual(first,(self.out/"audit.csv").read_bytes())

    def test_missing_column(self):
        (self.source/SOURCES["payments"][0]).write_text("order_id,amount\n", encoding="utf-8")
        with self.assertRaisesRegex(ValueError, "missing columns"):
            self.audit()


if __name__ == "__main__":
    unittest.main()
