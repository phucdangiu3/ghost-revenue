# Ghost Revenue · Power BI report

[![Overview of recorded payments and simulated join inflation](../docs/overview.png)](../docs/overview.png)

*This static preview illustrates the dashboard with the Olist results. It was rendered separately from Power BI Desktop.*

## Review the three pages

| Page | What to try | Expected result with filters cleared |
|---|---|---|
| Executive Overview | Compare the monthly lines and inspect the item groups. | 96,477 eligible orders, BRL 15,422,461.77 recorded and 28.23% simulated overstatement |
| Root Cause Analysis | Compare the item and payment counts. Right-click an order ID in the differences table and choose **Drill through → Order Investigation**. | 569 payment gaps, BRL 2,831.48 net and BRL 3,233.00 absolute |
| Order Investigation | Clear the order selection and drillthrough filters to see the example from SQL query 10. | Two items and two payments produce four joined rows. The recorded BRL 1,770.72 exactly matches the expected charge. |

## Connect the report

1. Clone or download the entire repository. Complete the [local PostgreSQL setup](../README.md#reproduce-the-olist-results) and run the pipeline.
2. Keep the [report](GhostRevenue.Report/) and [semantic model](GhostRevenue.SemanticModel/) folders alongside [GhostRevenue.pbip](GhostRevenue.pbip). Open the project in Power BI Desktop.
3. Choose **Home → Refresh**. Use Database authentication for PostgreSQL on <code>127.0.0.1:5432</code>, database <code>ghost_revenue</code>, with the local login <code>ghost_owner</code>. If your server or port differs, change the connection in Power Query.
4. Check the unfiltered totals above. Refresh the report after each successful pipeline run.

The model imports <code>mart.order_reconciliation</code> as <code>audit</code>. The project already includes its measures. [measures.dax](measures.dax) is a reference for the 12 core calculations. The [semantic model](GhostRevenue.SemanticModel/model.bim) also contains the measures for ranking and order details.

## How to read the numbers

- **Recorded BRL** sums each eligible payment once.
- **Naive BRL** simulates the result of directly joining item and payment rows.
- **Inflation %** divides the excess by the recorded total in the current filter context.
- **Absolute Gap BRL** sums the absolute difference on each order before aggregation. Opposite signs cannot cancel.

Keep excluded orders in the model so the exclusion count remains available. Avoid a report-wide filter on <code>in_scope</code>. Keep credentials and local caches out of Git.
