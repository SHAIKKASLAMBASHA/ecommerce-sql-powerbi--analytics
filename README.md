# E-Commerce Revenue Leakage, Returns & Margin Analysis (MySQL + Power BI)

An end-to-end analytics project built on 10,850 rows of messy e-commerce transaction data. Instead of jumping straight into charts, I audited and cleaned the raw data in **MySQL**, reconciled every KPI to the penny, and built a 2-page **Power BI** executive dashboard to pinpoint where the business is losing money—and what to fix first.

---

## Dashboard Preview

### Page 1: Executive Overview
Tracks the financial waterfall from Gross Revenue (`$977.30K`) down to Net Delivered Revenue (`$529.38K`), monthly refund trends, and category/regional performance.
![Executive Overview](images/page1_executive_overview.png)

### Page 2: Returns & Margin Deep Dive
Diagnoses *why* revenue and margin are leaking—specifically discount-driven margin compression, category delivery bottlenecks, and SKU-level performance.
![Returns & Margin Deep Dive](images/page2_returns_margin_deep_dive.png)

---

## The Data Audit (What Was Broken)

Real-world transaction exports are rarely clean. Before running a single aggregation, I audited `raw_ecommerce_transactions` in MySQL and found several issues that would have silently skewed the dashboard:

* **350 duplicate order lines:** Resolved down to **10,500 unique lines** using a `ROW_NUMBER()` survivorship rule that prioritizes final financial states (`Returned > Cancelled > Delivered`), highest refund amount, and most recent delivery/ship timestamps.
* **Bad quantities, prices & discounts:** Instead of blindly deleting dirty rows, I created explicit audit flags (`flag_non_positive_qty_or_price` and `flag_bad_discount`) in the staging view (`stg_ecommerce_transactions`) so every downstream SQL query and DAX measure filters them out consistently while preserving a full audit trail.
* **Multi-currency & messy text:** Standardized all financials into USD using `fx_rate_to_usd`, trimmed whitespace, and normalized inconsistent casing across categories and order statuses.
* **Out-of-range dates:** Handled blank, `1999`, and `2028` timestamps cleanly when connecting to the Power BI `Dim_Date` calendar table so monthly trend visuals stay chronological (`2025-01` to `2026-11`).

---

## What the Numbers Actually Show

Every KPI in Power BI was reconciled directly against the MySQL baseline:

* **Heavy top-line leakage:** Out of **$977.30K** in Gross Revenue, only **$529.38K** is actually realized as Net Delivered Revenue. Total refunds hit **$192.46K**, with a **14.12% return rate** and **12.68% cancellation rate**.
* **Discounts over 20% wreck margins:** Orders with `0%` discount hold a healthy **~62.5% gross margin**, but once discounts cross `>20%`, gross margin drops sharply to **~42.3%**—without generating enough order volume to make up for the profit hit.
* **Home & Kitchen has a serious delivery bottleneck:** While the overall average delivery lag is **34.3 days** (and Beauty & Care sits at **23.4 days**), **Home & Kitchen** averages **46.0 days**—and not coincidentally, carries the highest return rate (**14.95%**).
* **61 "Returned" lines have $0 refunded:** There are 61 order lines marked as `Returned` with zero refund recorded. That usually points to either unlogged store credits, a stuck refund queue, or a sync bug between the warehouse and payment system.

---

## What I'd Recommend on Monday Morning

1. **Cap standard promo discounts at 20%:** Anything above 20% is giving away ~20 points of gross margin on low volume. Reserve deeper discounts strictly for slow-moving clearance SKUs.
2. **Audit Home & Kitchen fulfillment:** A 46-day average delivery time is a direct driver of buyer's remorse and returns. Splitting bulky Home & Kitchen shipments or renegotiating carrier SLAs is the fastest way to pull that 14.95% return rate down.
3. **Reconcile the 61 zero-refund returns:** Have ops and finance audit those 61 lines to confirm whether customers are waiting on owed refunds (a churn risk) or if store-credit redemptions aren't being captured in the transaction table.

---

## Tools & Repository Structure

* **SQL (MySQL Workbench):** Data auditing, deduplication (`ROW_NUMBER`), staging views, CTEs, and baseline KPI reconciliation.
* **Power BI Desktop:** Star Schema (`Cleaned_stg_ecommerce` + `Dim_Date` + dedicated `_Measures` table), DAX (`CALCULATE`, `DIVIDE`, `SUMX`, `AVERAGEX`, `DATEDIFF`), synced global dropdown slicers, and custom sort columns.

```text
ecommerce-sql-powerbi-analytics/
├── sql/
│   ├── 01_data_audit_and_staging.sql      # Raw audit, survivorship deduplication & staging view
│   └── 02_business_analysis_queries.sql   # Reconciled KPIs, leakage, lag & margin queries
├── powerbi/
│   └── ecommerce_executive_dashboard.pbix # 2-page interactive Power BI report
├── images/
│   ├── page1_executive_overview.png
│   └── page2_returns_margin_deep_dive.png
└── README.md
