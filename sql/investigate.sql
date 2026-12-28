-- Run these separately in DB Browser for SQLite or DBeaver after building the database.
SELECT * FROM kpis;
SELECT order_status,reason,COUNT(*) AS orders FROM audit
GROUP BY order_status,reason ORDER BY orders DESC;
SELECT n_items,n_payments,COUNT(*) AS orders,SUM(inflation_cents) AS overstatement
FROM audit WHERE in_scope=1 GROUP BY n_items,n_payments ORDER BY overstatement DESC;
-- Change D001 to an order ID from your own run. These are the four erroneous combinations.
SELECT i.order_id,i.order_item_id,p.payment_sequential,p.payment_cents
FROM items AS i JOIN payments AS p ON i.order_id=p.order_id
WHERE i.order_id='D001' ORDER BY 2,3;
SELECT * FROM audit WHERE order_id='D001';
-- Identify both cancellation and missing data. These rows do not enter headline metrics.
SELECT * FROM audit WHERE in_scope=0 ORDER BY reason,order_id LIMIT 20;
SELECT * FROM audit WHERE in_scope=1 AND gap_cents<>0 ORDER BY abs_gap_cents DESC LIMIT 10;
-- Independent control: no join to individual items.
SELECT SUM(p.payment_cents) AS control_paid_cents FROM payments p
WHERE EXISTS (SELECT 1 FROM orders o WHERE o.order_id=p.order_id AND o.order_status='delivered')
AND EXISTS (SELECT 1 FROM items i WHERE i.order_id=p.order_id);
