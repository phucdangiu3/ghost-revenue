# Ghost Revenue · Olist payment reconciliation

**How can the same 96,477 orders produce two payment totals that differ by BRL 4.35 million?**

I joined each item line to every payment on the same order. This repeated payments on **9,634 orders** and inflated the sum by **28.23%**. Aggregating each table by order first brought the total back to the payment register.

The direct join is a reporting error simulated for this study. The results do not establish that Olist overcharged customers, misstated revenue or lost money.

[Power BI report](powerbi/) · [10 SQL questions](sql/postgresql/07_business_analysis.sql) · [Detailed findings](docs/findings.md) · [Metric definitions](docs/metrics.md) · [Automated checks](https://github.com/phucdangiu3/ghost-revenue/actions/workflows/test.yml)

[![Executive overview comparing payments over 22 months, the five states with the largest simulated excess and the contribution by item count](docs/overview.png)](powerbi/)

*Static illustration of the overview using the Olist results. The [Power BI project](powerbi/GhostRevenue.pbip) includes three pages with filters and order-level drillthrough.*

## What the analysis found

I kept all **99,441 orders** in the audit. The comparison includes delivered orders with both items and payments. That excludes 2,963 orders with other statuses and one delivered order missing a payment record.

| Measure | Result | Interpretation |
|---|---:|---|
| Recorded payments | BRL 15,422,461.77 | Sum each payment entry once |
| Simulated direct join | BRL 19,776,160.44 | Sum each payment once per item line |
| Overstatement | BRL 4,353,698.67 | 28.23% of recorded payments |
| Orders with a payment gap | 569 | 0.59% of eligible orders had a difference between recorded payments and item charges plus freight |

### Where would a reviewer start?

- **Test multi-item orders first.** The 442 orders with five or more item lines made up just 0.46% of eligible orders but accounted for 33.29% of the excess. Two-line orders contributed the most overall at 35.82%.
- **Keep split payments intact.** All 2,601 single-line orders with multiple payments produced the correct payment total under the direct join. Deduplicating payments by amount could erase valid transactions.
- **Review payment gaps separately.** Of 569 orders with a gap, 232 had no join inflation. Those 232 accounted for **80.44% of absolute payment differences**. A review limited to inflated orders would miss most of the discrepancy by value.

## One order explains the error

[Query 10](sql/postgresql/07_business_analysis.sql) traces order `28e418b320f6b759b6aea79734f165e5`. Two payments of BRL 970.00 and BRL 800.72 exactly cover the goods and freight. The direct join produces four rows.

| Item line | First payment | Second payment | Sum after joining |
|---|---:|---:|---:|
| 1 | 970.00 | 800.72 | 1,770.72 |
| 2 | 970.00 | 800.72 | 1,770.72 |
| **Total in the simulated report** | | | **3,541.44** |

The correct payment is **BRL 1,770.72**. The order reconciles even though the report doubles its value.

The [PostgreSQL reporting view](sql/postgresql/06_revenue_mart.sql) aggregates items and payments separately before joining to orders. It stores money in integer centavos and keeps excluded orders available for investigation.

## Explore the work

| Question | Evidence |
|---|---|
| Which keys repeat across the nine source tables? | [Exploratory notebook](notebooks/01_Ghost_Revenue_EDA.ipynb) |
| How were missing values, duplicates and data types handled? | [Cleaning and validation notebook](notebooks/02_Ghost_Revenue_Data_Cleaning.ipynb) |
| Which months, states and orders drive the excess? | [Business analysis in SQL](sql/postgresql/07_business_analysis.sql) |
| How do the measures respond to filters? | [Power BI guide](powerbi/README.md) · [DAX measures](powerbi/measures.dax) |
| How were the results checked? | [Automated reconciliation](scripts/check_quality.py) · [Unit tests](tests/test_reconciliation.py) |

<details>
<summary><strong>Data flow and warehouse relationships</strong></summary>

The local Python pipeline loads nine CSVs into PostgreSQL, builds staging views and a dimensional warehouse, then checks the reporting views against a fresh SQLite calculation. Power BI imports one row per order from `mart.order_reconciliation`.

![Pipeline from source files to PostgreSQL, SQLite reconciliation and Power BI](docs/architecture.svg)

![Warehouse schema showing four dimensions, four fact tables and seven foreign keys](docs/warehouse_erd.svg)

</details>

## Reproduce the analysis

### Try the included example

Run these commands from the repository root with Python 3.12. The demo uses only the standard library and eight fictional orders.

```bash
python -m unittest discover -s tests -v
python run.py --source demo
```

Expect 10 passing tests and 7 reconciliation checks. For the five eligible demo orders, the direct join produces BRL 580 against BRL 460 recorded. Two payment gaps cancel to zero while their absolute values sum to BRL 10. GitHub Actions runs these two commands on pushes and pull requests.

### Reproduce the Olist results

Download the [Brazilian E-Commerce Public Dataset by Olist](https://www.kaggle.com/datasets/olistbr/brazilian-ecommerce) and extract all nine CSVs into `data/raw/` with their original names.

**SQLite analysis.** Run `python run.py --source olist`. It reads the orders, items and payments files and creates the audit, KPIs and monthly results in `outputs/olist/`. Run this before opening the notebooks.

<details>
<summary><strong>Full PostgreSQL pipeline and Power BI setup</strong></summary>

1. Use Python 3.12 and local PostgreSQL. Create the login and database once on a fresh instance. In an administrator's interactive <code>psql</code> session, run the following commands individually.

```sql
CREATE ROLE ghost_owner LOGIN;
\password ghost_owner
CREATE DATABASE ghost_revenue OWNER ghost_owner;
```

2. From the project root in Windows PowerShell, prepare the environment. Skip creation if the environment already exists.

```powershell
python -m venv .venv
.\.venv\Scripts\Activate.ps1
python -m pip install "psycopg[binary]>=3.2,<4" python-dotenv
if (!(Test-Path .env)) { Copy-Item .env.example .env }
```

3. Set <code>DB_PASSWORD</code> locally in <code>.env</code> or enter it when prompted. Keep this file private. For the optional pandas notebooks, install the packages in <a href="requirements.txt">requirements.txt</a> into the notebook environment.

4. Run the pipeline and look for <code>STEP 18 PASS</code>.

```powershell
python scripts/run_pipeline.py
```

5. Open <code>powerbi/GhostRevenue.pbip</code> in Power BI Desktop and choose **Home → Refresh**. See the [connection guide](powerbi/README.md).

The full run checks 16 fields across 99,441 orders, 10 KPIs, 22 months and five item groups. The checks target this Olist snapshot. Rerunning on identical inputs leaves existing raw rows unchanged. If an input differs, the loader stops before replacing existing raw records. Earlier committed SQL stages remain in place.

</details>

[Hướng dẫn bằng tiếng Việt](docs/START_HERE_VI.md)

## Data and limits

Olist and collaborators published the [source dataset](https://www.kaggle.com/datasets/olistbr/brazilian-ecommerce) under [CC BY-NC-SA 4.0](https://creativecommons.org/licenses/by-nc-sa/4.0/). This project filters, joins and aggregates the records and presents derived results in Brazilian reais. The source CSVs stay outside Git.

Monthly figures follow the purchase date. Establishing the cause of a payment gap would require settlement, refund and adjustment records.
