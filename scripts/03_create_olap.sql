-- NightBite Course Work
-- 03_create_olap.sql
-- PostgreSQL script: creates a separate snowflake OLAP / DWH schema.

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
CREATE TABLE dim_restaurant (
    restaurant_key   SERIAL PRIMARY KEY,
    restaurant_code  VARCHAR(20) NOT NULL,
    restaurant_name  VARCHAR(120) NOT NULL,
    city_key         INT NOT NULL REFERENCES dim_city(city_key),
    source_hash      CHAR(32) NOT NULL,
    valid_from       DATE NOT NULL,
    valid_to         DATE NOT NULL,
    is_current       BOOLEAN NOT NULL,
    CONSTRAINT uq_restaurant_scd UNIQUE (restaurant_code, valid_from)
);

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
    total_revenue       NUMERIC(12,2) NOT NULL,
    avg_order_value     NUMERIC(12,2) NOT NULL,
    PRIMARY KEY (date_key, restaurant_key, customer_city_key)
);

CREATE TABLE fact_item_sales_daily (
    date_key          INT NOT NULL REFERENCES dim_date(date_key),
    restaurant_key    INT NOT NULL REFERENCES dim_restaurant(restaurant_key),
    menu_item_key     INT NOT NULL REFERENCES dim_menu_item(menu_item_key),
    orders_count      INT NOT NULL,
    quantity_sold     INT NOT NULL,
    gross_revenue     NUMERIC(12,2) NOT NULL,
    PRIMARY KEY (date_key, restaurant_key, menu_item_key)
);
