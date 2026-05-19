# 03 — Staging Layer

## Purpose of the Staging Layer

Staging models are the first transformation step. Their only job is to make raw data consistent and usable — not to apply business logic.

**Staging models do:**
- Rename columns to your project's standard naming convention
- Cast data types (string → date, string → decimal)
- Normalize values (lowercase strings, trim whitespace)
- Filter out obviously bad rows (nulls on required fields)
- Rename the primary key to `<entity>_id` format

**Staging models do NOT:**
- Join multiple sources together
- Apply business rules (that belongs in marts)
- Aggregate data

One staging model = one source table. This 1:1 mapping keeps things predictable.

## Project Staging Models

```
models/staging/
├── stg_customers.sql
├── stg_orders.sql
├── stg_payments.sql
└── schema.yml
```

## stg_customers.sql — Annotated

```sql
-- models/staging/stg_customers.sql

SELECT
    -- Rename pk to follow <entity>_id convention
    id                                      AS customer_id,

    -- Normalize email to lowercase (source data is inconsistent)
    lower(email)                            AS email,

    -- Keep raw fields for auditability
    first_name,
    last_name,

    -- Derived convenience field (acceptable in staging when it's just concatenation)
    first_name || ' ' || last_name          AS full_name,

    -- Cast to proper type — raw CSV has everything as string
    cast(created_at AS date)                AS created_at

FROM {{ ref('raw_customers') }}
```

## stg_orders.sql — Annotated

```sql
-- models/staging/stg_orders.sql

SELECT
    id                                      AS order_id,
    customer_id,                            -- FK, keep as-is
    cast(order_date AS date)                AS order_date,
    lower(status)                           AS status,
    cast(amount AS decimal(10, 2))          AS amount

FROM {{ ref('raw_orders') }}
```

## stg_payments.sql — Annotated

```sql
-- models/staging/stg_payments.sql

SELECT
    id                                      AS payment_id,
    order_id,
    lower(payment_method)                   AS payment_method,
    cast(amount AS decimal(10, 2))          AS amount,
    lower(status)                           AS payment_status   -- renamed for clarity

FROM {{ ref('raw_payments') }}
```

## schema.yml — Documentation and Tests

Every staging model gets a `schema.yml` in the same folder:

```yaml
version: 2

models:
  - name: stg_customers
    description: "Cleaned and standardized customer records from raw_customers."
    columns:
      - name: customer_id
        description: "Primary key — unique customer identifier."
        tests:
          - unique
          - not_null

      - name: email
        description: "Customer email address, normalized to lowercase."
        tests:
          - not_null

      - name: full_name
        description: "Concatenation of first_name and last_name."

      - name: created_at
        description: "Date the customer account was created."
        tests:
          - not_null

  - name: stg_orders
    description: "Cleaned order records."
    columns:
      - name: order_id
        tests: [unique, not_null]
      - name: customer_id
        tests: [not_null]
      - name: status
        tests:
          - accepted_values:
              values: [completed, placed, shipped, returned]
      - name: amount
        tests: [not_null]

  - name: stg_payments
    description: "Cleaned payment records, one per payment attempt."
    columns:
      - name: payment_id
        tests: [unique, not_null]
      - name: order_id
        tests: [not_null]
      - name: payment_status
        tests:
          - accepted_values:
              values: [success, pending, fail]
```

## Materialization: Views vs Tables

Staging models are configured as **views** in `dbt_project.yml`:

```yaml
models:
  my_project:
    staging:
      +materialized: view
```

**Why views for staging?**
- No storage cost — they're just saved queries
- Always reflect the latest raw data
- Fast to rebuild (no data movement)
- Marts that depend on them always get fresh data

**When to switch staging to tables:**
- Source data is huge and re-querying it is expensive
- Staging transformations are computationally heavy (window functions, complex joins)
- Multiple mart models fan out from the same staging model and re-running the same transformations wastes resources

## Common Staging Patterns

### Pattern 1: Surrogate Keys

When the natural key isn't reliable, generate a surrogate key:

```sql
SELECT
    {{ dbt_utils.generate_surrogate_key(['id', 'source_system']) }} AS customer_key,
    id AS customer_id,
    ...
FROM {{ ref('raw_customers') }}
```

(Requires `dbt-utils` package — see [13_packages.md](13_packages.md))

### Pattern 2: Handling Nulls at Source

```sql
SELECT
    id                                          AS order_id,
    coalesce(customer_id, -1)                   AS customer_id,    -- sentinel for unknown
    coalesce(cast(order_date AS date), current_date) AS order_date,
    coalesce(lower(status), 'unknown')          AS status,
    coalesce(cast(amount AS decimal(10,2)), 0)  AS amount
FROM {{ ref('raw_orders') }}
```

### Pattern 3: Deduplication

Raw data often has duplicate rows (re-delivered events, ETL retries):

```sql
WITH source AS (
    SELECT * FROM {{ ref('raw_orders') }}
),

deduped AS (
    SELECT
        *,
        row_number() OVER (
            PARTITION BY id
            ORDER BY updated_at DESC    -- keep the most recent version
        ) AS rn
    FROM source
)

SELECT
    id          AS order_id,
    customer_id,
    order_date,
    status,
    amount
FROM deduped
WHERE rn = 1
```

### Pattern 4: Unpivoting Columns

When source has wide format (col_jan, col_feb...) and you need long format:

```sql
-- DuckDB supports UNPIVOT natively
SELECT order_id, month, revenue
FROM raw_monthly_revenue
UNPIVOT (revenue FOR month IN (jan, feb, mar, apr))
```

## Naming Conventions

| Convention | Example |
|-----------|---------|
| Staging model prefix | `stg_` |
| Primary key format | `<entity>_id` (e.g., `customer_id`) |
| Foreign keys | Keep as-is from source (`customer_id` in orders) |
| Boolean columns | `is_` prefix (`is_active`, `is_paid`) |
| Timestamps | `_at` suffix (`created_at`, `updated_at`) |
| Dates | `_date` suffix (`order_date`, `birth_date`) |
| Amounts | No prefix, explicit type (`amount decimal(10,2)`) |

## Senior Tips

- Never join two sources in a staging model — one source per staging model.
- Keep staging models short. If it's over 30 lines, it's probably doing too much.
- Cast types in staging, not in marts — marts should receive clean data.
- Add a `_loaded_at` timestamp if your raw data doesn't have one; it helps with incremental models later.
- Use CTEs (not subqueries) to keep complex staging models readable.
