-- NightBite Course Work
-- 04_etl_oltp_to_olap.sql
-- Moves and transforms data from OLTP schema nb_oltp into OLAP schema nb_olap.
-- Example: psql -v ON_ERROR_STOP=1 -d nightbite_coursework -f scripts/04_etl_oltp_to_olap.sql
--
-- Rerunnable: unchanged records are not overwritten; changed rows are updated only when values differ.
-- The whole ETL runs in ONE transaction, so a failure never leaves a half-loaded DWH
-- (for example a closed SCD2 version without a new current version).
--
-- ETL load timestamp: by default the current local time of the run. For demonstrations/tests it can
-- be fixed, e.g. in PowerShell:  $env:PGOPTIONS = "-c nightbite.etl_ts=2026-12-08T10:00:00"
-- The timestamp is used as the start of new SCD2 versions (see dim_restaurant in 03_create_olap.sql).
--
-- Revenue definitions (identical in OLTP queries 05 and OLAP facts):
--   gross_order_value = SUM(quantity * unit_price) of all orders, any status
--   total_revenue     = SUM(quantity * unit_price) of orders with order_status = 'DELIVERED'
--                       AND payment_status = 'PAID'   (net revenue)
--   refunded_amount   = SUM(quantity * unit_price) of orders with payment_status = 'REFUNDED'

BEGIN;

-- 0. Parameters of this run.
CREATE TEMP TABLE etl_params ON COMMIT DROP AS
SELECT COALESCE(NULLIF(current_setting('nightbite.etl_ts', true), '')::TIMESTAMP,
                LOCALTIMESTAMP(0)) AS etl_ts;

-- 0a. Extract + validate: orders that cannot be loaded into facts are rejected (reported at the end).
CREATE TEMP TABLE etl_rejects ON COMMIT DROP AS
SELECT ao.order_code, 'order has no order items' AS reason
FROM nb_oltp.app_order ao
WHERE NOT EXISTS (SELECT 1 FROM nb_oltp.order_item oi WHERE oi.order_id = ao.order_id)
UNION ALL
SELECT ao.order_code, 'order has no payment'
FROM nb_oltp.app_order ao
WHERE NOT EXISTS (SELECT 1 FROM nb_oltp.payment p WHERE p.order_id = ao.order_id)
UNION ALL
SELECT ao.order_code, 'payment amount differs from sum of order items'
FROM nb_oltp.app_order ao
JOIN nb_oltp.payment p ON p.order_id = ao.order_id
WHERE p.amount <> (SELECT ROUND(SUM(oi.quantity * oi.unit_price), 2) FROM nb_oltp.order_item oi WHERE oi.order_id = ao.order_id);

-- Clean source of orders for the facts: one row per valid order with its amount.
CREATE TEMP TABLE etl_orders ON COMMIT DROP AS
SELECT ao.order_id,
       ao.order_code,
       ao.customer_id,
       ao.order_time,
       ao.order_status,
       p.payment_status,
       r.restaurant_code,
       cc.city_name   AS customer_city_name,
       cc.country_code AS customer_country_code,
       ROUND(SUM(oi.quantity * oi.unit_price), 2) AS order_amount
FROM nb_oltp.app_order ao
JOIN nb_oltp.order_item oi ON oi.order_id = ao.order_id
JOIN nb_oltp.payment p ON p.order_id = ao.order_id
JOIN nb_oltp.restaurant r ON r.restaurant_id = ao.restaurant_id
JOIN nb_oltp.address a ON a.address_id = ao.delivery_address_id
JOIN nb_oltp.city cc ON cc.city_id = a.city_id
WHERE ao.order_code NOT IN (SELECT order_code FROM etl_rejects)
GROUP BY ao.order_id, ao.order_code, ao.customer_id, ao.order_time, ao.order_status, p.payment_status,
         r.restaurant_code, cc.city_name, cc.country_code;

-- 1. Date dimension (FMMonth = month name without trailing spaces).
INSERT INTO nb_olap.dim_date (date_key, full_date, day_number, week_number, month_number, month_name, quarter_num, year_number)
SELECT DISTINCT
       TO_CHAR(order_time::DATE, 'YYYYMMDD')::INT AS date_key,
       order_time::DATE AS full_date,
       EXTRACT(DAY FROM order_time)::INT AS day_number,
       EXTRACT(WEEK FROM order_time)::INT AS week_number,
       EXTRACT(MONTH FROM order_time)::INT AS month_number,
       TO_CHAR(order_time, 'FMMonth') AS month_name,
       EXTRACT(QUARTER FROM order_time)::INT AS quarter_num,
       EXTRACT(YEAR FROM order_time)::INT AS year_number
FROM nb_oltp.app_order
ON CONFLICT (date_key) DO UPDATE
SET month_name = EXCLUDED.month_name
WHERE nb_olap.dim_date.month_name IS DISTINCT FROM EXCLUDED.month_name;

-- 2. City dimension (snowflake: denormalised city + country).
INSERT INTO nb_olap.dim_city (city_name, country_code, country_name)
SELECT ci.city_name, ci.country_code, co.country_name
FROM nb_oltp.city ci
JOIN nb_oltp.country co ON co.country_code = ci.country_code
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
CREATE TEMP TABLE etl_restaurant_src ON COMMIT DROP AS
SELECT r.restaurant_code,
       r.restaurant_name,
       dc.city_key,
       MD5(r.restaurant_name || '|' || dc.city_key::TEXT) AS source_hash
FROM nb_oltp.restaurant r
JOIN nb_oltp.city ci ON ci.city_id = r.city_id
JOIN nb_olap.dim_city dc ON dc.city_name = ci.city_name AND dc.country_code = ci.country_code;

-- 5a. Guard: a change can only start a new version AFTER the current one started.
--     (Prevents duplicate/overlapping versions if the clock goes back or a fixed nightbite.etl_ts is reused.)
DO $$
DECLARE
    bad TEXT;
BEGIN
    SELECT string_agg(d.restaurant_code, ', ') INTO bad
    FROM nb_olap.dim_restaurant d
    JOIN etl_restaurant_src s ON s.restaurant_code = d.restaurant_code
    CROSS JOIN etl_params p
    WHERE d.is_current
      AND d.source_hash <> s.source_hash
      AND d.valid_from >= p.etl_ts;
    IF bad IS NOT NULL THEN
        RAISE EXCEPTION 'SCD2: ETL timestamp % is not later than the current version of %; nothing was changed',
            (SELECT etl_ts FROM etl_params), bad;
    END IF;
END $$;

-- 5b. Close the current version of changed restaurants at the ETL timestamp.
UPDATE nb_olap.dim_restaurant d
SET valid_to = p.etl_ts,
    is_current = FALSE
FROM etl_restaurant_src s, etl_params p
WHERE d.restaurant_code = s.restaurant_code
  AND d.is_current = TRUE
  AND d.source_hash <> s.source_hash;

-- 5c. Open a new version for new or changed restaurants.
--     A restaurant seen for the first time gets a version valid from 1900-01-01 (covers all history).
INSERT INTO nb_olap.dim_restaurant (restaurant_code, restaurant_name, city_key, source_hash, valid_from, valid_to, is_current)
SELECT s.restaurant_code,
       s.restaurant_name,
       s.city_key,
       s.source_hash,
       CASE WHEN EXISTS (SELECT 1 FROM nb_olap.dim_restaurant h WHERE h.restaurant_code = s.restaurant_code)
            THEN p.etl_ts
            ELSE TIMESTAMP '1900-01-01 00:00:00'
       END,
       TIMESTAMP '9999-12-31 00:00:00',
       TRUE
FROM etl_restaurant_src s
CROSS JOIN etl_params p
WHERE NOT EXISTS (SELECT 1 FROM nb_olap.dim_restaurant d
                  WHERE d.restaurant_code = s.restaurant_code AND d.is_current = TRUE);

-- 6. Bridge table for restaurant categories (current versions follow the OLTP links,
--    old versions keep the categories they had).
INSERT INTO nb_olap.bridge_restaurant_category (restaurant_key, category_key)
SELECT dr.restaurant_key, dc.category_key
FROM nb_oltp.restaurant r
JOIN nb_olap.dim_restaurant dr ON dr.restaurant_code = r.restaurant_code AND dr.is_current = TRUE
JOIN nb_oltp.restaurant_category_link rcl ON rcl.restaurant_id = r.restaurant_id
JOIN nb_oltp.restaurant_category rc ON rc.category_id = rcl.category_id
JOIN nb_olap.dim_restaurant_category dc ON dc.category_name = rc.category_name
ON CONFLICT DO NOTHING;

DELETE FROM nb_olap.bridge_restaurant_category b
USING nb_olap.dim_restaurant dr, nb_olap.dim_restaurant_category dc
WHERE dr.restaurant_key = b.restaurant_key
  AND dc.category_key = b.category_key
  AND dr.is_current = TRUE
  AND NOT EXISTS (SELECT 1
                  FROM nb_oltp.restaurant r
                  JOIN nb_oltp.restaurant_category_link rcl ON rcl.restaurant_id = r.restaurant_id
                  JOIN nb_oltp.restaurant_category rc ON rc.category_id = rcl.category_id
                  WHERE r.restaurant_code = dr.restaurant_code
                    AND rc.category_name = dc.category_name);

-- 7. Menu categories.
INSERT INTO nb_olap.dim_menu_category (menu_category_name)
SELECT menu_category_name
FROM nb_oltp.menu_category
ON CONFLICT (menu_category_name) DO NOTHING;

-- 8. Menu items (SCD Type 1: current_price is overwritten, history of prices is in order_item.unit_price).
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
--    Grain: one row per order date x restaurant VERSION x customer delivery city.
--    The restaurant version is the one that was valid at order_time (point-in-time SCD2 lookup),
--    so a later change of the restaurant does not move or duplicate historical facts.
CREATE TEMP TABLE etl_fact_order_src ON COMMIT DROP AS
SELECT dd.date_key,
       dr.restaurant_key,
       dcc.city_key AS customer_city_key,
       COUNT(*)::INT AS total_orders,
       COUNT(*) FILTER (WHERE o.order_status = 'DELIVERED')::INT AS completed_orders,
       COUNT(*) FILTER (WHERE o.order_status = 'CANCELLED')::INT AS cancelled_orders,
       COUNT(DISTINCT o.customer_id)::INT AS distinct_customers,
       COUNT(*) FILTER (WHERE o.order_status = 'DELIVERED' AND o.payment_status = 'PAID')::INT AS revenue_orders,
       ROUND(SUM(o.order_amount), 2) AS gross_order_value,
       ROUND(COALESCE(SUM(o.order_amount) FILTER (WHERE o.order_status = 'DELIVERED' AND o.payment_status = 'PAID'), 0), 2) AS total_revenue,
       ROUND(COALESCE(SUM(o.order_amount) FILTER (WHERE o.payment_status = 'REFUNDED'), 0), 2) AS refunded_amount,
       ROUND(COALESCE(AVG(o.order_amount) FILTER (WHERE o.order_status = 'DELIVERED' AND o.payment_status = 'PAID'), 0), 2) AS avg_order_value
FROM etl_orders o
JOIN nb_olap.dim_restaurant dr
  ON dr.restaurant_code = o.restaurant_code
 AND o.order_time >= dr.valid_from
 AND o.order_time <  dr.valid_to
JOIN nb_olap.dim_date dd ON dd.full_date = o.order_time::DATE
JOIN nb_olap.dim_city dcc ON dcc.city_name = o.customer_city_name AND dcc.country_code = o.customer_country_code
GROUP BY dd.date_key, dr.restaurant_key, dcc.city_key;

INSERT INTO nb_olap.fact_order_daily
(date_key, restaurant_key, customer_city_key, total_orders, completed_orders, cancelled_orders, distinct_customers,
 revenue_orders, gross_order_value, total_revenue, refunded_amount, avg_order_value)
SELECT date_key, restaurant_key, customer_city_key, total_orders, completed_orders, cancelled_orders, distinct_customers,
       revenue_orders, gross_order_value, total_revenue, refunded_amount, avg_order_value
FROM etl_fact_order_src
ON CONFLICT (date_key, restaurant_key, customer_city_key) DO UPDATE
SET total_orders = EXCLUDED.total_orders,
    completed_orders = EXCLUDED.completed_orders,
    cancelled_orders = EXCLUDED.cancelled_orders,
    distinct_customers = EXCLUDED.distinct_customers,
    revenue_orders = EXCLUDED.revenue_orders,
    gross_order_value = EXCLUDED.gross_order_value,
    total_revenue = EXCLUDED.total_revenue,
    refunded_amount = EXCLUDED.refunded_amount,
    avg_order_value = EXCLUDED.avg_order_value
WHERE (nb_olap.fact_order_daily.total_orders, nb_olap.fact_order_daily.completed_orders,
       nb_olap.fact_order_daily.cancelled_orders, nb_olap.fact_order_daily.distinct_customers,
       nb_olap.fact_order_daily.revenue_orders, nb_olap.fact_order_daily.gross_order_value, nb_olap.fact_order_daily.total_revenue,
       nb_olap.fact_order_daily.refunded_amount, nb_olap.fact_order_daily.avg_order_value)
      IS DISTINCT FROM
      (EXCLUDED.total_orders, EXCLUDED.completed_orders,
       EXCLUDED.cancelled_orders, EXCLUDED.distinct_customers,
       EXCLUDED.revenue_orders, EXCLUDED.gross_order_value, EXCLUDED.total_revenue,
       EXCLUDED.refunded_amount, EXCLUDED.avg_order_value);

-- Aggregates that no longer exist in the source (e.g. an order was moved or removed) are deleted,
-- so the fact table always reconciles with OLTP.
DELETE FROM nb_olap.fact_order_daily f
WHERE NOT EXISTS (SELECT 1 FROM etl_fact_order_src s
                  WHERE s.date_key = f.date_key
                    AND s.restaurant_key = f.restaurant_key
                    AND s.customer_city_key = f.customer_city_key);

-- 10. Aggregated daily item sales fact.
--     Grain: one row per order date x restaurant version x menu item; only revenue orders
--     (DELIVERED + PAID), so it reconciles with fact_order_daily.total_revenue.
CREATE TEMP TABLE etl_fact_item_src ON COMMIT DROP AS
SELECT dd.date_key,
       dr.restaurant_key,
       dmi.menu_item_key,
       COUNT(DISTINCT o.order_id)::INT AS orders_count,
       SUM(oi.quantity)::INT AS quantity_sold,
       ROUND(SUM(oi.quantity * oi.unit_price), 2) AS gross_revenue
FROM etl_orders o
JOIN nb_oltp.order_item oi ON oi.order_id = o.order_id
JOIN nb_oltp.menu_item mi ON mi.menu_item_id = oi.menu_item_id
JOIN nb_olap.dim_restaurant dr
  ON dr.restaurant_code = o.restaurant_code
 AND o.order_time >= dr.valid_from
 AND o.order_time <  dr.valid_to
JOIN nb_olap.dim_menu_item dmi ON dmi.item_code = mi.item_code
JOIN nb_olap.dim_date dd ON dd.full_date = o.order_time::DATE
WHERE o.order_status = 'DELIVERED'
  AND o.payment_status = 'PAID'
GROUP BY dd.date_key, dr.restaurant_key, dmi.menu_item_key;

INSERT INTO nb_olap.fact_item_sales_daily
(date_key, restaurant_key, menu_item_key, orders_count, quantity_sold, gross_revenue)
SELECT date_key, restaurant_key, menu_item_key, orders_count, quantity_sold, gross_revenue
FROM etl_fact_item_src
ON CONFLICT (date_key, restaurant_key, menu_item_key) DO UPDATE
SET orders_count = EXCLUDED.orders_count,
    quantity_sold = EXCLUDED.quantity_sold,
    gross_revenue = EXCLUDED.gross_revenue
WHERE (nb_olap.fact_item_sales_daily.orders_count, nb_olap.fact_item_sales_daily.quantity_sold,
       nb_olap.fact_item_sales_daily.gross_revenue)
      IS DISTINCT FROM
      (EXCLUDED.orders_count, EXCLUDED.quantity_sold,
       EXCLUDED.gross_revenue);

DELETE FROM nb_olap.fact_item_sales_daily f
WHERE NOT EXISTS (SELECT 1 FROM etl_fact_item_src s
                  WHERE s.date_key = f.date_key
                    AND s.restaurant_key = f.restaurant_key
                    AND s.menu_item_key = f.menu_item_key);

-- 11. Publish report: rejected orders of this run (0 rows = all orders are in the facts).
SELECT order_code AS rejected_order, reason FROM etl_rejects ORDER BY 1;

COMMIT;
