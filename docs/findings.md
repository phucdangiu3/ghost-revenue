# Ghost Revenue | Olist payment reconciliation

**Joining line items directly to payments inflated the simulated payment total by BRL 4,353,698.67 (28.23%).** Just 442 orders with five or more item lines accounted for 33.29% of the excess. This is the effect of a query constructed for this project. It does not establish an accounting error or a financial loss at Olist.

**Verification status** — The saved pandas notebook passed its internal checks. The item-count groups reconcile to the overall totals. All six aggregate comparisons in notebook section 7.11 matched SQLite. The SQL pipeline also passed all seven controls. After cleaning, pandas matched SQLite on 13 fields across all 99,441 orders, 10 aggregate metrics and five monthly measures for all 22 months with eligible orders.

## 1. Which orders entered the comparison?

The source contains 99,441 orders placed between 4 September 2016 and 17 October 2018. Of these, 96,478 have status `delivered`. One delivered order has item data but no recorded payment. The same **96,477 orders** with both items and payments enter each comparison.

| Scope decision                                     |     Orders |
| -------------------------------------------------- | ---------: |
| Included                                           |     96,477 |
| Excluded because status was not delivered          |      2,963 |
| Delivered with missing payment                     |          1 |
| Delivered with missing items or both sides missing |          0 |
| **Total source orders**                            | **99,441** |

Across the full source, 2,961 order IDs occur more than once in the payment table. The combination of order ID and payment sequence is unique. Multiple payments on one order are valid inputs to the analysis.

## 2. How did the join change the total?

For an order with _m_ item lines and _n_ payments, joining on order ID creates _m × n_ rows. Each payment appears _m_ times. The extra amount equals _(m − 1) × recorded payments_ for that order. The notebook tested this formula against a direct join and a separate sum of eligible payment rows.

| Measure                             |                  Result |
| ----------------------------------- | ----------------------: |
| Recorded payments                   |       BRL 15,422,461.77 |
| Payments after a direct detail join |       BRL 19,776,160.44 |
| Excess over recorded payments       |        BRL 4,353,698.67 |
| Excess / recorded payments          |                  28.23% |
| Orders affected                     | 9,634 of 96,477 (9.99%) |

| Item lines per order |     Orders |     Excess (BRL) | Share of excess |
| -------------------- | ---------: | ---------------: | --------------: |
| 1                    |     86,843 |             0.00 |           0.00% |
| 2                    |      7,392 |     1,559,403.89 |          35.82% |
| 3                    |      1,305 |       763,347.86 |          17.53% |
| 4                    |        495 |       581,815.38 |          13.36% |
| 5 or more            |        442 |     1,449,131.54 |          33.29% |
| **Total**            | **96,477** | **4,353,698.67** |     **100.00%** |

Two-line orders contributed the largest total excess. Orders with five or more lines represented only 0.46% of eligible orders but contributed almost as much excess as the entire two-line group. Include both groups in regression tests.

**Control for the data team.** Aggregate items and payments separately by order ID before joining them to orders. Check the final row count against the order count and reconcile the payment total to an independent sum. Using `SUM(DISTINCT payment_value)` can drop valid payments of equal value.

## 3. Do recorded payments agree with item prices plus freight?

A separate calculation compares each order's recorded payments with item prices plus freight. These expected charges totaled BRL 15,419,630.29 across the eligible orders. The project counts every nonzero difference, including one centavo.

| Measure                                   |        Result |
| ----------------------------------------- | ------------: |
| Eligible orders with a nonzero difference |   569 (0.59%) |
| Net difference, recorded minus expected   | +BRL 2,831.48 |
| Sum of absolute differences               |  BRL 3,233.00 |

Positive and negative differences partially offset each other. From the two totals, the positive differences sum to BRL 3,032.24 and the magnitude of negative differences is BRL 200.76. These are derived amounts, not counts of orders.

**Follow-up for finance.** Review the largest absolute differences and the delivered order missing a payment. Request settlement, adjustment and refund records before assigning a cause. The join effect and the payment gaps answer different questions and should never be added together.

## 4. What changed during cleaning?

Only the geolocation table lost rows. The raw CSV files were left intact. All three core files matched the input hashes recorded by the SQLite pipeline.

| Area        | Observed result                                                                                                                                      | Reporting decision                                                                                                                |
| ----------- | ---------------------------------------------------------------------------------------------------------------------------------------------------- | --------------------------------------------------------------------------------------------------------------------------------- |
| Geolocation | Removing 261,831 identical records left 738,332 rows. Of 19,015 postal prefixes, 8,556 still had more than one distinct city label.                  | Join the one-row-per-prefix lookup to avoid multiplying orders. Investigate spelling differences before interpreting city counts. |
| Products    | All 32,951 products were retained. Of these, 32,328 had translations, 610 lacked a category, and 13 belonged to two categories without translations. | Preserve the original labels, flag missing categories separately and use a display label for reporting.                           |
| Delivery    | Of 2,965 orders without a customer delivery timestamp, only eight were marked delivered. No recorded delivery preceded its purchase.                 | Flag the eight cases for review. Exclude missing durations from delivery-time calculations.                                       |
| Reviews     | 11,566 of 99,224 reviews contained a nonblank title and 40,950 contained a nonblank message after trimming.                                          | Flag content availability separately from review score.                                                                           |
| Payments    | 2,961 order IDs had multiple payment entries. No payment sequence key was duplicated within an order.                                                | Retain all payment records and aggregate by order ID before joining.                                                              |

## 5. How was the cleaned result checked?

| Level          | Comparison with SQLite                                                                           | Outcome                                      |
| -------------- | ------------------------------------------------------------------------------------------------ | -------------------------------------------- |
| Order          | Status, purchase date, scope, line and payment counts, values and differences                    | 13 of 13 fields agreed across 99,441 orders  |
| Aggregate      | Three counts, six amounts and the overstatement percentage                                       | 10 of 10 agreed                              |
| Purchase month | Eligible orders, recorded payments, simulated join total, excess and sum of absolute differences | All five measures agreed for 22 of 22 months |

These checks establish consistency across implementations. They cannot verify individual settlements without external records. The next manual check is to trace one multi-item order to its original item and payment rows.

Source — Olist and collaborators, [Brazilian E-Commerce Public Dataset by Olist](https://www.kaggle.com/datasets/olistbr/brazilian-ecommerce), [CC BY-NC-SA 4.0](https://creativecommons.org/licenses/by-nc-sa/4.0/). The analysis filters orders by status and evidence, aggregates item and payment rows, and reports derived metrics in BRL. Money is calculated in integer centavos.

### Validation checklist

- [x] Compare the nine table dimensions with reference dimensions.
- [x] Check the eligible population and the direct join against the per-order formula.
- [x] Reconcile counts, recorded payments and excess across the five item-count groups.
- [x] Match all six pandas and SQLite aggregates in section 7.11. The comparison used the eligible order count, recorded payments, simulated join total, overstatement, net difference and absolute difference.
- [ ] Save the input hashes from `outputs/olist/summary.json` with the source version and download date. Record the commit used.
- [x] Reconcile all orders, aggregate metrics and monthly totals in notebook section 8.8.
- [ ] Manually trace one multi-item order to its item and payment rows before publishing the dashboard.
