-- 05_analysis_queries.sql
-- Business analysis on the analytics views. Every query states its grain and filters.
--
-- How to run: psql (run_all.ps1) saves each result to outputs/<name>.csv via \o.
-- In pgAdmin the \pset / \o lines are psql-only: select one query and run just that query.
--
-- Shared definitions (same in every query):
--   valid sale    = order_status NOT IN ('canceled','unavailable')
--   item revenue  = SUM(order_items.price), product value only (no freight)
--   payment value = SUM(order_payments.payment_value), what customers paid (items + freight +/- vouchers)
--   AOV           = payment value / valid orders
--   late          = delivered on a calendar day after the estimated delivery date
--   trend window  = 2017-01 .. 2018-08 (complete months; 2016 and 2018-09/10 have under 300 orders)

\pset format csv
\pset footer off

-- =========================================================================
-- A. Monthly orders, revenue and AOV, with MoM growth, rolling 3 months and running total
--    Grain: 1 row per month. Window functions run over the monthly rows in date order.
-- =========================================================================
\o outputs/a_monthly_trend.csv
WITH monthly AS (
    SELECT
        order_month,
        COUNT(*)           AS orders,
        SUM(item_revenue)  AS item_revenue,
        SUM(payment_value) AS payment_value
    FROM analytics.orders_enriched
    WHERE is_valid_sale
      AND order_month BETWEEN '2017-01-01' AND '2018-08-01'
    GROUP BY order_month
)
SELECT
    order_month,
    orders,
    item_revenue,
    payment_value,
    ROUND(payment_value / orders, 2) AS aov,
    ROUND(100.0 * (item_revenue / LAG(item_revenue) OVER (ORDER BY order_month) - 1), 1)
                                     AS item_revenue_mom_pct,
    -- 3-month window = this month and the two before it
    ROUND(AVG(item_revenue) OVER (ORDER BY order_month ROWS BETWEEN 2 PRECEDING AND CURRENT ROW), 2)
                                     AS item_revenue_rolling_3m_avg,
    SUM(item_revenue) OVER (ORDER BY order_month ROWS UNBOUNDED PRECEDING)
                                     AS item_revenue_running_total
FROM monthly
ORDER BY order_month;
\o

-- Year-over-year on the overlapping months Jan-Aug (2017 vs 2018)
\o outputs/a_yoy_jan_aug.csv
SELECT
    EXTRACT(YEAR FROM order_month)::int AS year,
    COUNT(*)                            AS orders,
    SUM(item_revenue)                   AS item_revenue,
    ROUND(SUM(payment_value) / COUNT(*), 2) AS aov
FROM analytics.orders_enriched
WHERE is_valid_sale
  AND EXTRACT(MONTH FROM order_month) BETWEEN 1 AND 8
  AND EXTRACT(YEAR FROM order_month) IN (2017, 2018)
GROUP BY 1
ORDER BY 1;
\o

-- =========================================================================
-- B1. Category performance with rank and Pareto (cumulative revenue share)
--     Grain: 1 row per category. Valid sales only. Freight % = freight / item revenue.
-- =========================================================================
\o outputs/b1_category_performance.csv
WITH category_sales AS (
    SELECT
        category,
        SUM(price)               AS item_revenue,
        SUM(freight_value)       AS freight_value,
        COUNT(*)                 AS items_sold,
        COUNT(DISTINCT order_id) AS orders
    FROM analytics.item_details
    WHERE is_valid_sale
    GROUP BY category
)
SELECT
    DENSE_RANK() OVER (ORDER BY item_revenue DESC) AS revenue_rank,
    category,
    item_revenue,
    freight_value,
    items_sold,
    orders,
    ROUND(item_revenue / items_sold, 2)          AS avg_item_price,
    ROUND(100.0 * freight_value / item_revenue, 1) AS freight_pct_of_item_value,
    ROUND(100.0 * item_revenue / SUM(item_revenue) OVER (), 2) AS revenue_share_pct,
    -- running share from the top category down; ties broken by name so the order is stable
    ROUND(100.0 * SUM(item_revenue) OVER (ORDER BY item_revenue DESC, category
                                          ROWS UNBOUNDED PRECEDING)
                / SUM(item_revenue) OVER (), 2)  AS cumulative_share_pct
FROM category_sales
ORDER BY revenue_rank;
\o

-- B2. Top sellers. Minimum sample rule: at least 50 valid orders, otherwise one
--     lucky or unlucky order swings the rates. Grain: 1 row per seller.
--     Revenue is the seller's own items; delivery/review are per order the seller was in.
\o outputs/b2_top_sellers.csv
WITH seller_items AS (
    SELECT seller_id, seller_state, order_id,
           SUM(price) AS item_revenue, COUNT(*) AS items
    FROM analytics.item_details
    WHERE is_valid_sale
    GROUP BY seller_id, seller_state, order_id
), seller_stats AS (
    SELECT
        si.seller_id,
        si.seller_state,
        COUNT(*)                     AS orders,
        SUM(si.items)                AS items,
        SUM(si.item_revenue)         AS item_revenue,
        ROUND(100.0 * AVG(o.is_late::int) FILTER (WHERE o.has_valid_delivery), 1) AS late_pct,
        ROUND(AVG(o.latest_review_score), 2) AS avg_review_score
    FROM seller_items si
    JOIN analytics.orders_enriched o ON o.order_id = si.order_id
    GROUP BY si.seller_id, si.seller_state
    HAVING COUNT(*) >= 50
)
SELECT
    RANK() OVER (ORDER BY item_revenue DESC) AS revenue_rank,
    *
FROM seller_stats
ORDER BY revenue_rank
LIMIT 25;
\o

-- B3. Seller concentration: how many sellers make 50% / 80% of item revenue (all sellers)
\o outputs/b3_seller_pareto.csv
WITH seller_rev AS (
    SELECT seller_id, SUM(price) AS item_revenue
    FROM analytics.item_details
    WHERE is_valid_sale
    GROUP BY seller_id
), cumulative AS (
    SELECT
        seller_id,
        ROW_NUMBER() OVER (ORDER BY item_revenue DESC, seller_id) AS seller_rank,
        SUM(item_revenue) OVER (ORDER BY item_revenue DESC, seller_id ROWS UNBOUNDED PRECEDING)
            / SUM(item_revenue) OVER () AS cumulative_share,
        COUNT(*) OVER () AS total_sellers
    FROM seller_rev
)
SELECT
    MAX(total_sellers)                                         AS total_sellers,
    MIN(seller_rank) FILTER (WHERE cumulative_share >= 0.5)    AS sellers_for_50pct,
    MIN(seller_rank) FILTER (WHERE cumulative_share >= 0.8)    AS sellers_for_80pct,
    ROUND(100.0 * MIN(seller_rank) FILTER (WHERE cumulative_share >= 0.8) / MAX(total_sellers), 1)
                                                               AS pct_of_sellers_for_80pct
FROM cumulative;
\o

-- B4. Seller cancellation rate (canceled + unavailable share), sellers with >= 50 orders.
--     Grain: 1 row per seller; an order counts once per seller it contains.
\o outputs/b4_seller_cancellation.csv
WITH seller_orders AS (
    SELECT DISTINCT seller_id, order_id, order_status
    FROM analytics.item_details
)
SELECT
    seller_id,
    COUNT(*) AS orders,
    COUNT(*) FILTER (WHERE order_status IN ('canceled', 'unavailable')) AS cancelled_orders,
    ROUND(100.0 * COUNT(*) FILTER (WHERE order_status IN ('canceled', 'unavailable')) / COUNT(*), 2)
        AS cancel_pct
FROM seller_orders
GROUP BY seller_id
HAVING COUNT(*) >= 50
ORDER BY cancel_pct DESC, orders DESC
LIMIT 15;
\o

-- =========================================================================
-- C1. Delivery performance overall. Grain: delivered orders with valid timestamps.
--     Median (PERCENTILE_CONT 0.5) next to average because delays are right-skewed.
-- =========================================================================
\o outputs/c1_delivery_overall.csv
SELECT
    COUNT(*)                                                       AS delivered_orders,
    COUNT(*) FILTER (WHERE is_late)                                AS late_orders,
    ROUND(100.0 * AVG(is_late::int), 2)                            AS late_pct,
    ROUND(AVG(delivery_days)::numeric, 1)                          AS avg_delivery_days,
    ROUND(PERCENTILE_CONT(0.5) WITHIN GROUP (ORDER BY delivery_days)::numeric, 1)
                                                                   AS median_delivery_days,
    ROUND(AVG(days_vs_estimate) FILTER (WHERE is_late), 1)         AS avg_days_late_when_late,
    PERCENTILE_CONT(0.5) WITHIN GROUP (ORDER BY days_vs_estimate) FILTER (WHERE is_late)
                                                                   AS median_days_late_when_late,
    PERCENTILE_CONT(0.5) WITHIN GROUP (ORDER BY days_vs_estimate)  AS median_days_vs_estimate
FROM analytics.orders_enriched
WHERE has_valid_delivery;
\o

-- C2. Late rate by month (is lateness seasonal?). Trend window only.
\o outputs/c2_delivery_by_month.csv
SELECT
    order_month,
    COUNT(*)                                              AS delivered_orders,
    ROUND(100.0 * AVG(is_late::int), 1)                   AS late_pct,
    ROUND(PERCENTILE_CONT(0.5) WITHIN GROUP (ORDER BY delivery_days)::numeric, 1) AS median_delivery_days
FROM analytics.orders_enriched
WHERE has_valid_delivery
  AND order_month BETWEEN '2017-01-01' AND '2018-08-01'
GROUP BY order_month
ORDER BY order_month;
\o

-- C3. Delivery and freight by customer state (geography). Grain: 1 row per customer state.
--     Freight per order is the order's total freight; only delivered, valid orders.
\o outputs/c3_delivery_freight_by_state.csv
SELECT
    customer_state,
    COUNT(*)                                                        AS delivered_orders,
    ROUND(100.0 * COUNT(*) / SUM(COUNT(*)) OVER (), 2)              AS share_of_orders_pct,
    ROUND(PERCENTILE_CONT(0.5) WITHIN GROUP (ORDER BY delivery_days)::numeric, 1) AS median_delivery_days,
    ROUND(100.0 * AVG(is_late::int), 1)                             AS late_pct,
    ROUND(AVG(freight_value), 2)                                    AS avg_freight_per_order,
    ROUND(100.0 * SUM(freight_value) / SUM(item_revenue), 1)        AS freight_pct_of_item_value
FROM analytics.orders_enriched
WHERE has_valid_delivery
GROUP BY customer_state
ORDER BY delivered_orders DESC;
\o

-- C4. Same-state vs cross-state shipping (seller state = customer state?).
--     Grain: 1 row per order item, delivered orders; delivery days come from the order.
\o outputs/c4_same_vs_cross_state.csv
SELECT
    CASE WHEN i.seller_state = i.customer_state THEN 'same state' ELSE 'cross state' END AS route,
    COUNT(*)                                     AS items,
    ROUND(AVG(i.freight_value), 2)               AS avg_freight_per_item,
    ROUND(PERCENTILE_CONT(0.5) WITHIN GROUP (ORDER BY o.delivery_days)::numeric, 1) AS median_delivery_days,
    ROUND(100.0 * AVG(o.is_late::int), 1)        AS late_pct
FROM analytics.item_details i
JOIN analytics.orders_enriched o ON o.order_id = i.order_id
WHERE o.has_valid_delivery
GROUP BY 1
ORDER BY 1;
\o

-- =========================================================================
-- D1. Review score distribution, on time vs late. Grain: delivered orders with a review.
--     Uses the latest review per order (order_review_summary). Association, not causation.
-- =========================================================================
\o outputs/d1_reviews_on_time_vs_late.csv
SELECT
    CASE WHEN is_late THEN 'late' ELSE 'on time' END     AS delivery,
    COUNT(*)                                             AS reviewed_orders,
    ROUND(AVG(latest_review_score), 2)                   AS avg_score,
    ROUND(100.0 * AVG((latest_review_score = 5)::int), 1) AS pct_5_star,
    ROUND(100.0 * AVG((latest_review_score <= 2)::int), 1) AS pct_1_or_2_star,
    ROUND(100.0 * AVG((latest_review_score = 1)::int), 1) AS pct_1_star
FROM analytics.orders_enriched
WHERE has_valid_delivery AND latest_review_score IS NOT NULL
GROUP BY 1
ORDER BY 1;
\o

-- D2. Review score by how late (days vs estimate bucket)
\o outputs/d2_reviews_by_lateness.csv
SELECT
    CASE
        WHEN days_vs_estimate <= -7 THEN '1. 7+ days early'
        WHEN days_vs_estimate <= 0  THEN '2. 0-6 days early / on the day'
        WHEN days_vs_estimate <= 3  THEN '3. 1-3 days late'
        WHEN days_vs_estimate <= 7  THEN '4. 4-7 days late'
        WHEN days_vs_estimate <= 14 THEN '5. 8-14 days late'
        ELSE                             '6. 15+ days late'
    END                                    AS lateness_bucket,
    COUNT(*)                               AS reviewed_orders,
    ROUND(AVG(latest_review_score), 2)     AS avg_score,
    ROUND(100.0 * AVG((latest_review_score <= 2)::int), 1) AS pct_1_or_2_star
FROM analytics.orders_enriched
WHERE has_valid_delivery AND latest_review_score IS NOT NULL
GROUP BY 1
ORDER BY 1;
\o

-- D3. Review score for orders never delivered (canceled, unavailable, shipped, etc.)
\o outputs/d3_reviews_by_status.csv
SELECT
    order_status,
    COUNT(*)                           AS reviewed_orders,
    ROUND(AVG(latest_review_score), 2) AS avg_score
FROM analytics.orders_enriched
WHERE latest_review_score IS NOT NULL
GROUP BY order_status
ORDER BY reviewed_orders DESC;
\o

-- =========================================================================
-- E1. Repeat purchase. Grain: 1 row per customer_unique_id (a person), valid sales,
--     whole window 2016-09-04 .. 2018-10-17.
-- =========================================================================
\o outputs/e1_repeat_purchase.csv
WITH per_customer AS (
    SELECT customer_unique_id,
           COUNT(*)                      AS orders,
           MIN(order_purchase_timestamp) AS first_order,
           MAX(order_purchase_timestamp) AS latest_order
    FROM analytics.orders_enriched
    WHERE is_valid_sale
    GROUP BY customer_unique_id
)
SELECT
    COUNT(*)                                            AS customers,
    COUNT(*) FILTER (WHERE orders >= 2)                 AS repeat_customers,
    ROUND(100.0 * AVG((orders >= 2)::int), 2)           AS repeat_rate_pct,
    ROUND(AVG(orders), 3)                               AS avg_orders_per_customer,
    MAX(orders)                                         AS max_orders_one_customer,
    -- same-day repeat orders are often one basket split in two; shown separately
    COUNT(*) FILTER (WHERE orders >= 2 AND latest_order::date > first_order::date)
                                                        AS repeat_on_a_later_day
FROM per_customer;
\o

-- E2. Days between consecutive purchases (LAG over each person's orders by time).
--     Partition by customer_unique_id so gaps are measured inside one person's history.
\o outputs/e2_days_between_purchases.csv
WITH sequenced AS (
    SELECT
        customer_unique_id,
        order_purchase_timestamp,
        ROW_NUMBER() OVER w                     AS purchase_number,
        LAG(order_purchase_timestamp) OVER w    AS previous_purchase
    FROM analytics.orders_enriched
    WHERE is_valid_sale
    WINDOW w AS (PARTITION BY customer_unique_id ORDER BY order_purchase_timestamp)
), gaps AS (
    SELECT EXTRACT(EPOCH FROM order_purchase_timestamp - previous_purchase) / 86400.0 AS gap_days
    FROM sequenced
    WHERE previous_purchase IS NOT NULL
)
SELECT
    COUNT(*)                                                                  AS repeat_purchases,
    COUNT(*) FILTER (WHERE gap_days < 1)                                      AS within_1_day,
    ROUND(PERCENTILE_CONT(0.5) WITHIN GROUP (ORDER BY gap_days)::numeric, 1)  AS median_gap_days,
    ROUND(PERCENTILE_CONT(0.5) WITHIN GROUP (ORDER BY gap_days) FILTER (WHERE gap_days >= 1)::numeric, 1)
                                                                              AS median_gap_days_excl_same_day,
    ROUND(AVG(gap_days)::numeric, 1)                                          AS avg_gap_days
FROM gaps;
\o

-- E3. Customer purchase sequence (sample): purchase number, previous and next purchase.
--     LEAD looks forward in the same partition, LAG backward.
\o outputs/e3_customer_sequence_sample.csv
WITH customer_orders AS (
    SELECT
        customer_unique_id,
        order_id,
        order_purchase_timestamp,
        ROW_NUMBER() OVER w                  AS purchase_number,
        COUNT(*)     OVER (PARTITION BY customer_unique_id) AS total_orders,
        LAG(order_purchase_timestamp)  OVER w AS previous_purchase,
        LEAD(order_purchase_timestamp) OVER w AS next_purchase
    FROM analytics.orders_enriched
    WHERE is_valid_sale
    WINDOW w AS (PARTITION BY customer_unique_id ORDER BY order_purchase_timestamp, order_id)
)
SELECT
    customer_unique_id,
    order_id,
    order_purchase_timestamp,
    purchase_number,
    total_orders,
    order_purchase_timestamp - previous_purchase AS time_since_previous,
    next_purchase - order_purchase_timestamp     AS time_to_next
FROM customer_orders
WHERE total_orders >= 4
ORDER BY total_orders DESC, customer_unique_id, purchase_number
LIMIT 40;
\o

-- E4. Cohort retention by first-purchase month: share of each cohort that bought again
--     1, 2, 3 and 6 months later (month offset = calendar months since first purchase).
--     Blank (NULL) = that month is after 2018-08, the last complete month, so it cannot be measured yet.
\o outputs/e4_cohort_retention.csv
WITH firsts AS (
    SELECT customer_unique_id, MIN(order_month) AS cohort_month
    FROM analytics.orders_enriched
    WHERE is_valid_sale
    GROUP BY customer_unique_id
), activity AS (
    SELECT DISTINCT
        f.customer_unique_id,
        f.cohort_month,
        (EXTRACT(YEAR FROM o.order_month) - EXTRACT(YEAR FROM f.cohort_month)) * 12
          + EXTRACT(MONTH FROM o.order_month) - EXTRACT(MONTH FROM f.cohort_month) AS month_offset
    FROM firsts f
    JOIN analytics.orders_enriched o
      ON o.customer_unique_id = f.customer_unique_id AND o.is_valid_sale
)
SELECT
    cohort_month,
    COUNT(*) FILTER (WHERE month_offset = 0) AS cohort_size,
    CASE WHEN cohort_month + INTERVAL '1 months' <= DATE '2018-08-01' THEN
        ROUND(100.0 * COUNT(*) FILTER (WHERE month_offset = 1) / COUNT(*) FILTER (WHERE month_offset = 0), 2)
    END AS m1_pct,
    CASE WHEN cohort_month + INTERVAL '2 months' <= DATE '2018-08-01' THEN
        ROUND(100.0 * COUNT(*) FILTER (WHERE month_offset = 2) / COUNT(*) FILTER (WHERE month_offset = 0), 2)
    END AS m2_pct,
    CASE WHEN cohort_month + INTERVAL '3 months' <= DATE '2018-08-01' THEN
        ROUND(100.0 * COUNT(*) FILTER (WHERE month_offset = 3) / COUNT(*) FILTER (WHERE month_offset = 0), 2)
    END AS m3_pct,
    CASE WHEN cohort_month + INTERVAL '6 months' <= DATE '2018-08-01' THEN
        ROUND(100.0 * COUNT(*) FILTER (WHERE month_offset = 6) / COUNT(*) FILTER (WHERE month_offset = 0), 2)
    END AS m6_pct
FROM activity
WHERE cohort_month BETWEEN '2017-01-01' AND '2018-08-01'
GROUP BY cohort_month
ORDER BY cohort_month;
\o

-- E5. RFM segmentation. Grain: 1 row per segment.
--     Reference date = day after the last purchase in the data. NTILE(5) splits customers into
--     quintiles; frequency uses plain order counts because ~97% buy once (quintiles would be arbitrary).
\o outputs/e5_rfm_segments.csv
WITH ref AS (
    SELECT MAX(order_purchase_timestamp)::date + 1 AS ref_date FROM raw.orders
), rfm AS (
    SELECT
        customer_unique_id,
        (SELECT ref_date FROM ref) - MAX(order_purchase_timestamp)::date AS recency_days,
        COUNT(*)                                                       AS frequency,
        SUM(payment_value)                                             AS monetary
    FROM analytics.orders_enriched
    WHERE is_valid_sale AND payment_value IS NOT NULL
    GROUP BY customer_unique_id
), scored AS (
    SELECT *,
           NTILE(5) OVER (ORDER BY recency_days DESC) AS r_score,  -- 5 = most recent
           NTILE(5) OVER (ORDER BY monetary)          AS m_score   -- 5 = highest spend
    FROM rfm
)
SELECT
    CASE
        WHEN frequency >= 2 AND r_score >= 4                  THEN '1. Active repeat buyers'
        WHEN frequency >= 2                                    THEN '2. Lapsed repeat buyers'
        WHEN r_score >= 4 AND m_score >= 4                     THEN '3. New high spenders'
        WHEN r_score >= 4                                      THEN '4. New low/mid spenders'
        WHEN m_score >= 4                                      THEN '5. Lapsed high spenders'
        ELSE                                                        '6. Lapsed low/mid spenders'
    END                                   AS segment,
    COUNT(*)                              AS customers,
    ROUND(100.0 * COUNT(*) / SUM(COUNT(*)) OVER (), 1) AS pct_customers,
    ROUND(AVG(recency_days))              AS avg_recency_days,
    ROUND(AVG(frequency), 2)              AS avg_orders,
    ROUND(AVG(monetary), 2)               AS avg_spend,
    ROUND(100.0 * SUM(monetary) / SUM(SUM(monetary)) OVER (), 1) AS pct_of_spend
FROM scored
GROUP BY 1
ORDER BY 1;
\o

-- =========================================================================
-- F. Payment methods and installments. Grain: payment rows for type mix; orders for installments.
-- =========================================================================
\o outputs/f1_payment_methods.csv
SELECT
    p.payment_type,
    COUNT(*)                                            AS payment_rows,
    COUNT(DISTINCT p.order_id)                          AS orders,
    SUM(p.payment_value)                                AS payment_value,
    ROUND(100.0 * SUM(p.payment_value) / SUM(SUM(p.payment_value)) OVER (), 1) AS value_share_pct,
    ROUND(AVG(p.payment_value), 2)                      AS avg_payment_value,
    ROUND(AVG(p.payment_installments), 2)               AS avg_installments
FROM raw.order_payments p
JOIN raw.orders o ON o.order_id = p.order_id
WHERE o.order_status NOT IN ('canceled', 'unavailable')
GROUP BY p.payment_type
ORDER BY payment_value DESC;
\o

\o outputs/f2_installments.csv
SELECT
    CASE
        WHEN payment_installments <= 1 THEN '1 (single payment)'
        WHEN payment_installments <= 3 THEN '2-3'
        WHEN payment_installments <= 6 THEN '4-6'
        WHEN payment_installments <= 10 THEN '7-10'
        ELSE '11+'
    END                                  AS installments,
    COUNT(*)                             AS credit_card_payments,
    ROUND(100.0 * COUNT(*) / SUM(COUNT(*)) OVER (), 1) AS pct,
    ROUND(AVG(payment_value), 2)         AS avg_payment_value
FROM raw.order_payments
WHERE payment_type = 'credit_card'
GROUP BY 1
ORDER BY MIN(payment_installments);
\o

-- =========================================================================
-- G. Basket: items and sellers per order. Grain: 1 row per bucket of valid orders with items.
-- =========================================================================
\o outputs/g1_basket_size.csv
SELECT
    LEAST(item_count, 5)                 AS items_in_order_capped_5,
    COUNT(*)                             AS orders,
    ROUND(100.0 * COUNT(*) / SUM(COUNT(*)) OVER (), 1) AS pct,
    ROUND(AVG(payment_value), 2)         AS avg_payment_value,
    COUNT(*) FILTER (WHERE seller_count > 1) AS multi_seller_orders
FROM analytics.orders_enriched
WHERE is_valid_sale AND item_count > 0
GROUP BY 1
ORDER BY 1;
\o

\pset format aligned
\pset footer on
