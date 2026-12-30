-- Ghost Revenue | Step 15 | PostgreSQL business analysis
-- Run the full file with psql -X -v ON_ERROR_STOP=1 after 06_revenue_mart.sql.
-- Each numbered SELECT also works independently in pgAdmin.
-- Scope: delivered orders with at least one item and one payment entry.
-- Excess = simulated direct-join total minus recorded payments.
-- Gap = recorded payments minus items and freight. Investigate gaps separately.
-- All amounts are BRL. Arithmetic uses centavos until final display.
-- The simulation does not establish an actual loss, overcharge or accounting error.

BEGIN ISOLATION LEVEL REPEATABLE READ READ ONLY;
SET LOCAL search_path = pg_catalog;
SET LOCAL lock_timeout = '10s';
SET LOCAL statement_timeout = '180s';

-- 00 | Check the published mart before using it for business conclusions.
-- Snapshot references come from the Olist SQLite run and the pandas EDA.
DO $validate$
BEGIN
    IF current_database() <> 'ghost_revenue' THEN
        RAISE EXCEPTION 'Connect to ghost_revenue before running this file.';
    END IF;
    IF (SELECT count(*) FROM information_schema.views
        WHERE table_schema = 'mart' AND table_name IN
        ('order_reconciliation','revenue_kpis','revenue_monthly','fanout_by_item_count')) <> 4 THEN
        RAISE EXCEPTION 'Expected four accessible mart views. Check 06_revenue_mart.sql and your role.';
    END IF;

    IF NOT EXISTS (
        SELECT 1 FROM mart.order_reconciliation
        HAVING count(*) = 99441 AND count(DISTINCT order_id) = 99441
           AND count(*) FILTER (WHERE in_scope = 1) = 96477
           AND count(*) FILTER (WHERE in_scope = 0) = 2964
           AND count(*) FILTER (WHERE in_scope = 1 AND
               (inflation_cents IS DISTINCT FROM (n_items - 1) * paid_cents
                OR gap_cents IS DISTINCT FROM paid_cents - expected_cents)) = 0
    ) THEN
        RAISE EXCEPTION 'Unexpected order count, grain, scope or amounts. Review the order mart.';
    END IF;

    IF NOT EXISTS (
        SELECT 1 FROM mart.revenue_kpis
        HAVING count(*) = 1 AND max(eligible_orders) = 96477
           AND max(inflated_orders) = 9634 AND max(mismatch_orders) = 569
           AND max(expected_cents) = 1541963029 AND max(paid_cents) = 1542246177
           AND max(naive_cents) = 1977616044 AND max(inflation_cents) = 435369867
           AND max(inflation_pct) = 28.23 AND max(net_gap_cents) = 283148
           AND max(abs_gap_cents) = 323300
    ) THEN
        RAISE EXCEPTION 'One or more KPIs differ from the fixed Olist baseline.';
    END IF;

    IF NOT EXISTS (
        SELECT 1 FROM mart.revenue_monthly
        HAVING count(*) = 22 AND count(DISTINCT purchase_month) = 22
           AND sum(eligible_orders) = 96477 AND sum(inflated_orders) = 9634
           AND sum(mismatch_orders) = 569 AND sum(paid_cents) = 1542246177
           AND sum(expected_cents) = 1541963029 AND sum(naive_cents) = 1977616044
           AND sum(inflation_cents) = 435369867 AND sum(net_gap_cents) = 283148
           AND sum(abs_gap_cents) = 323300
    ) THEN
        RAISE EXCEPTION 'Monthly sums or month coverage differ from the Olist baseline.';
    END IF;

    IF (SELECT count(*) FROM mart.fanout_by_item_count) <> 5 OR EXISTS (
        SELECT * FROM (VALUES
            ('1', 86843, 1303135690,         0),
            ('2',  7392,  155940389, 155940389),
            ('3',  1305,   38167393,  76334786),
            ('4',   495,   19393846,  58181538),
            ('5+',  442,   25608859, 144913154)
        ) AS ref(item_group, eligible_orders, paid_cents, inflation_cents)
        EXCEPT
        SELECT item_group, eligible_orders, paid_cents, inflation_cents
        FROM mart.fanout_by_item_count
    ) THEN
        RAISE EXCEPTION 'Item groups differ from the five pandas EDA groups.';
    END IF;
END;
$validate$;
SELECT 'STEP 14 PASS | 4 views | 99441 orders | 10 KPIs | 22 months | 5 groups' AS validation;

-- Q01 | What is the impact on the report? Keep the same denominator on both sides.
SELECT 'Q01 | Recorded payments vs simulated direct join' AS section;
SELECT eligible_orders, inflated_orders,
       round(100.0 * inflated_orders / nullif(eligible_orders, 0), 2) AS affected_pct,
       round(paid_cents / 100.0, 2) AS paid_brl,
       round(naive_cents / 100.0, 2) AS naive_brl,
       round(inflation_cents / 100.0, 2) AS excess_brl, inflation_pct
FROM mart.revenue_kpis;

-- Q02 | Which baskets matter most? Compare order share with excess share.
-- Item lines can contain repeated product IDs. This is a line count.
SELECT 'Q02 | Contribution by item lines' AS section;
SELECT item_group, eligible_orders AS orders,
       round(100.0 * eligible_orders / nullif(sum(eligible_orders) OVER (), 0), 2) AS orders_pct,
       round(inflation_cents / 100.0, 2) AS excess_brl,
       share_of_inflation_pct AS excess_pct,
       round(inflation_cents / nullif(100.0 * eligible_orders, 0), 2) AS excess_per_order_brl
FROM mart.fanout_by_item_count
ORDER BY inflation_cents DESC, item_group;

-- Q03 | Does splitting payment alone inflate SUM(payment_value)?
-- Each payment is repeated once per item line. Count payment entries, not installments.
SELECT 'Q03 | Item lines versus payment entries' AS section;
SELECT CASE WHEN n_items = 1 THEN '1' ELSE '2+' END AS item_lines,
       CASE WHEN n_payments = 1 THEN '1' ELSE '2+' END AS payments,
       count(*) AS orders, count(*) FILTER (WHERE inflation_cents > 0) AS inflated,
       round(sum(inflation_cents) / 100.0, 2) AS excess_brl,
       round(100.0 * sum(inflation_cents) / nullif(sum(paid_cents), 0), 2) AS inflation_pct
FROM mart.order_reconciliation
WHERE in_scope = 1
GROUP BY 1, 2 ORDER BY 1, 2;

-- Q04 | When did absolute exposure peak? Rates can jump in small months.
-- Skip the change for missing calendar months. The dataset may have partial months.
SELECT 'Q04 | Five purchase months with the largest excess' AS section;
WITH trend AS (
    SELECT purchase_month, eligible_orders, inflation_cents, inflation_pct,
           lag(purchase_month) OVER (ORDER BY purchase_month) AS prev_month,
           lag(inflation_pct) OVER (ORDER BY purchase_month) AS prev_pct
    FROM mart.revenue_monthly
)
SELECT purchase_month, eligible_orders AS orders,
       round(inflation_cents / 100.0, 2) AS excess_brl, inflation_pct,
       CASE WHEN prev_month + INTERVAL '1 month' = purchase_month
            THEN round(inflation_pct - prev_pct, 2) END AS change_pp
FROM trend
ORDER BY inflation_cents DESC, purchase_month LIMIT 5;

-- Q05 | Where is the most money exposed to a bad query? Rank by BRL, not by rate.
-- Customer location is descriptive. It does not establish a regional cause.
SELECT 'Q05 | Five customer states with the largest excess' AS section;
WITH states AS (
    SELECT coalesce(customer_state, 'Unknown') AS state_code, count(*) AS orders,
           sum(paid_cents) AS paid, sum(inflation_cents) AS excess
    FROM mart.order_reconciliation WHERE in_scope = 1
    GROUP BY 1
)
SELECT state_code, orders, round(excess / 100.0, 2) AS excess_brl,
       round(100.0 * excess / nullif(sum(excess) OVER (), 0), 2) AS share_of_excess_pct,
       round(100.0 * excess / nullif(paid, 0), 2) AS inflation_pct
FROM states ORDER BY excess DESC, state_code LIMIT 5;

-- Q06 | How concentrated is the excess? Include the order that crosses 80%.
-- This threshold is an analytical choice for prioritizing a sample review.
SELECT 'Q06 | Smallest number of affected orders explaining at least 80% of excess' AS section;
WITH ranked AS (
    SELECT row_number() OVER (ORDER BY inflation_cents DESC, order_id) AS position_no,
           count(*) OVER () AS affected,
           sum(inflation_cents) OVER (ORDER BY inflation_cents DESC, order_id
               ROWS BETWEEN UNBOUNDED PRECEDING AND CURRENT ROW) AS running_excess,
           sum(inflation_cents) OVER () AS total_excess
    FROM mart.order_reconciliation WHERE in_scope = 1 AND inflation_cents > 0
)
SELECT position_no AS orders_needed, affected,
       round(100.0 * position_no / nullif(affected, 0), 2) AS affected_share_pct,
       round(100.0 * running_excess / nullif(total_excess, 0), 2) AS excess_share_pct
FROM ranked WHERE running_excess * 5 >= total_excess * 4
ORDER BY position_no LIMIT 1;

-- Q07 | Do join inflation and payment differences flag the same orders?
-- These populations may overlap. Never add their order counts together.
SELECT 'Q07 | Independent flags by order' AS section;
SELECT inflation_cents > 0 AS join_inflated, gap_cents <> 0 AS payment_gap,
       count(*) AS orders, round(sum(inflation_cents) / 100.0, 2) AS excess_brl,
       round(sum(abs_gap_cents) / 100.0, 2) AS abs_gap_brl
FROM mart.order_reconciliation WHERE in_scope = 1
GROUP BY 1, 2 ORDER BY 1, 2;

-- Q08 | How much do positive and negative differences offset one another?
-- Compare against settlement, refund and voucher records before classifying a loss.
SELECT 'Q08 | Payment reconciliation, including offsetting differences' AS section;
SELECT count(*) FILTER (WHERE gap_cents <> 0) AS mismatches,
       round(100.0 * count(*) FILTER (WHERE gap_cents <> 0) / nullif(count(*), 0), 2) AS mismatch_pct,
       round(sum(greatest(gap_cents, 0)) / 100.0, 2) AS above_brl,
       round(sum(greatest(-gap_cents, 0)) / 100.0, 2) AS below_magnitude_brl,
       round(sum(gap_cents) / 100.0, 2) AS net_brl,
       round(sum(abs_gap_cents) / 100.0, 2) AS absolute_brl
FROM mart.order_reconciliation WHERE in_scope = 1;

-- Q09 | What is outside the denominator? Show even missing-evidence categories with zero orders.
-- Non-delivered orders take precedence, matching the audit.csv reason contract.
SELECT 'Q09 | Exclusions by reason' AS section;
WITH reasons(reason) AS (
    VALUES ('OUT_OF_SCOPE'), ('MISSING_ITEMS'), ('MISSING_PAYMENT'), ('MISSING_BOTH')
), excluded AS (
    SELECT reason, count(*) AS orders
    FROM mart.order_reconciliation WHERE in_scope = 0 GROUP BY reason
)
SELECT r.reason, coalesce(e.orders, 0) AS orders,
       round(100.0 * coalesce(e.orders, 0) / nullif(sum(e.orders) OVER (), 0), 2) AS excluded_share_pct
FROM reasons r LEFT JOIN excluded e ON e.reason = r.reason
ORDER BY orders DESC, r.reason;

-- Q10 | Reproduce one example directly from payment and item facts.
-- Aggregate payments first for the correct total. The second path intentionally fans out.
-- Prefer a matched order with two item lines and two payments for a clear walkthrough.
SELECT 'Q10 | One traceable example of payment duplication' AS section;
WITH sample AS (
    SELECT order_id, n_items, n_payments, expected_cents, paid_cents, naive_cents
    FROM mart.order_reconciliation
    WHERE in_scope = 1 AND inflation_cents > 0
    ORDER BY CASE WHEN n_items = 2 AND n_payments = 2 AND gap_cents = 0 THEN 0 ELSE 1 END,
             inflation_cents DESC, order_id
    LIMIT 1
), correct AS (
    SELECT p.order_id, sum(p.payment_cents) AS paid
    FROM warehouse.fact_payments p JOIN sample s ON s.order_id = p.order_id
    GROUP BY p.order_id
), simulated AS (
    SELECT i.order_id, count(*) AS joined_rows, sum(p.payment_cents) AS naive
    FROM sample s JOIN warehouse.fact_order_items i ON i.order_id = s.order_id
    JOIN warehouse.fact_payments p ON p.order_id = i.order_id
    GROUP BY i.order_id
)
SELECT s.order_id, s.n_items, s.n_payments, j.joined_rows,
       round(c.paid / 100.0, 2) AS paid_brl, round(j.naive / 100.0, 2) AS naive_brl,
       round((j.naive - c.paid) / 100.0, 2) AS excess_brl,
       (c.paid = s.paid_cents AND j.naive = s.naive_cents
        AND j.joined_rows = s.n_items * s.n_payments) AS verified
FROM sample s JOIN correct c ON c.order_id = s.order_id
JOIN simulated j ON j.order_id = s.order_id;

COMMIT;
SELECT 'STEP 15 COMPLETE | Q01-Q10 | READ ONLY' AS result;
