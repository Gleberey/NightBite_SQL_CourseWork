-- NightBite Course Work
-- 02_load_csv_oltp.sql
-- Run from project root so that paths like data/customers.csv are correct.
-- Example: psql -v ON_ERROR_STOP=1 -d nightbite_coursework -f scripts/02_load_csv_oltp.sql
--
-- Rerunnable load: CSV -> staging -> validation (rejects) -> OLTP.
-- * New business keys are inserted, changed rows are updated only when a value really differs
--   (ON CONFLICT ... DO UPDATE ... WHERE ... IS DISTINCT FROM), unchanged rows are not touched.
-- * order_item.unit_price is the price at the moment of the order. It is captured when the order
--   line is loaded for the first time and is NOT overwritten when the menu price changes later,
--   so historical orders and payments stay unchanged.
-- * The whole load runs in one transaction: either everything is loaded or nothing is.

BEGIN;

CREATE SCHEMA IF NOT EXISTS stage_nightbite;

DROP TABLE IF EXISTS stage_nightbite.customers;
DROP TABLE IF EXISTS stage_nightbite.restaurants;
DROP TABLE IF EXISTS stage_nightbite.menu_items;
DROP TABLE IF EXISTS stage_nightbite.couriers;
DROP TABLE IF EXISTS stage_nightbite.orders;
DROP TABLE IF EXISTS stage_nightbite.load_rejects;

CREATE TABLE stage_nightbite.customers (
    customer_code TEXT,
    first_name TEXT,
    last_name TEXT,
    email TEXT,
    phone TEXT,
    city_name TEXT,
    country_code TEXT,
    country_name TEXT,
    street TEXT,
    house_number TEXT,
    postal_code TEXT,
    address_label TEXT,
    created_at TIMESTAMP
);

CREATE TABLE stage_nightbite.restaurants (
    restaurant_code TEXT,
    restaurant_name TEXT,
    city_name TEXT,
    country_code TEXT,
    country_name TEXT,
    street TEXT,
    phone TEXT,
    email TEXT,
    category_names TEXT,
    opened_date DATE
);

CREATE TABLE stage_nightbite.menu_items (
    restaurant_code TEXT,
    item_code TEXT,
    item_name TEXT,
    menu_category_name TEXT,
    price NUMERIC(10,2),
    is_available INT
);

CREATE TABLE stage_nightbite.couriers (
    courier_code TEXT,
    first_name TEXT,
    last_name TEXT,
    phone TEXT,
    transport_type TEXT,
    hire_date DATE
);

CREATE TABLE stage_nightbite.orders (
    order_code TEXT,
    customer_code TEXT,
    address_label TEXT,
    restaurant_code TEXT,
    courier_code TEXT,
    order_time TIMESTAMP,
    delivered_time TIMESTAMP,
    order_status TEXT,
    payment_method TEXT,
    payment_status TEXT,
    item_codes TEXT,
    quantities TEXT,
    review_rating TEXT,
    review_comment TEXT,
    review_created_at TIMESTAMP
);

-- Rows that fail validation are written here (report of the latest run) and are not loaded.
CREATE TABLE stage_nightbite.load_rejects (
    source_file   TEXT NOT NULL,
    business_key  TEXT,
    reason        TEXT NOT NULL
);

\copy stage_nightbite.customers FROM 'data/customers.csv' WITH (FORMAT csv, HEADER true);
\copy stage_nightbite.restaurants FROM 'data/restaurants.csv' WITH (FORMAT csv, HEADER true);
\copy stage_nightbite.menu_items FROM 'data/menu_items.csv' WITH (FORMAT csv, HEADER true);
\copy stage_nightbite.couriers FROM 'data/couriers.csv' WITH (FORMAT csv, HEADER true);
\copy stage_nightbite.orders FROM 'data/orders.csv' WITH (FORMAT csv, HEADER true);

-- Validation of orders.csv: an order with any problem is rejected as a whole.
INSERT INTO stage_nightbite.load_rejects (source_file, business_key, reason)
SELECT 'orders.csv', o.order_code, v.reason
FROM stage_nightbite.orders o
CROSS JOIN LATERAL (
    SELECT 'unknown customer_code' AS reason
    WHERE NOT EXISTS (SELECT 1 FROM stage_nightbite.customers c WHERE c.customer_code = o.customer_code)
    UNION ALL
    SELECT 'unknown address_label for customer'
    WHERE NOT EXISTS (SELECT 1 FROM stage_nightbite.customers c
                      WHERE c.customer_code = o.customer_code AND c.address_label = o.address_label)
    UNION ALL
    SELECT 'unknown restaurant_code'
    WHERE NOT EXISTS (SELECT 1 FROM stage_nightbite.restaurants r WHERE r.restaurant_code = o.restaurant_code)
    UNION ALL
    SELECT 'unknown courier_code'
    WHERE NULLIF(o.courier_code, '') IS NOT NULL
      AND NOT EXISTS (SELECT 1 FROM stage_nightbite.couriers cr WHERE cr.courier_code = o.courier_code)
    UNION ALL
    SELECT 'invalid order_status'
    WHERE o.order_status IS NULL OR o.order_status NOT IN ('NEW','IN_PROGRESS','DELIVERED','CANCELLED')
    UNION ALL
    SELECT 'invalid payment_method or payment_status'
    WHERE o.payment_method IS NULL OR o.payment_method NOT IN ('CARD','CASH','PAYPAL')
       OR o.payment_status IS NULL OR o.payment_status NOT IN ('PENDING','PAID','REFUNDED','FAILED')
    UNION ALL
    SELECT 'delivered_time before order_time'
    WHERE o.delivered_time < o.order_time
    UNION ALL
    SELECT 'item_codes and quantities have different length'
    WHERE cardinality(string_to_array(o.item_codes, '|')) IS DISTINCT FROM cardinality(string_to_array(o.quantities, '|'))
    UNION ALL
    SELECT 'quantity is not a positive integer'
    WHERE EXISTS (SELECT 1 FROM unnest(string_to_array(o.quantities, '|')) q WHERE q !~ '^[1-9][0-9]*$')
    UNION ALL
    SELECT 'unknown item_code or item of another restaurant'
    WHERE EXISTS (SELECT 1 FROM unnest(string_to_array(o.item_codes, '|')) ic
                  WHERE NOT EXISTS (SELECT 1 FROM stage_nightbite.menu_items m
                                    WHERE m.item_code = ic AND m.restaurant_code = o.restaurant_code))
    UNION ALL
    SELECT 'review only allowed for DELIVERED order with rating 1..5'
    WHERE NULLIF(o.review_rating, '') IS NOT NULL
      AND (o.order_status <> 'DELIVERED' OR o.review_rating !~ '^[1-5]$')
) v;

-- Countries (separate table, 3NF).
INSERT INTO nb_oltp.country (country_code, country_name)
SELECT DISTINCT ON (country_code) country_code, country_name
FROM (
    SELECT UPPER(TRIM(country_code))::CHAR(2) AS country_code, TRIM(country_name) AS country_name
    FROM stage_nightbite.customers
    UNION
    SELECT UPPER(TRIM(country_code))::CHAR(2) AS country_code, TRIM(country_name) AS country_name
    FROM stage_nightbite.restaurants
) src
ORDER BY country_code, country_name
ON CONFLICT (country_code) DO UPDATE
SET country_name = EXCLUDED.country_name
WHERE nb_oltp.country.country_name IS DISTINCT FROM EXCLUDED.country_name;

-- Cities from both customers and restaurants.
INSERT INTO nb_oltp.city (city_name, country_code)
SELECT DISTINCT city_name, country_code
FROM (
    SELECT TRIM(city_name) AS city_name, UPPER(TRIM(country_code))::CHAR(2) AS country_code
    FROM stage_nightbite.customers
    UNION
    SELECT TRIM(city_name) AS city_name, UPPER(TRIM(country_code))::CHAR(2) AS country_code
    FROM stage_nightbite.restaurants
) src
ON CONFLICT (city_name, country_code) DO NOTHING;

-- Customers.
INSERT INTO nb_oltp.customer (customer_code, first_name, last_name, email, phone, created_at)
SELECT DISTINCT customer_code, first_name, last_name, email, phone, created_at
FROM stage_nightbite.customers
ON CONFLICT (customer_code) DO UPDATE
SET first_name = EXCLUDED.first_name,
    last_name = EXCLUDED.last_name,
    email = EXCLUDED.email,
    phone = EXCLUDED.phone
WHERE (nb_oltp.customer.first_name, nb_oltp.customer.last_name, nb_oltp.customer.email, nb_oltp.customer.phone)
      IS DISTINCT FROM
      (EXCLUDED.first_name, EXCLUDED.last_name, EXCLUDED.email, EXCLUDED.phone);

-- Customer addresses.
INSERT INTO nb_oltp.address (customer_id, city_id, street, house_number, postal_code, address_label)
SELECT c.customer_id, ci.city_id, s.street, s.house_number, s.postal_code, s.address_label
FROM stage_nightbite.customers s
JOIN nb_oltp.customer c ON c.customer_code = s.customer_code
JOIN nb_oltp.city ci ON ci.city_name = TRIM(s.city_name) AND ci.country_code = UPPER(TRIM(s.country_code))::CHAR(2)
ON CONFLICT (customer_id, address_label) DO UPDATE
SET city_id = EXCLUDED.city_id,
    street = EXCLUDED.street,
    house_number = EXCLUDED.house_number,
    postal_code = EXCLUDED.postal_code
WHERE (nb_oltp.address.city_id, nb_oltp.address.street, nb_oltp.address.house_number, nb_oltp.address.postal_code)
      IS DISTINCT FROM
      (EXCLUDED.city_id, EXCLUDED.street, EXCLUDED.house_number, EXCLUDED.postal_code);

-- Restaurant categories.
INSERT INTO nb_oltp.restaurant_category (category_name)
SELECT DISTINCT TRIM(category_name)
FROM stage_nightbite.restaurants r
CROSS JOIN LATERAL unnest(string_to_array(r.category_names, '|')) AS x(category_name)
ON CONFLICT (category_name) DO NOTHING;

-- Restaurants.
INSERT INTO nb_oltp.restaurant (restaurant_code, restaurant_name, city_id, street, phone, email, opened_date, is_active)
SELECT r.restaurant_code, r.restaurant_name, ci.city_id, r.street, r.phone, r.email, r.opened_date, TRUE
FROM stage_nightbite.restaurants r
JOIN nb_oltp.city ci ON ci.city_name = TRIM(r.city_name) AND ci.country_code = UPPER(TRIM(r.country_code))::CHAR(2)
ON CONFLICT (restaurant_code) DO UPDATE
SET restaurant_name = EXCLUDED.restaurant_name,
    city_id = EXCLUDED.city_id,
    street = EXCLUDED.street,
    phone = EXCLUDED.phone,
    email = EXCLUDED.email,
    opened_date = EXCLUDED.opened_date
WHERE (nb_oltp.restaurant.restaurant_name, nb_oltp.restaurant.city_id, nb_oltp.restaurant.street,
       nb_oltp.restaurant.phone, nb_oltp.restaurant.email, nb_oltp.restaurant.opened_date)
      IS DISTINCT FROM
      (EXCLUDED.restaurant_name, EXCLUDED.city_id, EXCLUDED.street,
       EXCLUDED.phone, EXCLUDED.email, EXCLUDED.opened_date);

-- Restaurant-category many-to-many links.
INSERT INTO nb_oltp.restaurant_category_link (restaurant_id, category_id)
SELECT rest.restaurant_id, rc.category_id
FROM stage_nightbite.restaurants s
JOIN nb_oltp.restaurant rest ON rest.restaurant_code = s.restaurant_code
CROSS JOIN LATERAL unnest(string_to_array(s.category_names, '|')) AS x(category_name)
JOIN nb_oltp.restaurant_category rc ON rc.category_name = TRIM(x.category_name)
ON CONFLICT DO NOTHING;

-- Menu categories.
INSERT INTO nb_oltp.menu_category (menu_category_name)
SELECT DISTINCT TRIM(menu_category_name)
FROM stage_nightbite.menu_items
ON CONFLICT (menu_category_name) DO NOTHING;

-- Menu items. price is the CURRENT menu price; changing it does not change past orders.
INSERT INTO nb_oltp.menu_item (item_code, restaurant_id, menu_category_id, item_name, price, is_available)
SELECT m.item_code, r.restaurant_id, mc.menu_category_id, m.item_name, m.price, (m.is_available = 1)
FROM stage_nightbite.menu_items m
JOIN nb_oltp.restaurant r ON r.restaurant_code = m.restaurant_code
JOIN nb_oltp.menu_category mc ON mc.menu_category_name = TRIM(m.menu_category_name)
ON CONFLICT (item_code) DO UPDATE
SET restaurant_id = EXCLUDED.restaurant_id,
    menu_category_id = EXCLUDED.menu_category_id,
    item_name = EXCLUDED.item_name,
    price = EXCLUDED.price,
    is_available = EXCLUDED.is_available
WHERE (nb_oltp.menu_item.restaurant_id, nb_oltp.menu_item.menu_category_id, nb_oltp.menu_item.item_name,
       nb_oltp.menu_item.price, nb_oltp.menu_item.is_available)
      IS DISTINCT FROM
      (EXCLUDED.restaurant_id, EXCLUDED.menu_category_id, EXCLUDED.item_name,
       EXCLUDED.price, EXCLUDED.is_available);

-- Couriers.
INSERT INTO nb_oltp.courier (courier_code, first_name, last_name, phone, transport_type, hire_date, is_active)
SELECT courier_code, first_name, last_name, phone, transport_type, hire_date, TRUE
FROM stage_nightbite.couriers
ON CONFLICT (courier_code) DO UPDATE
SET first_name = EXCLUDED.first_name,
    last_name = EXCLUDED.last_name,
    phone = EXCLUDED.phone,
    transport_type = EXCLUDED.transport_type,
    hire_date = EXCLUDED.hire_date
WHERE (nb_oltp.courier.first_name, nb_oltp.courier.last_name, nb_oltp.courier.phone,
       nb_oltp.courier.transport_type, nb_oltp.courier.hire_date)
      IS DISTINCT FROM
      (EXCLUDED.first_name, EXCLUDED.last_name, EXCLUDED.phone,
       EXCLUDED.transport_type, EXCLUDED.hire_date);

-- Orders (rejected orders are skipped).
INSERT INTO nb_oltp.app_order (order_code, customer_id, restaurant_id, delivery_address_id, courier_id, order_time, delivered_time, order_status)
SELECT o.order_code,
       c.customer_id,
       r.restaurant_id,
       a.address_id,
       cr.courier_id,
       o.order_time,
       o.delivered_time,
       o.order_status
FROM stage_nightbite.orders o
JOIN nb_oltp.customer c ON c.customer_code = o.customer_code
JOIN nb_oltp.restaurant r ON r.restaurant_code = o.restaurant_code
JOIN nb_oltp.address a ON a.customer_id = c.customer_id AND a.address_label = o.address_label
LEFT JOIN nb_oltp.courier cr ON cr.courier_code = NULLIF(o.courier_code, '')
WHERE NOT EXISTS (SELECT 1 FROM stage_nightbite.load_rejects rj
                  WHERE rj.source_file = 'orders.csv' AND rj.business_key = o.order_code)
ON CONFLICT (order_code) DO UPDATE
SET courier_id = EXCLUDED.courier_id,
    delivered_time = EXCLUDED.delivered_time,
    order_status = EXCLUDED.order_status
WHERE (nb_oltp.app_order.courier_id, nb_oltp.app_order.delivered_time, nb_oltp.app_order.order_status)
      IS DISTINCT FROM
      (EXCLUDED.courier_id, EXCLUDED.delivered_time, EXCLUDED.order_status);

-- Order items. item_codes and quantities are parsed together by position.
-- unit_price = menu price at the time the line is loaded for the first time (price at order time).
-- On a rerun only the quantity may be corrected; the stored historical unit_price is kept.
WITH expanded_items AS (
    SELECT o.order_code, x.item_code, x.qty::INT AS quantity
    FROM stage_nightbite.orders o
    CROSS JOIN LATERAL unnest(string_to_array(o.item_codes, '|'), string_to_array(o.quantities, '|')) AS x(item_code, qty)
    WHERE NOT EXISTS (SELECT 1 FROM stage_nightbite.load_rejects rj
                      WHERE rj.source_file = 'orders.csv' AND rj.business_key = o.order_code)
)
INSERT INTO nb_oltp.order_item (order_id, menu_item_id, quantity, unit_price)
SELECT ord.order_id, mi.menu_item_id, e.quantity, mi.price
FROM expanded_items e
JOIN nb_oltp.app_order ord ON ord.order_code = e.order_code
JOIN nb_oltp.menu_item mi ON mi.item_code = e.item_code
ON CONFLICT (order_id, menu_item_id) DO UPDATE
SET quantity = EXCLUDED.quantity
WHERE nb_oltp.order_item.quantity IS DISTINCT FROM EXCLUDED.quantity;

-- Payments are calculated from the stored order items (historical prices).
INSERT INTO nb_oltp.payment (payment_code, order_id, payment_method, payment_status, amount, paid_at)
SELECT 'PAY-' || o.order_code AS payment_code,
       ao.order_id,
       o.payment_method,
       o.payment_status,
       ROUND(SUM(oi.quantity * oi.unit_price), 2) AS amount,
       CASE WHEN o.payment_status IN ('PAID','REFUNDED') THEN ao.order_time + INTERVAL '1 minute' ELSE NULL END AS paid_at
FROM stage_nightbite.orders o
JOIN nb_oltp.app_order ao ON ao.order_code = o.order_code
JOIN nb_oltp.order_item oi ON oi.order_id = ao.order_id
WHERE NOT EXISTS (SELECT 1 FROM stage_nightbite.load_rejects rj
                  WHERE rj.source_file = 'orders.csv' AND rj.business_key = o.order_code)
GROUP BY o.order_code, ao.order_id, o.payment_method, o.payment_status, ao.order_time
ON CONFLICT (payment_code) DO UPDATE
SET payment_method = EXCLUDED.payment_method,
    payment_status = EXCLUDED.payment_status,
    amount = EXCLUDED.amount,
    paid_at = EXCLUDED.paid_at
WHERE (nb_oltp.payment.payment_method, nb_oltp.payment.payment_status, nb_oltp.payment.amount, nb_oltp.payment.paid_at)
      IS DISTINCT FROM
      (EXCLUDED.payment_method, EXCLUDED.payment_status, EXCLUDED.amount, EXCLUDED.paid_at);

-- Reviews come from orders.csv (review_rating, review_comment, review_created_at).
-- Only DELIVERED orders can have a review (other rows are rejected above).
INSERT INTO nb_oltp.review (order_id, rating, comment_text, created_at)
SELECT ao.order_id,
       o.review_rating::INT,
       NULLIF(o.review_comment, ''),
       COALESCE(o.review_created_at, ao.delivered_time)
FROM stage_nightbite.orders o
JOIN nb_oltp.app_order ao ON ao.order_code = o.order_code
WHERE NULLIF(o.review_rating, '') IS NOT NULL
  AND ao.order_status = 'DELIVERED'
  AND NOT EXISTS (SELECT 1 FROM stage_nightbite.load_rejects rj
                  WHERE rj.source_file = 'orders.csv' AND rj.business_key = o.order_code)
ON CONFLICT (order_id) DO UPDATE
SET rating = EXCLUDED.rating,
    comment_text = EXCLUDED.comment_text,
    created_at = EXCLUDED.created_at
WHERE (nb_oltp.review.rating, nb_oltp.review.comment_text, nb_oltp.review.created_at)
      IS DISTINCT FROM
      (EXCLUDED.rating, EXCLUDED.comment_text, EXCLUDED.created_at);

-- A review cannot stay on an order that is no longer DELIVERED (e.g. it was cancelled later).
DELETE FROM nb_oltp.review rv
USING nb_oltp.app_order ao
WHERE ao.order_id = rv.order_id
  AND ao.order_status <> 'DELIVERED';

COMMIT;

-- Load report: rejected rows of this run (0 rows = everything valid).
SELECT source_file, business_key, reason FROM stage_nightbite.load_rejects ORDER BY 1, 2, 3;
