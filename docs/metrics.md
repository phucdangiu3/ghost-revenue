# Metric contract

## Source grain

| Table | One row | Key | Fields used |
| --- | --- | --- | --- |
| orders | One order | order_id | order_status, order_purchase_timestamp |
| items | One item line | order_id, order_item_id | price, freight_value |
| payments | One payment entry | order_id, payment_sequential | payment_type, payment_installments, payment_value |

The loader uses only these columns, in any order. All listed fields are required. Invalid keys, blank required values, malformed timestamps, negative amounts and orphan records stop the build with a file name and row number. Inspect the original source and resolve the issue explicitly. Do not drop records silently.

## Order-level fields

All IDs are text. The purchase date is the calendar date in the source timestamp. The base table keeps all orders. Filters on child tables must never silently remove parents. The dataset does not provide a complete refund or settlement ledger.

| Output | Definition |
| --- | --- |
| n_items, n_payments | Number of source rows per order, zero for a missing side |
| goods_cents, freight_cents | Sum of item prices, sum of freight across lines |
| expected_cents | Goods + freight, in centavos |
| paid_cents | Sum of payment_value. Do not multiply by installments or deduplicate equal amounts. |
| joined_rows, naive_cents | Row count and sum of payment values after a direct item-payment join |
| in_scope | 1 for delivered orders with at least one record on both sides, else 0 |
| inflation_cents | Naive minus recorded. Equals (n_items - 1) × paid_cents within scope. |
| gap_cents | Recorded minus expected. A positive difference is above expected. |
| abs_gap_cents | Absolute value of the order-level gap before summing |
| reason | Priority: outside delivered status, missing both, missing items, missing payment, above, below, matched |

For excluded orders, derived differences are null. Amounts from available sides remain visible for investigation. No tolerance is used, so one cent counts as a difference. A reason is a review label, not a verified cause. A matched order can still cause an inflated report.

## Aggregate checks

- Inflation rate = sum of inflation / sum of recorded payments in scope. Return blank for a zero denominator.
- Mismatch rate = number of eligible orders with a nonzero gap / eligible orders.
- Net gap = sum of signed gaps. Absolute gap = sum of per-order absolute gaps.
- Use exact integer totals, compare the same orders and date filters, and independently sum eligible payment rows using EXISTS on items.
- To examine canceled orders with recorded payments, query the full audit and label them for investigation. A recorded payment does not prove that a refund is owed or missing.
