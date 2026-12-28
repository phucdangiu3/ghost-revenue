-- Use exactly the same population on both sides of every comparison.
CREATE VIEW kpis AS
SELECT COUNT(*) AS eligible_orders,
       COUNT(CASE WHEN inflation_cents>0 THEN 1 END) AS inflated_orders,
       COUNT(CASE WHEN gap_cents<>0 THEN 1 END) AS mismatch_orders,
       SUM(expected_cents) AS expected_cents,
       SUM(paid_cents) AS paid_cents,
       SUM(naive_cents) AS naive_cents,
       SUM(inflation_cents) AS inflation_cents,
       ROUND(100.0*SUM(inflation_cents)/NULLIF(SUM(paid_cents),0),2) AS inflation_pct,
       SUM(gap_cents) AS net_gap_cents,
       SUM(abs_gap_cents) AS abs_gap_cents
FROM audit WHERE in_scope=1;

CREATE VIEW monthly AS
SELECT substr(purchase_date,1,7) AS purchase_month, COUNT(*) AS eligible_orders,
       SUM(paid_cents) AS paid_cents, SUM(naive_cents) AS naive_cents,
       SUM(inflation_cents) AS inflation_cents, SUM(abs_gap_cents) AS abs_gap_cents
FROM audit WHERE in_scope=1 GROUP BY substr(purchase_date,1,7);
