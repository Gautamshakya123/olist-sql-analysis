-- 04_views.sql
-- Analytics layer. Rule: every one-to-many table is rolled up to ONE ROW PER ORDER before it
-- meets another table. Joining items, payments and reviews raw would multiply rows
-- (an order with 3 items and 2 payments becomes 6 rows) and inflate revenue.
--
-- View              Grain
-- ----------------  ------------------------------
-- order_item_summary      1 row per order that has items
-- order_payment_summary   1 row per order that has payments
-- order_review_summary    1 row per order that has reviews
-- orders_enriched         1 row per order (all 99k orders)
-- item_details            1 row per order item

CREATE OR REPLACE VIEW analytics.order_item_summary AS
SELECT
    order_id,
    COUNT(*)                  AS item_count,
    COUNT(DISTINCT seller_id) AS seller_count,
    SUM(price)                AS item_revenue,   -- product prices only, no freight
    SUM(freight_value)        AS freight_value
FROM raw.order_items
GROUP BY order_id;

CREATE OR REPLACE VIEW analytics.order_payment_summary AS
SELECT
    order_id,
    COUNT(*)                                            AS payment_rows,
    SUM(payment_value)                                  AS payment_value,  -- what the customer paid
    MAX(payment_installments)                           AS max_installments,
    STRING_AGG(DISTINCT payment_type, ', ' ORDER BY payment_type) AS payment_types
FROM raw.order_payments
GROUP BY order_id;

-- Some orders have 2-3 reviews. We keep the count, the average, and the most recent score
-- (latest answer wins) so each order has exactly one score to compare.
CREATE OR REPLACE VIEW analytics.order_review_summary AS
SELECT
    order_id,
    COUNT(*)                        AS review_count,
    ROUND(AVG(review_score), 2)     AS avg_review_score,
    (ARRAY_AGG(review_score ORDER BY review_answer_timestamp DESC, review_creation_date DESC))[1]
                                    AS latest_review_score
FROM raw.order_reviews
GROUP BY order_id;

CREATE OR REPLACE VIEW analytics.orders_enriched AS
SELECT
    o.order_id,
    o.order_status,
    o.order_status NOT IN ('canceled', 'unavailable')       AS is_valid_sale,
    o.order_purchase_timestamp,
    DATE_TRUNC('month', o.order_purchase_timestamp)::date   AS order_month,
    c.customer_id,
    c.customer_unique_id,
    c.customer_state,
    c.customer_city,
    COALESCE(i.item_count, 0)    AS item_count,
    i.seller_count,
    COALESCE(i.item_revenue, 0)  AS item_revenue,
    COALESCE(i.freight_value, 0) AS freight_value,
    p.payment_value,
    p.payment_types,
    p.max_installments,
    r.review_count,
    r.avg_review_score,
    r.latest_review_score,
    o.order_estimated_delivery_date,
    o.order_delivered_customer_date,
    -- Delivery metrics only where they are trustworthy: delivered, dated, and not before purchase
    (o.order_status = 'delivered'
     AND o.order_delivered_customer_date IS NOT NULL
     AND o.order_delivered_customer_date >= o.order_purchase_timestamp)       AS has_valid_delivery,
    EXTRACT(EPOCH FROM (o.order_delivered_customer_date - o.order_purchase_timestamp)) / 86400.0
                                                                              AS delivery_days,
    -- Estimated date has no time part, so compare calendar dates: delivered on the estimated day = on time
    (o.order_delivered_customer_date::date > o.order_estimated_delivery_date::date) AS is_late,
    (o.order_delivered_customer_date::date - o.order_estimated_delivery_date::date) AS days_vs_estimate
FROM raw.orders o
JOIN raw.customers c                       ON c.customer_id = o.customer_id
LEFT JOIN analytics.order_item_summary i    ON i.order_id = o.order_id
LEFT JOIN analytics.order_payment_summary p ON p.order_id = o.order_id
LEFT JOIN analytics.order_review_summary r  ON r.order_id = o.order_id;

CREATE OR REPLACE VIEW analytics.item_details AS
SELECT
    oi.order_id,
    oi.order_item_id,
    oi.product_id,
    oi.seller_id,
    oi.price,
    oi.freight_value,
    -- English name when available, Portuguese name when the translation is missing, else 'unknown'
    COALESCE(t.product_category_name_english, p.product_category_name, 'unknown') AS category,
    o.order_status,
    o.order_status NOT IN ('canceled', 'unavailable')     AS is_valid_sale,
    o.order_purchase_timestamp,
    DATE_TRUNC('month', o.order_purchase_timestamp)::date AS order_month,
    c.customer_state,
    s.seller_state
FROM raw.order_items oi
JOIN raw.orders o     ON o.order_id = oi.order_id
JOIN raw.customers c  ON c.customer_id = o.customer_id
JOIN raw.sellers s    ON s.seller_id = oi.seller_id
JOIN raw.products p   ON p.product_id = oi.product_id
LEFT JOIN raw.category_translation t ON t.product_category_name = p.product_category_name;
