-- NightBite Course Work
-- tests/assert_consistency.sql
-- Reconciliation checks OLTP <-> OLAP. Run after 04_etl_oltp_to_olap.sql:
--   psql -v ON_ERROR_STOP=1 -d nightbite_coursework -f tests/assert_consistency.sql
-- Prints one line per check (PASS/FAIL) and raises an error if any check fails.

DROP TABLE IF EXISTS pg_temp.nb_checks;
CREATE TEMP TABLE nb_checks (check_no INT, check_name TEXT, expected TEXT, actual TEXT);

WITH ord AS (   -- one row per OLTP order with its amount and payment status
    SELECT o.order_id, r.restaurant_code, o.order_status, p.payment_status, p.amount,
           (SELECT ROUND(SUM(oi.quantity * oi.unit_price), 2) FROM nb_oltp.order_item oi WHERE oi.order_id = o.order_id) AS items_amount
    FROM nb_oltp.app_order o
    JOIN nb_oltp.restaurant r ON r.restaurant_id = o.restaurant_id
    LEFT JOIN nb_oltp.payment p ON p.order_id = o.order_id
)
INSERT INTO nb_checks
SELECT 1, 'orders: OLTP count = SUM(fact_order_daily.total_orders)',
       (SELECT COUNT(*) FROM ord)::TEXT,
       (SELECT COALESCE(SUM(total_orders), 0) FROM nb_olap.fact_order_daily)::TEXT
UNION ALL
SELECT 2, 'cancelled orders: OLTP = OLAP',
       (SELECT COUNT(*) FROM ord WHERE order_status = 'CANCELLED')::TEXT,
       (SELECT COALESCE(SUM(cancelled_orders), 0) FROM nb_olap.fact_order_daily)::TEXT
UNION ALL
SELECT 3, 'net revenue (DELIVERED+PAID): OLTP = SUM(fact_order_daily.total_revenue)',
       (SELECT COALESCE(SUM(items_amount), 0) FROM ord WHERE order_status = 'DELIVERED' AND payment_status = 'PAID')::TEXT,
       (SELECT COALESCE(SUM(total_revenue), 0) FROM nb_olap.fact_order_daily)::TEXT
UNION ALL
SELECT 4, 'net revenue: fact_order_daily = fact_item_sales_daily',
       (SELECT COALESCE(SUM(total_revenue), 0) FROM nb_olap.fact_order_daily)::TEXT,
       (SELECT COALESCE(SUM(gross_revenue), 0) FROM nb_olap.fact_item_sales_daily)::TEXT
UNION ALL
SELECT 5, 'gross order value (all orders): OLTP = OLAP',
       (SELECT COALESCE(SUM(items_amount), 0) FROM ord)::TEXT,
       (SELECT COALESCE(SUM(gross_order_value), 0) FROM nb_olap.fact_order_daily)::TEXT
UNION ALL
SELECT 6, 'refunded amount: OLTP = OLAP',
       (SELECT COALESCE(SUM(items_amount), 0) FROM ord WHERE payment_status = 'REFUNDED')::TEXT,
       (SELECT COALESCE(SUM(refunded_amount), 0) FROM nb_olap.fact_order_daily)::TEXT
UNION ALL
SELECT 7, 'quantity sold (DELIVERED+PAID): OLTP = OLAP',
       (SELECT COALESCE(SUM(oi.quantity), 0) FROM nb_oltp.order_item oi JOIN ord ON ord.order_id = oi.order_id
         WHERE ord.order_status = 'DELIVERED' AND ord.payment_status = 'PAID')::TEXT,
       (SELECT COALESCE(SUM(quantity_sold), 0) FROM nb_olap.fact_item_sales_daily)::TEXT
UNION ALL
SELECT 8, 'net revenue per restaurant: number of restaurants with OLTP <> OLAP',
       '0',
       (SELECT COUNT(*) FROM (
            SELECT restaurant_code, SUM(items_amount) FILTER (WHERE order_status = 'DELIVERED' AND payment_status = 'PAID') AS v
            FROM ord GROUP BY restaurant_code) a
        FULL JOIN (
            SELECT r.restaurant_code, SUM(f.total_revenue) AS v
            FROM nb_olap.fact_order_daily f JOIN nb_olap.dim_restaurant r ON r.restaurant_key = f.restaurant_key
            GROUP BY r.restaurant_code) b USING (restaurant_code)
        WHERE COALESCE(a.v, 0) <> COALESCE(b.v, 0))::TEXT
UNION ALL
SELECT 9, 'payments: orders whose payment amount <> sum of order items (or no payment)',
       '0',
       (SELECT COUNT(*) FROM ord WHERE amount IS DISTINCT FROM items_amount)::TEXT
UNION ALL
SELECT 10, 'SCD2: OLTP restaurants without exactly one current version',
       '0',
       (SELECT COUNT(*) FROM nb_oltp.restaurant r
         WHERE (SELECT COUNT(*) FROM nb_olap.dim_restaurant d WHERE d.restaurant_code = r.restaurant_code AND d.is_current) <> 1)::TEXT
UNION ALL
SELECT 11, 'SCD2: overlapping versions of the same restaurant',
       '0',
       (SELECT COUNT(*) FROM nb_olap.dim_restaurant a JOIN nb_olap.dim_restaurant b
           ON a.restaurant_code = b.restaurant_code AND a.restaurant_key < b.restaurant_key
          AND a.valid_from < b.valid_to AND b.valid_from < a.valid_to)::TEXT
UNION ALL
SELECT 12, 'SCD2: gaps in history (version end <> next version start) or first version not from 1900',
       '0',
       (SELECT COUNT(*) FROM (
            SELECT valid_from, valid_to,
                   LEAD(valid_from) OVER (PARTITION BY restaurant_code ORDER BY valid_from) AS next_from,
                   ROW_NUMBER() OVER (PARTITION BY restaurant_code ORDER BY valid_from) AS rn
            FROM nb_olap.dim_restaurant) x
        WHERE (next_from IS NOT NULL AND next_from <> valid_to)
           OR (rn = 1 AND valid_from <> TIMESTAMP '1900-01-01'))::TEXT
UNION ALL
SELECT 13, 'SCD2: current version differs from OLTP (name or city)',
       '0',
       (SELECT COUNT(*) FROM nb_oltp.restaurant r
          JOIN nb_oltp.city ci ON ci.city_id = r.city_id
          JOIN nb_olap.dim_restaurant d ON d.restaurant_code = r.restaurant_code AND d.is_current
          JOIN nb_olap.dim_city dc ON dc.city_key = d.city_key
         WHERE d.restaurant_name <> r.restaurant_name OR dc.city_name <> ci.city_name OR dc.country_code <> ci.country_code)::TEXT
UNION ALL
SELECT 14, 'facts: order fact rows pointing to a restaurant version not valid on that date',
       '0',
       (SELECT COUNT(*) FROM nb_olap.fact_order_daily f
          JOIN nb_olap.dim_restaurant d ON d.restaurant_key = f.restaurant_key
          JOIN nb_olap.dim_date dd ON dd.date_key = f.date_key
         WHERE dd.full_date + 1 <= d.valid_from OR dd.full_date >= d.valid_to)::TEXT
UNION ALL
SELECT 15, 'bridge: current restaurant versions without a category',
       '0',
       (SELECT COUNT(*) FROM nb_olap.dim_restaurant d WHERE d.is_current
          AND NOT EXISTS (SELECT 1 FROM nb_olap.bridge_restaurant_category b WHERE b.restaurant_key = d.restaurant_key))::TEXT
UNION ALL
SELECT 16, 'dim_date: month names with trailing spaces',
       '0',
       (SELECT COUNT(*) FROM nb_olap.dim_date WHERE month_name <> TRIM(month_name))::TEXT;

SELECT check_no, CASE WHEN expected = actual THEN 'PASS' ELSE 'FAIL' END AS result,
       check_name, expected, actual
FROM nb_checks ORDER BY check_no;

DO $$
DECLARE n INT;
BEGIN
    SELECT COUNT(*) INTO n FROM nb_checks WHERE expected IS DISTINCT FROM actual;
    IF n > 0 THEN
        RAISE EXCEPTION 'assert_consistency: % check(s) FAILED', n;
    END IF;
    RAISE NOTICE 'assert_consistency: all checks PASSED';
END $$;
