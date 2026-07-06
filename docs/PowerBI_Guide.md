# NightBite Power BI Report Guide

Report title: **NightBite Food Delivery Analytics**

## 1. Connect to data

In Power BI Desktop:

1. Get Data -> PostgreSQL database.
2. Server: your PostgreSQL server, for example `localhost`.
3. Database: `nightbite_coursework`.
4. Select these tables from schema `nb_olap`:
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

Create these DAX measures:

```DAX
Total Revenue = SUM(fact_order_daily[total_revenue])
Total Orders = SUM(fact_order_daily[total_orders])
Completed Orders = SUM(fact_order_daily[completed_orders])
Cancelled Orders = SUM(fact_order_daily[cancelled_orders])
Average Order Value = DIVIDE([Total Revenue], [Total Orders])
Quantity Sold = SUM(fact_item_sales_daily[quantity_sold])
Item Revenue = SUM(fact_item_sales_daily[gross_revenue])
```

## 4. Required slicers

Use at least two slicers:

1. Year / Month slicer from `dim_date[year_number]` and `dim_date[month_number]`.
2. Restaurant slicer from `dim_restaurant[restaurant_name]`.

Optional third slicer:

3. City slicer from `dim_city[city_name]`.

## 5. Required visual components

Create at least three visuals:

1. **Line chart**: Monthly revenue trend.
   - X-axis: `dim_date[month_number]`
   - Legend: `dim_date[year_number]`
   - Y-axis: `[Total Revenue]`

2. **Bar chart**: Revenue by restaurant.
   - Axis: `dim_restaurant[restaurant_name]`
   - Values: `[Total Revenue]`

3. **Column chart or donut chart**: Quantity sold by menu category.
   - Axis/Legend: `dim_menu_category[menu_category_name]`
   - Values: `[Quantity Sold]`

Useful additional cards:

- Card: `[Total Revenue]`
- Card: `[Total Orders]`
- Card: `[Average Order Value]`

## 6. What to write in the report

The dashboard shows how NightBite performs by month, restaurant, city and menu category. It helps answer which restaurants generate the highest revenue, which categories are sold most often, and how order activity changes over time.
