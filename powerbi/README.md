# Power BI report build

1. In Power BI Desktop, choose Get Data → Text/CSV. Start with `outputs/demo/audit.csv`. Use UTF-8 and comma. Choose Transform Data, name the table `audit`, and verify types. Set order_id, order_status and reason to Text. Set purchase_date to Date, all counts, flags and cents to Whole Number. Keep blanks.
2. Create each measure separately from [measures.dax](measures.dax) in the given order. Use two decimal places for BRL and percentage formatting for the two ratios. If your locale uses semicolons as DAX separators, adapt argument separators. Never format raw cents as reais.
3. Create a date hierarchy using purchase_date or an explicit calendar. Keep dates in chronological order and label every trend by purchase month. Do not relate kpis.csv or monthly.csv to audit. They are independent checks.
4. Build the three pages below. Use teal for recorded payments and orange for the incorrect comparison. Add visible text labels. A single row on the detail page should be possible to explain by hand.
5. Switch the CSV path in Power Query's Source step to `outputs/olist/audit.csv`. Refresh and change the report label from synthetic to Olist only after checks. Save PBIX locally. Export anonymized report screenshots for GitHub. Raw data, imported PBIX and local paths stay private.

| Page | Visuals and interaction |
| --- | --- |
| Overview | Four cards for eligible orders, recorded BRL, naive BRL, inflation %. Show inflation BRL in a callout, plus two monthly lines. Add a purchase-date slicer. |
| Causes | Matrix by n_items and n_payments, values Affected Orders and Inflation BRL. Add reason counts including exclusions, net vs absolute gaps and a table with order_id. Do not set a page-wide in_scope filter. |
| Order detail | Place order_id in Drillthrough filters, add a back button. Show counts, goods, freight, recorded, expected, naive, signed gap and reason. Display missing amounts as blank. For raw rows use the SQLite queries. |

## Acceptance checks on the demo

- Unfiltered: 5 eligible, 3 excluded, BRL 460 recorded, BRL 580 naive, 26.09% inflation, 40% mismatch rate.
- Jan 2018: 3 eligible, BRL 260 recorded, BRL 380 naive. Feb 2018: 2 eligible, BRL 200 recorded, BRL 200 naive, absolute gap BRL 10.
- Right-click D001 in the order table and drill through. Confirm 2 items, 2 payments, 4 combinations and BRL 120 of join inflation, with a matched payment.
- Inspect D007. It must be excluded and its payment blank. Use raw detail fields on this page so an excluded order stays visible.
- Verify amounts to the cent against kpis.csv and monthly.csv after loading Olist. Use SQL for any mismatch.

[Microsoft CSV connector](https://learn.microsoft.com/en-us/power-query/connectors/text-csv) · [Power BI drillthrough](https://learn.microsoft.com/en-us/power-bi/create-reports/desktop-drillthrough)
