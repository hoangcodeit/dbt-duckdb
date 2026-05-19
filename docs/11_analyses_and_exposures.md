# 11 — Analyses & Exposures

## Analyses

### What Are Analyses?

Analyses are `.sql` files that dbt compiles (resolving `ref()` and `source()`) but **does not materialize**. They're useful for:
- Ad-hoc queries you want version-controlled
- Exploratory analysis that uses the same `ref()` pattern as models
- One-time data audits
- Queries you run manually but want to keep in the project

Unlike models, analyses don't create tables or views. They just produce compiled SQL you can run yourself.

### Creating an Analysis

Place `.sql` files in the `analyses/` directory:

```sql
-- analyses/monthly_revenue_by_customer_segment.sql
-- Ad-hoc analysis: monthly revenue broken down by customer lifetime value tier.

WITH customer_tiers AS (
    SELECT
        customer_id,
        CASE
            WHEN lifetime_value >= 500 THEN 'high'
            WHEN lifetime_value >= 100 THEN 'medium'
            ELSE 'low'
        END AS value_tier
    FROM {{ ref('dim_customers') }}
),

monthly_orders AS (
    SELECT
        date_trunc('month', order_date)     AS order_month,
        customer_id,
        sum(order_amount)                   AS monthly_spend
    FROM {{ ref('fct_orders') }}
    WHERE order_status = 'completed'
    GROUP BY 1, 2
)

SELECT
    o.order_month,
    t.value_tier,
    count(DISTINCT o.customer_id)   AS customer_count,
    sum(o.monthly_spend)            AS total_revenue,
    avg(o.monthly_spend)            AS avg_spend_per_customer
FROM monthly_orders o
JOIN customer_tiers t USING (customer_id)
GROUP BY 1, 2
ORDER BY 1, 2
```

```sql
-- analyses/payment_failure_analysis.sql
-- What percentage of orders have payment failures, by month?

SELECT
    date_trunc('month', o.order_date)       AS order_month,
    count(DISTINCT o.order_id)              AS total_orders,
    count(DISTINCT CASE WHEN NOT o.is_paid THEN o.order_id END) AS unpaid_orders,
    round(
        100.0 * count(DISTINCT CASE WHEN NOT o.is_paid THEN o.order_id END)
              / count(DISTINCT o.order_id),
        2
    )                                       AS pct_unpaid
FROM {{ ref('fct_orders') }}
GROUP BY 1
ORDER BY 1
```

```sql
-- analyses/customer_cohort_retention.sql
-- Month-over-month retention for customer cohorts.

WITH first_orders AS (
    SELECT
        customer_id,
        date_trunc('month', min(order_date)) AS cohort_month
    FROM {{ ref('fct_orders') }}
    GROUP BY customer_id
),

monthly_activity AS (
    SELECT
        customer_id,
        date_trunc('month', order_date) AS activity_month
    FROM {{ ref('fct_orders') }}
    GROUP BY 1, 2
)

SELECT
    f.cohort_month,
    m.activity_month,
    datediff('month', f.cohort_month, m.activity_month) AS months_since_first_order,
    count(DISTINCT f.customer_id) AS cohort_size,
    count(DISTINCT m.customer_id) AS active_customers,
    round(100.0 * count(DISTINCT m.customer_id) / count(DISTINCT f.customer_id), 2) AS retention_rate
FROM first_orders f
LEFT JOIN monthly_activity m USING (customer_id)
GROUP BY 1, 2, 3
ORDER BY 1, 3
```

### Compiling Analyses

```bash
# Compile all analyses (produces plain SQL in target/compiled/)
dbt compile

# Compiled SQL output location
cat target/compiled/my_project/analyses/monthly_revenue_by_customer_segment.sql

# Then run it in your SQL client
duckdb data/dev.duckdb < target/compiled/my_project/analyses/monthly_revenue_by_customer_segment.sql
```

### When to Use Analyses vs Models

| Use a Model when... | Use an Analysis when... |
|---------------------|------------------------|
| Output is reused by other models or dashboards | Output is one-off or exploratory |
| Query runs on every dbt run | Query runs manually, on demand |
| Result should be stored in the warehouse | Result is just read and discarded |
| You want dbt to test and document it | You just want version-controlled SQL |

---

## Exposures

### What Are Exposures?

Exposures document downstream consumers of your dbt models — dashboards, reports, ML models, APIs. They appear in the lineage graph as leaf nodes, showing what breaks if you change an upstream model.

### Defining Exposures

Create `models/exposures.yml` (or add to any `schema.yml`):

```yaml
version: 2

exposures:

  - name: revenue_executive_dashboard
    type: dashboard
    maturity: high
    url: https://metabase.company.com/dashboard/1
    description: >
      Executive revenue dashboard shown in weekly leadership reviews.
      Displays monthly revenue, customer counts, and order trends.
      Refreshed daily at 7am UTC.
    depends_on:
      - ref('fct_orders')
      - ref('dim_customers')
    owner:
      name: "Analytics Team"
      email: "analytics@company.com"

  - name: operations_daily_report
    type: dashboard
    maturity: medium
    url: https://metabase.company.com/dashboard/5
    description: "Daily operations report for the fulfillment team."
    depends_on:
      - ref('fct_orders')
    owner:
      name: "Operations Team"
      email: "ops@company.com"

  - name: customer_churn_model
    type: ml
    maturity: low
    description: >
      Logistic regression model predicting 30-day churn probability.
      Uses customer lifetime value, recency, and order frequency.
      Trained weekly, predictions loaded to CRM.
    depends_on:
      - ref('dim_customers')
    owner:
      name: "Data Science Team"
      email: "ml@company.com"

  - name: finance_monthly_close
    type: analysis
    maturity: high
    description: >
      Monthly finance close report. Analysts run the compiled SQL
      from analyses/monthly_revenue_by_customer_segment.sql and
      paste results into the monthly close spreadsheet.
    depends_on:
      - ref('fct_orders')
      - ref('dim_customers')
    owner:
      name: "Finance"
      email: "finance@company.com"
```

### Exposure Types

| Type | Use for |
|------|---------|
| `dashboard` | BI dashboards (Looker, Tableau, Metabase, Redash) |
| `notebook` | Jupyter/Databricks notebooks |
| `analysis` | Ad-hoc analyses, spreadsheets |
| `ml` | Machine learning models |
| `application` | Applications consuming data via API |
| `other` | Everything else |

### Exposure Maturity

| Maturity | Meaning |
|----------|---------|
| `high` | Business-critical, stakeholders depend on it daily |
| `medium` | Regularly used but not mission-critical |
| `low` | Experimental, rarely used |

### Exposures in the Lineage Graph

In `dbt docs serve`, exposures appear as orange nodes downstream of your models:

```
stg_customers ──→ dim_customers ──→ [dashboard: Revenue Dashboard]
                                 └─→ [ml: Churn Model]
stg_orders    ──→ fct_orders    ──→ [dashboard: Revenue Dashboard]
                                 └─→ [dashboard: Ops Report]
```

This makes impact analysis easy: "If I change `fct_orders`, what dashboards are affected?" — click the node, see all downstream exposures.

### Selecting by Exposure

```bash
# Run all models needed by the Revenue Dashboard
dbt run --select +exposure:revenue_executive_dashboard

# Test all models needed by the Churn Model
dbt test --select +exposure:customer_churn_model
```

This is powerful in CI: instead of running all models, run only the models that feed a specific dashboard.

## Senior Tips

- Write analyses for every recurring ad-hoc query. Version-controlled SQL is better than queries living in Slack or Notion.
- Use exposures before an incident happens. When a model breaks at 3am, you need to know immediately which dashboards are down.
- The `url` field in exposures is critical — it's the link to the actual dashboard. Keep it current.
- Add `maturity: high` to exposures that stakeholders use daily. This signals "don't change upstream models without a deprecation plan."
- `dbt run --select +exposure:X` is your friend for selective CI runs — only rebuild what feeds the dashboard under test.
