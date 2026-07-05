CREATE TABLE IF NOT EXISTS customers AS
SELECT *
FROM read_csv_auto('data/olist_customers_dataset.csv');

CREATE TABLE IF NOT EXISTS geolocation AS
SELECT * FROM read_csv_auto('data/olist_geolocation_dataset.csv');

CREATE TABLE IF NOT EXISTS orders AS
SELECT * FROM read_csv_auto('data/olist_orders_dataset.csv');

CREATE TABLE IF NOT EXISTS order_items AS
SELECT * FROM read_csv_auto('data/olist_order_items_dataset.csv');

CREATE TABLE IF NOT EXISTS payments AS
SELECT * FROM read_csv_auto('data/olist_order_payments_dataset.csv');

CREATE TABLE IF NOT EXISTS reviews AS
SELECT * FROM read_csv_auto('data/olist_order_reviews_dataset.csv');

CREATE TABLE IF NOT EXISTS products AS
SELECT * FROM read_csv_auto('data/olist_products_dataset.csv');

CREATE TABLE IF NOT EXISTS sellers AS
SELECT * FROM read_csv_auto('data/olist_sellers_dataset.csv');

CREATE TABLE IF NOT EXISTS cat_names AS
SELECT * FROM read_csv_auto('data/product_category_name_translation.csv');

/*
Olist is a marketplace that connects thousands of small Brazillian
sellers with shoppers nationwide.
I am going to turn row CSVs into crisp, decision-ready insights using only DuckDB SQL
*/

/*
I am going to tackle:
-revenue and growth
-product and category performance
-geographic insights
*/

SELECT table_name
FROM information_schema.tables
WHERE table_schema = 'main';

SELECT 'cat_names' AS table_name, COUNT(*) AS row_count FROM main.cat_names
UNION ALL
SELECT 'customers', COUNT(*) AS row_count FROM main.customers
UNION ALL
SELECT 'geolocation', COUNT(*) AS row_count FROM main.geolocation
UNION ALL
SELECT 'order_items', COUNT(*) AS row_count FROM main.order_items
UNION ALL
SELECT 'oders', COUNT(*) AS row_count FROM main.orders
UNION ALL
SELECT 'payments', COUNT(*) AS row_count FROM main.payments
UNION ALL
SELECT 'products', COUNT(*) AS row_count FROM main.products
UNION ALL
SELECT 'reviews', COUNT(*) AS row_count FROM main.reviews
UNION ALL
SELECT 'sellers',COUNT(*) AS row_count FROM main.sellers;

/* Check duplicates in orders*/
SELECT order_id, COUNT(*) AS n
FROM main.orders
GROUP BY order_id
HAVING COUNT(*) > 1

/* Check duplicates in order-items*/
SELECT order_id, order_item_id, COUNT(*) AS n
FROM main.order_items
GROUP BY order_id, order_item_id
HAVING COUNT(*) > 1;

/* Check duplicates in payments*/
SELECT order_id, payment_sequential, COUNT(*) AS n
FROM main.payments
GROUP BY order_id, order_item_id
HAVING COUNT(*) > 1

CREATE VIEW clean_orders AS
SELECT * FROM main.orders;

CREATE VIEW clean_order_items AS
SELECT * FROM main.order_items;

CREATE VIEW clean_payments AS
SELECT * FROM main.payments;

-- Revenue and Growth
-- Tables used: clean_orders / clean_order_items

-- Monthly Revenue Trend

-- How many NULLs or negative prices exist
SELECT
  COUNT(*) AS rows_total,
  SUM(price IS NULL OR price < 0) AS rows_bad_price,
  SUM(o.order_approved_at IS NULL) as rows_missing_date
FROM clean_orders o
JOIN clean_order_items i USING(order_id)

CREATE OR REPLACE VIEW kpi1_clean_orders AS
SELECT *
FROM clean_orders
WHERE order_approved_at IS NOT NULL;

-- build order-level revenue (price summed per order)
WITH order_totals AS (
  SELECT o.order_id,
    SUM(oi.price) AS order_revenue
  FROM clean_orders o
  JOIN clean_order_items oi ON o.order_id = oi.order_id
  GROUP BY o.order_id
)
-- aggregate those order totals by calendar month
SELECT DATE_TRUNC('month', co.order_approved_at) AS month,
  ROUND(SUM(t.order_revenue), 2) AS total_revenue
FROM kpi1_clean_orders co
JOIN order_totals t USING (order_id)
GROUP by month
ORDER by month;

-- KPI1 results:
-- Sales ramp up steadily through 2017, peak in November (999k), dip in early 2018,
-- then rebound sharply-passing 1M in April-May 2018
-- The sustained climb through mid-2018 signals healthy demand growth ahead of the year-end peak season.

-- KPI 2 Year-over-Year Growth %

-- Annual revenue table
WITH annual_rev AS (
  SELECT
    EXTRACT(year FROM o.order_approved_at) AS yr,
    ROUND(SUM(oi.price), 2) AS total_revenue
  FROM clean_orders o
  JOIN clean_order_items oi ON o.order_id = oi.order_id
  WHERE o.order_approved_at IS NOT NULL
  GROUP BY yr
)

-- YoY % change: (current - prior) / prior
SELECT
  yr AS year,
  total_revenue,
  ROUND(
    100.0 * (total_revenue
            - LAG(total_revenue) OVER (ORDER BY yr))
    / NULLIF(LAG(total_revenue) OVER (ORDER BY yr), 0), 2
  ) AS yoy_growth_pct
  FROM annual_rev
  ORDER BY yr;

-- There are not the full months of data for each year
-- It would be fair to compare 2017 Jan-Sep with 2018 Jan-Sep

-- Revenue for Jan-Sep only (across 2017 and 2018)
WITH period_rev AS (
  SELECT
    EXTRACT(year FROM o.order_approved_at) AS yr,
    ROUND(SUM(oi.price), 2) AS total_revenue
  FROM clean_orders o
  JOIN clean_order_items oi ON o.order_id = oi.order_id
  WHERE o.order_approved_at IS NOT NULL
    AND EXTRACT(month FROM o.order_approved_at) BETWEEN 1 and 9
    AND EXTRACT(year FROM o.order_approved_at) IN (2017, 2018)
  GROUP BY yr

)

-- YoY % = (2018- 2017) / 2017
SELECT
  yr AS year,
  total_revenue,
  ROUND(
    100.0 * (total_revenue
             - LAG(total_revenue) OVER (ORDER BY yr))
    / NULLIF(LAG(total_revenue) OVER (ORDER BY yr), 0), 2
  ) AS yoy_growth_pct
FROM period_rev
ORDER BY yr;

-- KPI 2 results:
-- Revenue for Jan-SEp 2018 almost doubled versus the same period in 2017
-- rising from 3.72M to 7.39M , a 99& YoY increase
-- This surge confirms that the platforms is scaling rapidly even before the Q4 Shopping spike

-- KPI 3 - Average Order Value (AOV) Trend

-- Build montly order totals (revenue per order * month tag)
WITH order_totals AS (
  SELECT o.order_id,
    SUM(oi.price) AS order_revenue,
    DATE_TRUNC('month', o.order_approved_at) AS month
  FROM clean_orders o
  JOIN clean_order_items oi ON o.order_id = oi.order_id
  WHERE o.order_approved_at IS NOT NULL
  GROUP BY o.order_id, month
)

-- Compute average order value per month
SELECT month,
  ROUND(AVG(order_revenue), 2) AS avg_order_value
FROM order_totals
GROUP BY month
ORDER by month;

-- AOV stays stable, hovering between 125-150 with only mild month-to-month noise
-- The flat trend suggests revenue gains are driven by order volume growth rather than shopperrs spending more per transaction

-- Product and Category Performance
-- Tables used: clean_order_items / products / clean_orders
-- These 3 tables cover all revenue, time and category info needed

-- KPI 1 Top categories by revenue and units sold

-- Join items -> products to get the category name
SELECT
  p.product_category_name AS category,
  ROUND(SUM(oi.price), 2) AS total_revenue,
  COUNT(*) AS units_sold
FROM clean_order_items oi
JOIN products p ON oi.product_id = p.product_id
GROUP BY category
ORDER BY total_revenue DESC
LIMIT 10;

-- KPI 1 results:
-- Beleza_saude and relogios_presentes top the revenue chart while cama_mesa_banho leads pure volume
-- These 3 categories are your core money-makers and should stay front-and-center for inventory depth
-- and promotional spend

-- KPI 2 - Fast-Growing Categories (jan-sep 2017 vs jan-sep 2018
-- spotlight categories with the strongest YoY growth so the business can double-down on winners

-- Revenue by category for jan-sep 2017 and 2018

-- get clean yearly revenue by category
WITH period_rev AS (
  SELECT
    p.product_category_name AS category,
    EXTRACT(year FROM o.order_approved_at) AS yr,
    SUM(oi.price) AS revenue
  FROM clean_orders o
  JOIN clean_order_items oi ON o.order_id = oi.order_id
  JOIN products p ON oi.product_id = p.product_id
  WHERE o.order_approved_at IS NOT NULL
    AND EXTRACT(month FROM o.order_approved_at) BETWEEN 1 AND 9
    AND EXTRACT(year FROM o.order_approved_at) IN (2017, 2018)
  GROUP BY category, yr
),

-- Pivot into 2017 vs 2018 and compute growth %

cat_growth AS (
  SELECT
    category,
    MAX(CASE WHEN yr = 2017 THEN revenue END) AS rev_2017,
    MAX(CASE WHEN yr = 2018 THEN revenue END) AS rev_2018
  FROM period_rev
  GROUP BY category
)

-- we compute growth %
SELECT
  category,
  rev_2017,
  rev_2018,
  ROUND(100.0 * (rev_2018 - rev_2017) / NULLIF(rev_2017, 0), 2) AS yoy_growth_pct
FROM cat_growth
WHERE rev_2017 IS NOT NULL AND rev_2018 IS NOT NULL
ORDER BY yoy_growth_pct DESC
LIMIT 10;

-- KPI 3 High-AOV / low-volume categories
-- Identify premium niches: items that sell fewer units but deliver outsized revenue per sale (pricing power)
-- AOV = total revenue / number of orders

-- Compute revenue and units per category
WITH cat_stats AS (
  SELECT
    p.product_category_name AS category,
    SUM(oi.price) AS total_revenue,
    COUNT(*) AS units_sold
  FROM clean_order_items oi
  JOIN products p ON oi.product_id = p.product_id
  GROUP BY category
),

-- derive average price per item
cat_aov AS (
  SELECT
    category,
    total_revenue,
    units_sold,
    ROUND(total_revenue * 1.0 / units_sold, 2) AS avg_price_per_item
  FROM cat_stats
)

-- filter categories below median units but above median aov-price

SELECT *
FROM cat_aov
WHERE units_sold < (SELECT PERCENTILE_CONT(0.50) WITHIN GROUP (ORDER BY units_sold) FROM cat_aov)
  AND avg_price_per_item > (SELECT PERCENTILE_CONT(0.50) WITHIN GROUP (ORDER BY avg_price_per_item) FROM cat_aov)
ORDER BY avg_price_per_item DESC
LIMIT 10;

-- KPI 3 description:
-- Pcs average 1098 per item on just 203 units, delivering 222k revenue on ultra-premium segment
-- Other small-volume sectors like portateis_casa_forno_e_cafe show pricing power and could support
-- upsell bundles or extended-warranty add-ons

-- Geographic insights
-- The tables: clean_orders, clean_order_items, customers, geolocation

-- KPI 1 Revenue by city (top 10)
-- see which cities drive the most sales so marketing and inventory can be aligned

-- Order-level revenue + city
WITH order_totals AS (
  SELECT
    o.order_id,
    g.geolocation_city AS city,
    SUM(oi.price) AS order_revenue
  FROM clean_orders o
  JOIN clean_order_items oi ON o.order_id = oi.order_id
  JOIN customers c ON o.customer_id = c.customer_id
  JOIN geolocation g ON c.customer_zip_code_prefix = g.geolocation_zip_code_prefix
  GROUP BY o.order_id, city
)

-- aggregate revenue per city

SELECT
  city,
  ROUND(SUM(order_revenue), 2) AS total_revenue
FROM order_totals
GROUP BY city
ORDER BY total_revenue DESC
LIMIT 10;

-- KPI 1 results:
-- Rio de Janeiro dwarfs every other municipality, generating roughly 278M almost
-- double Sao Paulos 145M and more then 7 times Belo Horizonte
-- Concentrating marketing and premium-stock levels in these 2 metros alone could
-- cover well over a third of national GMV

-- KPI 2 Average delivery days by city
-- identify regions with slow shipping so Ops can review carrier or warehouse strategy

-- Avg delivery duration per city (in days)
SELECT
  g.geolocation_city AS city,
  ROUND(
    AVG(
      DATE_DIFF('day',
                o.order_approved_at,
                o.order_delivered_customer_date)
    ), 2
  ) AS avg_delivery_days
FROM clean_orders o
JOIN customers c ON o.customer_id = c.customer_id
JOIN geolocation g ON c.customer_zip_code_prefix = g.geolocation_zip_code_prefix
WHERE o.order_delivered_customer_date IS NOT NULL
GROUP BY city
ORDER BY avg_delivery_days DESC
LIMIT 10;

-- KPI 2 results:
-- Remote towns such as Novo Brasil wait a staggering 148 days on average for delivery,
-- with several others still exceeding 70 days
-- These extreme delays highlight last-mile bottlenecks that risk poor reviews
-- and lost repeat business in less-served interior regions

-- KPI 3 Order vs revenue share by city
-- spot "high-order-count vs low-revenue" states to adjust pricing or product mix

-- order count and revenue per city
WITH city_stats AS (
  SELECT
    g.geolocation_city AS city,
    COUNT(DISTINCT o.order_id) AS orders,
    SUM(oi.price) AS revenue
  FROM clean_orders o
  JOIN clean_order_items oi ON o.order_id = oi.order_id
  JOIN customers c ON o.customer_id = c.customer_id
  JOIN geolocation g ON c.customer_zip_code_prefix = g.geolocation_zip_code_prefix
  GROUP BY city
),

-- national totals
totals AS (
  SELECT
    SUM(orders) AS nat_orders,
    SUM(revenue) AS nat_revenue
  FROM city_stats
)

-- sharee percentages per city
SELECT
  s.city,
  ROUND(100.0 * s.orders / t.nat_orders, 2) AS order_share_pct,
  ROUND(100.0 * s.revenue / t.nat_revenue, 2) AS revenue_share_pct
FROM city_stats s
CROSS JOIN totals t
ORDER BY revenue_share_pct DESC;

