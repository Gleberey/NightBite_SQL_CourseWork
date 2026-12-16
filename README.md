# NightBite SQL Course Work

Topic: **NightBite — Online Food Delivery Application**

This repository contains a complete SQL course work package for a food delivery application database.

## Main idea
NightBite stores customers, addresses, restaurants, menus, orders, payments, couriers and reviews in an OLTP database (schema `nb_oltp`, 3NF, 14 tables). A separate OLAP/DWH schema `nb_olap` (snowflake, 2 aggregated fact tables, SCD Type 2 restaurant dimension, bridge table restaurant-category) is used to analyze revenue, order volume, restaurant performance, city performance and item sales.

## Folder structure

- `data/` — 5 CSV files with initial data. They contain only natural/business keys, no surrogate database IDs. Reviews are optional columns of `orders.csv` (`review_rating`, `review_comment`, `review_created_at`).
- `scripts/01_create_oltp.sql` — creates OLTP schema `nb_oltp`.
- `scripts/02_load_csv_oltp.sql` — rerunnable CSV loading script (staging, validation with rejects, upsert).
- `scripts/03_create_olap.sql` — creates OLAP/DWH schema `nb_olap`.
- `scripts/04_etl_oltp_to_olap.sql` — rerunnable ETL script from OLTP to OLAP.
- `scripts/05_queries_oltp.sql` — 3 analytical queries based on OLTP.
- `scripts/06_queries_olap.sql` — 3 analytical queries based on OLAP.
- `scripts/07_separate_dwh_fdw.sql` — optional: connects a separate DWH database to the OLTP database (`postgres_fdw`).
- `tests/assert_consistency.sql` — OLTP ↔ OLAP reconciliation checks (fails if any check fails).
- `schemas/` — OLTP and OLAP schema pictures and DOT sources.
- `docs/NightBite_Implementation.docx` / `.doc` — implementation document (OLTP, OLAP, keys, ETL, queries, Power BI, run order).
- `docs/NightBite_CourseWork_Report.docx` — original course work report.
- `docs/PowerBI_Guide.md` — guide for the Power BI report, `docs/sql.pbix` — Power BI report.

## How to run

For a fresh installation, create an empty PostgreSQL database on localhost (port 5432). Scripts 01 and 03 drop and rebuild their schemas. If the defense database is already populated, skip setup and run the consistency checks first.

```sql
CREATE DATABASE nightbite_defense;
```

Then run from the project root (Windows PowerShell or bash; `ON_ERROR_STOP` stops at the first error):

```bash
psql -v ON_ERROR_STOP=1 -d nightbite_defense -f scripts/01_create_oltp.sql
psql -v ON_ERROR_STOP=1 -d nightbite_defense -f scripts/02_load_csv_oltp.sql
psql -v ON_ERROR_STOP=1 -d nightbite_defense -f scripts/03_create_olap.sql
psql -v ON_ERROR_STOP=1 -d nightbite_defense -f scripts/04_etl_oltp_to_olap.sql
psql -v ON_ERROR_STOP=1 -d nightbite_defense -f tests/assert_consistency.sql
psql -d nightbite_defense -f scripts/05_queries_oltp.sql
psql -d nightbite_defense -f scripts/06_queries_olap.sql
```

Important: run `02_load_csv_oltp.sql` from the project root because it uses paths like `data/customers.csv`.

`01` and `03` recreate their schemas (first installation). `02` and `04` are rerunnable: run them again at any time — unchanged rows are not rewritten, new and changed rows are applied.

## Rerunnable loading

- `02` loads CSV into `stage_nightbite`, writes invalid orders to `stage_nightbite.load_rejects` (shown at the end of the run) and upserts the rest with `ON CONFLICT ... DO UPDATE ... WHERE ... IS DISTINCT FROM`. Everything runs in one transaction.
- `order_item.unit_price` is the price at the time of the order. It is set when an order line is loaded for the first time and is not changed when the menu price in `menu_items.csv` changes later; payments keep their amounts.

## Metric definitions

The same definitions are used in OLTP queries (`05`) and in the DWH (`04`, `06`):

| Metric | Definition |
|---|---|
| `total_revenue` (net revenue) | sum of `quantity * unit_price` of orders with `order_status = 'DELIVERED'` and `payment_status = 'PAID'` |
| `gross_order_value` | sum of `quantity * unit_price` of all orders, any status |
| `refunded_amount` | sum of `quantity * unit_price` of orders with `payment_status = 'REFUNDED'` |
| `revenue_orders` / `avg_order_value` | number of DELIVERED + PAID orders / `total_revenue` divided by it |
| `fact_item_sales_daily` | only DELIVERED + PAID orders, so its `gross_revenue` equals `total_revenue` |

With the CSV data: net revenue 1705.20, gross order value 2014.40, refunded 132.80 (70 orders).

## SCD Type 2 (`nb_olap.dim_restaurant`)

- Tracked attributes: restaurant name and city (`source_hash`).
- Validity is a half-open interval `[valid_from, valid_to)` of timestamps. The first version starts at `1900-01-01`; a change found by an ETL run closes the old version and opens the new one at the ETL timestamp. Several changes on the same day give several versions.
- Facts are linked to the version valid at `order_time`, so history is not moved or duplicated after a change.
- The ETL timestamp is the time of the run. For a demonstration it can be fixed:

```powershell
$env:PGOPTIONS = "-c nightbite.etl_ts=2026-12-08T10:00:00"
psql -v ON_ERROR_STOP=1 -d nightbite_defense -f scripts/04_etl_oltp_to_olap.sql
Remove-Item Env:PGOPTIONS
```

A run whose timestamp is not later than the current version of a changed restaurant is refused and the whole ETL transaction is rolled back.

## Separate OLAP database (optional deployment)

By default (commands above) `nb_oltp` and `nb_olap` are separate schemas of one database. The same scripts can also run with the OLTP and the DWH in two separate PostgreSQL databases; the DWH reads the OLTP through `postgres_fdw` (`scripts/07_separate_dwh_fdw.sql` imports `nb_oltp` as foreign tables, nothing else changes):

```bash
psql -c "CREATE DATABASE nightbite_oltp"
psql -c "CREATE DATABASE nightbite_dwh"
psql -v ON_ERROR_STOP=1 -d nightbite_oltp -f scripts/01_create_oltp.sql
psql -v ON_ERROR_STOP=1 -d nightbite_oltp -f scripts/02_load_csv_oltp.sql
psql -v ON_ERROR_STOP=1 -d nightbite_dwh -v oltp_host=localhost -v oltp_port=5432 -v oltp_db=nightbite_oltp -v oltp_user=postgres -v oltp_password=<password> -f scripts/07_separate_dwh_fdw.sql
psql -v ON_ERROR_STOP=1 -d nightbite_dwh -f scripts/03_create_olap.sql
psql -v ON_ERROR_STOP=1 -d nightbite_dwh -f scripts/04_etl_oltp_to_olap.sql
psql -v ON_ERROR_STOP=1 -d nightbite_dwh -f tests/assert_consistency.sql
psql -d nightbite_oltp -f scripts/05_queries_oltp.sql
psql -d nightbite_dwh -f scripts/06_queries_olap.sql
```

The password is given on the command line and kept by PostgreSQL in the user mapping of `nightbite_dwh`; it is not stored in the repository. `postgres_fdw` is part of the standard PostgreSQL installation. In this mode Power BI must use the database `nightbite_dwh` (Transform data → Data source settings → Change Source).

## Power BI

Open `docs/sql.pbix` in Power BI Desktop. All ten Import queries use `localhost:5432/nightbite_defense` and schema `nb_olap`. Run **Home → Refresh** after the ETL. With both slicers set to All, verify 70 orders, 58 revenue orders, 1,705.20 total revenue, 29.40 average order value and 224 units sold. See [the Power BI guide](docs/PowerBI_Guide.md).
