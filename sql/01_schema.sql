PRAGMA foreign_keys = ON;
CREATE TABLE orders (
    order_id TEXT NOT NULL PRIMARY KEY,
    order_status TEXT NOT NULL,
    order_purchase_timestamp TEXT NOT NULL
);
CREATE TABLE items (
    order_id TEXT NOT NULL REFERENCES orders(order_id),
    order_item_id INTEGER NOT NULL CHECK (order_item_id > 0),
    price_cents INTEGER NOT NULL CHECK (price_cents >= 0),
    freight_cents INTEGER NOT NULL CHECK (freight_cents >= 0),
    PRIMARY KEY (order_id, order_item_id)
);
CREATE TABLE payments (
    order_id TEXT NOT NULL REFERENCES orders(order_id),
    payment_sequential INTEGER NOT NULL CHECK (payment_sequential > 0),
    payment_type TEXT NOT NULL,
    payment_installments INTEGER NOT NULL CHECK (payment_installments >= 0),
    payment_cents INTEGER NOT NULL CHECK (payment_cents >= 0),
    PRIMARY KEY (order_id, payment_sequential)
);
