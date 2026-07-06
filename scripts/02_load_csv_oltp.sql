-- NightBite Course Work
-- 02_load_csv_oltp.sql
-- Run from project root so that paths like data/customers.csv are correct.
-- Example: psql -d nightbite_coursework -f scripts/02_load_csv_oltp.sql

CREATE SCHEMA IF NOT EXISTS stage_nightbite;

DROP TABLE IF EXISTS stage_nightbite.customers;
DROP TABLE IF EXISTS stage_nightbite.restaurants;
DROP TABLE IF EXISTS stage_nightbite.menu_items;
DROP TABLE IF EXISTS stage_nightbite.couriers;
DROP TABLE IF EXISTS stage_nightbite.orders;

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
    quantities TEXT
);

\copy stage_nightbite.customers FROM 'data/customers.csv' WITH (FORMAT csv, HEADER true);
\copy stage_nightbite.restaurants FROM 'data/restaurants.csv' WITH (FORMAT csv, HEADER true);
\copy stage_nightbite.menu_items FROM 'data/menu_items.csv' WITH (FORMAT csv, HEADER true);
\copy stage_nightbite.couriers FROM 'data/couriers.csv' WITH (FORMAT csv, HEADER true);
\copy stage_nightbite.orders FROM 'data/orders.csv' WITH (FORMAT csv, HEADER true);

-- Cities from both customers and restaurants.
INSERT INTO nb_oltp.city (city_name, country_code, country_name)
SELECT DISTINCT city_name, country_code, country_name
FROM (
    SELECT TRIM(city_name) AS city_name, UPPER(TRIM(country_code))::CHAR(2) AS country_code, TRIM(country_name) AS country_name
    FROM stage_nightbite.customers
    UNION
    SELECT TRIM(city_name) AS city_name, UPPER(TRIM(country_code))::CHAR(2) AS country_code, TRIM(country_name) AS country_name
    FROM stage_nightbite.restaurants
) src
ON CONFLICT (city_name, country_code) DO UPDATE
SET country_name = EXCLUDED.country_name
WHERE nb_oltp.city.country_name IS DISTINCT FROM EXCLUDED.country_name;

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
JOIN nb_oltp.city ci ON ci.city_name = s.city_name AND ci.country_code = UPPER(s.country_code)::CHAR(2)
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
JOIN nb_oltp.city ci ON ci.city_name = r.city_name AND ci.country_code = UPPER(r.country_code)::CHAR(2)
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

-- Menu items.
INSERT INTO nb_oltp.menu_item (item_code, restaurant_id, menu_category_id, item_name, price, is_available)
SELECT m.item_code, r.restaurant_id, mc.menu_category_id, m.item_name, m.price, (m.is_available = 1)
FROM stage_nightbite.menu_items m
JOIN nb_oltp.restaurant r ON r.restaurant_code = m.restaurant_code
JOIN nb_oltp.menu_category mc ON mc.menu_category_name = m.menu_category_name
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

-- Orders.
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
ON CONFLICT (order_code) DO UPDATE
SET courier_id = EXCLUDED.courier_id,
    delivered_time = EXCLUDED.delivered_time,
    order_status = EXCLUDED.order_status
WHERE (nb_oltp.app_order.courier_id, nb_oltp.app_order.delivered_time, nb_oltp.app_order.order_status)
      IS DISTINCT FROM
      (EXCLUDED.courier_id, EXCLUDED.delivered_time, EXCLUDED.order_status);

-- Order items. item_codes and quantities are parsed together by position.
WITH expanded_items AS (
    SELECT o.order_code, x.item_code, x.qty::INT AS quantity
    FROM stage_nightbite.orders o
    CROSS JOIN LATERAL unnest(string_to_array(o.item_codes, '|'), string_to_array(o.quantities, '|')) AS x(item_code, qty)
)
INSERT INTO nb_oltp.order_item (order_id, menu_item_id, quantity, unit_price)
SELECT ord.order_id, mi.menu_item_id, e.quantity, mi.price
FROM expanded_items e
JOIN nb_oltp.app_order ord ON ord.order_code = e.order_code
JOIN nb_oltp.menu_item mi ON mi.item_code = e.item_code
ON CONFLICT (order_id, menu_item_id) DO UPDATE
SET quantity = EXCLUDED.quantity,
    unit_price = EXCLUDED.unit_price
WHERE (nb_oltp.order_item.quantity, nb_oltp.order_item.unit_price)
      IS DISTINCT FROM
      (EXCLUDED.quantity, EXCLUDED.unit_price);

-- Payments are calculated from order items.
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
GROUP BY o.order_code, ao.order_id, o.payment_method, o.payment_status, ao.order_time
ON CONFLICT (payment_code) DO UPDATE
SET payment_method = EXCLUDED.payment_method,
    payment_status = EXCLUDED.payment_status,
    amount = EXCLUDED.amount,
    paid_at = EXCLUDED.paid_at
WHERE (nb_oltp.payment.payment_method, nb_oltp.payment.payment_status, nb_oltp.payment.amount, nb_oltp.payment.paid_at)
      IS DISTINCT FROM
      (EXCLUDED.payment_method, EXCLUDED.payment_status, EXCLUDED.amount, EXCLUDED.paid_at);

-- A few generated reviews for delivered orders only.
INSERT INTO nb_oltp.review (order_id, rating, comment_text, created_at)
SELECT ao.order_id,
       4,
       'Good delivery experience',
       ao.delivered_time + INTERVAL '10 minutes'
FROM nb_oltp.app_order ao
WHERE ao.order_status = 'DELIVERED'
  AND ao.order_code IN ('ORD0001','ORD0003','ORD0007','ORD0015','ORD0022','ORD0031','ORD0044','ORD0056')
ON CONFLICT (order_id) DO NOTHING;
