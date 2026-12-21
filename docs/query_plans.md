# Query plans and indexing decisions

These plans were captured with `EXPLAIN (ANALYZE, BUFFERS)` on PostgreSQL 18, using the full dataset on a laptop.
Timings vary between runs, so compare them with each other, not as absolute numbers.

## Indexes created (end of `03_data_quality.sql`)

Primary keys give indexes on `order_id`, `customer_id`, `product_id`, `seller_id`, (`order_id`, `order_item_id`) and (`order_id`, `payment_sequential`).
Extra indexes go on join and lookup columns that no primary key covers:

| Index | Why |
|---|---|
| `orders (customer_id)` | Joins orders to customers |
| `order_items (product_id)`, `order_items (seller_id)` | Category and seller analysis |
| `order_reviews (order_id)` | Reviews have no PK; joined by order |
| `customers (customer_unique_id)` | Looking up a person's full history |
| `geolocation (geolocation_zip_code_prefix)` | 1M rows, joined by prefix |

## 1. Lookup of one customer's history: index vs no index

```sql
EXPLAIN (ANALYZE, BUFFERS)
SELECT o.order_id, o.order_purchase_timestamp, o.order_status
FROM raw.customers c
JOIN raw.orders o ON o.customer_id = c.customer_id
WHERE c.customer_unique_id = '8d50f5eadf50201ccdcedfb9e2ac8455';
```

**With** `customers (customer_unique_id)`:

```
Nested Loop  (actual time=0.203..0.577 rows=17 loops=1)
  Buffers: shared hit=85 read=3
  ->  Index Scan using customers_customer_unique_id_idx on customers c  (rows=17)
  ->  Index Scan using orders_customer_id_idx on orders o  (rows=1 loops=17)
Execution Time: 0.654 ms
```

**Without** it (index dropped inside a transaction, then rolled back):

```
Nested Loop  (actual time=2.195..15.787 rows=17 loops=1)
  Buffers: shared hit=1564
  ->  Seq Scan on customers c
        Filter: (customer_unique_id = '8d50...'::text)
        Rows Removed by Filter: 99424
  ->  Index Scan using orders_customer_id_idx on orders o  (rows=1 loops=17)
Execution Time: 15.847 ms
```

**Result:** about 24× faster (0.65 ms vs 15.8 ms) and 18× fewer buffers (88 vs 1,564). Without the index, PostgreSQL reads all 99,441 customer rows to find 17.
This matters for lookups, for example a customer-service screen. Full-table analysis would not use this index.

## 2. The expensive query: monthly trend over `orders_enriched`

```sql
EXPLAIN (ANALYZE, BUFFERS)
SELECT order_month, COUNT(*), SUM(item_revenue), SUM(payment_value)
FROM analytics.orders_enriched
WHERE is_valid_sale AND order_month BETWEEN '2017-01-01' AND '2018-08-01'
GROUP BY order_month;
```

Main parts of the plan (execution time **672 ms**):

```
GroupAggregate  (rows=20)
  ->  Gather Merge  (Workers Launched: 1)
        ->  Merge Left Join  (o.order_id = order_payments.order_id)
              ->  Merge Left Join  (o.order_id = order_items.order_id)
                    ->  Sort  (Sort Method: external merge  Disk: 2640kB)
                          ->  Nested Loop  (rows=48955 loops=2)
                                ->  Parallel Seq Scan on orders o  (cost..rows=289) (actual rows=48955)
                                ->  Index Only Scan using customers_pkey  (loops=97910)
                    ->  GroupAggregate on order_items via order_items_pkey (98,665 orders)
              ->  GroupAggregate on order_payments via order_payments_pkey (99,439 orders)
```

What it shows:

1. **The join to reviews is not in the plan.** The query does not use any review column, and the review summary has one row per `order_id`, so PostgreSQL removes the LEFT JOIN. Because the view has a clear grain, it costs nothing when the review columns are not used.
2. **The item and payment summaries are read in `order_id` order straight from the primary-key indexes**, then merge-joined. No hashing is needed.
3. **Bad row estimate.** The filter `order_month BETWEEN ...` is on `date_trunc('month', ...)::date`, an expression with no statistics. PostgreSQL guessed **289 rows but got 48,955**. Because of that guess it chose a nested loop with 97,910 index probes into customers, and a sort that spilled to disk.

Fix tried: filter on the plain column instead.

```sql
WHERE is_valid_sale
  AND order_purchase_timestamp >= '2017-01-01' AND order_purchase_timestamp < '2018-09-01'
```

The estimate becomes 56,876 against 48,955 actual. The plan switches to a **Parallel Hash Join** with customers, and execution drops to about **613–638 ms**.

**Honest conclusion:** fixing the estimate gives a better plan but only about 8% speed-up. Most of the time is spent rolling up all 112k items and 104k payments per order, which the view does for every query. If this dashboard query ran often, the next step would be a `MATERIALIZED VIEW` of `orders_enriched` (refreshed after each load) with an index on `order_purchase_timestamp`. That is not done here: 0.6 seconds is fine for analysis on 100k orders.

## Practices followed

- No `SELECT *` in the analysis queries. The only one is `b2_top_sellers`, which selects every column of its own CTE.
- One-to-many tables are aggregated before joining (see `04_views.sql`), and `06_validation.sql` proves the totals.
- Explicit `::date`, `::numeric` and `::int` casts; `COALESCE` for missing items and categories; `FILTER` for conditional counts.
- CTEs are used for readability. PostgreSQL 12+ inlines them, so they do not block the optimizer.
