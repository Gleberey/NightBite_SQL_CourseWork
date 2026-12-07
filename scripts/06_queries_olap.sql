-- NightBite Course Work
-- 06_queries_olap.sql
-- OLAP insight queries based on DWH aggregated facts.
-- total_revenue = DELIVERED + PAID orders (same definition as the OLTP queries in 05).

-- Q1. Monthly revenue and completed orders by restaurant.
SELECT d.year_number,
       d.month_number,
       r.restaurant_name,
       SUM(f.total_revenue) AS revenue,
       SUM(f.completed_orders) AS completed_orders,
       SUM(f.refunded_amount) AS refunded_amount
FROM nb_olap.fact_order_daily f
JOIN nb_olap.dim_date d ON d.date_key = f.date_key
JOIN nb_olap.dim_restaurant r ON r.restaurant_key = f.restaurant_key
GROUP BY d.year_number, d.month_number, r.restaurant_name
ORDER BY d.year_number, d.month_number, revenue DESC;

-- Q2. Top menu categories by sold quantity and gross revenue (delivered and paid orders).
SELECT mc.menu_category_name,
       SUM(f.quantity_sold) AS quantity_sold,
       SUM(f.gross_revenue) AS gross_revenue
FROM nb_olap.fact_item_sales_daily f
JOIN nb_olap.dim_menu_item mi ON mi.menu_item_key = f.menu_item_key
JOIN nb_olap.dim_menu_category mc ON mc.menu_category_key = mi.menu_category_key
GROUP BY mc.menu_category_name
ORDER BY gross_revenue DESC;

-- Q3. Revenue and average order value by customer city.
SELECT c.city_name,
       c.country_name,
       SUM(f.total_orders) AS total_orders,
       SUM(f.revenue_orders) AS revenue_orders,
       SUM(f.total_revenue) AS total_revenue,
       ROUND(SUM(f.total_revenue) / NULLIF(SUM(f.revenue_orders), 0), 2) AS avg_order_value
FROM nb_olap.fact_order_daily f
JOIN nb_olap.dim_city c ON c.city_key = f.customer_city_key
GROUP BY c.city_name, c.country_name
ORDER BY total_revenue DESC;
