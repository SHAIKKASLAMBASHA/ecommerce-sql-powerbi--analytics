/* ============================================================================
   01_data_audit_and_staging.sql
   Purpose: Audit raw_ecommerce_transactions (10,850 rows) and build the
            cleaned, deduplicated staging view (stg_ecommerce_transactions)
            for downstream SQL analysis and Power BI modeling.
   ============================================================================ */

-- ----------------------------------------------------------------------------
-- 1. RAW DATA AUDIT
-- ----------------------------------------------------------------------------

-- Check total rows vs. distinct order_line_id (identifies 350 duplicate lines)
SELECT
    COUNT(*) AS total_raw_rows,
    COUNT(DISTINCT order_line_id) AS distinct_order_lines,
    COUNT(*) - COUNT(DISTINCT order_line_id) AS duplicate_line_count
FROM raw_ecommerce_transactions;

-- Check anomalies: non-positive quantity/price and invalid discounts
SELECT
    SUM(CASE WHEN CAST(quantity AS DECIMAL(10,2)) <= 0 THEN 1 ELSE 0 END) AS non_positive_qty_rows,
    SUM(CASE WHEN CAST(unit_price AS DECIMAL(10,2)) <= 0 THEN 1 ELSE 0 END) AS non_positive_price_rows,
    SUM(CASE WHEN CAST(discount_pct AS DECIMAL(10,4)) < 0
              OR CAST(discount_pct AS DECIMAL(10,4)) > 1 THEN 1 ELSE 0 END) AS invalid_discount_rows
FROM raw_ecommerce_transactions;


-- ----------------------------------------------------------------------------
-- 2. CREATE CLEANED & DEDUPLICATED STAGING VIEW
--    Survivorship Rule: Prioritize Returned > Cancelled > Delivered, then
--    highest refund amount, then most recent delivery/ship timestamps.
-- ----------------------------------------------------------------------------

CREATE OR REPLACE VIEW stg_ecommerce_transactions AS
WITH ranked_raw AS (
    SELECT
        TRIM(order_line_id) AS order_line_id,
        TRIM(order_id) AS order_id,
        NULLIF(TRIM(customer_id), '') AS customer_id,
        NULLIF(TRIM(sku), '') AS sku,
        CASE LOWER(TRIM(category))
            WHEN 'electronics'    THEN 'Electronics'
            WHEN 'apparel'        THEN 'Apparel'
            WHEN 'home & kitchen' THEN 'Home & Kitchen'
            WHEN 'beauty & care'  THEN 'Beauty & Care'
            ELSE NULL
        END AS category,
        NULLIF(TRIM(region), '') AS region,
        NULLIF(TRIM(channel), '') AS channel,
        NULLIF(TRIM(payment_method), '') AS payment_method,
        CASE LOWER(TRIM(order_status))
            WHEN 'delivered' THEN 'Delivered'
            WHEN 'returned'  THEN 'Returned'
            WHEN 'cancelled' THEN 'Cancelled'
            WHEN 'shipped'   THEN 'Shipped'
            WHEN 'pending'   THEN 'Pending'
            ELSE 'Unknown'
        END AS order_status,
        CAST(NULLIF(TRIM(quantity), '') AS DECIMAL(10,2)) AS quantity,
        CAST(NULLIF(TRIM(unit_price), '') AS DECIMAL(12,2)) AS unit_price,
        CAST(NULLIF(TRIM(unit_cost_usd), '') AS DECIMAL(12,2)) AS unit_cost_usd,
        CAST(NULLIF(TRIM(discount_pct), '') AS DECIMAL(10,4)) AS discount_pct,
        COALESCE(CAST(NULLIF(TRIM(refund_amount_local), '') AS DECIMAL(12,2)), 0.00) AS refund_amount_local,
        CASE
            WHEN CAST(NULLIF(TRIM(fx_rate_to_usd), '') AS DECIMAL(12,6)) > 0
            THEN CAST(TRIM(fx_rate_to_usd) AS DECIMAL(12,6))
            ELSE 1.000000
        END AS fx_rate_to_usd,
        STR_TO_DATE(NULLIF(TRIM(order_timestamp), ''), '%Y-%m-%d %H:%i:%s') AS order_ts,
        STR_TO_DATE(NULLIF(TRIM(ship_timestamp), ''), '%Y-%m-%d %H:%i:%s') AS ship_ts,
        STR_TO_DATE(NULLIF(TRIM(delivery_timestamp), ''), '%Y-%m-%d %H:%i:%s') AS delivery_ts,
        ROW_NUMBER() OVER (
            PARTITION BY TRIM(order_line_id)
            ORDER BY
                CASE LOWER(TRIM(order_status))
                    WHEN 'returned'  THEN 1
                    WHEN 'cancelled' THEN 2
                    WHEN 'delivered' THEN 3
                    ELSE 4
                END ASC,
                COALESCE(CAST(NULLIF(TRIM(refund_amount_local), '') AS DECIMAL(12,2)), 0) DESC,
                TRIM(delivery_timestamp) DESC,
                TRIM(ship_timestamp) DESC
        ) AS rn
    FROM raw_ecommerce_transactions
)
SELECT
    order_line_id,
    order_id,
    customer_id,
    sku,
    category,
    region,
    channel,
    payment_method,
    order_status,
    quantity,
    unit_price,
    unit_cost_usd,
    discount_pct,
    fx_rate_to_usd,
    order_ts,
    ship_ts,
    delivery_ts,
    -- Standardized USD financials
    ROUND(quantity * unit_price * fx_rate_to_usd, 2) AS gross_amount_usd,
    ROUND(
        (quantity * unit_price * fx_rate_to_usd)
        * (1 - CASE WHEN discount_pct BETWEEN 0 AND 1 THEN discount_pct ELSE 0 END),
        2
    ) AS discounted_gross_usd,
    ROUND(refund_amount_local * fx_rate_to_usd, 2) AS refund_amount_usd,
    -- Data quality flags
    CASE WHEN quantity <= 0 OR unit_price <= 0 OR quantity IS NULL OR unit_price IS NULL THEN 1 ELSE 0 END AS flag_non_positive_qty_or_price,
    CASE WHEN discount_pct < 0 OR discount_pct > 1 OR discount_pct IS NULL THEN 1 ELSE 0 END AS flag_bad_discount
FROM ranked_raw
WHERE rn = 1;


-- ----------------------------------------------------------------------------
-- 3. STAGING RECONCILIATION CHECK (Expected: 10,500 rows)
-- ----------------------------------------------------------------------------
SELECT
    COUNT(*) AS stg_total_rows,
    SUM(CASE WHEN flag_non_positive_qty_or_price = 0 THEN 1 ELSE 0 END) AS valid_financial_rows,
    SUM(CASE WHEN flag_non_positive_qty_or_price = 1 THEN 1 ELSE 0 END) AS flagged_bad_qty_price_rows
FROM stg_ecommerce_transactions;
