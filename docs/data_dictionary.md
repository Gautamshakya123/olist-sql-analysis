# Data dictionary

Source: Olist Brazilian E-Commerce Public Dataset (Kaggle `olistbr/brazilian-ecommerce`, license CC BY-NC-SA 4.0).
Purchases run from **2016-09-04 to 2018-10-17**. Monetary values are in Brazilian reais (R$).
See [er_diagram.md](er_diagram.md) for how the tables connect.

## Layers

| Schema | What it holds | Built by |
|---|---|---|
| `raw` | The 9 CSVs loaded as they are, with typed columns and nothing deleted. Keys are added after the quality checks. | `01_create_schema.sql`, `02_load_data.sql`, `03_data_quality.sql` |
| `analytics` | Views with a fixed, documented grain. All analysis reads from here. | `04_views.sql` |

The guide's separate staging layer is not needed. The CSVs load cleanly into typed tables (0 load errors), so the raw tables do that job.

## Raw tables

| Table | Rows | Grain (one row is...) | Key |
|---|---:|---|---|
| `raw.orders` | 99,441 | an order | PK `order_id` |
| `raw.customers` | 99,441 | a customer record for one order | PK `customer_id` |
| `raw.order_items` | 112,650 | one item line in an order | PK (`order_id`, `order_item_id`) |
| `raw.order_payments` | 103,886 | one payment instalment line | PK (`order_id`, `payment_sequential`) |
| `raw.order_reviews` | 99,224 | one review | none (`review_id` repeats) |
| `raw.products` | 32,951 | a product | PK `product_id` |
| `raw.sellers` | 3,095 | a seller | PK `seller_id` |
| `raw.category_translation` | 71 | a Portuguese category name | PK `product_category_name` |
| `raw.geolocation` | 1,000,163 | one coordinate sample for a zip prefix | none |

### Columns

**orders**

| Column | Type | Meaning |
|---|---|---|
| order_id | text | Order identifier |
| customer_id | text | Links to `customers`; unique per order |
| order_status | text | delivered, shipped, canceled, unavailable, invoiced, processing, created, approved |
| order_purchase_timestamp | timestamp | When the customer placed the order |
| order_approved_at | timestamp | When payment was approved |
| order_delivered_carrier_date | timestamp | When the seller handed it to the carrier |
| order_delivered_customer_date | timestamp | When the customer received it |
| order_estimated_delivery_date | timestamp | Delivery date promised at purchase (date only, time is 00:00) |

**customers**: `customer_id` (per order), `customer_unique_id` (the person; 96,096 distinct), `customer_zip_code_prefix` (text, 5 digits, keeps leading zeros), `customer_city`, `customer_state` (2-letter code).

**order_items**: `order_id`, `order_item_id` (1..21 inside the order), `product_id`, `seller_id`, `shipping_limit_date` (seller's deadline to hand over), `price` (item price), `freight_value` (freight for that item).

**order_payments**: `order_id`, `payment_sequential` (1..29), `payment_type` (credit_card, boleto, voucher, debit_card, not_defined), `payment_installments`, `payment_value`.

**order_reviews**: `review_id`, `order_id`, `review_score` (1–5), `review_comment_title`, `review_comment_message` (Portuguese free text, often empty), `review_creation_date` (survey sent), `review_answer_timestamp` (customer answered).

**products**: `product_id`, `product_category_name` (Portuguese), `product_name_lenght` and `product_description_lenght` (the source's spelling, kept), `product_photos_qty`, `product_weight_g`, `product_length_cm`, `product_height_cm`, `product_width_cm`.

**sellers**: `seller_id`, `seller_zip_code_prefix`, `seller_city`, `seller_state`.

**category_translation**: `product_category_name`, `product_category_name_english`.

**geolocation**: `geolocation_zip_code_prefix`, `geolocation_lat`, `geolocation_lng`, `geolocation_city`, `geolocation_state`.

## Analytics views

| View | Grain | Purpose |
|---|---|---|
| `analytics.order_item_summary` | 1 row per order with items | item_count, seller_count, item_revenue (sum of price), freight_value |
| `analytics.order_payment_summary` | 1 row per order with payments | payment_rows, payment_value, max_installments, payment_types |
| `analytics.order_review_summary` | 1 row per reviewed order | review_count, avg_review_score, latest_review_score |
| `analytics.orders_enriched` | 1 row per order (99,441) | The order plus customer, the three summaries, and delivery metrics |
| `analytics.item_details` | 1 row per order item (112,650) | The item plus English category, order status/month, customer and seller state |

The order-level summaries exist because joining items and payments directly multiplies rows. `06_validation.sql` measures this: the naive join inflates total payment value by **26.9%**.

## KPI definitions

| KPI | Definition |
|---|---|
| Valid sale | `order_status NOT IN ('canceled','unavailable')`: 98,207 orders. Shipped and processing orders count as sales. |
| Item revenue | `SUM(order_items.price)`. Product value only, no freight. Labelled "item revenue" everywhere. |
| Payment value | `SUM(order_payments.payment_value)`, what customers paid: items plus freight, adjusted by vouchers and interest. |
| AOV | Payment value / number of valid orders |
| Delivery days | `order_delivered_customer_date - order_purchase_timestamp`, in days |
| Valid delivery | Status delivered, customer delivery date present and not before purchase: 96,470 orders |
| Late | Delivered on a calendar day after the estimated date (the estimate has no time, so same-day delivery counts as on time) |
| Days vs estimate | Delivery date minus estimated date (negative means early) |
| Review score per order | The latest review by answer time (547 orders have more than one) |
| Customer | `customer_unique_id` (a person), never `customer_id` |
| Repeat customer | A person with 2 or more valid orders in the full window |
| Trend window | 2017-01 to 2018-08. 2016 (329 orders, with no orders at all in Nov 2016) and 2018-09/10 (20 orders) are too thin for month-on-month figures. |

## Data-quality findings and how each is treated

Every check is in `03_data_quality.sql`. No rows were deleted.

| Issue | Count | Treatment |
|---|---:|---|
| Duplicate or null primary keys (orders, customers, products, sellers, items, payments) | 0 | Primary keys added |
| Orphan foreign keys (items, payments, reviews, orders to customers) | 0 | Foreign keys added |
| `review_id` used on more than one row | 814 | No PK on reviews. All 789 repeated IDs belong to a single person who placed several orders, so one survey covered several orders. Grain is review × order. |
| Orders with 2–3 reviews | 547 | Rolled up per order; the latest score is used |
| Orders with no review | 768 | Left out of review analysis only |
| Orders with no items | 775 | 767 of them are canceled or unavailable. They keep item revenue 0. |
| Orders with no payment row | 1 | Payment value NULL, excluded from AOV and RFM |
| Handed to carrier before approval | 1,359 | Kept. Not used in any metric (only purchase and delivery dates are). |
| Handed to carrier before purchase | 166 | Kept; not used in metrics |
| Delivered to customer before carrier pickup | 23 | Kept; not used in metrics |
| Delivered before purchase | 0 | Would be excluded by `has_valid_delivery` |
| Status delivered but no delivery date | 8 | Excluded from delivery metrics (`has_valid_delivery` = false) |
| Not delivered but has a delivery date | 6 | Excluded from delivery metrics (status is not delivered) |
| Payment total ≠ items + freight (over 1 cent) | 303 of 98,665 | Expected: vouchers, card interest. Revenue and payment are reported as separate KPIs. |
| Zero-value payments | 9 | 6 vouchers and 3 `not_defined` (all on canceled orders). Kept. |
| Credit-card payments with 0 instalments | 2 | Counted in the "1 (single payment)" bucket |
| Items with free freight | 383 | Valid (promotions), kept |
| Products with no category | 610 | Shown as category `unknown` |
| Categories with no English name | 2 | `pc_gamer`, `portateis_cozinha_e_preparadores_de_alimentos`, shown in Portuguese |
| Geolocation exact duplicate rows | 261,831 | Not used in this analysis. State-level geography uses `customer_state` from customers, which is complete. |
| Geolocation rows per zip prefix | about 53 | A prefix is an area, not a point. Average the coordinates per prefix before any join. |
| Customer zip prefixes missing from geolocation | 278 | Would matter only for map work |
