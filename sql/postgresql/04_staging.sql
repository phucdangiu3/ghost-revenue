-- Ghost Revenue | PostgreSQL | Step 12 | v2: bounded set checks
-- Build 9 live staging views. Raw tables stay intact. Run with psql -v ON_ERROR_STOP=1.
-- Reference counts and KPIs apply to the Olist snapshot verified in steps 7-11.
BEGIN ISOLATION LEVEL REPEATABLE READ;
SET LOCAL search_path = pg_catalog;
SET LOCAL lock_timeout = '10s';
SET LOCAL statement_timeout = '120s';
SET LOCAL client_min_messages = notice;
SET LOCAL datestyle = 'ISO, YMD';

SELECT '[1/6] Source and money checks' AS progress;
DO $guard$
BEGIN
    IF current_database() <> 'ghost_revenue' OR current_user <> 'ghost_owner' THEN
        RAISE EXCEPTION 'Expected ghost_revenue as ghost_owner, got % as %',
            current_database(), current_user;
    END IF;
    IF NOT EXISTS (SELECT 1 FROM pg_namespace
                   WHERE nspname='staging' AND nspowner='ghost_owner'::regrole) THEN
        RAISE EXCEPTION 'Check the staging schema owner.';
    END IF;
    -- Reject missing, negative, malformed or sub-cent amounts before casting.
    IF EXISTS (
        SELECT 1 FROM (
            SELECT price AS brl FROM raw.order_items
            UNION ALL SELECT freight_value FROM raw.order_items
            UNION ALL SELECT payment_value FROM raw.order_payments
        ) AS amounts
        WHERE brl IS NULL OR btrim(brl) !~ '^[0-9]+([.][0-9]{1,2}0*)?$'
    ) THEN
        RAISE EXCEPTION 'Invalid BRL amount in raw.order_items or raw.order_payments.';
    END IF;
END;
$guard$;

SELECT '[2/6] Staging views' AS progress;
-- Keep ZIP prefixes as text, including leading zeroes.
CREATE OR REPLACE VIEW staging.stg_customers AS
SELECT nullif(btrim(customer_id),'') AS customer_id,
       nullif(btrim(customer_unique_id),'') AS customer_unique_id,
       nullif(btrim(customer_zip_code_prefix),'') AS customer_zip_code_prefix,
       nullif(btrim(customer_city),'') AS customer_city,
       upper(nullif(btrim(customer_state),'')) AS customer_state
FROM raw.customers;

CREATE OR REPLACE VIEW staging.stg_sellers AS
SELECT nullif(btrim(seller_id),'') AS seller_id,
       nullif(btrim(seller_zip_code_prefix),'') AS seller_zip_code_prefix,
       nullif(btrim(seller_city),'') AS seller_city,
       upper(nullif(btrim(seller_state),'')) AS seller_state
FROM raw.sellers;

-- Distinct points, not one row per ZIP prefix. Do not join directly to orders.
CREATE OR REPLACE VIEW staging.stg_geolocation AS
SELECT DISTINCT nullif(btrim(geolocation_zip_code_prefix),'') AS geolocation_zip_code_prefix,
       nullif(btrim(geolocation_lat),'')::double precision AS geolocation_lat,
       nullif(btrim(geolocation_lng),'')::double precision AS geolocation_lng,
       geolocation_city, geolocation_state
FROM raw.geolocation;

CREATE OR REPLACE VIEW staging.stg_product_category_name_translation AS
SELECT nullif(btrim(product_category_name),'') AS product_category_name,
       nullif(btrim(product_category_name_english),'') AS product_category_name_english
FROM raw.product_category_name_translation;

CREATE OR REPLACE VIEW staging.stg_products AS
SELECT nullif(btrim(p.product_id),'') AS product_id,
       nullif(btrim(p.product_category_name),'') AS product_category_name,
       t.product_category_name_english,
       coalesce(t.product_category_name_english, nullif(btrim(p.product_category_name),''),
                'Unknown category') AS category_display,
       CASE WHEN nullif(btrim(p.product_category_name),'') IS NULL THEN 'missing_category'
            WHEN t.product_category_name_english IS NULL THEN 'missing_translation'
            ELSE 'translated' END AS category_status,
       nullif(btrim(p.product_name_lenght),'')::integer AS product_name_length,
       nullif(btrim(p.product_description_lenght),'')::integer AS product_description_length,
       nullif(btrim(p.product_photos_qty),'')::integer AS product_photos_qty,
       nullif(btrim(p.product_weight_g),'')::numeric AS product_weight_g,
       nullif(btrim(p.product_length_cm),'')::numeric AS product_length_cm,
       nullif(btrim(p.product_height_cm),'')::numeric AS product_height_cm,
       nullif(btrim(p.product_width_cm),'')::numeric AS product_width_cm
FROM raw.products AS p
LEFT JOIN staging.stg_product_category_name_translation AS t
  ON nullif(btrim(p.product_category_name),'') = t.product_category_name;

CREATE OR REPLACE VIEW staging.stg_orders AS
WITH typed AS (
    SELECT nullif(btrim(order_id),'') AS order_id,
           nullif(btrim(customer_id),'') AS customer_id,
           lower(nullif(btrim(order_status),'')) AS order_status,
           nullif(btrim(order_purchase_timestamp),'')::timestamp AS order_purchase_timestamp,
           nullif(btrim(order_approved_at),'')::timestamp AS order_approved_at,
           nullif(btrim(order_delivered_carrier_date),'')::timestamp AS order_delivered_carrier_date,
           nullif(btrim(order_delivered_customer_date),'')::timestamp AS order_delivered_customer_date,
           nullif(btrim(order_estimated_delivery_date),'')::timestamp AS order_estimated_delivery_date
    FROM raw.orders
)
SELECT typed.*, order_purchase_timestamp::date AS purchase_date,
       order_status='delivered' AND order_delivered_customer_date IS NULL AS delivered_without_date,
       order_delivered_customer_date < order_purchase_timestamp AS delivery_before_purchase
FROM typed;

-- Money stays in exact integer centavos. Validate before the numeric-to-bigint cast.
CREATE OR REPLACE VIEW staging.stg_order_items AS
SELECT nullif(btrim(order_id),'') AS order_id,
       nullif(btrim(order_item_id),'')::integer AS order_item_id,
       nullif(btrim(product_id),'') AS product_id,
       nullif(btrim(seller_id),'') AS seller_id,
       nullif(btrim(shipping_limit_date),'')::timestamp AS shipping_limit_date,
       (price::numeric * 100)::bigint AS price_cents,
       (freight_value::numeric * 100)::bigint AS freight_cents
FROM raw.order_items;

CREATE OR REPLACE VIEW staging.stg_order_payments AS
SELECT nullif(btrim(order_id),'') AS order_id,
       nullif(btrim(payment_sequential),'')::integer AS payment_sequential,
       lower(nullif(btrim(payment_type),'')) AS payment_type,
       nullif(btrim(payment_installments),'')::integer AS payment_installments,
       (payment_value::numeric * 100)::bigint AS payment_cents
FROM raw.order_payments;

-- Preserve the original Portuguese text, including punctuation and line breaks.
CREATE OR REPLACE VIEW staging.stg_order_reviews AS
SELECT nullif(btrim(review_id),'') AS review_id,
       nullif(btrim(order_id),'') AS order_id,
       nullif(btrim(review_score),'')::integer AS review_score,
       review_comment_title, review_comment_message,
       coalesce(review_comment_title ~ '[^[:space:]]',false) AS has_title,
       coalesce(review_comment_message ~ '[^[:space:]]',false) AS has_message,
       nullif(btrim(review_creation_date),'')::timestamp AS review_creation_date,
       nullif(btrim(review_answer_timestamp),'')::timestamp AS review_answer_timestamp
FROM raw.order_reviews;

SELECT '[3/6] Row counts' AS progress;
-- Temporary controls disappear at COMMIT. Inspect actual geography counts since
-- pandas and PostgreSQL may parse near-identical decimal coordinates differently.
CREATE TEMP TABLE gr_counts ON COMMIT DROP AS
SELECT 'customers' AS dataset, 99441 AS expected_rows,
       (SELECT count(*) FROM raw.customers) AS raw_rows,
       (SELECT count(*) FROM staging.stg_customers) AS staged_rows
UNION ALL
SELECT 'geolocation' AS dataset, 1000163 AS expected_rows,
       (SELECT count(*) FROM raw.geolocation) AS raw_rows,
       (SELECT count(*) FROM staging.stg_geolocation) AS staged_rows
UNION ALL
SELECT 'orders' AS dataset, 99441 AS expected_rows,
       (SELECT count(*) FROM raw.orders) AS raw_rows,
       (SELECT count(*) FROM staging.stg_orders) AS staged_rows
UNION ALL
SELECT 'order_items' AS dataset, 112650 AS expected_rows,
       (SELECT count(*) FROM raw.order_items) AS raw_rows,
       (SELECT count(*) FROM staging.stg_order_items) AS staged_rows
UNION ALL
SELECT 'order_payments' AS dataset, 103886 AS expected_rows,
       (SELECT count(*) FROM raw.order_payments) AS raw_rows,
       (SELECT count(*) FROM staging.stg_order_payments) AS staged_rows
UNION ALL
SELECT 'order_reviews' AS dataset, 99224 AS expected_rows,
       (SELECT count(*) FROM raw.order_reviews) AS raw_rows,
       (SELECT count(*) FROM staging.stg_order_reviews) AS staged_rows
UNION ALL
SELECT 'products' AS dataset, 32951 AS expected_rows,
       (SELECT count(*) FROM raw.products) AS raw_rows,
       (SELECT count(*) FROM staging.stg_products) AS staged_rows
UNION ALL
SELECT 'sellers' AS dataset, 3095 AS expected_rows,
       (SELECT count(*) FROM raw.sellers) AS raw_rows,
       (SELECT count(*) FROM staging.stg_sellers) AS staged_rows
UNION ALL
SELECT 'product_category_name_translation' AS dataset, 71 AS expected_rows,
       (SELECT count(*) FROM raw.product_category_name_translation) AS raw_rows,
       (SELECT count(*) FROM staging.stg_product_category_name_translation) AS staged_rows;

SELECT * FROM pg_temp.gr_counts ORDER BY dataset;

DO $counts$
DECLARE
    bad text;
BEGIN
    SELECT string_agg(dataset, ', ') INTO bad FROM pg_temp.gr_counts
    WHERE raw_rows <> expected_rows OR
          (dataset <> 'geolocation' AND staged_rows <> raw_rows) OR
          (dataset = 'geolocation' AND staged_rows NOT BETWEEN 1 AND raw_rows);
    IF bad IS NOT NULL THEN RAISE EXCEPTION 'Unexpected row counts: %', bad; END IF;

END;
$counts$;

-- One transaction-local snapshot per key set. PostgreSQL checks nulls and
-- duplicates with primary keys. The tables and indexes disappear on COMMIT.
SELECT '[4/6] Typed fields and primary keys' AS progress;

CREATE TEMP TABLE gr_customers ON COMMIT DROP AS
SELECT customer_id
FROM staging.stg_customers;
ALTER TABLE pg_temp.gr_customers ADD PRIMARY KEY (customer_id);
ANALYZE pg_temp.gr_customers;

CREATE TEMP TABLE gr_sellers ON COMMIT DROP AS
SELECT seller_id
FROM staging.stg_sellers;
ALTER TABLE pg_temp.gr_sellers ADD PRIMARY KEY (seller_id);
ANALYZE pg_temp.gr_sellers;

CREATE TEMP TABLE gr_product_category_name_translation ON COMMIT DROP AS
SELECT product_category_name
FROM staging.stg_product_category_name_translation;
ALTER TABLE pg_temp.gr_product_category_name_translation ADD PRIMARY KEY (product_category_name);
ANALYZE pg_temp.gr_product_category_name_translation;

CREATE TEMP TABLE gr_products ON COMMIT DROP AS
SELECT product_id, product_name_length, product_description_length, product_photos_qty,
       product_weight_g, product_length_cm, product_height_cm, product_width_cm
FROM staging.stg_products;
ALTER TABLE pg_temp.gr_products ADD PRIMARY KEY (product_id);
ANALYZE pg_temp.gr_products;

CREATE TEMP TABLE gr_orders ON COMMIT DROP AS
SELECT order_id, customer_id, order_status, purchase_date, order_approved_at,
       order_delivered_carrier_date, order_delivered_customer_date, order_estimated_delivery_date
FROM staging.stg_orders;
ALTER TABLE pg_temp.gr_orders ADD PRIMARY KEY (order_id);
ANALYZE pg_temp.gr_orders;

CREATE TEMP TABLE gr_order_items ON COMMIT DROP AS
SELECT order_id, order_item_id, product_id, seller_id, shipping_limit_date, price_cents, freight_cents
FROM staging.stg_order_items;
ALTER TABLE pg_temp.gr_order_items ADD PRIMARY KEY (order_id, order_item_id);
ANALYZE pg_temp.gr_order_items;

CREATE TEMP TABLE gr_order_payments ON COMMIT DROP AS
SELECT order_id, payment_sequential, payment_installments, payment_cents
FROM staging.stg_order_payments;
ALTER TABLE pg_temp.gr_order_payments ADD PRIMARY KEY (order_id, payment_sequential);
ANALYZE pg_temp.gr_order_payments;

CREATE TEMP TABLE gr_order_reviews ON COMMIT DROP AS
SELECT order_id, review_id, review_score, review_creation_date, review_answer_timestamp
FROM staging.stg_order_reviews;
ALTER TABLE pg_temp.gr_order_reviews ADD PRIMARY KEY (order_id, review_id);
ANALYZE pg_temp.gr_order_reviews;

DO $fields$
BEGIN
    IF EXISTS (SELECT 1 FROM pg_temp.gr_orders WHERE order_status IS NULL OR purchase_date IS NULL)
       OR EXISTS (SELECT 1 FROM pg_temp.gr_order_items WHERE order_item_id < 1)
       OR EXISTS (SELECT 1 FROM pg_temp.gr_order_payments WHERE payment_sequential < 1)
       OR EXISTS (SELECT 1 FROM pg_temp.gr_order_reviews WHERE review_score IS NULL
                  OR review_score NOT BETWEEN 1 AND 5) THEN
        RAISE EXCEPTION 'Invalid required order, item, payment or review field.';
    END IF;
END;
$fields$;

-- Count distinct child keys absent from the parent, including NULL.
-- EXCEPT avoids a correlated lookup for every row of a computed view.
SELECT '[5/6] Foreign keys' AS progress;
CREATE TEMP TABLE gr_orphans ON COMMIT DROP AS
SELECT 'orders.customer_id' AS child_key, count(*) AS missing_keys
FROM (SELECT customer_id FROM pg_temp.gr_orders
      EXCEPT
      SELECT customer_id FROM pg_temp.gr_customers) AS missing
UNION ALL
SELECT 'order_items.order_id' AS child_key, count(*) AS missing_keys
FROM (SELECT order_id FROM pg_temp.gr_order_items
      EXCEPT
      SELECT order_id FROM pg_temp.gr_orders) AS missing
UNION ALL
SELECT 'order_payments.order_id' AS child_key, count(*) AS missing_keys
FROM (SELECT order_id FROM pg_temp.gr_order_payments
      EXCEPT
      SELECT order_id FROM pg_temp.gr_orders) AS missing
UNION ALL
SELECT 'order_reviews.order_id' AS child_key, count(*) AS missing_keys
FROM (SELECT order_id FROM pg_temp.gr_order_reviews
      EXCEPT
      SELECT order_id FROM pg_temp.gr_orders) AS missing
UNION ALL
SELECT 'order_items.product_id' AS child_key, count(*) AS missing_keys
FROM (SELECT product_id FROM pg_temp.gr_order_items
      EXCEPT
      SELECT product_id FROM pg_temp.gr_products) AS missing
UNION ALL
SELECT 'order_items.seller_id' AS child_key, count(*) AS missing_keys
FROM (SELECT seller_id FROM pg_temp.gr_order_items
      EXCEPT
      SELECT seller_id FROM pg_temp.gr_sellers) AS missing;
SELECT child_key, missing_keys FROM pg_temp.gr_orphans ORDER BY child_key;
DO $refs$
BEGIN
    IF EXISTS (SELECT 1 FROM pg_temp.gr_orphans WHERE missing_keys > 0) THEN
        RAISE EXCEPTION 'Orphan keys detected. See missing_keys above.';
    END IF;
END;
$refs$;

SELECT '[6/6] Reconcile 10 KPIs with SQLite' AS progress;
-- Regression check against the ten metrics previously calculated by SQLite.
-- A naive join repeats each payment once per item. Simulate that multiplication
-- without materializing the fan-out. Only eligible orders enter these metrics.
CREATE TEMP TABLE gr_kpis ON COMMIT DROP AS
WITH items AS (
    SELECT order_id, count(*) AS n_items,
           sum(price_cents + freight_cents) AS expected_cents
    FROM pg_temp.gr_order_items GROUP BY order_id
), payments AS (
    SELECT order_id, sum(payment_cents) AS paid_cents
    FROM pg_temp.gr_order_payments GROUP BY order_id
), eligible AS (
    SELECT i.expected_cents, p.paid_cents,
           i.n_items * p.paid_cents AS naive_cents,
           (i.n_items - 1) * p.paid_cents AS inflation_cents,
           p.paid_cents - i.expected_cents AS gap_cents
    FROM pg_temp.gr_orders AS o
    JOIN items AS i ON i.order_id=o.order_id
    JOIN payments AS p ON p.order_id=o.order_id
    WHERE o.order_status='delivered'
)
SELECT count(*) AS eligible_orders,
       count(*) FILTER (WHERE inflation_cents>0) AS inflated_orders,
       count(*) FILTER (WHERE gap_cents<>0) AS mismatch_orders,
       sum(expected_cents) AS expected_cents, sum(paid_cents) AS paid_cents,
       sum(naive_cents) AS naive_cents, sum(inflation_cents) AS inflation_cents,
       round(100.0*sum(inflation_cents)/nullif(sum(paid_cents),0),2) AS inflation_pct,
       sum(gap_cents) AS net_gap_cents, sum(abs(gap_cents)) AS abs_gap_cents
FROM eligible;

CREATE TEMP TABLE gr_comparison ON COMMIT DROP AS
SELECT v.metric, v.actual AS postgres, v.reference AS sqlite,
       v.actual IS NOT DISTINCT FROM v.reference AS matched
FROM pg_temp.gr_kpis k CROSS JOIN LATERAL (VALUES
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

COMMIT;
SELECT 'PASS 9/9 views | PASS 10/10 KPIs' AS staging_result;
