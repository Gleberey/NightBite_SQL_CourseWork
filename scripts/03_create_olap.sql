-- NightBite Course Work
-- 03_create_olap.sql
-- PostgreSQL script: creates the snowflake OLAP / DWH schema nb_olap.
-- Note: nb_olap is a separate schema; it lives in the same PostgreSQL database as nb_oltp
-- (see README, section "Separate OLAP database").

DROP SCHEMA IF EXISTS nb_olap CASCADE;
CREATE SCHEMA nb_olap;
SET search_path TO nb_olap;

CREATE TABLE dim_date (
    date_key      INT PRIMARY KEY,
    full_date     DATE NOT NULL UNIQUE,
    day_number    INT NOT NULL,
    week_number   INT NOT NULL,
    month_number  INT NOT NULL,
    month_name    VARCHAR(20) NOT NULL,
    quarter_num   INT NOT NULL,
    year_number   INT NOT NULL
);

CREATE TABLE dim_city (
    city_key      SERIAL PRIMARY KEY,
    city_name     VARCHAR(100) NOT NULL,
    country_code  CHAR(2) NOT NULL,
    country_name  VARCHAR(100) NOT NULL,
    CONSTRAINT uq_dim_city UNIQUE (city_name, country_code)
);

CREATE TABLE dim_customer (
    customer_key   SERIAL PRIMARY KEY,
    customer_code  VARCHAR(20) NOT NULL UNIQUE,
    full_name      VARCHAR(180) NOT NULL,
    email          VARCHAR(150) NOT NULL,
    city_key       INT REFERENCES dim_city(city_key)
);

-- SCD Type 2 dimension. Restaurant history is preserved when city/name changes.
-- Validity is a half-open interval [valid_from, valid_to) of TIMESTAMPs:
-- * the first version starts at 1900-01-01, so all orders before the first change belong to it;
-- * a change detected by an ETL run closes the old version at the ETL load timestamp and opens
--   the new version at the same timestamp, so versions never overlap and have no gaps;
-- * several changes on the same day are separate versions because every ETL run has its own
--   timestamp (a run with a timestamp not later than the current version is refused).
CREATE TABLE dim_restaurant (
    restaurant_key   SERIAL PRIMARY KEY,
    restaurant_code  VARCHAR(20) NOT NULL,
    restaurant_name  VARCHAR(120) NOT NULL,
    city_key         INT NOT NULL REFERENCES dim_city(city_key),
    source_hash      CHAR(32) NOT NULL,
    valid_from       TIMESTAMP NOT NULL,
    valid_to         TIMESTAMP NOT NULL,
    is_current       BOOLEAN NOT NULL,
    CONSTRAINT uq_restaurant_scd UNIQUE (restaurant_code, valid_from),
    CONSTRAINT uq_restaurant_scd_end UNIQUE (restaurant_code, valid_to),
    CONSTRAINT chk_restaurant_scd_interval CHECK (valid_from < valid_to),
    CONSTRAINT chk_restaurant_scd_current CHECK (is_current = (valid_to = TIMESTAMP '9999-12-31 00:00:00'))
);

-- Exactly one current version per restaurant.
CREATE UNIQUE INDEX uq_restaurant_one_current ON dim_restaurant (restaurant_code) WHERE is_current;

CREATE TABLE dim_restaurant_category (
    category_key   SERIAL PRIMARY KEY,
    category_name  VARCHAR(80) NOT NULL UNIQUE
);

CREATE TABLE bridge_restaurant_category (
    restaurant_key  INT NOT NULL REFERENCES dim_restaurant(restaurant_key),
    category_key    INT NOT NULL REFERENCES dim_restaurant_category(category_key),
    PRIMARY KEY (restaurant_key, category_key)
);

CREATE TABLE dim_menu_category (
    menu_category_key   SERIAL PRIMARY KEY,
    menu_category_name  VARCHAR(80) NOT NULL UNIQUE
);

CREATE TABLE dim_menu_item (
    menu_item_key      SERIAL PRIMARY KEY,
    item_code          VARCHAR(20) NOT NULL UNIQUE,
    restaurant_code    VARCHAR(20) NOT NULL,
    item_name          VARCHAR(120) NOT NULL,
    menu_category_key  INT NOT NULL REFERENCES dim_menu_category(menu_category_key),
    current_price      NUMERIC(10,2) NOT NULL
);

CREATE TABLE fact_order_daily (
    date_key            INT NOT NULL REFERENCES dim_date(date_key),
    restaurant_key      INT NOT NULL REFERENCES dim_restaurant(restaurant_key),
    customer_city_key   INT REFERENCES dim_city(city_key),
    total_orders        INT NOT NULL,
    completed_orders    INT NOT NULL,
    cancelled_orders    INT NOT NULL,
    distinct_customers  INT NOT NULL,
    -- Metric definitions (the same definitions are used by the OLTP queries in 05):
    -- gross_order_value = value of ALL orders placed (any status), sum(quantity * unit_price)
    -- total_revenue     = net revenue: value of DELIVERED orders whose payment is PAID
    -- refunded_amount   = value of orders whose payment is REFUNDED
    -- revenue_orders    = number of DELIVERED + PAID orders
    -- avg_order_value   = total_revenue / revenue_orders (0 if none)
    revenue_orders      INT NOT NULL,
    gross_order_value   NUMERIC(12,2) NOT NULL,
    total_revenue       NUMERIC(12,2) NOT NULL,
    refunded_amount     NUMERIC(12,2) NOT NULL,
    avg_order_value     NUMERIC(12,2) NOT NULL,
    PRIMARY KEY (date_key, restaurant_key, customer_city_key),
    CONSTRAINT chk_fact_order_counts CHECK (total_orders > 0 AND completed_orders + cancelled_orders <= total_orders
                                            AND revenue_orders <= completed_orders),
    CONSTRAINT chk_fact_order_money CHECK (total_revenue >= 0 AND refunded_amount >= 0
                                           AND total_revenue + refunded_amount <= gross_order_value)
);

CREATE TABLE fact_item_sales_daily (
    date_key          INT NOT NULL REFERENCES dim_date(date_key),
    restaurant_key    INT NOT NULL REFERENCES dim_restaurant(restaurant_key),
    menu_item_key     INT NOT NULL REFERENCES dim_menu_item(menu_item_key),
    orders_count      INT NOT NULL,
    quantity_sold     INT NOT NULL,
    -- Only DELIVERED + PAID orders (same revenue definition as fact_order_daily.total_revenue),
    -- so SUM(gross_revenue) here = SUM(total_revenue) in fact_order_daily.
    gross_revenue     NUMERIC(12,2) NOT NULL,
    PRIMARY KEY (date_key, restaurant_key, menu_item_key),
    CONSTRAINT chk_fact_item CHECK (orders_count > 0 AND quantity_sold > 0 AND gross_revenue >= 0)
);
