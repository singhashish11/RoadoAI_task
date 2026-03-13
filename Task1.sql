-- ============================================
-- NimbusAI Product & Revenue Analysis Queries
-- Data Analyst Intern Assignment
-- ============================================



-- ==========================================================
-- Q1: Active customers, Avg Monthly Revenue, Ticket Rate
-- for each subscription plan over the last 6 months
-- ==========================================================

WITH active_subs AS (
    SELECT
        s.subscription_id,
        s.customer_id,
        s.plan_id,
        s.mrr_usd
    FROM subscriptions s
    WHERE s.status = 'active'
),

recent_tickets AS (
    SELECT
        customer_id,
        COUNT(*) AS ticket_count
    FROM support_tickets
    WHERE created_at >= CURRENT_DATE - INTERVAL '6 months'
    GROUP BY customer_id
)

SELECT
    p.plan_name,
    COUNT(DISTINCT a.customer_id) AS active_customers,
    AVG(a.mrr_usd) AS avg_monthly_revenue,
    
    -- tickets per customer per month
    (SUM(COALESCE(r.ticket_count,0))::DECIMAL /
     NULLIF(COUNT(DISTINCT a.customer_id) * 6,0)
    ) AS tickets_per_customer_per_month

FROM plans p
LEFT JOIN active_subs a
    ON p.plan_id = a.plan_id
LEFT JOIN recent_tickets r
    ON a.customer_id = r.customer_id

GROUP BY p.plan_name
ORDER BY avg_monthly_revenue DESC;



-- ==========================================================
-- Q2: Rank customers by Lifetime Value within each plan tier
-- Show % difference from tier average
-- ==========================================================

WITH customer_ltv AS (
    SELECT
        c.customer_id,
        c.company_name,
        p.plan_tier,
        SUM(b.total_usd) AS lifetime_value
    FROM customers c
    JOIN subscriptions s
        ON c.customer_id = s.customer_id
    JOIN plans p
        ON s.plan_id = p.plan_id
    JOIN billing_invoices b
        ON s.subscription_id = b.subscription_id
    WHERE b.status = 'paid'
    GROUP BY c.customer_id, c.company_name, p.plan_tier
),

tier_avg AS (
    SELECT
        plan_tier,
        AVG(lifetime_value) AS avg_ltv
    FROM customer_ltv
    GROUP BY plan_tier
)

SELECT
    cl.customer_id,
    cl.company_name,
    cl.plan_tier,
    cl.lifetime_value,

    RANK() OVER (
        PARTITION BY cl.plan_tier
        ORDER BY cl.lifetime_value DESC
    ) AS tier_rank,

    ROUND(
        ((cl.lifetime_value - ta.avg_ltv) / ta.avg_ltv) * 100,
        2
    ) AS pct_diff_from_tier_avg

FROM customer_ltv cl
JOIN tier_avg ta
    ON cl.plan_tier = ta.plan_tier
ORDER BY cl.plan_tier, tier_rank;



-- ==========================================================
-- Q3: Customers who downgraded in last 90 days
-- AND had >3 support tickets in the 30 days before downgrade
-- ==========================================================

WITH subscription_history AS (
    SELECT
        s.customer_id,
        s.plan_id,
        p.plan_name,
        p.plan_tier,
        s.start_date,
        LAG(s.plan_id) OVER (
            PARTITION BY s.customer_id
            ORDER BY s.start_date
        ) AS prev_plan_id
    FROM subscriptions s
    JOIN plans p
        ON s.plan_id = p.plan_id
),

downgrades AS (
    SELECT
        sh.customer_id,
        sh.plan_id AS current_plan,
        sh.prev_plan_id,
        sh.start_date
    FROM subscription_history sh
    WHERE sh.prev_plan_id IS NOT NULL
      AND sh.start_date >= CURRENT_DATE - INTERVAL '90 days'
),

ticket_counts AS (
    SELECT
        customer_id,
        COUNT(*) AS tickets_last_30
    FROM support_tickets
    WHERE created_at >= CURRENT_DATE - INTERVAL '30 days'
    GROUP BY customer_id
)

SELECT
    d.customer_id,
    c.company_name,
    p1.plan_name AS previous_plan,
    p2.plan_name AS current_plan,
    t.tickets_last_30
FROM downgrades d
JOIN customers c
    ON d.customer_id = c.customer_id
JOIN plans p1
    ON d.prev_plan_id = p1.plan_id
JOIN plans p2
    ON d.current_plan = p2.plan_id
JOIN ticket_counts t
    ON d.customer_id = t.customer_id
WHERE t.tickets_last_30 > 3;



-- ==========================================================
-- Q4: Month-over-Month Subscription Growth
-- and Rolling 3-Month Average Churn Rate
-- ==========================================================

WITH monthly_subscriptions AS (
    SELECT
        DATE_TRUNC('month', start_date) AS month,
        COUNT(*) AS new_subscriptions
    FROM subscriptions
    GROUP BY 1
),

monthly_churn AS (
    SELECT
        DATE_TRUNC('month', end_date) AS month,
        COUNT(*) AS churned
    FROM subscriptions
    WHERE status = 'cancelled'
    GROUP BY 1
),

combined AS (
    SELECT
        ms.month,
        ms.new_subscriptions,
        COALESCE(mc.churned,0) AS churned
    FROM monthly_subscriptions ms
    LEFT JOIN monthly_churn mc
        ON ms.month = mc.month
)

SELECT
    month,
    new_subscriptions,

    -- MoM growth
    ROUND(
        (new_subscriptions - LAG(new_subscriptions)
        OVER (ORDER BY month))::DECIMAL
        / NULLIF(LAG(new_subscriptions)
        OVER (ORDER BY month),0) * 100,
    2) AS mom_growth_pct,

    churned,

    -- rolling 3 month avg churn
    AVG(churned) OVER (
        ORDER BY month
        ROWS BETWEEN 2 PRECEDING AND CURRENT ROW
    ) AS rolling_3m_churn,

    CASE
        WHEN churned >
        2 * AVG(churned) OVER (
            ORDER BY month
            ROWS BETWEEN 2 PRECEDING AND CURRENT ROW
        )
        THEN 'FLAG'
        ELSE 'OK'
    END AS churn_alert

FROM combined
ORDER BY month;



-- ==========================================================
-- Q5: Detect potential duplicate customer accounts
-- Based on company name similarity and email domain
-- ==========================================================

SELECT
    c1.customer_id AS customer_1,
    c1.company_name AS company_1,
    c2.customer_id AS customer_2,
    c2.company_name AS company_2,

    c1.contact_email,
    c2.contact_email

FROM customers c1
JOIN customers c2
    ON c1.customer_id < c2.customer_id

WHERE
    LOWER(TRIM(c1.company_name))
        LIKE '%' || LOWER(TRIM(c2.company_name)) || '%'

    OR

    SPLIT_PART(c1.contact_email,'@',2) =
    SPLIT_PART(c2.contact_email,'@',2)

ORDER BY company_1;