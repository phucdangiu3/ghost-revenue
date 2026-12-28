-- Payment rows and item rows have different grains. Aggregate each first.
CREATE VIEW items_by_order AS
SELECT order_id, COUNT(*) AS n_items, SUM(price_cents) AS goods_cents,
       SUM(freight_cents) AS freight_cents
FROM items GROUP BY order_id;

CREATE VIEW payments_by_order AS
SELECT order_id, COUNT(*) AS n_payments, SUM(payment_cents) AS paid_cents
FROM payments GROUP BY order_id;

-- Deliberately incorrect reporting logic. This is a counterfactual, not an Olist report.
CREATE VIEW naive_by_order AS
SELECT i.order_id, COUNT(*) AS joined_rows, SUM(p.payment_cents) AS naive_cents
FROM items AS i JOIN payments AS p ON p.order_id = i.order_id
GROUP BY i.order_id;

-- Keep all parent orders, including those with incomplete evidence.
CREATE TABLE audit AS
WITH base AS (
    SELECT o.order_id, o.order_status, substr(o.order_purchase_timestamp,1,10) AS purchase_date,
           COALESCE(i.n_items,0) AS n_items, COALESCE(p.n_payments,0) AS n_payments,
           i.goods_cents, i.freight_cents, i.goods_cents+i.freight_cents AS expected_cents,
           p.paid_cents, n.joined_rows, n.naive_cents,
           CASE WHEN o.order_status='delivered' AND i.n_items>0 AND p.n_payments>0
                THEN 1 ELSE 0 END AS in_scope
    FROM orders AS o
    LEFT JOIN items_by_order AS i USING(order_id)
    LEFT JOIN payments_by_order AS p USING(order_id)
    LEFT JOIN naive_by_order AS n USING(order_id)
)
SELECT base.*,
       CASE WHEN in_scope=1 THEN naive_cents-paid_cents END AS inflation_cents,
       CASE WHEN in_scope=1 THEN paid_cents-expected_cents END AS gap_cents,
       CASE WHEN in_scope=1 THEN ABS(paid_cents-expected_cents) END AS abs_gap_cents,
       CASE WHEN order_status<>'delivered' THEN 'OUT_OF_SCOPE'
            WHEN n_items=0 AND n_payments=0 THEN 'MISSING_BOTH'
            WHEN n_items=0 THEN 'MISSING_ITEMS'
            WHEN n_payments=0 THEN 'MISSING_PAYMENT'
            WHEN paid_cents>expected_cents THEN 'ABOVE_EXPECTED'
            WHEN paid_cents<expected_cents THEN 'BELOW_EXPECTED'
            ELSE 'MATCHED' END AS reason
FROM base;
CREATE UNIQUE INDEX audit_key ON audit(order_id);
