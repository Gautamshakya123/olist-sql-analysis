-- 06_validation.sql
-- Proves the analytics layer neither loses nor double-counts rows or money.
-- Each check compares a number from the views with the same number computed a second,
-- independent way from the raw tables. The script ends with an error if any check fails.

CREATE TEMP TABLE validation AS
SELECT * FROM (
    SELECT 1 AS n, 'orders_enriched has one row per order' AS check_name,
           (SELECT COUNT(*) FROM analytics.orders_enriched)::numeric AS from_views,
           (SELECT COUNT(*) FROM raw.orders)::numeric                AS from_raw
    UNION ALL SELECT 2, 'orders_enriched order_id is unique',
           (SELECT COUNT(DISTINCT order_id) FROM analytics.orders_enriched),
           (SELECT COUNT(*) FROM analytics.orders_enriched)
    UNION ALL SELECT 3, 'item revenue total unchanged by joins',
           (SELECT SUM(item_revenue) FROM analytics.orders_enriched),
           (SELECT SUM(price) FROM raw.order_items)
    UNION ALL SELECT 4, 'freight total unchanged by joins',
           (SELECT SUM(freight_value) FROM analytics.orders_enriched),
           (SELECT SUM(freight_value) FROM raw.order_items)
    UNION ALL SELECT 5, 'payment total unchanged by joins',
           (SELECT SUM(payment_value) FROM analytics.orders_enriched),
           (SELECT SUM(payment_value) FROM raw.order_payments)
    UNION ALL SELECT 6, 'item_details has one row per order item',
           (SELECT COUNT(*) FROM analytics.item_details),
           (SELECT COUNT(*) FROM raw.order_items)
    UNION ALL SELECT 7, 'item_details price total',
           (SELECT SUM(price) FROM analytics.item_details),
           (SELECT SUM(price) FROM raw.order_items)
    UNION ALL SELECT 8, 'review summary has one row per reviewed order',
           (SELECT COUNT(*) FROM analytics.order_review_summary),
           (SELECT COUNT(DISTINCT order_id) FROM raw.order_reviews)
    UNION ALL SELECT 9, 'valid-sale item revenue 2017-01..2018-08 (view vs raw)',
           (SELECT SUM(item_revenue) FROM analytics.orders_enriched
            WHERE is_valid_sale AND order_month BETWEEN '2017-01-01' AND '2018-08-01'),
           (SELECT SUM(oi.price) FROM raw.order_items oi JOIN raw.orders o USING (order_id)
            WHERE o.order_status NOT IN ('canceled', 'unavailable')
              AND o.order_purchase_timestamp >= '2017-01-01' AND o.order_purchase_timestamp < '2018-09-01')
    UNION ALL SELECT 10, 'category totals add up to valid item revenue',
           (SELECT SUM(price) FROM analytics.item_details WHERE is_valid_sale),
           (SELECT SUM(item_revenue) FROM analytics.orders_enriched WHERE is_valid_sale)
    UNION ALL SELECT 11, 'late delivered orders (view vs raw)',
           (SELECT COUNT(*) FROM analytics.orders_enriched WHERE has_valid_delivery AND is_late),
           (SELECT COUNT(*) FROM raw.orders
            WHERE order_status = 'delivered'
              AND order_delivered_customer_date >= order_purchase_timestamp
              AND order_delivered_customer_date::date > order_estimated_delivery_date::date)
    UNION ALL SELECT 12, 'repeat customers (view vs raw)',
           (SELECT COUNT(*) FROM (SELECT customer_unique_id FROM analytics.orders_enriched
                                  WHERE is_valid_sale GROUP BY 1 HAVING COUNT(*) >= 2) x),
           (SELECT COUNT(*) FROM (SELECT c.customer_unique_id FROM raw.orders o
                                  JOIN raw.customers c USING (customer_id)
                                  WHERE o.order_status NOT IN ('canceled', 'unavailable')
                                  GROUP BY 1 HAVING COUNT(DISTINCT o.order_id) >= 2) x)
) t;

SELECT n, check_name, from_views, from_raw,
       CASE WHEN from_views = from_raw THEN 'PASS' ELSE 'FAIL' END AS result
FROM validation
ORDER BY n;

-- Why the summaries matter: joining items and payments directly multiplies rows.
-- This is the wrong way, shown only to measure the inflation it would cause.
WITH naive AS (
    SELECT SUM(p.payment_value) AS naive_payment_total
    FROM raw.orders o
    JOIN raw.order_items oi    ON oi.order_id = o.order_id
    JOIN raw.order_payments p  ON p.order_id = o.order_id
)
SELECT
    naive_payment_total,
    (SELECT SUM(payment_value) FROM raw.order_payments)                  AS true_payment_total,
    ROUND(100.0 * (naive_payment_total / (SELECT SUM(payment_value) FROM raw.order_payments) - 1), 1)
                                                                         AS inflation_pct
FROM naive;

DO $$
DECLARE failed int;
BEGIN
    SELECT COUNT(*) INTO failed FROM validation WHERE from_views IS DISTINCT FROM from_raw;
    IF failed > 0 THEN
        RAISE EXCEPTION '% validation check(s) failed', failed;
    END IF;
    RAISE NOTICE 'All validation checks passed';
END $$;
