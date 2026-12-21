-- 02_load_data.sql
-- Loads the 9 untouched CSVs from data/raw into the raw tables.
-- Run it right after 01_create_schema.sql: once 03 adds foreign keys, reloading alone fails.
-- Uses psql's \copy (reads the file on YOUR machine, not the server), so run it with psql
-- from the project root folder (run_all.ps1 does this). In pgAdmin, use Import/Export
-- on each table instead (Format: csv, Header: on, Encoding: UTF8).
-- Empty CSV fields become NULL (default for FORMAT csv).
-- ENCODING 'UTF8': the files are UTF-8; without it psql in a Windows console reads them as
-- WIN1252 and fails on accented Portuguese text in the reviews.

TRUNCATE raw.customers, raw.geolocation, raw.orders, raw.order_items, raw.order_payments,
         raw.order_reviews, raw.products, raw.sellers, raw.category_translation;

\copy raw.customers            FROM 'data/raw/olist_customers_dataset.csv'          WITH (FORMAT csv, HEADER true, ENCODING 'UTF8')
\copy raw.geolocation          FROM 'data/raw/olist_geolocation_dataset.csv'        WITH (FORMAT csv, HEADER true, ENCODING 'UTF8')
\copy raw.orders               FROM 'data/raw/olist_orders_dataset.csv'             WITH (FORMAT csv, HEADER true, ENCODING 'UTF8')
\copy raw.order_items          FROM 'data/raw/olist_order_items_dataset.csv'        WITH (FORMAT csv, HEADER true, ENCODING 'UTF8')
\copy raw.order_payments       FROM 'data/raw/olist_order_payments_dataset.csv'     WITH (FORMAT csv, HEADER true, ENCODING 'UTF8')
\copy raw.order_reviews        FROM 'data/raw/olist_order_reviews_dataset.csv'      WITH (FORMAT csv, HEADER true, ENCODING 'UTF8')
\copy raw.products             FROM 'data/raw/olist_products_dataset.csv'           WITH (FORMAT csv, HEADER true, ENCODING 'UTF8')
\copy raw.sellers              FROM 'data/raw/olist_sellers_dataset.csv'            WITH (FORMAT csv, HEADER true, ENCODING 'UTF8')
\copy raw.category_translation FROM 'data/raw/product_category_name_translation.csv' WITH (FORMAT csv, HEADER true, ENCODING 'UTF8')

-- Row counts after load (compare with docs/data_dictionary.md)
SELECT 'customers' AS table_name, COUNT(*) AS row_count FROM raw.customers
UNION ALL SELECT 'geolocation',          COUNT(*) FROM raw.geolocation
UNION ALL SELECT 'orders',               COUNT(*) FROM raw.orders
UNION ALL SELECT 'order_items',          COUNT(*) FROM raw.order_items
UNION ALL SELECT 'order_payments',       COUNT(*) FROM raw.order_payments
UNION ALL SELECT 'order_reviews',        COUNT(*) FROM raw.order_reviews
UNION ALL SELECT 'products',             COUNT(*) FROM raw.products
UNION ALL SELECT 'sellers',              COUNT(*) FROM raw.sellers
UNION ALL SELECT 'category_translation', COUNT(*) FROM raw.category_translation;
