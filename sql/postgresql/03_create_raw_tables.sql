-- Ghost Revenue | 03 | PostgreSQL raw landing tables
-- Run as ghost_owner in ghost_revenue after 01_create_schemas.sql.
-- One source record per row. Keep CSV spelling, leading zeros and repeated keys.
-- The next step loads CSVs by column name. No data is loaded by this file.
-- Validate keys and convert types downstream, before publishing facts.
-- Orders: order_id. Items: (order_id, order_item_id).
-- Payments: (order_id, payment_sequential). Sum items and payments separately
-- by order_id before joining. Review IDs and ZIP prefixes can repeat.

BEGIN;
SET LOCAL search_path = pg_catalog;

DO $guard$
BEGIN
    IF current_database() <> 'ghost_revenue' OR current_user <> 'ghost_owner' THEN
        RAISE EXCEPTION 'Expected ghost_revenue as ghost_owner. Got % as %.',
            current_database(), current_user;
    END IF;
    IF NOT EXISTS (SELECT 1 FROM pg_namespace
                   WHERE nspname = 'raw' AND nspowner = 'ghost_owner'::regrole) THEN
        RAISE EXCEPTION 'Missing raw schema or unexpected owner.';
    END IF;
END;
$guard$;

-- olist_customers_dataset.csv
CREATE TABLE IF NOT EXISTS raw.customers (
    customer_id text,
    customer_unique_id text,
    customer_zip_code_prefix text,
    customer_city text,
    customer_state text
);

-- olist_geolocation_dataset.csv
CREATE TABLE IF NOT EXISTS raw.geolocation (
    geolocation_zip_code_prefix text,
    geolocation_lat text,
    geolocation_lng text,
    geolocation_city text,
    geolocation_state text
);

-- olist_orders_dataset.csv
CREATE TABLE IF NOT EXISTS raw.orders (
    order_id text,
    customer_id text,
    order_status text,
    order_purchase_timestamp text,
    order_approved_at text,
    order_delivered_carrier_date text,
    order_delivered_customer_date text,
    order_estimated_delivery_date text
);

-- olist_order_items_dataset.csv
CREATE TABLE IF NOT EXISTS raw.order_items (
    order_id text,
    order_item_id text,
    product_id text,
    seller_id text,
    shipping_limit_date text,
    price text,
    freight_value text
);

-- olist_order_payments_dataset.csv
CREATE TABLE IF NOT EXISTS raw.order_payments (
    order_id text,
    payment_sequential text,
    payment_type text,
    payment_installments text,
    payment_value text
);

-- olist_order_reviews_dataset.csv
CREATE TABLE IF NOT EXISTS raw.order_reviews (
    review_id text,
    order_id text,
    review_score text,
    review_comment_title text,
    review_comment_message text,
    review_creation_date text,
    review_answer_timestamp text
);

-- olist_products_dataset.csv
CREATE TABLE IF NOT EXISTS raw.products (
    product_id text,
    product_category_name text,
    product_name_lenght text,
    product_description_lenght text,
    product_photos_qty text,
    product_weight_g text,
    product_length_cm text,
    product_height_cm text,
    product_width_cm text
);

-- olist_sellers_dataset.csv
CREATE TABLE IF NOT EXISTS raw.sellers (
    seller_id text,
    seller_zip_code_prefix text,
    seller_city text,
    seller_state text
);

-- product_category_name_translation.csv
CREATE TABLE IF NOT EXISTS raw.product_category_name_translation (
    product_category_name text,
    product_category_name_english text
);

-- IF NOT EXISTS cannot detect an incompatible pre-existing table.
-- Verify names, column order, text types and ownership before committing.
DO $verify$
DECLARE
    spec record;
    actual text;
BEGIN
    FOR spec IN
        SELECT * FROM (VALUES
            ('customers', 'customer_id customer_unique_id customer_zip_code_prefix customer_city customer_state'),
            ('geolocation', 'geolocation_zip_code_prefix geolocation_lat geolocation_lng geolocation_city geolocation_state'),
            ('orders', 'order_id customer_id order_status order_purchase_timestamp order_approved_at order_delivered_carrier_date order_delivered_customer_date order_estimated_delivery_date'),
            ('order_items', 'order_id order_item_id product_id seller_id shipping_limit_date price freight_value'),
            ('order_payments', 'order_id payment_sequential payment_type payment_installments payment_value'),
            ('order_reviews', 'review_id order_id review_score review_comment_title review_comment_message review_creation_date review_answer_timestamp'),
            ('products', 'product_id product_category_name product_name_lenght product_description_lenght product_photos_qty product_weight_g product_length_cm product_height_cm product_width_cm'),
            ('sellers', 'seller_id seller_zip_code_prefix seller_city seller_state'),
            ('product_category_name_translation', 'product_category_name product_category_name_english')
        ) AS expected(tbl, cols)
    LOOP
        SELECT string_agg(a.attname::text, ' ' ORDER BY a.attnum)
        INTO actual
        FROM pg_class c
        JOIN pg_namespace n ON n.oid = c.relnamespace
        JOIN pg_attribute a ON a.attrelid = c.oid
        WHERE n.nspname = 'raw' AND c.relname::text = spec.tbl
          AND c.relowner = 'ghost_owner'::regrole AND c.relkind = 'r'
          AND a.attnum > 0 AND NOT a.attisdropped
        HAVING bool_and(a.atttypid = 'text'::regtype);
        IF actual IS DISTINCT FROM spec.cols THEN
            RAISE EXCEPTION 'Check raw.% columns, types and owner. Expected %, got %.',
                spec.tbl, spec.cols, actual;
        END IF;
    END LOOP;
END;
$verify$;

COMMIT;
SELECT 'PASS 9/9' AS raw_tables;
