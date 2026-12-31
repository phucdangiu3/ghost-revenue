# Ghost Revenue | Olist payment reconciliation

**Joining line items directly to payments inflated the simulated payment total by BRL 4,353,698.67 (28.23%).** Just 442 orders with five or more item lines accounted for 33.29% of the excess. This is the effect of a query constructed for this project. It does not establish an accounting error or a financial loss at Olist.

**Verification.** PostgreSQL and an independent SQLite calculation agreed on 16 fields across 99,441 orders, 10 KPIs, 22 monthly summaries and five item groups. The [quality checks](../scripts/check_quality.py) rebuild the reference from the original orders, items and payments CSVs. The [business queries](../sql/postgresql/07_business_analysis.sql) use the same eligibility rules.

## 1. Which orders entered the comparison?

The source contains 99,441 orders placed between 4 September 2016 and 17 October 2018. Of these, 96,478 have status `delivered`. One delivered order has item data but no recorded payment. The same **96,477 orders** with both items and payments enter each comparison.

| Scope decision | Orders |
| --- | ---: |
| Included | 96,477 |
| Excluded because status was not delivered | 2,963 |
| Delivered with missing payment | 1 |
| Delivered with missing items or both sides missing | 0 |
| **Total source orders** | **99,441** |

Across the full source, 2,961 order IDs occur more than once in the payment table. The combination of order ID and payment sequence is unique. Multiple payments on one order are valid inputs to the analysis.

## 2. How did the join change the total?

For an order with *m* item lines and *n* payments, joining on order ID creates *m × n* rows. Each payment appears *m* times. The extra amount equals *(m − 1) × recorded payments* for that order. The notebook tested this formula against a direct join and a separate sum of eligible payment rows.

| Measure | Result |
| --- | ---: |
| Recorded payments | BRL 15,422,461.77 |
| Payments after a direct detail join | BRL 19,776,160.44 |
| Excess over recorded payments | BRL 4,353,698.67 |
| Excess / recorded payments | 28.23% |
| Orders affected | 9,634 of 96,477 (9.99%) |

| Item lines per order | Orders | Excess (BRL) | Share of excess |
| --- | ---: | ---: | ---: |
| 1 | 86,843 | 0.00 | 0.00% |
| 2 | 7,392 | 1,559,403.89 | 35.82% |
| 3 | 1,305 | 763,347.86 | 17.53% |
| 4 | 495 | 581,815.38 | 13.36% |
| 5 or more | 442 | 1,449,131.54 | 33.29% |
| **Total** | **96,477** | **4,353,698.67** | **100.00%** |

Two-line orders contributed the largest total excess. Orders with five or more lines represented only 0.46% of eligible orders but contributed almost as much excess as the entire two-line group. Include both groups in regression tests.

### Which orders deserve regression tests?

Query 3 separates the effect of item lines from the effect of payment entries.

| Item lines | Payment entries | Orders | Simulated excess (BRL) |
|---|---|---:|---:|
| 1 | 1 | 84,242 | 0.00 |
| 1 | 2 or more | 2,601 | 0.00 |
| 2 or more | 1 | 9,360 | 4,253,850.50 |
| 2 or more | 2 or more | 274 | 99,848.17 |

One payment can be counted many times when an order has several item lines. Even a large number of payments creates no overstatement of the payment total if there is only one item line.

**Control for the data team.** Aggregate items and payments separately by order ID before joining them to orders. Check the final row count against the order count and reconcile the payment total to an independent sum. Using `SUM(DISTINCT payment_value)` can drop valid payments of equal value.

## 3. Do recorded payments agree with item prices plus freight?

A separate calculation compares each order's recorded payments with item prices plus freight. The project counts every nonzero difference, including one centavo.

| Measure | Result |
| --- | ---: |
| Eligible orders with a nonzero difference | 569 (0.59%) |
| Net difference, recorded minus expected | +BRL 2,831.48 |
| Sum of absolute differences | BRL 3,233.00 |

Positive and negative differences partially offset each other. From the two totals, the positive differences sum to BRL 3,032.24 and the magnitude of negative differences is BRL 200.76. These are derived amounts, not counts of orders.

**Follow-up for finance.** Review the largest absolute differences and the delivered order missing a payment. Request settlement, adjustment and refund records before assigning a cause. The join effect and the payment gaps answer different questions and should never be added together.

### How much would an inflation-only review miss?

Query 7 separates the two flags. Of 569 orders with a gap, 337 also have join inflation. The remaining 232 account for BRL 2,600.78 of the BRL 3,233.00 in absolute differences (80.44%). Sort the full set of 569 by absolute gap before reviewing individual orders.

## 4. Where is the simulated overstatement concentrated?

| Slice | Result | Interpretation |
|---|---|---|
| Purchase month (Q04) | November 2017 had the largest excess at BRL 395,154.64 | The overstatement for that month was 34.26% of recorded payments. |
| Customer state (Q05) | São Paulo accounted for 37.53% of the total excess | Its own rate was 28.31%, close to 28.23% overall. A large contribution alone does not imply a regional problem. |
| Ranked orders (Q06) | 3,510 of 9,634 affected orders accounted for at least 80% of the excess | If review capacity is limited, sort by excess and investigate the largest values first. |

## 5. Data quality and reproducibility

- All nine tables matched their reference dimensions. The tested keys of the three core tables had no blanks or duplicates. Every item and payment mapped to an existing order.
- Geolocation contained 261,831 repeated rows beyond first occurrences. A postal prefix can also have several distinct coordinates. Define a single representative location per prefix before using it in an order-level report.
- Of the product rows, 610 lacked a category and 13 had a category with no matching translation. Preserve these rows when adding category labels.

Source — Olist and collaborators, [Brazilian E-Commerce Public Dataset by Olist](https://www.kaggle.com/datasets/olistbr/brazilian-ecommerce), [CC BY-NC-SA 4.0](https://creativecommons.org/licenses/by-nc-sa/4.0/). The analysis filters orders by status and evidence, aggregates item and payment rows, and reports derived metrics in BRL. Money is calculated in integer centavos.

### Validation checklist

- [x] Compare the nine table dimensions with reference dimensions.
- [x] Check the eligible population and the direct join against the per-order formula.
- [x] Reconcile counts, recorded payments and excess across the five item-count groups.
- [ ] Run `python run.py --source olist` from the repository root, then rerun the last code cell of notebook section 7.11. Confirm all six comparisons match.
- [ ] Save the input hashes from `outputs/olist/summary.json` with the source version and download date. Record the commit used.
- [ ] Check one month and one multi-item order against the source records before publishing the dashboard.
