# Findings

Dataset: Olist marketplace, 99,441 orders from 96,096 customers and 3,095 sellers, purchased 2016-09-04 to 2018-10-17.
Unless stated otherwise: valid sales only (canceled and unavailable excluded), money in R$, and trend figures cover the complete months **2017-01 to 2018-08**.
Each finding names the query in `sql/05_analysis_queries.sql` and the CSV in `outputs/` that backs it. Definitions are in [data_dictionary.md](data_dictionary.md#kpi-definitions).

---

## 1. Growth came from more orders, not bigger baskets

| Jan–Aug | Orders | Item revenue | AOV (payment / order) |
|---|---:|---:|---:|
| 2017 | 22,562 | R$ 3.08 M | R$ 158.49 |
| 2018 | 53,531 | R$ 7.34 M | R$ 160.55 |
| Change | **+137%** | **+138%** | +1.3% |

- Volume more than doubled year on year while AOV stayed flat, between R$ 147 and R$ 174 every month.
- The peak month is **November 2017** (Black Friday): 7,423 orders and R$ 1.00 M item revenue, +52% month on month. December fell back 26%.
- From January 2018, item revenue **plateaus** at R$ 0.84–0.99 M a month, and the rolling 3-month average has been slowly falling since May 2018.

*Evidence:* query A, `a_monthly_trend.csv`, `a_yoy_jan_aug.csv`.
*Caveat:* item revenue excludes freight. Payment value (R$ 15.7 M for valid orders) includes freight and voucher effects. Months before 2017 and after 2018-08 are left out because they are too thin.

## 2. Revenue is concentrated in a few categories and sellers

- **8 of 74 categories make 54% of item revenue.** The leaders are health_beauty (9.3%), watches_gifts (8.9%), bed_bath_table (7.7%), sports_leisure (7.3%) and computers_accessories (6.7%).
- **129 sellers (4.2%) make half of item revenue, and 540 (17.7% of 3,053) make 80%:** a classic Pareto shape.
- The top seller by revenue (SP, 1,131 orders, R$ 229 k) has a 10.5% late rate, above the 6.8% marketplace average. High volume does not guarantee good delivery.

*Evidence:* queries B1–B3, `b1_category_performance.csv`, `b2_top_sellers.csv`, `b3_seller_pareto.csv`.
*Caveat:* seller rankings include only sellers with at least 50 valid orders. 610 products have no category and appear as `unknown` (1.3% of revenue).

## 3. About 1 in 15 delivered orders arrives late, mostly in a few bad months

- **6.77% late** (6,534 of 96,470 delivered orders). Median delivery is **10.2 days** (average 12.6; the long tail pulls the average up).
- Estimates are padded: the median order arrives **12 days before** its estimated date. When an order is late, the median delay is **7 days**.
- Lateness clusters in time: **Nov 2017 12.4%, Feb 2018 14.1%, Mar 2018 19.0%**, compared with 1–7% in most other months (June 2018: 1.2%).

*Evidence:* queries C1–C2, `c1_delivery_overall.csv`, `c2_delivery_by_month.csv`.
*Caveat:* "late" compares calendar dates because the estimate has no time. 8 orders marked delivered with no delivery date are excluded.

## 4. Late delivery goes with much worse reviews

| Delivery | Reviewed orders | Avg score | 5 stars | 1–2 stars |
|---|---:|---:|---:|---:|
| On time | 89,443 | **4.29** | 62.3% | 9.3% |
| Late | 6,381 | **2.27** | 16.5% | **62.4%** |

- The score falls steeply with the delay: 1–3 days late averages 3.29, and 4–7 days late averages 2.10. Beyond a week it is about 1.7, with about 80% of reviews at 1–2 stars.
- Orders that never arrived score lowest of all: canceled 1.80, unavailable 1.53.

*Evidence:* queries D1–D3, `d1_reviews_on_time_vs_late.csv`, `d2_reviews_by_lateness.csv`.
*Caveat:* this is an **association, not proof of cause**. Late orders may also differ in product, seller or region. It still makes punctuality the clearest lever on ratings in this data.

## 5. Distance drives delivery time, lateness and freight

- **São Paulo state is 42% of delivered orders**, with a median delivery of 7.2 days, 4.5% late, and R$ 17 freight per order (13.9% of item value).
- North and northeast states wait **16–26 days** (AM 25.9, RR 25.0, AP 24.3, AL 22.3) and pay **R$ 30–49 freight per order** (19–28% of item value). AL is late 21.4% of the time, MA 17.4%.
- Same-state shipments take a median **6.6 days** at R$ 13.45 freight per item (4.4% late). Cross-state shipments take **12.7 days** at R$ 23.63 (7.8% late).

*Evidence:* queries C3–C4, `c3_delivery_freight_by_state.csv`, `c4_same_vs_cross_state.csv`.
*Caveat:* small states have few orders (RR 41, AP 67), so their rates move a lot. Geography uses the state code, not the noisy geolocation table.

## 6. Freight weighs most on cheap, bulky categories

- Freight as a share of item value: **electronics 29.5%**, office_furniture 25.0%, furniture_decor 23.7% and housewares 23.2%, compared with watches_gifts 8.4% and computers 4.4%.
- Low-value niche categories are worst: home_comfort_2 54%, flowers 44%.

*Evidence:* query B1, column `freight_pct_of_item_value`.
*Caveat:* freight is per item as charged. It is not the true shipping cost to Olist.

## 7. Almost nobody comes back

- Only **3.04% of customers (2,888 of 94,990)** placed more than one valid order. The average is 1.03 orders per customer.
- **30% of "repeat" purchases happen within 24 hours** of the previous one (965 of 3,217), which looks like one basket split into several orders. Without those, the median gap between purchases is **71.5 days**.
- Month-1 retention is **0.2–0.7%** for every cohort.
- RFM: 97% of customers bought once. "Lapsed high spenders", who bought once, 227 or more days before the data ends, and spent in the top 40%, are 22% of customers and **40% of all spend**. They are the obvious win-back target.

*Evidence:* queries E1–E5, `e1_repeat_purchase.csv`, `e2_days_between_purchases.csv`, `e4_cohort_retention.csv`, `e5_rfm_segments.csv`.
*Caveat:* the window is about 2 years and customers who joined in mid-2018 had little time to return. Repeat buying could also happen outside Olist's marketplace channel.

## 8. Credit cards and instalments carry the market

- Credit cards are **78.5% of payment value**; boleto (bank slip) is 18%, vouchers 2.2% and debit 1.3%.
- **67% of card payments are split into 2 or more instalments** (average 3.5). Ticket size rises with instalments: R$ 96 for a single payment against R$ 334 for 7–10 instalments.
- 90% of orders contain one item; only 1.3% of all orders (13% of multi-item orders) involve more than one seller.

*Evidence:* queries F1–F2 and G1, `f1_payment_methods.csv`, `f2_installments.csv`, `g1_basket_size.csv`.
*Caveat:* instalment counts come from the payment row. Interest charges are not visible separately.

---

## Recommendations (what the evidence supports)

1. **Fix delivery in peak periods first.** Lateness spiked in Nov 2017 and Feb–Mar 2018, and late orders score about 2 stars lower. Carrier capacity planning before Black Friday is the highest-value lever.
2. **Use regional estimates and fulfilment for the north and northeast.** Delivery there takes 2–3× longer and freight is 2–3× higher. More same-state sellers or warehouses cut both.
3. **Run a win-back programme for lapsed high spenders.** They hold 40% of spend and only 3% of customers ever return.
4. **Coach high-volume sellers with high late rates.** Several top-25 sellers run 10–14% late, against a 6.8% average.
