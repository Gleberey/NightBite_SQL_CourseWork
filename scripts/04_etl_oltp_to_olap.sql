-- NightBite Course Work
-- 04_etl_oltp_to_olap.sql
-- Moves and transforms data from OLTP schema nb_oltp into OLAP schema nb_olap.
-- Rerunnable: unchanged records are not overwritten; changed aggregates are updated only when values differ.

-- 1. Date dimension.
INSERT INTO nb_olap.dim_date (date_key, full_date, day_number, week_number, month_number, month_name, quarter_num, year_number)
SELECT DISTINCT
       TO_CHAR(order_time::DATE, 'YYYYMMDD')::INT AS date_key,
       order_time::DATE AS full_date,
       EXTRACT(DAY FROM order_time)::INT AS day_number,
       EXTRACT(WEEK FROM order_time)::INT AS week_number,
       EXTRACT(MONTH FROM order_time)::INT AS month_number,
       TO_CHAR(order_time, 'Month') AS month_name,
       EXTRACT(QUARTER FROM order_time)::INT AS quarter_num,
       EXTRACT(YEAR FROM order_time)::INT AS year_number
FROM nb_oltp.app_order
ON CONFLICT (date_key) DO NOTHING;

-- 2. City dimension.
INSERT INTO nb_olap.dim_city (city_name, country_code, country_name)
SELECT city_name, country_code, country_name
FROM nb_oltp.city
ON CONFLICT (city_name, country_code) DO UPDATE
SET country_name = EXCLUDED.country_name
WHERE nb_olap.dim_city.country_name IS DISTINCT FROM EXCLUDED.country_name;

-- 3. Customer dimension.
INSERT INTO nb_olap.dim_customer (customer_code, full_name, email, city_key)
SELECT c.customer_code,
       c.first_name || ' ' || c.last_name AS full_name,
       c.email,
       dc.city_key
FROM nb_oltp.customer c
LEFT JOIN LATERAL (
    SELECT a.city_id
    FROM nb_oltp.address a
    WHERE a.customer_id = c.customer_id
    ORDER BY a.address_id
    LIMIT 1
) a ON TRUE
LEFT JOIN nb_oltp.city ci ON ci.city_id = a.city_id
LEFT JOIN nb_olap.dim_city dc ON dc.city_name = ci.city_name AND dc.country_code = ci.country_code
ON CONFLICT (customer_code) DO UPDATE
SET full_name = EXCLUDED.full_name,
    email = EXCLUDED.email,
    city_key = EXCLUDED.city_key
WHERE (nb_olap.dim_customer.full_name, nb_olap.dim_customer.email, nb_olap.dim_customer.city_key)
      IS DISTINCT FROM
      (EXCLUDED.full_name, EXCLUDED.email, EXCLUDED.city_key);

-- 4. Restaurant categories.
INSERT INTO nb_olap.dim_restaurant_category (category_name)
SELECT category_name
FROM nb_oltp.restaurant_category
ON CONFLICT (category_name) DO NOTHING;

-- 5. Restaurant SCD Type 2.
WITH src AS (
    SELECT r.restaurant_code,
           r.restaurant_name,
           dc.city_key,
           MD5(r.restaurant_name || '|' || dc.city_key::TEXT) AS source_hash
    FROM nb_oltp.restaurant r
    JOIN nb_oltp.city ci ON ci.city_id = r.city_id
    JOIN nb_olap.dim_city dc ON dc.city_name = ci.city_name AND dc.country_code = ci.country_code
)
UPDATE nb_olap.dim_restaurant d
SET valid_to = CURRENT_DATE - 1,
    is_current = FALSE
FROM src s
WHERE d.restaurant_code = s.restaurant_code
  AND d.is_current = TRUE
  AND d.source_hash <> s.source_hash;

WITH src AS (
    SELECT r.restaurant_code,
           r.restaurant_name,
           dc.city_key,
           MD5(r.restaurant_name || '|' || dc.city_key::TEXT) AS source_hash
    FROM nb_oltp.restaurant r
    JOIN nb_oltp.city ci ON ci.city_id = r.city_id
    JOIN nb_olap.dim_city dc ON dc.city_name = ci.city_name AND dc.country_code = ci.country_code
)
INSERT INTO nb_olap.dim_restaurant (restaurant_code, restaurant_name, city_key, source_hash, valid_from, valid_to, is_current)
SELECT s.restaurant_code, s.restaurant_name, s.city_key, s.source_hash, CURRENT_DATE, DATE '9999-12-31', TRUE
FROM src s
LEFT JOIN nb_olap.dim_restaurant d
       ON d.restaurant_code = s.restaurant_code
      AND d.is_current = TRUE
      AND d.source_hash = s.source_hash
WHERE d.restaurant_key IS NULL;

-- 6. Bridge table for restaurant categories.
INSERT INTO nb_olap.bridge_restaurant_category (restaurant_key, category_key)
SELECT dr.restaurant_key, dc.category_key
FROM nb_oltp.restaurant r
JOIN nb_olap.dim_restaurant dr ON dr.restaurant_code = r.restaurant_code AND dr.is_current = TRUE
JOIN nb_oltp.restaurant_category_link rcl ON rcl.restaurant_id = r.restaurant_id
JOIN nb_oltp.restaurant_category rc ON rc.category_id = rcl.category_id
JOIN nb_olap.dim_restaurant_category dc ON dc.category_name = rc.category_name
ON CONFLICT DO NOTHING;

-- 7. Menu categories.
INSERT INTO nb_olap.dim_menu_category (menu_category_name)
SELECT menu_category_name
FROM nb_oltp.menu_category
ON CONFLICT (menu_category_name) DO NOTHING;

-- 8. Menu items.
INSERT INTO nb_olap.dim_menu_item (item_code, restaurant_code, item_name, menu_category_key, current_price)
SELECT mi.item_code,
       r.restaurant_code,
       mi.item_name,
       dmc.menu_category_key,
       mi.price
FROM nb_oltp.menu_item mi
JOIN nb_oltp.restaurant r ON r.restaurant_id = mi.restaurant_id
JOIN nb_oltp.menu_category mc ON mc.menu_category_id = mi.menu_category_id
JOIN nb_olap.dim_menu_category dmc ON dmc.menu_category_name = mc.menu_category_name
ON CONFLICT (item_code) DO UPDATE
SET restaurant_code = EXCLUDED.restaurant_code,
    item_name = EXCLUDED.item_name,
    menu_category_key = EXCLUDED.menu_category_key,
    current_price = EXCLUDED.current_price
WHERE (nb_olap.dim_menu_item.restaurant_code, nb_olap.dim_menu_item.item_name,
       nb_olap.dim_menu_item.menu_category_key, nb_olap.dim_menu_item.current_price)
      IS DISTINCT FROM
      (EXCLUDED.restaurant_code, EXCLUDED.item_name,
       EXCLUDED.menu_category_key, EXCLUDED.current_price);

-- 9. Aggregated daily order fact.
WITH order_totals AS (
    SELECT ao.order_id,
           SUM(oi.quantity * oi.unit_price) AS order_amount
    FROM nb_oltp.app_order ao
    JOIN nb_oltp.order_item oi ON oi.order_id = ao.order_id
    GROUP BY ao.order_id
), src AS (
    SELECT dd.date_key,
           dr.restaurant_key,
           dcc.city_key AS customer_city_key,
           COUNT(*)::INT AS total_orders,
           COUNT(*) FILTER (WHERE ao.order_status = 'DELIVERED')::INT AS completed_orders,
           COUNT(*) FILTER (WHERE ao.order_status = 'CANCELLED')::INT AS cancelled_orders,
           COUNT(DISTINCT ao.customer_id)::INT AS distinct_customers,
           ROUND(SUM(CASE WHEN p.payment_status IN ('PAID','REFUNDED') THEN ot.order_amount ELSE 0 END), 2) AS total_revenue,
           ROUND(AVG(ot.order_amount), 2) AS avg_order_value
    FROM nb_oltp.app_order ao
    JOIN order_totals ot ON ot.order_id = ao.order_id
    JOIN nb_oltp.restaurant r ON r.restaurant_id = ao.restaurant_id
    JOIN nb_olap.dim_restaurant dr ON dr.restaurant_code = r.restaurant_code AND dr.is_current = TRUE
    JOIN nb_olap.dim_date dd ON dd.full_date = ao.order_time::DATE
    JOIN nb_oltp.address a ON a.address_id = ao.delivery_address_id
    JOIN nb_oltp.city cc ON cc.city_id = a.city_id
    JOIN nb_olap.dim_city dcc ON dcc.city_name = cc.city_name AND dcc.country_code = cc.country_code
    LEFT JOIN nb_oltp.payment p ON p.order_id = ao.order_id
    GROUP BY dd.date_key, dr.restaurant_key, dcc.city_key
)
INSERT INTO nb_olap.fact_order_daily
(date_key, restaurant_key, customer_city_key, total_orders, completed_orders, cancelled_orders, distinct_customers, total_revenue, avg_order_value)
SELECT date_key, restaurant_key, customer_city_key, total_orders, completed_orders, cancelled_orders, distinct_customers, total_revenue, avg_order_value
FROM src
ON CONFLICT (date_key, restaurant_key, customer_city_key) DO UPDATE
SET total_orders = EXCLUDED.total_orders,
    completed_orders = EXCLUDED.completed_orders,
    cancelled_orders = EXCLUDED.cancelled_orders,
    distinct_customers = EXCLUDED.distinct_customers,
    total_revenue = EXCLUDED.total_revenue,
    avg_order_value = EXCLUDED.avg_order_value
WHERE (nb_olap.fact_order_daily.total_orders, nb_olap.fact_order_daily.completed_orders,
       nb_olap.fact_order_daily.cancelled_orders, nb_olap.fact_order_daily.distinct_customers,
       nb_olap.fact_order_daily.total_revenue, nb_olap.fact_order_daily.avg_order_value)
      IS DISTINCT FROM
      (EXCLUDED.total_orders, EXCLUDED.completed_orders,
       EXCLUDED.cancelled_orders, EXCLUDED.distinct_customers,
       EXCLUDED.total_revenue, EXCLUDED.avg_order_value);

-- 10. Aggregated daily item sales fact.
WITH src AS (
    SELECT dd.date_key,
           dr.restaurant_key,
           dmi.menu_item_key,
           COUNT(DISTINCT ao.order_id)::INT AS orders_count,
           SUM(oi.quantity)::INT AS quantity_sold,
           ROUND(SUM(oi.quantity * oi.unit_price), 2) AS gross_revenue
    FROM nb_oltp.app_order ao
    JOIN nb_oltp.order_item oi ON oi.order_id = ao.order_id
    JOIN nb_oltp.menu_item mi ON mi.menu_item_id = oi.menu_item_id
    JOIN nb_oltp.restaurant r ON r.restaurant_id = ao.restaurant_id
    JOIN nb_olap.dim_restaurant dr ON dr.restaurant_code = r.restaurant_code AND dr.is_current = TRUE
    JOIN nb_olap.dim_menu_item dmi ON dmi.item_code = mi.item_code
    JOIN nb_olap.dim_date dd ON dd.full_date = ao.order_time::DATE
    WHERE ao.order_status IN ('DELIVERED','IN_PROGRESS')
    GROUP BY dd.date_key, dr.restaurant_key, dmi.menu_item_key
)
INSERT INTO nb_olap.fact_item_sales_daily
(date_key, restaurant_key, menu_item_key, orders_count, quantity_sold, gross_revenue)
SELECT date_key, restaurant_key, menu_item_key, orders_count, quantity_sold, gross_revenue
FROM src
ON CONFLICT (date_key, restaurant_key, menu_item_key) DO UPDATE
SET orders_count = EXCLUDED.orders_count,
    quantity_sold = EXCLUDED.quantity_sold,
    gross_revenue = EXCLUDED.gross_revenue
WHERE (nb_olap.fact_item_sales_daily.orders_count, nb_olap.fact_item_sales_daily.quantity_sold,
       nb_olap.fact_item_sales_daily.gross_revenue)
      IS DISTINCT FROM
      (EXCLUDED.orders_count, EXCLUDED.quantity_sold,
       EXCLUDED.gross_revenue);
