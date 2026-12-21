-- 03_data_quality.sql
-- Part 1: checks. Each returns a count; 0 means clean. Non-zero is NOT deleted:
--         see docs/data_dictionary.md "Data-quality findings" for how each one is treated.
-- Part 2: keys and indexes, added only after the checks (an ALTER fails loudly if a key is not unique).

-- =========================================================================
-- Part 1a. Key checks: duplicates, nulls and orphans in one table
-- =========================================================================
SELECT check_name, issue_count FROM (
    SELECT 1 AS n, 'orders: duplicate order_id' AS check_name,
           (SELECT COUNT(*) - COUNT(DISTINCT order_id) FROM raw.orders) AS issue_count
    UNION ALL SELECT 2, 'orders: null order_id',
           (SELECT COUNT(*) FROM raw.orders WHERE order_id IS NULL)
    UNION ALL SELECT 3, 'customers: duplicate customer_id',
           (SELECT COUNT(*) - COUNT(DISTINCT customer_id) FROM raw.customers)
    UNION ALL SELECT 4, 'products: duplicate product_id',
           (SELECT COUNT(*) - COUNT(DISTINCT product_id) FROM raw.products)
    UNION ALL SELECT 5, 'sellers: duplicate seller_id',
           (SELECT COUNT(*) - COUNT(DISTINCT seller_id) FROM raw.sellers)
    UNION ALL SELECT 6, 'order_items: duplicate (order_id, order_item_id)',
           (SELECT COUNT(*) FROM (SELECT 1 FROM raw.order_items
                                  GROUP BY order_id, order_item_id HAVING COUNT(*) > 1) d)
    UNION ALL SELECT 7, 'order_payments: duplicate (order_id, payment_sequential)',
           (SELECT COUNT(*) FROM (SELECT 1 FROM raw.order_payments
                                  GROUP BY order_id, payment_sequential HAVING COUNT(*) > 1) d)
    UNION ALL SELECT 8, 'order_reviews: review_id used on more than one row',
           (SELECT COUNT(*) - COUNT(DISTINCT review_id) FROM raw.order_reviews)
    UNION ALL SELECT 9, 'order_reviews: orders with more than one review',
           (SELECT COUNT(*) FROM (SELECT 1 FROM raw.order_reviews
                                  GROUP BY order_id HAVING COUNT(*) > 1) d)
    UNION ALL SELECT 10, 'orders: customer_id not in customers',
           (SELECT COUNT(*) FROM raw.orders o
            WHERE NOT EXISTS (SELECT 1 FROM raw.customers c WHERE c.customer_id = o.customer_id))
    UNION ALL SELECT 11, 'order_items: order_id not in orders (orphans)',
           (SELECT COUNT(*) FROM raw.order_items oi
            LEFT JOIN raw.orders o ON o.order_id = oi.order_id WHERE o.order_id IS NULL)
    UNION ALL SELECT 12, 'order_items: product_id not in products',
           (SELECT COUNT(*) FROM raw.order_items oi
            WHERE NOT EXISTS (SELECT 1 FROM raw.products p WHERE p.product_id = oi.product_id))
    UNION ALL SELECT 13, 'order_items: seller_id not in sellers',
           (SELECT COUNT(*) FROM raw.order_items oi
            WHERE NOT EXISTS (SELECT 1 FROM raw.sellers s WHERE s.seller_id = oi.seller_id))
    UNION ALL SELECT 14, 'order_payments: order_id not in orders',
           (SELECT COUNT(*) FROM raw.order_payments p
            WHERE NOT EXISTS (SELECT 1 FROM raw.orders o WHERE o.order_id = p.order_id))
    UNION ALL SELECT 15, 'order_reviews: order_id not in orders',
           (SELECT COUNT(*) FROM raw.order_reviews r
            WHERE NOT EXISTS (SELECT 1 FROM raw.orders o WHERE o.order_id = r.order_id))
    UNION ALL SELECT 16, 'orders with no items',
           (SELECT COUNT(*) FROM raw.orders o
            WHERE NOT EXISTS (SELECT 1 FROM raw.order_items oi WHERE oi.order_id = o.order_id))
    UNION ALL SELECT 17, 'orders with no payment rows',
           (SELECT COUNT(*) FROM raw.orders o
            WHERE NOT EXISTS (SELECT 1 FROM raw.order_payments p WHERE p.order_id = o.order_id))
    UNION ALL SELECT 18, 'orders with no review',
           (SELECT COUNT(*) FROM raw.orders o
            WHERE NOT EXISTS (SELECT 1 FROM raw.order_reviews r WHERE r.order_id = o.order_id))
) checks
ORDER BY n;

-- =========================================================================
-- Part 1b. Date and status checks on orders
-- =========================================================================
SELECT check_name, issue_count FROM (
    SELECT 1 AS n, 'delivered to customer before purchase' AS check_name,
           COUNT(*) FILTER (WHERE order_delivered_customer_date < order_purchase_timestamp) AS issue_count
    FROM raw.orders
    UNION ALL SELECT 2, 'approved before purchase',
           COUNT(*) FILTER (WHERE order_approved_at < order_purchase_timestamp) FROM raw.orders
    UNION ALL SELECT 3, 'handed to carrier before purchase',
           COUNT(*) FILTER (WHERE order_delivered_carrier_date < order_purchase_timestamp) FROM raw.orders
    UNION ALL SELECT 4, 'handed to carrier before approval',
           COUNT(*) FILTER (WHERE order_delivered_carrier_date < order_approved_at) FROM raw.orders
    UNION ALL SELECT 5, 'delivered to customer before carrier pickup',
           COUNT(*) FILTER (WHERE order_delivered_customer_date < order_delivered_carrier_date) FROM raw.orders
    UNION ALL SELECT 6, 'status delivered but no customer delivery date',
           COUNT(*) FILTER (WHERE order_status = 'delivered' AND order_delivered_customer_date IS NULL) FROM raw.orders
    UNION ALL SELECT 7, 'status not delivered but has customer delivery date',
           COUNT(*) FILTER (WHERE order_status <> 'delivered' AND order_delivered_customer_date IS NOT NULL) FROM raw.orders
    UNION ALL SELECT 8, 'missing estimated delivery date',
           COUNT(*) FILTER (WHERE order_estimated_delivery_date IS NULL) FROM raw.orders
    UNION ALL SELECT 9, 'missing purchase timestamp',
           COUNT(*) FILTER (WHERE order_purchase_timestamp IS NULL) FROM raw.orders
) checks
ORDER BY n;

-- Order status mix (cancelled and unavailable orders are excluded from revenue analysis)
SELECT order_status, COUNT(*) AS orders,
       ROUND(100.0 * COUNT(*) / SUM(COUNT(*)) OVER (), 2) AS pct
FROM raw.orders
GROUP BY order_status
ORDER BY orders DESC;

-- Observation window
SELECT MIN(order_purchase_timestamp) AS first_purchase,
       MAX(order_purchase_timestamp) AS last_purchase
FROM raw.orders;

-- Orders per month: very thin months at the edges of the window
SELECT DATE_TRUNC('month', order_purchase_timestamp)::date AS order_month, COUNT(*) AS orders
FROM raw.orders
GROUP BY 1
HAVING COUNT(*) < 1000
ORDER BY 1;

-- =========================================================================
-- Part 1c. Money checks: payments vs items (freight is part of what the customer pays)
-- =========================================================================
WITH items AS (
    SELECT order_id, SUM(price + freight_value) AS item_plus_freight
    FROM raw.order_items GROUP BY order_id
), pays AS (
    SELECT order_id, SUM(payment_value) AS paid
    FROM raw.order_payments GROUP BY order_id
)
SELECT
    COUNT(*)                                                            AS orders_with_both,
    COUNT(*) FILTER (WHERE ABS(p.paid - i.item_plus_freight) <= 0.01)    AS match_within_1_cent,
    COUNT(*) FILTER (WHERE p.paid - i.item_plus_freight > 0.01)          AS paid_more,
    COUNT(*) FILTER (WHERE p.paid - i.item_plus_freight < -0.01)         AS paid_less
FROM items i
JOIN pays p ON p.order_id = i.order_id;

SELECT payment_type, COUNT(*) AS payment_rows,
       COUNT(*) FILTER (WHERE payment_value = 0)        AS zero_value_rows,
       COUNT(*) FILTER (WHERE payment_installments = 0) AS zero_installment_rows
FROM raw.order_payments
GROUP BY payment_type
ORDER BY payment_rows DESC;

SELECT
    COUNT(*) FILTER (WHERE price <= 0)        AS non_positive_price,
    COUNT(*) FILTER (WHERE freight_value < 0) AS negative_freight,
    COUNT(*) FILTER (WHERE freight_value = 0) AS free_freight_items
FROM raw.order_items;

-- =========================================================================
-- Part 1d. Products, categories and geolocation
-- =========================================================================
SELECT
    COUNT(*) FILTER (WHERE product_category_name IS NULL) AS products_without_category,
    COUNT(*) FILTER (WHERE product_weight_g IS NULL)      AS products_without_weight,
    (SELECT COUNT(DISTINCT p.product_category_name)
     FROM raw.products p
     LEFT JOIN raw.category_translation t ON t.product_category_name = p.product_category_name
     WHERE p.product_category_name IS NOT NULL AND t.product_category_name IS NULL)
                                                          AS categories_missing_translation
FROM raw.products;

-- Which categories have no English name
SELECT DISTINCT p.product_category_name
FROM raw.products p
LEFT JOIN raw.category_translation t ON t.product_category_name = p.product_category_name
WHERE p.product_category_name IS NOT NULL AND t.product_category_name IS NULL;

SELECT
    COUNT(*)                                            AS geo_rows,
    COUNT(DISTINCT geolocation_zip_code_prefix)         AS distinct_zip_prefixes,
    COUNT(*) - COUNT(DISTINCT (geolocation_zip_code_prefix, geolocation_lat, geolocation_lng,
                               geolocation_city, geolocation_state)) AS exact_duplicate_rows,
    ROUND(COUNT(*)::numeric / COUNT(DISTINCT geolocation_zip_code_prefix), 1) AS avg_rows_per_prefix
FROM raw.geolocation;

SELECT
    COUNT(*) FILTER (WHERE g.zip IS NULL) AS customers_zip_not_in_geolocation,
    COUNT(*)                              AS customers
FROM raw.customers c
LEFT JOIN (SELECT DISTINCT geolocation_zip_code_prefix AS zip FROM raw.geolocation) g
       ON g.zip = c.customer_zip_code_prefix;

-- =========================================================================
-- Part 2. Keys and indexes (run after the checks above)
-- =========================================================================
ALTER TABLE raw.orders               ADD PRIMARY KEY (order_id);
ALTER TABLE raw.customers            ADD PRIMARY KEY (customer_id);
ALTER TABLE raw.products             ADD PRIMARY KEY (product_id);
ALTER TABLE raw.sellers              ADD PRIMARY KEY (seller_id);
ALTER TABLE raw.order_items          ADD PRIMARY KEY (order_id, order_item_id);
ALTER TABLE raw.order_payments       ADD PRIMARY KEY (order_id, payment_sequential);
ALTER TABLE raw.category_translation ADD PRIMARY KEY (product_category_name);
-- order_reviews gets no primary key: review_id repeats across orders (see check 8 above).

ALTER TABLE raw.orders         ADD FOREIGN KEY (customer_id) REFERENCES raw.customers (customer_id);
ALTER TABLE raw.order_items    ADD FOREIGN KEY (order_id)    REFERENCES raw.orders (order_id);
ALTER TABLE raw.order_items    ADD FOREIGN KEY (product_id)  REFERENCES raw.products (product_id);
ALTER TABLE raw.order_items    ADD FOREIGN KEY (seller_id)   REFERENCES raw.sellers (seller_id);
ALTER TABLE raw.order_payments ADD FOREIGN KEY (order_id)    REFERENCES raw.orders (order_id);
ALTER TABLE raw.order_reviews  ADD FOREIGN KEY (order_id)    REFERENCES raw.orders (order_id);
-- No FK products -> category_translation: two categories have no English name (kept, shown in Portuguese).

-- Indexes on join columns not already covered by a primary key
CREATE INDEX ON raw.orders (customer_id);
CREATE INDEX ON raw.order_items (product_id);
CREATE INDEX ON raw.order_items (seller_id);
CREATE INDEX ON raw.order_reviews (order_id);
CREATE INDEX ON raw.customers (customer_unique_id);
CREATE INDEX ON raw.geolocation (geolocation_zip_code_prefix);

ANALYZE;
