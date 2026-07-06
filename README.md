# NightBite SQL Course Work

Topic: **NightBite — Online Food Delivery Application**

This repository contains a complete SQL course work package for a food delivery application database.

## Main idea
NightBite stores customers, addresses, restaurants, menus, orders, payments, couriers and reviews in an OLTP database. A separate OLAP/DWH schema is used to analyze revenue, order volume, restaurant performance, city performance and item sales.

## Folder structure

- `data/` — CSV files with initial data. They contain only natural/business keys, no surrogate database IDs.
- `scripts/01_create_oltp.sql` — creates OLTP schema `nb_oltp`.
- `scripts/02_load_csv_oltp.sql` — rerunnable CSV loading script.
- `scripts/03_create_olap.sql` — creates OLAP/DWH schema `nb_olap`.
- `scripts/04_etl_oltp_to_olap.sql` — rerunnable ETL script from OLTP to OLAP.
- `scripts/05_queries_oltp.sql` — 3 analytical queries based on OLTP.
- `scripts/06_queries_olap.sql` — 3 analytical queries based on OLAP.
- `schemas/` — OLTP and OLAP schema pictures and DOT sources.
- `docs/NightBite_CourseWork_Report.docx` — course work report.
- `docs/PowerBI_Guide.md` — quick guide for building the Power BI report.

## How to run

Create a PostgreSQL database, for example:

```sql
CREATE DATABASE nightbite_coursework;
```

Then run from the project root:

```bash
psql -d nightbite_coursework -f scripts/01_create_oltp.sql
psql -d nightbite_coursework -f scripts/02_load_csv_oltp.sql
psql -d nightbite_coursework -f scripts/03_create_olap.sql
psql -d nightbite_coursework -f scripts/04_etl_oltp_to_olap.sql
psql -d nightbite_coursework -f scripts/05_queries_oltp.sql
psql -d nightbite_coursework -f scripts/06_queries_olap.sql
```

Important: run `02_load_csv_oltp.sql` from the project root because it uses paths like `data/customers.csv`.

## Power BI

Connect Power BI to the PostgreSQL database and load tables from `nb_olap`. Follow `docs/PowerBI_Guide.md`.
