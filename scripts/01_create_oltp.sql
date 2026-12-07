-- NightBite Course Work
-- 01_create_oltp.sql
-- PostgreSQL script: creates OLTP database schema in 3NF.

DROP SCHEMA IF EXISTS nb_oltp CASCADE;
CREATE SCHEMA nb_oltp;
SET search_path TO nb_oltp;

-- Country is a separate table so that country_name depends only on its own key
-- (country_code). Keeping it inside city was a transitive dependency
-- city_id -> country_code -> country_name, i.e. a 3NF violation.
CREATE TABLE country (
    country_code   CHAR(2) PRIMARY KEY CHECK (country_code ~ '^[A-Z]{2}$'),
    country_name   VARCHAR(100) NOT NULL UNIQUE
);

CREATE TABLE city (
    city_id        SERIAL PRIMARY KEY,
    city_name      VARCHAR(100) NOT NULL,
    country_code   CHAR(2) NOT NULL REFERENCES country(country_code),
    CONSTRAINT uq_city UNIQUE (city_name, country_code)
);

CREATE TABLE customer (
    customer_id    SERIAL PRIMARY KEY,
    customer_code  VARCHAR(20) NOT NULL UNIQUE,
    first_name     VARCHAR(80) NOT NULL,
    last_name      VARCHAR(80) NOT NULL,
    email          VARCHAR(150) NOT NULL UNIQUE,
    phone          VARCHAR(30) NOT NULL,
    created_at     TIMESTAMP NOT NULL DEFAULT CURRENT_TIMESTAMP
);

CREATE TABLE address (
    address_id     SERIAL PRIMARY KEY,
    customer_id    INT NOT NULL REFERENCES customer(customer_id),
    city_id        INT NOT NULL REFERENCES city(city_id),
    street         VARCHAR(150) NOT NULL,
    house_number   VARCHAR(20) NOT NULL,
    postal_code    VARCHAR(20),
    address_label  VARCHAR(50) NOT NULL DEFAULT 'Home',
    CONSTRAINT uq_customer_address_label UNIQUE (customer_id, address_label)
);

CREATE TABLE restaurant (
    restaurant_id     SERIAL PRIMARY KEY,
    restaurant_code   VARCHAR(20) NOT NULL UNIQUE,
    restaurant_name   VARCHAR(120) NOT NULL,
    city_id           INT NOT NULL REFERENCES city(city_id),
    street            VARCHAR(150) NOT NULL,
    phone             VARCHAR(30) NOT NULL,
    email             VARCHAR(150) NOT NULL UNIQUE,
    opened_date       DATE NOT NULL,
    is_active         BOOLEAN NOT NULL DEFAULT TRUE
);

CREATE TABLE restaurant_category (
    category_id    SERIAL PRIMARY KEY,
    category_name  VARCHAR(80) NOT NULL UNIQUE
);

CREATE TABLE restaurant_category_link (
    restaurant_id  INT NOT NULL REFERENCES restaurant(restaurant_id) ON DELETE CASCADE,
    category_id    INT NOT NULL REFERENCES restaurant_category(category_id) ON DELETE CASCADE,
    PRIMARY KEY (restaurant_id, category_id)
);

CREATE TABLE menu_category (
    menu_category_id    SERIAL PRIMARY KEY,
    menu_category_name  VARCHAR(80) NOT NULL UNIQUE
);

CREATE TABLE menu_item (
    menu_item_id        SERIAL PRIMARY KEY,
    item_code           VARCHAR(20) NOT NULL UNIQUE,
    restaurant_id       INT NOT NULL REFERENCES restaurant(restaurant_id),
    menu_category_id    INT NOT NULL REFERENCES menu_category(menu_category_id),
    item_name           VARCHAR(120) NOT NULL,
    price               NUMERIC(10,2) NOT NULL CHECK (price > 0),
    is_available        BOOLEAN NOT NULL DEFAULT TRUE
);

CREATE TABLE courier (
    courier_id      SERIAL PRIMARY KEY,
    courier_code    VARCHAR(20) NOT NULL UNIQUE,
    first_name      VARCHAR(80) NOT NULL,
    last_name       VARCHAR(80) NOT NULL,
    phone           VARCHAR(30) NOT NULL UNIQUE,
    transport_type  VARCHAR(30) NOT NULL CHECK (transport_type IN ('Bike','Scooter','Car')),
    hire_date       DATE NOT NULL,
    is_active       BOOLEAN NOT NULL DEFAULT TRUE
);

CREATE TABLE app_order (
    order_id             SERIAL PRIMARY KEY,
    order_code           VARCHAR(20) NOT NULL UNIQUE,
    customer_id          INT NOT NULL REFERENCES customer(customer_id),
    restaurant_id        INT NOT NULL REFERENCES restaurant(restaurant_id),
    delivery_address_id  INT NOT NULL REFERENCES address(address_id),
    courier_id           INT REFERENCES courier(courier_id),
    order_time           TIMESTAMP NOT NULL,
    delivered_time       TIMESTAMP,
    order_status         VARCHAR(30) NOT NULL CHECK (order_status IN ('NEW','IN_PROGRESS','DELIVERED','CANCELLED')),
    CONSTRAINT chk_delivered_after_order CHECK (delivered_time IS NULL OR delivered_time >= order_time)
);

CREATE TABLE order_item (
    order_item_id  SERIAL PRIMARY KEY,
    order_id       INT NOT NULL REFERENCES app_order(order_id) ON DELETE CASCADE,
    menu_item_id   INT NOT NULL REFERENCES menu_item(menu_item_id),
    quantity       INT NOT NULL CHECK (quantity > 0),
    -- Price at the moment the order was placed. It is captured once and is never
    -- overwritten by later menu price changes (see 02_load_csv_oltp.sql).
    unit_price     NUMERIC(10,2) NOT NULL CHECK (unit_price > 0),
    CONSTRAINT uq_order_item UNIQUE (order_id, menu_item_id)
);

CREATE TABLE payment (
    payment_id      SERIAL PRIMARY KEY,
    payment_code    VARCHAR(30) NOT NULL UNIQUE,
    order_id         INT NOT NULL UNIQUE REFERENCES app_order(order_id) ON DELETE CASCADE,
    payment_method   VARCHAR(30) NOT NULL CHECK (payment_method IN ('CARD','CASH','PAYPAL')),
    payment_status   VARCHAR(30) NOT NULL CHECK (payment_status IN ('PENDING','PAID','REFUNDED','FAILED')),
    amount           NUMERIC(10,2) NOT NULL CHECK (amount >= 0),
    paid_at          TIMESTAMP
);

CREATE TABLE review (
    review_id      SERIAL PRIMARY KEY,
    order_id       INT NOT NULL UNIQUE REFERENCES app_order(order_id) ON DELETE CASCADE,
    rating         INT NOT NULL CHECK (rating BETWEEN 1 AND 5),
    comment_text   TEXT,
    created_at     TIMESTAMP NOT NULL DEFAULT CURRENT_TIMESTAMP
);
