# 04 — Marts Layer

## Purpose of the Marts Layer

Marts are the business-facing output of your dbt project. They answer specific business questions and serve analysts, dashboards, and downstream consumers.

**Marts models do:**
- Join staging models together
- Apply business logic and definitions
- Aggregate metrics
- Build dimensions (one row per entity) and facts (one row per event/transaction)

**Data warehouse modeling style used here:** Kimball-style star schema (facts + dimensions).

## Kimball Star Schema Basics

```
                    dim_customers
                         |
fct_orders ──────────────┘
     |
(every order row has a customer_id FK to dim_customers)
```

- **Fact table** (`fct_orders`): one row per event/transaction. Contains measurements (amounts, counts, durations) and foreign keys to dimensions.
- **Dimension table** (`dim_customers`): one row per entity (customer, product, geography). Contains descriptive attributes and aggregated metrics about the entity.

## Project Marts Models

```
models/marts/
├── dim_customers.sql
├── fct_orders.sql
└── schema.yml
```

## dim_customers.sql — Annotated

```sql
-- models/marts/dim_customers.sql

WITH customers AS (
    SELECT * FROM {{ ref('stg_customers') }}
),

orders AS (
    SELECT * FROM {{ ref('stg_orders') }}
),

-- Aggregate order metrics per customer
customer_orders AS (
    SELECT
        customer_id,
        count(order_id)                                     AS total_orders,
        sum(amount)                                         AS lifetime_value,
        min(order_date)                                     AS first_order_date,
        max(order_date)                                     AS most_recent_order_date,
        count(CASE WHEN status = 'completed' THEN 1 END)   AS completed_orders,
        count(CASE WHEN status = 'returned'  THEN 1 END)   AS returned_orders
    FROM orders
    GROUP BY customer_id
)

-- Final dimension: one row per customer
SELECT
    c.customer_id,
    c.email,
    c.full_name,
    c.first_name,
    c.last_name,
    c.created_at,

    -- Order aggregates (coalesce handles customers with no orders)
    coalesce(o.total_orders,         0)     AS total_orders,
    coalesce(o.lifetime_value,       0)     AS lifetime_value,
    coalesce(o.completed_orders,     0)     AS completed_orders,
    coalesce(o.returned_orders,      0)     AS returned_orders,
    o.first_order_date,
    o.most_recent_order_date

FROM customers c
LEFT JOIN customer_orders o USING (customer_id)
```

## fct_orders.sql — Annotated

```sql
-- models/marts/fct_orders.sql

WITH orders AS (
    SELECT * FROM {{ ref('stg_orders') }}
),

payments AS (
    SELECT * FROM {{ ref('stg_payments') }}
),

-- Aggregate payment data per order (multiple payment attempts possible)
payment_summary AS (
    SELECT
        order_id,
        sum(amount)                                             AS amount_paid,
        count(payment_id)                                       AS payment_attempts,
        -- Take the most recent/successful payment method
        max(CASE WHEN payment_status = 'success'
                 THEN payment_method END)                      AS payment_method,
        bool_or(payment_status = 'success')                    AS is_paid
    FROM payments
    GROUP BY order_id
)

-- Final fact: one row per order
SELECT
    o.order_id,
    o.customer_id,
    o.order_date,
    o.status                            AS order_status,
    o.amount                            AS order_amount,

    -- Payment details
    coalesce(p.amount_paid,        0)  AS amount_paid,
    coalesce(p.payment_attempts,   0)  AS payment_attempts,
    p.payment_method,
    coalesce(p.is_paid,        false)  AS is_paid

FROM orders o
LEFT JOIN payment_summary p USING (order_id)
```

## schema.yml — Marts Documentation

```yaml
version: 2

models:
  - name: dim_customers
    description: >
      One row per customer. Contains customer attributes and aggregated
      lifetime order metrics. Use this model for customer-level analysis
      and to join customer context onto facts.
    columns:
      - name: customer_id
        description: "Primary key — unique customer identifier."
        tests: [unique, not_null]
      - name: email
        tests: [not_null]
      - name: lifetime_value
        description: "Sum of all order amounts across all statuses."
        tests: [not_null]
      - name: total_orders
        tests: [not_null]

  - name: fct_orders
    description: >
      One row per order. Joins order data with aggregated payment information.
      The grain is order_id. Use this as the primary source for order-level
      revenue reporting.
    columns:
      - name: order_id
        description: "Primary key — unique order identifier."
        tests: [unique, not_null]
      - name: customer_id
        description: "Foreign key to dim_customers."
        tests: [not_null]
      - name: order_status
        tests:
          - accepted_values:
              values: [completed, placed, shipped, returned]
      - name: is_paid
        description: "True if at least one payment with status=success exists for this order."
        tests: [not_null]
```

## Materialization: Tables

Marts are configured as **tables** in `dbt_project.yml`:

```yaml
models:
  my_project:
    marts:
      +materialized: table
```

**Why tables for marts?**
- Analysts query marts repeatedly — tables are fast
- Dashboards need predictable query performance
- You pay the computation cost once at build time, not at every dashboard load

## CTE Pattern (Use This Always)

Good mart models use a CTE-per-source pattern:

```sql
-- 1. One CTE per upstream model — give each source a clear name
WITH customers AS (
    SELECT * FROM {{ ref('stg_customers') }}
),

orders AS (
    SELECT * FROM {{ ref('stg_orders') }}
),

-- 2. Intermediate CTEs for complex transformations
order_metrics AS (
    SELECT
        customer_id,
        count(*) AS total_orders
    FROM orders
    GROUP BY customer_id
),

-- 3. Final SELECT assembles the output
final AS (
    SELECT
        c.customer_id,
        c.email,
        coalesce(m.total_orders, 0) AS total_orders
    FROM customers c
    LEFT JOIN order_metrics m USING (customer_id)
)

SELECT * FROM final
```

Benefits of the CTE pattern:
- Each CTE can be read independently
- Easy to add intermediate transformation steps
- `final` CTE makes the output obvious
- Easier to debug — comment out the final SELECT, SELECT from any CTE

## Common Marts Patterns

### Pattern 1: Date Spine (filling gaps in time series)

When you need a row for every day, even days with no events:

```sql
-- Requires dbt-utils: {{ dbt_utils.date_spine(...) }}
WITH date_spine AS (
    {{ dbt_utils.date_spine(
        datepart="day",
        start_date="cast('2023-01-01' as date)",
        end_date="cast('2023-12-31' as date)"
    ) }}
),

daily_orders AS (
    SELECT order_date, count(*) AS order_count
    FROM {{ ref('stg_orders') }}
    GROUP BY order_date
)

SELECT
    d.date_day,
    coalesce(o.order_count, 0) AS order_count
FROM date_spine d
LEFT JOIN daily_orders o ON d.date_day = o.order_date
```

### Pattern 2: Cohort Analysis

```sql
WITH customers AS (
    SELECT * FROM {{ ref('dim_customers') }}
),

cohort AS (
    SELECT
        date_trunc('month', first_order_date)   AS cohort_month,
        count(customer_id)                       AS cohort_size,
        sum(lifetime_value)                      AS cohort_revenue
    FROM customers
    WHERE first_order_date IS NOT NULL
    GROUP BY 1
)

SELECT * FROM cohort ORDER BY cohort_month
```

### Pattern 3: Running Totals

```sql
SELECT
    order_date,
    sum(order_amount)   AS daily_revenue,
    sum(sum(order_amount)) OVER (ORDER BY order_date) AS cumulative_revenue
FROM {{ ref('fct_orders') }}
WHERE order_status = 'completed'
GROUP BY order_date
ORDER BY order_date
```

### Pattern 4: Intermediate Models

For complex logic, add an intermediate layer between staging and marts:

```
models/
├── staging/       (1:1 with source tables)
├── intermediate/  (complex joins, reusable subsets)
│   └── int_orders_with_payments.sql
└── marts/         (final business-facing models)
```

```yaml
# dbt_project.yml
models:
  my_project:
    intermediate:
      +materialized: ephemeral   # compiled as CTEs, not stored in DB
```

## Senior Tips

- One fact table answers one business question. Don't cram all metrics into one huge fact table.
- Use `coalesce` for LEFT JOIN results — NULL amounts and counts break downstream aggregations.
- Name marts for their consumers: `fct_orders` not `orders_transformed`.
- Keep the grain explicit in the model description: "one row per order" or "one row per customer per day".
- Avoid `SELECT *` in marts — be explicit about which columns you expose.
- Add `_at` timestamps to fact tables: `created_at`, `updated_at`, `loaded_at` for debugging and incremental builds.
