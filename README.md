# Ghost Revenue | E-commerce payment reconciliation

**Can the same five orders show BRL 460 and BRL 580 in two reports?** Yes. In the included synthetic example, one direct join repeats BRL 120 in payments. Meanwhile, two genuine order-level differences cancel in the aggregate.

This small SQL investigation separates **reporting overstatement caused by a join** from differences between item charges plus freight and recorded payments. All results below are for the **eight fictional demo orders**. Real Olist results and a Power BI report remain separate portfolio tasks.

[Hướng dẫn thực hành bằng tiếng Việt](docs/START_HERE_VI.md) · [Metric definitions](docs/metrics.md) · [Power BI](powerbi/README.md) · [Investigation notebook](docs/findings.md)

## How the issue occurs

Order D001 contains two items and two payments. An item-to-payment join creates four rows. The table below shows the repeated values.

| Item | Payment sequence | Payment (BRL) |
| --- | --- | ---: |
| 1 | 1 | 90 |
| 1 | 2 | 30 |
| 2 | 1 | 90 |
| 2 | 2 | 30 |

Adding the last column yields BRL 240. The payment ledger contains BRL 120. The fix is to aggregate each source independently to one row per order before joining.

```mermaid
flowchart TD
    A[Items] --> B[Sum price and freight by order]
    C[Payments] --> D[Sum payments by order]
    A --> E[Direct join for comparison only]
    C --> E
    B --> F[Order audit]
    D --> F
    E --> F
    G[All orders] --> F
    F --> H[Matched and mismatched orders]
    F --> I[Missing evidence and excluded statuses]
    H --> J[KPIs and monthly checks]
```

## Reproduce in under a minute

From the repository root, use Python 3.12 with its standard library. No package installation, cloud account or credentials are needed for the demo.

```bash
python -m unittest discover -s tests -v
python run.py --source demo
```

| Demo metric | Result |
| --- | ---: |
| Parent orders / eligible / excluded | 8 / 5 / 3 |
| Recorded payments / direct join | BRL 460 / BRL 580 |
| Overstatement / percent of recorded | BRL 120 / 26.09% |
| Affected orders / orders with a payment gap | 1 / 2 |
| Net gap / sum of absolute gaps | BRL 0 / BRL 10 |

D004 is BRL 5 below its expected charge and D005 is BRL 5 above it. A zero net gap can hide both. D006 is canceled. D007 and D008 lack evidence.

## Run with Olist

Download the [Brazilian E-Commerce Public Dataset by Olist](https://www.kaggle.com/datasets/olistbr/brazilian-ecommerce) from Kaggle. Extract these three files directly into `data/raw/` and preserve their names.

- `olist_orders_dataset.csv`
- `olist_order_items_dataset.csv`
- `olist_order_payments_dataset.csv`

```bash
python run.py --source olist
```

Each mode writes to its own local folder, `outputs/demo/` or `outputs/olist/`. The database is rebuilt from scratch on every run. Review the terminal for success before opening results. Close applications locking output files on Windows.

| Output | Purpose |
| --- | --- |
| `summary.json` | Source label, date range, row counts, input hashes, checks and totals |
| `ghost.sqlite` | Three input tables, order-level audit table and supporting views |
| `audit.csv` | One row per parent order, for Power BI |
| `kpis.csv` | Population and control totals |
| `monthly.csv` | Independent comparison point for monthly report visuals |

Money is stored in integer centavos. Divide by 100 for BRL. The SQL percentage already uses a 0–100 scale. Open [investigation queries](sql/investigate.sql) against the generated SQLite file.

## Scope and reproducibility

Only delivered orders with both line items and payments enter the headline comparison. Missing data stays visible. The model uses the order purchase date, not a settlement date. The alternative direct join is deliberately constructed for this analysis. There is no evidence here that Olist published such a report. These data do not establish recognized revenue, net payouts, refunds, fraud or financial losses.

The loader enforces keys, parent relationships, supported dates and exact cents. Seven checks verify the population size, row uniqueness via the unique order index and counts, independent payment and item totals, join arithmetic, excluded rows and monthly totals. Tests include retries and equal-valued payments.

**Attribution.** Olist and collaborators, *Brazilian E-Commerce Public Dataset by Olist*, [Kaggle](https://www.kaggle.com/datasets/olistbr/brazilian-ecommerce), [CC BY-NC-SA 4.0](https://creativecommons.org/licenses/by-nc-sa/4.0/). The source dataset is not bundled. The demo is independently authored. Share source attribution and describe transformations when adding results.
