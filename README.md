# E-Commerce SQL Analysis: Olist Brazilian Marketplace

End-to-end SQL analysis of about 100k marketplace orders in **PostgreSQL**: schema design, loading, data-quality checks, analytical views with a controlled grain, and business analysis using joins, CTEs and window functions.

**Role:** Data Analyst / SQL Analyst · **Stack:** PostgreSQL 18, SQL, psql/pgAdmin, PowerShell

## Key results

| | |
|---|---|
| Orders analysed | 99,441 (98,207 valid sales) · 96,096 customers · 3,095 sellers |
| Growth | Jan–Aug 2018 vs 2017: **+137% orders**, AOV flat (R$ 158 → R$ 161) |
| Concentration | 8 of 74 categories = 54% of item revenue; 17.7% of sellers = 80% |
| Delivery | **6.8% late**; median 10.2 days; north/northeast states 16–26 days |
| Reviews | On time **4.29★** vs late **2.27★** (62% of late orders get 1–2★) |
| Loyalty | Only **3.0%** of customers ever bought twice |

Full write-up with evidence and caveats: **[docs/findings.md](docs/findings.md)**

## Screenshots

Each image shows the real SQL from `sql/` next to its real output, from a full run on PostgreSQL 18. All 10 are in [`screenshots/`](screenshots/).

**Late delivery and review scores** (query D2)
![Late delivery vs review score](screenshots/06_late_delivery_vs_reviews.png)

**Monthly revenue with `LAG`, rolling 3-month average and running total** (query A)
![Monthly trend with window functions](screenshots/04_monthly_trend_window_functions.png)

**Validation: all 12 checks pass, and a naive join would overstate payments by 26.9%**
![Validation results](screenshots/10_validation_all_pass.png)

<details>
<summary>More screenshots: load, data quality, views, ranking, LAG/LEAD, RFM, query plan</summary>

**Loading the 9 CSVs**
![Load data](screenshots/01_load_data.png)

**Data-quality checks**
![Data-quality checks](screenshots/02_data_quality_checks.png)

**Order-grain views that prevent double counting**
![Order-grain views](screenshots/03_order_grain_views.png)

**Category ranking with `DENSE_RANK` and cumulative share**
![Category ranking](screenshots/05_category_ranking_pareto.png)

**Customer purchase sequence with `ROW_NUMBER`, `LAG` and `LEAD`**
![Purchase sequence](screenshots/07_purchase_sequence_lag_lead.png)

**RFM segmentation with `NTILE`**
![RFM segments](screenshots/08_rfm_segments_ntile.png)

**`EXPLAIN ANALYZE` with and without an index**
![Query plan](screenshots/09_query_plan_index.png)

</details>

## Project structure

```text
olist-sql-analysis/
├── data/raw/                   9 source CSVs, unchanged (not in git, see "Get the data")
├── sql/
│   ├── 01_create_schema.sql    raw + analytics schemas, typed tables
│   ├── 02_load_data.sql        \copy each CSV, row counts
│   ├── 03_data_quality.sql     30+ checks, then primary/foreign keys and indexes
│   ├── 04_views.sql            order-grain summaries, orders_enriched, item_details
│   ├── 05_analysis_queries.sql 21 business queries, each saved to outputs/*.csv
│   └── 06_validation.sql       12 reconciliation checks (fails loudly)
├── outputs/                    query results as CSV
├── screenshots/                SQL code next to its real results (10 PNGs)
├── docs/
│   ├── findings.md             8 findings and recommendations
│   ├── data_dictionary.md      tables, grains, KPI definitions, data-quality treatment
│   ├── er_diagram.md           Mermaid ER diagram and key cardinalities
│   └── query_plans.md          EXPLAIN ANALYZE, index decisions
└── run_all.ps1                 builds everything with one command
```

## Get the data

- Official source: [Kaggle: Brazilian E-Commerce Public Dataset by Olist](https://www.kaggle.com/datasets/olistbr/brazilian-ecommerce) (license **CC BY-NC-SA 4.0**). Unzip the 9 CSVs into `data/raw/`.
- The copy used here was downloaded on **2026-12-21** from the public mirror [huggingface.co/datasets/bulutttt/olist-raw-data](https://huggingface.co/datasets/bulutttt/olist-raw-data). Its row counts match the Kaggle original (99,441 orders, 112,650 items, 103,886 payments, 99,224 reviews).

The files must keep their original names, for example `olist_orders_dataset.csv`.

## How to run

**Option A: one command (recommended).** This needs PostgreSQL installed (`psql` comes with it). In PowerShell, from the project folder:

```powershell
.\run_all.ps1
```

It creates the database `olist_analysis` if needed, runs `sql/01` to `06` in order, stops at the first error, and writes the results to `outputs/`. psql asks for your `postgres` password at each step. To be asked only once, set it for the session first with `$env:PGPASSWORD = Read-Host`.
Options: `-Port 5433`, `-User myuser`, `-PgBin "C:\Program Files\PostgreSQL\17\bin"`.

**Option B: pgAdmin.**
1. Create the database `olist_analysis` and open the Query Tool on it.
2. Run `01_create_schema.sql`.
3. Load each CSV: right-click the table under `raw` → **Import/Export Data** → Import, Format `csv`, Header **on**, Encoding `UTF8`. Lines starting with `\copy` in `02_load_data.sql` only work in psql.
4. Run `03`, `04` and `06` as they are. In `05`, select one query at a time and run it; the `\pset` and `\o` lines are psql-only.

The full build takes about 1 minute on a laptop.

## How the analysis avoids double counting

Items, payments and reviews are all **one-to-many** with orders. Joining them directly multiplies rows: an order with 3 items and 2 payments becomes 6 rows. `06_validation.sql` measures this: the naive join inflates total payments by **26.9%**.

So `04_views.sql` first rolls each child table up to **one row per order** (`order_item_summary`, `order_payment_summary`, `order_review_summary`) and only then joins them into `orders_enriched`. `06_validation.sql` then checks the view totals against the raw tables (row counts, item revenue, freight, payments, late orders, repeat customers). All **12 checks pass**.

## SQL techniques shown

| Technique | Where |
|---|---|
| Multi-table joins, LEFT JOIN anti-joins, `NOT EXISTS` | `03`, `04` |
| CTEs | almost every query in `05` |
| `ROW_NUMBER`, `RANK`, `DENSE_RANK`, `NTILE` | B1, B2, B3, E2, E3, E5 |
| `LAG` / `LEAD` | A (MoM growth), E2 (days between purchases), E3 (purchase sequence) |
| Running totals and rolling windows (`ROWS BETWEEN 2 PRECEDING`) | A, B1 (Pareto) |
| `PERCENTILE_CONT` (median), `FILTER`, `ARRAY_AGG ... [1]` | C1–C4, D, `04_views.sql` |
| Cohort retention, RFM segmentation | E4, E5 |
| `EXPLAIN (ANALYZE, BUFFERS)`, indexing | [docs/query_plans.md](docs/query_plans.md) |

Every query states its **grain** and filters in a comment. Window partitions are explained where they are used: for example, `PARTITION BY customer_unique_id ORDER BY purchase time` keeps the gaps between purchases inside one person's history.

## Assumptions

- **Valid sale** = every status except `canceled` and `unavailable` (shipped and processing orders count).
- **Item revenue** = product prices only. **Payment value** = what customers paid, including freight and vouchers. They are reported separately and never mixed.
- **Late** = delivered on a calendar day after the estimated date, for delivered orders with valid timestamps.
- **Customer** = `customer_unique_id`. The `customer_id` column is new for every order.
- **Trend window** = 2017-01 to 2018-08. The months before and after are too thin.
- No source rows were deleted. Anomalies are classified in [data_dictionary.md](docs/data_dictionary.md#data-quality-findings-and-how-each-is-treated).

## Resume bullet

> Analyzed 99k orders of the Olist e-commerce dataset in PostgreSQL. Built a raw → analytics layer with order-grain views that prevent join fan-out (a naive join overstated payments by 27%), 30+ data-quality checks and 12 reconciliation tests. Used CTEs and window functions (LAG, RANK, NTILE, rolling sums, percentiles) to show that late deliveries (6.8% of orders) score 2.0 stars lower in reviews, that 18% of sellers generate 80% of revenue, and that only 3% of customers repurchase.

## License

Code and docs: MIT (see `LICENSE`). Olist data: CC BY-NC-SA 4.0, not included in this repository.
