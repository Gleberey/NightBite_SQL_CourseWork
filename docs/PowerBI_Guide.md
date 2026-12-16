# NightBite Power BI Report Guide

Report title: **NightBite Food Delivery Analytics**

## 1. Connect to data

Open `docs/sql.pbix` in Power BI Desktop. The report imports ten tables from `nb_olap` on PostgreSQL at `localhost:5432`. The database is `nightbite_defense`. Follow the README for a fresh installation. On an existing installation, run the consistency checks before refreshing.

Each query starts with `PostgreSQL.Database("localhost", "nightbite_defense", [CreateNavigationProperties=false])`. This disables automatic navigation columns. Model relationships remain explicit. If prompted, enter database credentials locally. For another installation, change the source for all ten queries and check the schema before saving.

Imported tables include `dim_customer` and the following nine tables.

   - `fact_order_daily`
   - `fact_item_sales_daily`
   - `dim_date`
   - `dim_restaurant`
   - `dim_city`
   - `dim_menu_item`
   - `dim_menu_category`
   - `bridge_restaurant_category`
   - `dim_restaurant_category`

## 2. Relationships

Create or check relationships:

- `fact_order_daily[date_key]` -> `dim_date[date_key]`
- `fact_order_daily[restaurant_key]` -> `dim_restaurant[restaurant_key]`
- `fact_order_daily[customer_city_key]` -> `dim_city[city_key]`
- `fact_item_sales_daily[date_key]` -> `dim_date[date_key]`
- `fact_item_sales_daily[restaurant_key]` -> `dim_restaurant[restaurant_key]`
- `fact_item_sales_daily[menu_item_key]` -> `dim_menu_item[menu_item_key]`
- `dim_menu_item[menu_category_key]` -> `dim_menu_category[menu_category_key]`

## 3. Measures

The report contains these DAX measures.

```DAX
Total Revenue = SUM('nb_olap fact_order_daily'[total_revenue])
Total Orders = SUM('nb_olap fact_order_daily'[total_orders])
Completed Orders = SUM('nb_olap fact_order_daily'[completed_orders])
Cancelled Orders = SUM('nb_olap fact_order_daily'[cancelled_orders])
Revenue Orders = SUM('nb_olap fact_order_daily'[revenue_orders])
Gross Order Value = SUM('nb_olap fact_order_daily'[gross_order_value])
Refunded Amount = SUM('nb_olap fact_order_daily'[refunded_amount])
Average Order Value = DIVIDE([Total Revenue], [Revenue Orders])
Quantity Sold = SUM('nb_olap fact_item_sales_daily'[quantity_sold])
Items Revenue = SUM('nb_olap fact_item_sales_daily'[gross_revenue])
```

Metric definitions (the same in the OLTP queries and in the DWH):

- `total_revenue` - net revenue: orders with status DELIVERED and payment PAID.
- `gross_order_value` - value of all placed orders, any status.
- `refunded_amount` - value of orders whose payment was REFUNDED.
- `revenue_orders` - number of DELIVERED + PAID orders (denominator of the average order value).

Note: `dim_restaurant` is SCD Type 2. After a restaurant is renamed, a slicer on
`restaurant_name` shows the old and the new name; facts stay on the version that was valid
when the order was placed.

## 4. Delivery overview

The Restaurant and Year slicers default to All. The five cards show Total Revenue, Total Orders, Revenue Orders, Average Order Value and Quantity Sold. The month chart sorts month_name by month_number. The other visuals compare revenue by restaurant, quantity by menu category and revenue by delivery city on Azure Maps.

## 5. Refresh checks

This report loads tables sequentially. In Power BI Desktop, open **File → Options and settings → Options → Current File → Data Load**. Under **Parallel loading of tables**, keep **One (disable parallel loading)** selected. With the default setting, the first refresh in a new Desktop process intermittently reported a cyclic reference. Test the first refresh after reopening the file. A successful retry alone can hide this issue.

1. Select **Home → Refresh** and wait for all queries to finish. A failed refresh can leave cached figures visible.
2. Check 1,705.20 revenue, 70 orders, 58 revenue orders, 29.40 average order value and 224 units. Items Revenue should also be 1,705.20.
3. Select Burger Lab and 2026. Expect 434.60 revenue, 15 orders, 15 revenue orders, 28.97 average order value and 55 units.
4. Reset both slicers to All, save, close Desktop, reopen the PBIX and refresh again. If a column is missing, verify that all queries use the same current database and that scripts 03 and 04 were applied during initial setup. Avoid rebuilding populated schemas.
