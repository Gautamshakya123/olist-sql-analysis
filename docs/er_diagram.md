# Entity-relationship diagram

GitHub renders this diagram automatically. In VS Code, use a Mermaid preview extension.

```mermaid
erDiagram
    customers ||--o{ orders : "places (1 customer_id per order)"
    orders ||--o{ order_items : "contains"
    orders ||--o{ order_payments : "paid by"
    orders ||--o{ order_reviews : "reviewed in"
    products ||--o{ order_items : "sold as"
    sellers ||--o{ order_items : "sells"
    category_translation |o--o{ products : "translates category"
    geolocation }o--o{ customers : "zip prefix (many-to-many)"
    geolocation }o--o{ sellers : "zip prefix (many-to-many)"

    customers {
        text customer_id PK "one per order"
        text customer_unique_id "the real person"
        text customer_zip_code_prefix
        text customer_city
        text customer_state
    }
    orders {
        text order_id PK
        text customer_id FK
        text order_status
        timestamp order_purchase_timestamp
        timestamp order_approved_at
        timestamp order_delivered_carrier_date
        timestamp order_delivered_customer_date
        timestamp order_estimated_delivery_date
    }
    order_items {
        text order_id PK,FK
        int order_item_id PK "1, 2, 3 inside the order"
        text product_id FK
        text seller_id FK
        timestamp shipping_limit_date
        numeric price
        numeric freight_value
    }
    order_payments {
        text order_id PK,FK
        int payment_sequential PK
        text payment_type
        int payment_installments
        numeric payment_value
    }
    order_reviews {
        text review_id "not unique"
        text order_id FK
        int review_score
        text review_comment_title
        text review_comment_message
        timestamp review_creation_date
        timestamp review_answer_timestamp
    }
    products {
        text product_id PK
        text product_category_name
        int product_weight_g
        int product_length_cm
        int product_height_cm
        int product_width_cm
    }
    sellers {
        text seller_id PK
        text seller_zip_code_prefix
        text seller_city
        text seller_state
    }
    category_translation {
        text product_category_name PK
        text product_category_name_english
    }
    geolocation {
        text geolocation_zip_code_prefix "not unique"
        numeric geolocation_lat
        numeric geolocation_lng
        text geolocation_city
        text geolocation_state
    }
```

## Keys in plain words

| Relationship | Key | Cardinality | Note |
|---|---|---|---|
| customers to orders | `customer_id` | 1 : 1 in practice | Olist creates a new `customer_id` for every order. Use `customer_unique_id` to find the same person across orders. |
| orders to order_items | `order_id` | 1 : 0..21 | 775 orders have no items (mostly canceled or unavailable). |
| orders to order_payments | `order_id` | 1 : 0..29 | Split payments and vouchers create several rows. One order has no payment row. |
| orders to order_reviews | `order_id` | 1 : 0..3 | 547 orders have 2 or 3 reviews, and 768 have none. |
| products to order_items | `product_id` | 1 : many | Every item matches a product. |
| sellers to order_items | `seller_id` | 1 : many | An order can have several sellers. |
| category_translation to products | `product_category_name` | 0..1 : many | No foreign key: 2 categories have no English name. |
| geolocation to customers/sellers | zip prefix | many : many | About 53 rows per prefix (several coordinates per area), so it is not a lookup table. Join it only after aggregating. |
