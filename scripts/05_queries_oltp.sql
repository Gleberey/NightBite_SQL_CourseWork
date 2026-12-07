-- NightBite Course Work
-- 05_queries_oltp.sql
-- OLTP insight queries.
-- Revenue = orders with order_status = 'DELIVERED' and payment_status = 'PAID'
-- (the same definition as nb_olap.fact_order_daily.total_revenue).

-- Q1. Which restaurants generated the highest revenue and number of orders?
SELECT r.restaurant_name,
       COUNT(DISTINCT o.order_id) AS orders_count,
       ROUND(SUM(oi.quantity * oi.unit_price), 2) AS revenue
FROM nb_oltp.app_order o
JOIN nb_oltp.restaurant r ON r.restaurant_id = o.restaurant_id
JOIN nb_oltp.order_item oi ON oi.order_id = o.order_id
JOIN nb_oltp.payment p ON p.order_id = o.order_id
WHERE o.order_status = 'DELIVERED'
  AND p.payment_status = 'PAID'
GROUP BY r.restaurant_name
ORDER BY revenue DESC;

-- Q2. What is the order history and total spending of each customer?
SELECT c.customer_code,
       c.first_name || ' ' || c.last_name AS customer_name,
       COUNT(DISTINCT o.order_id) AS total_orders,
       ROUND(SUM(oi.quantity * oi.unit_price), 2) AS total_spent,
       MAX(o.order_time) AS last_order_time
FROM nb_oltp.customer c
JOIN nb_oltp.app_order o ON o.customer_id = c.customer_id
JOIN nb_oltp.order_item oi ON oi.order_id = o.order_id
JOIN nb_oltp.payment p ON p.order_id = o.order_id
WHERE o.order_status = 'DELIVERED'
  AND p.payment_status = 'PAID'
GROUP BY c.customer_code, customer_name
ORDER BY total_spent DESC;

-- Q3. Which menu categories are sold most often by month?
SELECT DATE_TRUNC('month', o.order_time)::DATE AS order_month,
       mc.menu_category_name,
       SUM(oi.quantity) AS quantity_sold,
       ROUND(SUM(oi.quantity * oi.unit_price), 2) AS revenue
FROM nb_oltp.app_order o
JOIN nb_oltp.order_item oi ON oi.order_id = o.order_id
JOIN nb_oltp.menu_item mi ON mi.menu_item_id = oi.menu_item_id
JOIN nb_oltp.menu_category mc ON mc.menu_category_id = mi.menu_category_id
JOIN nb_oltp.payment p ON p.order_id = o.order_id
WHERE o.order_status = 'DELIVERED'
  AND p.payment_status = 'PAID'
GROUP BY order_month, mc.menu_category_name
ORDER BY order_month, revenue DESC;
