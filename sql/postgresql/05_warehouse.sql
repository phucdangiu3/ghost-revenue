-- Ghost Revenue | PostgreSQL | Olist snapshot
-- Run after 04_staging.sql with psql -X -v ON_ERROR_STOP=1 -f ...
-- Each table has one grain. Aggregate items and payments by order separately.
-- This is an initial build + repeatable validation for a fixed dataset.
-- No existing rows are updated or removed. Changed snapshots fail validation.
BEGIN ISOLATION LEVEL REPEATABLE READ;
SET LOCAL lock_timeout = '10s';
SET LOCAL statement_timeout = '180s';
SET LOCAL search_path = pg_catalog, pg_temp;
SET LOCAL datestyle = 'ISO, YMD';

DO $guard$
BEGIN
    IF current_database() <> 'ghost_revenue' OR current_user <> 'ghost_owner' THEN
        RAISE EXCEPTION 'Connect to ghost_revenue as ghost_owner.';
    END IF;
    IF NOT EXISTS (SELECT 1 FROM pg_namespace
                   WHERE nspname = 'warehouse' AND pg_get_userbyid(nspowner) = current_user) THEN
        RAISE EXCEPTION 'Check the warehouse schema and its owner.';
    END IF;
END;
$guard$;

SELECT '[1/4] Dimensions' AS progress;

-- Continuous calendar across purchase dates, including days without orders.
CREATE TEMP TABLE gr_calendar ON COMMIT DROP AS
WITH bounds AS (
    SELECT min(purchase_date) AS first_day, max(purchase_date) AS last_day
    FROM staging.stg_orders
), days AS (
    SELECT first_day + g.n AS calendar_date
    FROM bounds CROSS JOIN LATERAL generate_series(0, last_day - first_day) AS g(n)
)
SELECT calendar_date,
       extract(year FROM calendar_date)::integer AS calendar_year,
       extract(quarter FROM calendar_date)::integer AS calendar_quarter,
       extract(month FROM calendar_date)::integer AS calendar_month,
       date_trunc('month', calendar_date::timestamp)::date AS month_start,
       extract(isodow FROM calendar_date)::integer AS iso_weekday,
       extract(isodow FROM calendar_date) >= 6 AS is_weekend
FROM days;

-- One row per calendar date.
CREATE TABLE IF NOT EXISTS warehouse.dim_date (
    calendar_date date PRIMARY KEY,
    calendar_year integer NOT NULL,
    calendar_quarter integer NOT NULL,
    calendar_month integer NOT NULL,
    month_start date NOT NULL,
    iso_weekday integer NOT NULL,
    is_weekend boolean NOT NULL
);
INSERT INTO warehouse.dim_date (
    calendar_date, calendar_year, calendar_quarter, calendar_month, month_start,
    iso_weekday, is_weekend
)
SELECT
    calendar_date, calendar_year, calendar_quarter, calendar_month, month_start,
    iso_weekday, is_weekend
FROM pg_temp.gr_calendar
WHERE NOT EXISTS (SELECT 1 FROM warehouse.dim_date);

-- One row per customer_id. Group by customer_unique_id for repeat buyers.
CREATE TABLE IF NOT EXISTS warehouse.dim_customer (
    customer_id text PRIMARY KEY,
    customer_unique_id text NOT NULL,
    customer_zip_code_prefix text,
    customer_city text,
    customer_state text
);
INSERT INTO warehouse.dim_customer (
    customer_id, customer_unique_id, customer_zip_code_prefix, customer_city,
    customer_state
)
SELECT
    customer_id, customer_unique_id, customer_zip_code_prefix, customer_city,
    customer_state
FROM staging.stg_customers
WHERE NOT EXISTS (SELECT 1 FROM warehouse.dim_customer);

-- One row per product. Staging already handles missing translations.
CREATE TABLE IF NOT EXISTS warehouse.dim_product (
    product_id text PRIMARY KEY,
    product_category_name text,
    product_category_name_english text,
    category_display text NOT NULL,
    category_status text NOT NULL,
    product_name_length integer,
    product_description_length integer,
    product_photos_qty integer,
    product_weight_g numeric,
    product_length_cm numeric,
    product_height_cm numeric,
    product_width_cm numeric
);
INSERT INTO warehouse.dim_product (
    product_id, product_category_name, product_category_name_english, category_display,
    category_status, product_name_length, product_description_length,
    product_photos_qty, product_weight_g, product_length_cm, product_height_cm,
    product_width_cm
)
SELECT
    product_id, product_category_name, product_category_name_english, category_display,
    category_status, product_name_length, product_description_length,
    product_photos_qty, product_weight_g, product_length_cm, product_height_cm,
    product_width_cm
FROM staging.stg_products
WHERE NOT EXISTS (SELECT 1 FROM warehouse.dim_product);

-- One row per seller. Multiple coordinates can share one ZIP prefix.
CREATE TABLE IF NOT EXISTS warehouse.dim_seller (
    seller_id text PRIMARY KEY,
    seller_zip_code_prefix text,
    seller_city text,
    seller_state text
);
INSERT INTO warehouse.dim_seller (
    seller_id, seller_zip_code_prefix, seller_city, seller_state
)
SELECT
    seller_id, seller_zip_code_prefix, seller_city, seller_state
FROM staging.stg_sellers
WHERE NOT EXISTS (SELECT 1 FROM warehouse.dim_seller);

SELECT '[2/4] Facts and indexes' AS progress;

-- One row per order across all statuses, even without items or payments.
CREATE TABLE IF NOT EXISTS warehouse.fact_orders (
    order_id text PRIMARY KEY,
    customer_id text NOT NULL REFERENCES warehouse.dim_customer(customer_id),
    order_status text NOT NULL,
    purchase_date date NOT NULL REFERENCES warehouse.dim_date(calendar_date),
    order_purchase_timestamp timestamp NOT NULL,
    order_approved_at timestamp,
    order_delivered_carrier_date timestamp,
    order_delivered_customer_date timestamp,
    order_estimated_delivery_date timestamp,
    delivered_without_date boolean NOT NULL,
    delivery_before_purchase boolean,
    CHECK (purchase_date = CAST(order_purchase_timestamp AS date))
);
INSERT INTO warehouse.fact_orders (
    order_id, customer_id, order_status, purchase_date, order_purchase_timestamp,
    order_approved_at, order_delivered_carrier_date, order_delivered_customer_date,
    order_estimated_delivery_date, delivered_without_date, delivery_before_purchase
)
SELECT
    order_id, customer_id, order_status, purchase_date, order_purchase_timestamp,
    order_approved_at, order_delivered_carrier_date, order_delivered_customer_date,
    order_estimated_delivery_date, delivered_without_date, delivery_before_purchase
FROM staging.stg_orders
WHERE NOT EXISTS (SELECT 1 FROM warehouse.fact_orders);

-- One row per item line. Monetary amounts are integer BRL centavos.
CREATE TABLE IF NOT EXISTS warehouse.fact_order_items (
    order_id text REFERENCES warehouse.fact_orders(order_id),
    order_item_id integer,
    product_id text NOT NULL REFERENCES warehouse.dim_product(product_id),
    seller_id text NOT NULL REFERENCES warehouse.dim_seller(seller_id),
    shipping_limit_date timestamp,
    price_cents bigint NOT NULL,
    freight_cents bigint NOT NULL,
    PRIMARY KEY (order_id, order_item_id)
);
INSERT INTO warehouse.fact_order_items (
    order_id, order_item_id, product_id, seller_id, shipping_limit_date, price_cents,
    freight_cents
)
SELECT
    order_id, order_item_id, product_id, seller_id, shipping_limit_date, price_cents,
    freight_cents
FROM staging.stg_order_items
WHERE NOT EXISTS (SELECT 1 FROM warehouse.fact_order_items);

-- One row per payment sequence. Keep legitimate equal payment amounts.
CREATE TABLE IF NOT EXISTS warehouse.fact_payments (
    order_id text REFERENCES warehouse.fact_orders(order_id),
    payment_sequential integer,
    payment_type text,
    payment_installments integer,
    payment_cents bigint NOT NULL,
    PRIMARY KEY (order_id, payment_sequential)
);
INSERT INTO warehouse.fact_payments (
    order_id, payment_sequential, payment_type, payment_installments, payment_cents
)
SELECT
    order_id, payment_sequential, payment_type, payment_installments, payment_cents
FROM staging.stg_order_payments
WHERE NOT EXISTS (SELECT 1 FROM warehouse.fact_payments);

-- One row per order and review pair. Free text stays in staging.
CREATE TABLE IF NOT EXISTS warehouse.fact_reviews (
    order_id text REFERENCES warehouse.fact_orders(order_id),
    review_id text,
    review_score integer CHECK (review_score BETWEEN 1 AND 5),
    review_creation_date timestamp,
    review_answer_timestamp timestamp,
    has_title boolean NOT NULL,
    has_message boolean NOT NULL,
    PRIMARY KEY (order_id, review_id)
);
INSERT INTO warehouse.fact_reviews (
    order_id, review_id, review_score, review_creation_date, review_answer_timestamp,
    has_title, has_message
)
SELECT
    order_id, review_id, review_score, review_creation_date, review_answer_timestamp,
    has_title, has_message
FROM staging.stg_order_reviews
WHERE NOT EXISTS (SELECT 1 FROM warehouse.fact_reviews);

CREATE INDEX IF NOT EXISTS ix_customer_unique ON warehouse.dim_customer(customer_unique_id);
CREATE INDEX IF NOT EXISTS ix_orders_customer ON warehouse.fact_orders(customer_id);
CREATE INDEX IF NOT EXISTS ix_orders_date ON warehouse.fact_orders(purchase_date);
CREATE INDEX IF NOT EXISTS ix_items_product ON warehouse.fact_order_items(product_id);
CREATE INDEX IF NOT EXISTS ix_items_seller ON warehouse.fact_order_items(seller_id);

SELECT '[3/4] Check source and warehouse rows, including duplicates' AS progress;
CREATE TEMP TABLE gr_counts (
    target_table text PRIMARY KEY, expected_rows bigint, source_rows bigint, warehouse_rows bigint
) ON COMMIT DROP;

-- Compare the same named columns, even if staging presents them in a different order.
-- Equal counts and an empty EXCEPT ALL prove equality including multiplicities.
DO $check$
DECLARE
    r record;
    cols text;
    src_rows bigint;
    dst_rows bigint;
    different boolean;
BEGIN
    FOR r IN
        SELECT * FROM (VALUES
            ('dim_date', 'pg_temp.gr_calendar'::regclass, (SELECT count(*) FROM pg_temp.gr_calendar)),
            ('dim_customer', 'staging.stg_customers'::regclass, 99441),
            ('dim_product', 'staging.stg_products'::regclass, 32951),
            ('dim_seller', 'staging.stg_sellers'::regclass, 3095),
            ('fact_orders', 'staging.stg_orders'::regclass, 99441),
            ('fact_order_items', 'staging.stg_order_items'::regclass, 112650),
            ('fact_payments', 'staging.stg_order_payments'::regclass, 103886),
            ('fact_reviews', 'staging.stg_order_reviews'::regclass, 99224)
        ) AS spec(target_name, source_rel, expected)
    LOOP
        SELECT string_agg(quote_ident(attname), ', ' ORDER BY attnum) INTO cols
        FROM pg_attribute
        WHERE attrelid = format('warehouse.%I', r.target_name)::regclass
          AND attnum > 0 AND NOT attisdropped;

        EXECUTE format('SELECT count(*) FROM %s', r.source_rel) INTO src_rows;
        EXECUTE format('SELECT count(*) FROM warehouse.%I', r.target_name) INTO dst_rows;
        IF src_rows <> r.expected OR dst_rows <> src_rows OR src_rows = 0 THEN
            RAISE EXCEPTION '%: expected %, source %, warehouse %',
                r.target_name, r.expected, src_rows, dst_rows;
        END IF;
        EXECUTE format(
            'SELECT EXISTS (SELECT %1$s FROM %2$s EXCEPT ALL SELECT %1$s FROM warehouse.%3$I)',
            cols, r.source_rel, r.target_name
        ) INTO different;
        IF different THEN
            RAISE EXCEPTION 'Data mismatch in warehouse.%. Check for source or target drift.', r.target_name;
        END IF;
        INSERT INTO pg_temp.gr_counts VALUES (r.target_name, r.expected, src_rows, dst_rows);
        EXECUTE format('ANALYZE warehouse.%I', r.target_name);
    END LOOP;
    IF (SELECT count(*) FROM pg_temp.gr_counts) <> 8 THEN
        RAISE EXCEPTION 'Expected eight warehouse checks.';
    END IF;
END;
$check$;

SELECT * FROM pg_temp.gr_counts ORDER BY target_table;
SELECT '[4/4] Reconcile warehouse KPIs with the SQLite baseline' AS progress;
-- Regression check against the ten metrics previously calculated by SQLite.
-- A naive join repeats each payment once per item. Simulate that multiplication
-- without materializing the fan-out. Only eligible orders enter these metrics.
CREATE TEMP TABLE gr_kpis ON COMMIT DROP AS
WITH items AS (
    SELECT order_id, count(*) AS n_items,
           sum(price_cents + freight_cents) AS expected_cents
    FROM warehouse.fact_order_items GROUP BY order_id
), payments AS (
    SELECT order_id, sum(payment_cents) AS paid_cents
    FROM warehouse.fact_payments GROUP BY order_id
), eligible AS (
    SELECT i.expected_cents, p.paid_cents,
           i.n_items * p.paid_cents AS naive_cents,
           (i.n_items - 1) * p.paid_cents AS inflation_cents,
           p.paid_cents - i.expected_cents AS gap_cents
    FROM warehouse.fact_orders AS o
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
SELECT 'PASS 8/8 tables | PASS 10/10 KPIs' AS warehouse_result;
