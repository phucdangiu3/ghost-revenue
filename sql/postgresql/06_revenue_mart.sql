-- Ghost Revenue | 06 | Order reconciliation and reporting marts
-- Fixed Olist snapshot. Run as ghost_owner after 05_warehouse.sql.
-- All financial fields use BRL centavos. The direct join is a simulated error.
-- The source has no complete refund or settlement ledger.
BEGIN ISOLATION LEVEL REPEATABLE READ;
SET LOCAL search_path = pg_catalog, pg_temp;
SET LOCAL lock_timeout = '10s';
SET LOCAL statement_timeout = '180s';

DO $guard$
BEGIN
    IF current_database() <> 'ghost_revenue' OR current_user <> 'ghost_owner' THEN
        RAISE EXCEPTION 'Connect to ghost_revenue as ghost_owner.';
    END IF;
    IF NOT EXISTS (SELECT 1 FROM pg_namespace
                   WHERE nspname = 'mart' AND pg_get_userbyid(nspowner) = current_user) THEN
        RAISE EXCEPTION 'Check the mart schema and its owner.';
    END IF;
END;
$guard$;

SELECT '[1/4] One row per order, including excluded orders' AS progress;
-- Keep the first 16 fields aligned with SQLite audit.csv for Power BI.
-- Sum each child at its own grain before joining. Never sum payment installments.
CREATE OR REPLACE VIEW mart.order_reconciliation AS
WITH items AS (
    SELECT order_id, count(*) AS n_items,
           sum(price_cents)::bigint AS goods_cents,
           sum(freight_cents)::bigint AS freight_cents
    FROM warehouse.fact_order_items
    GROUP BY order_id
), payments AS (
    SELECT order_id, count(*) AS n_payments, sum(payment_cents)::bigint AS paid_cents
    FROM warehouse.fact_payments
    GROUP BY order_id
), base AS (
    SELECT o.order_id, o.order_status, o.purchase_date,
           coalesce(i.n_items, 0) AS n_items, coalesce(p.n_payments, 0) AS n_payments,
           i.goods_cents, i.freight_cents,
           i.goods_cents + i.freight_cents AS expected_cents, p.paid_cents,
           i.n_items * p.n_payments AS joined_rows,
           i.n_items * p.paid_cents AS naive_cents,
           CASE WHEN o.order_status = 'delivered' AND i.n_items > 0 AND p.n_payments > 0
                THEN 1 ELSE 0 END AS in_scope,
           d.month_start AS purchase_month, c.customer_state
    FROM warehouse.fact_orders o
    JOIN warehouse.dim_date d ON d.calendar_date = o.purchase_date
    JOIN warehouse.dim_customer c ON c.customer_id = o.customer_id
    LEFT JOIN items i ON i.order_id = o.order_id
    LEFT JOIN payments p ON p.order_id = o.order_id
)
SELECT order_id, order_status, purchase_date, n_items, n_payments,
       goods_cents, freight_cents, expected_cents, paid_cents, joined_rows, naive_cents, in_scope,
       CASE WHEN in_scope = 1 THEN naive_cents - paid_cents END AS inflation_cents,
       CASE WHEN in_scope = 1 THEN paid_cents - expected_cents END AS gap_cents,
       CASE WHEN in_scope = 1 THEN abs(paid_cents - expected_cents) END AS abs_gap_cents,
       CASE WHEN order_status <> 'delivered' THEN 'OUT_OF_SCOPE'
            WHEN n_items = 0 AND n_payments = 0 THEN 'MISSING_BOTH'
            WHEN n_items = 0 THEN 'MISSING_ITEMS'
            WHEN n_payments = 0 THEN 'MISSING_PAYMENT'
            WHEN paid_cents > expected_cents THEN 'ABOVE_EXPECTED'
            WHEN paid_cents < expected_cents THEN 'BELOW_EXPECTED'
            ELSE 'MATCHED' END AS reason,
       purchase_month, customer_state
FROM base;

SELECT '[2/4] Overall, monthly and basket-size reporting' AS progress;

-- A percentage is calculated from sums for each reporting population.
CREATE OR REPLACE VIEW mart.revenue_kpis AS
SELECT count(*) AS eligible_orders,
       count(*) FILTER (WHERE inflation_cents>0) AS inflated_orders,
       count(*) FILTER (WHERE gap_cents<>0) AS mismatch_orders,
       sum(expected_cents) AS expected_cents, sum(paid_cents) AS paid_cents,
       sum(naive_cents) AS naive_cents, sum(inflation_cents) AS inflation_cents,
       round(100.0*sum(inflation_cents)/nullif(sum(paid_cents),0),2) AS inflation_pct,
       sum(gap_cents) AS net_gap_cents, sum(abs(gap_cents)) AS abs_gap_cents
FROM mart.order_reconciliation
WHERE in_scope = 1;

CREATE OR REPLACE VIEW mart.revenue_monthly AS
SELECT purchase_month, count(*) AS eligible_orders,
       count(*) FILTER (WHERE inflation_cents>0) AS inflated_orders,
       count(*) FILTER (WHERE gap_cents<>0) AS mismatch_orders,
       sum(expected_cents) AS expected_cents, sum(paid_cents) AS paid_cents,
       sum(naive_cents) AS naive_cents, sum(inflation_cents) AS inflation_cents,
       round(100.0*sum(inflation_cents)/nullif(sum(paid_cents),0),2) AS inflation_pct,
       sum(gap_cents) AS net_gap_cents, sum(abs(gap_cents)) AS abs_gap_cents
FROM mart.order_reconciliation
WHERE in_scope = 1
GROUP BY purchase_month;

-- Contribution to total excess is distinct from a group's own inflation rate.
CREATE OR REPLACE VIEW mart.fanout_by_item_count AS
WITH buckets AS (
    SELECT CASE WHEN n_items >= 5 THEN '5+' ELSE n_items::text END AS item_group,
           count(*) AS eligible_orders, sum(paid_cents) AS paid_cents,
           sum(naive_cents) AS naive_cents, sum(inflation_cents) AS inflation_cents
    FROM mart.order_reconciliation
    WHERE in_scope = 1
    GROUP BY 1
)
SELECT item_group, eligible_orders, paid_cents, naive_cents, inflation_cents,
       round(100.0 * inflation_cents / nullif(sum(inflation_cents) OVER (), 0), 2)
           AS share_of_inflation_pct
FROM buckets;

SELECT '[3/4] Order coverage, simulated join and SQLite baseline' AS progress;
CREATE TEMP TABLE gr_audit ON COMMIT DROP AS
SELECT * FROM mart.order_reconciliation;
ALTER TABLE pg_temp.gr_audit ADD PRIMARY KEY (order_id);
ANALYZE pg_temp.gr_audit;

-- Intentionally reproduce the incorrect join once, independently of the formula.
-- Only the check uses this result. The reporting views never sum this join.
DO $orders$
BEGIN
    IF (SELECT count(*) FROM pg_temp.gr_audit) <> 99441
       OR EXISTS (SELECT order_id FROM warehouse.fact_orders
                  EXCEPT SELECT order_id FROM pg_temp.gr_audit) THEN
        RAISE EXCEPTION 'The mart must preserve all 99441 warehouse orders.';
    END IF;
    IF EXISTS (
        WITH direct_join AS (
            SELECT i.order_id, count(*) AS joined_rows, sum(p.payment_cents) AS naive_cents
            FROM warehouse.fact_order_items i
            JOIN warehouse.fact_payments p ON p.order_id = i.order_id
            GROUP BY i.order_id
        )
        SELECT 1 FROM pg_temp.gr_audit a
        LEFT JOIN direct_join j ON j.order_id = a.order_id
        WHERE a.joined_rows IS DISTINCT FROM j.joined_rows
           OR a.naive_cents IS DISTINCT FROM j.naive_cents
    ) THEN
        RAISE EXCEPTION 'The simulated amounts differ from the direct join.';
    END IF;
    IF EXISTS (
        SELECT 1 FROM pg_temp.gr_audit
        WHERE (in_scope = 0 AND (gap_cents IS NOT NULL OR abs_gap_cents IS NOT NULL
                                OR inflation_cents IS NOT NULL))
           OR (in_scope = 1 AND (abs_gap_cents IS DISTINCT FROM abs(paid_cents - expected_cents)
                                OR gap_cents IS DISTINCT FROM paid_cents - expected_cents
                                OR inflation_cents IS DISTINCT FROM naive_cents - paid_cents))
    ) THEN
        RAISE EXCEPTION 'Scope or reconciliation amounts are inconsistent.';
    END IF;
END;
$orders$;

-- Fixed references from outputs/olist/kpis.csv, also checked in 05_warehouse.sql.
CREATE TEMP TABLE gr_comparison ON COMMIT DROP AS
SELECT v.metric, v.actual AS postgres, v.reference AS sqlite,
       v.actual IS NOT DISTINCT FROM v.reference AS matched
FROM mart.revenue_kpis k CROSS JOIN LATERAL (VALUES
    ('eligible_orders', k.eligible_orders, 96477::numeric),
    ('inflated_orders', k.inflated_orders, 9634::numeric),
    ('mismatch_orders', k.mismatch_orders, 569::numeric),
    ('expected_cents', k.expected_cents, 1541963029::numeric),
    ('paid_cents', k.paid_cents, 1542246177::numeric),
    ('naive_cents', k.naive_cents, 1977616044::numeric),
    ('inflation_cents', k.inflation_cents, 435369867::numeric),
    ('inflation_pct', k.inflation_pct, 28.23::numeric),
    ('net_gap_cents', k.net_gap_cents, 283148::numeric),
    ('abs_gap_cents', k.abs_gap_cents, 323300::numeric)
) AS v(metric, actual, reference);

SELECT * FROM pg_temp.gr_comparison ORDER BY metric;
DO $compare$
BEGIN
    IF (SELECT count(*) FROM pg_temp.gr_comparison WHERE matched) <> 10 THEN
        RAISE EXCEPTION 'KPI mismatch. Review the comparison above before publishing.';
    END IF;
END;
$compare$;

SELECT '[4/4] Check monthly totals and five EDA groups' AS progress;
CREATE TEMP TABLE gr_months ON COMMIT DROP AS
SELECT * FROM mart.revenue_monthly;
CREATE TEMP TABLE gr_groups ON COMMIT DROP AS
SELECT * FROM mart.fanout_by_item_count;

DO $rollups$
BEGIN
    IF (SELECT count(*) FROM pg_temp.gr_months) <> 22
       OR (SELECT count(DISTINCT purchase_month) FROM pg_temp.gr_months) <> 22
       OR EXISTS (
           SELECT purchase_month, eligible_orders, inflated_orders, mismatch_orders,
                  expected_cents, paid_cents, naive_cents, inflation_cents, inflation_pct,
                  net_gap_cents, abs_gap_cents
           FROM pg_temp.gr_months
           EXCEPT
           SELECT date_trunc('month', purchase_date::timestamp)::date,
                  count(*), count(*) FILTER (WHERE inflation_cents > 0),
                  count(*) FILTER (WHERE gap_cents <> 0),
                  sum(expected_cents), sum(paid_cents), sum(naive_cents), sum(inflation_cents),
                  round(100.0 * sum(inflation_cents) / nullif(sum(paid_cents), 0), 2),
                  sum(gap_cents), sum(abs_gap_cents)
           FROM pg_temp.gr_audit WHERE in_scope = 1 GROUP BY 1
       ) OR (SELECT sum(eligible_orders) FROM pg_temp.gr_months) IS DISTINCT FROM 96477 THEN
        RAISE EXCEPTION 'Monthly results differ from the eligible order details.';
    END IF;

    -- Independent basket-size references from the pandas EDA notebook.
    IF (SELECT count(*) FROM pg_temp.gr_groups) <> 5 OR EXISTS (
        SELECT * FROM (VALUES
            ('1', 86843, 1303135690,         0),
            ('2',  7392,  155940389, 155940389),
            ('3',  1305,   38167393,  76334786),
            ('4',   495,   19393846,  58181538),
            ('5+',  442,   25608859, 144913154)
        ) AS ref(item_group, eligible_orders, paid_cents, inflation_cents)
        EXCEPT
        SELECT item_group, eligible_orders, paid_cents, inflation_cents FROM pg_temp.gr_groups
    ) THEN
        RAISE EXCEPTION 'Item-count totals differ from the pandas analysis.';
    END IF;
END;
$rollups$;

SELECT reason, count(*) AS orders, sum(gap_cents) AS net_gap_cents,
       sum(abs_gap_cents) AS abs_gap_cents
FROM pg_temp.gr_audit GROUP BY reason ORDER BY reason;
SELECT * FROM pg_temp.gr_groups ORDER BY item_group;

COMMIT;
SELECT 'PASS 4/4 views | 99,441 orders | 10/10 KPIs | 22 months | 5/5 groups' AS mart_result;
