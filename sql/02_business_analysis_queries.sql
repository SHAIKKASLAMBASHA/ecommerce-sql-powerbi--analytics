/* ============================================================================
   02_business_analysis_queries.sql
   Purpose: Core e-commerce KPI baseline, revenue leakage, category return/lag
            diagnostics, customer concentration, and discount-tier margin analysis.
   ============================================================================ */

-- ----------------------------------------------------------------------------
-- 1. EXECUTIVE KPI BASELINE & REVENUE LEAKAGE BY ORDER STATUS
-- ----------------------------------------------------------------------------
SELECT
    order_status,
    COUNT(DISTINCT order_id) AS distinct_orders,
    ROUND(SUM(gross_amount_usd), 2) AS gross_revenue_usd,
    ROUND(SUM(discounted_gross_usd), 2) AS discounted_gross_usd,
    ROUND(SUM(refund_amount_usd), 2) AS total_refunds_usd,
    ROUND(SUM(discounted_gross_usd - refund_amount_usd), 2) AS net_revenue_usd
FROM stg_ecommerce_transactions
WHERE flag_non_positive_qty_or_price = 0
GROUP BY order_status
ORDER BY gross_revenue_usd DESC;


-- ----------------------------------------------------------------------------
-- 2. CATEGORY RETURN/CANCELLATION RATES, FULFILLMENT LAG & ZERO-REFUND AUDIT
-- ----------------------------------------------------------------------------
WITH cat_metrics AS (
    SELECT
        COALESCE(category, 'Unmapped') AS category,
        SUM(gross_amount_usd) AS total_gross_usd,
        SUM(CASE WHEN order_status = 'Returned' THEN gross_amount_usd ELSE 0 END) AS returned_gross_usd,
        SUM(CASE WHEN order_status = 'Cancelled' THEN gross_amount_usd ELSE 0 END) AS cancelled_gross_usd,
        AVG(CASE
            WHEN order_status = 'Delivered' AND delivery_ts IS NOT NULL AND order_ts IS NOT NULL
            THEN DATEDIFF(delivery_ts, order_ts)
        END) AS avg_delivered_lag_days,
        AVG(CASE
            WHEN order_status = 'Returned' AND delivery_ts IS NOT NULL AND order_ts IS NOT NULL
            THEN DATEDIFF(delivery_ts, order_ts)
        END) AS avg_returned_lag_days,
        SUM(CASE WHEN order_status = 'Returned' AND refund_amount_usd = 0 THEN 1 ELSE 0 END) AS zero_refund_returns
    FROM stg_ecommerce_transactions
    WHERE flag_non_positive_qty_or_price = 0
    GROUP BY COALESCE(category, 'Unmapped')
)
SELECT
    category,
    ROUND(total_gross_usd, 2) AS total_gross_usd,
    ROUND(returned_gross_usd / NULLIF(total_gross_usd, 0) * 100, 2) AS return_rate_pct,
    ROUND(cancelled_gross_usd / NULLIF(total_gross_usd, 0) * 100, 2) AS cancellation_rate_pct,
    ROUND(avg_delivered_lag_days, 2) AS avg_delivered_lag_days,
    ROUND(avg_returned_lag_days, 2) AS avg_returned_lag_days,
    zero_refund_returns
FROM cat_metrics
ORDER BY total_gross_usd DESC;


-- ----------------------------------------------------------------------------
-- 3A. OVERALL AOV & UNITS PER ORDER (UPT)
-- ----------------------------------------------------------------------------
SELECT
    COUNT(DISTINCT order_id) AS distinct_orders,
    ROUND(SUM(gross_amount_usd) / NULLIF(COUNT(DISTINCT order_id), 0), 2) AS avg_order_value_usd,
    ROUND(SUM(quantity) / NULLIF(COUNT(DISTINCT order_id), 0), 2) AS units_per_order
FROM stg_ecommerce_transactions
WHERE flag_non_positive_qty_or_price = 0;


-- ----------------------------------------------------------------------------
-- 3B. TOP-10% CUSTOMER REVENUE CONCENTRATION
-- ----------------------------------------------------------------------------
WITH cust_revenue AS (
    SELECT
        customer_id,
        SUM(gross_amount_usd) AS cust_gross_usd
    FROM stg_ecommerce_transactions
    WHERE flag_non_positive_qty_or_price = 0
      AND customer_id IS NOT NULL
    GROUP BY customer_id
),
ranked_cust AS (
    SELECT
        customer_id,
        cust_gross_usd,
        NTILE(10) OVER (ORDER BY cust_gross_usd DESC) AS decile
    FROM cust_revenue
)
SELECT
    SUM(CASE WHEN decile = 1 THEN 1 ELSE 0 END) AS top_10pct_customer_count,
    ROUND(SUM(CASE WHEN decile = 1 THEN cust_gross_usd ELSE 0 END), 2) AS top_10pct_revenue_usd,
    ROUND(SUM(cust_gross_usd), 2) AS total_known_customer_revenue_usd,
    ROUND(
        SUM(CASE WHEN decile = 1 THEN cust_gross_usd ELSE 0 END)
        / NULLIF(SUM(cust_gross_usd), 0) * 100,
        2
    ) AS top_10pct_concentration_pct
FROM ranked_cust;


-- ----------------------------------------------------------------------------
-- 4. DISCOUNT TIER IMPACT ON VOLUME, GROSS MARGIN % & RETURN RATE %
-- ----------------------------------------------------------------------------
WITH tiered AS (
    SELECT
        CASE
            WHEN discount_pct = 0 THEN '0%'
            WHEN discount_pct > 0 AND discount_pct <= 0.10 THEN '1-10%'
            WHEN discount_pct > 0.10 AND discount_pct <= 0.20 THEN '11-20%'
            WHEN discount_pct > 0.20 THEN '>20%'
        END AS discount_tier,
        CASE
            WHEN discount_pct = 0 THEN 1
            WHEN discount_pct <= 0.10 THEN 2
            WHEN discount_pct <= 0.20 THEN 3
            ELSE 4
        END AS tier_sort,
        gross_amount_usd,
        discounted_gross_usd,
        quantity * unit_cost_usd AS cogs_usd,
        order_status
    FROM stg_ecommerce_transactions
    WHERE flag_non_positive_qty_or_price = 0
      AND flag_bad_discount = 0
)
SELECT
    discount_tier,
    COUNT(*) AS line_count,
    ROUND(COUNT(*) / SUM(COUNT(*)) OVER () * 100, 2) AS volume_share_pct,
    ROUND(SUM(gross_amount_usd), 2) AS gross_usd,
    ROUND(SUM(discounted_gross_usd), 2) AS discounted_gross_usd,
    ROUND(SUM(cogs_usd), 2) AS total_cogs_usd,
    ROUND(
        (SUM(discounted_gross_usd) - SUM(cogs_usd))
        / NULLIF(SUM(discounted_gross_usd), 0) * 100,
        2
    ) AS gross_margin_pct,
    ROUND(
        SUM(CASE WHEN order_status = 'Returned' THEN 1 ELSE 0 END)
        / NULLIF(COUNT(*), 0) * 100,
        2
    ) AS return_rate_pct
FROM tiered
GROUP BY discount_tier, tier_sort
ORDER BY tier_sort;
