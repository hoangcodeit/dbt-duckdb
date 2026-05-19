# 02 — Seeds

## What Are Seeds?

Seeds are CSV files that dbt loads into your warehouse as tables. Use them for:
- Small, slow-changing reference data (country codes, status mappings, exchange rates)
- Raw data in learning/dev projects (like this one)
- Test fixtures

**Seeds are NOT for:** large datasets, frequently changing data, or production ingestion pipelines. Use a proper loader (Airbyte, Fivetran, Stitch) for that.

## Project Seeds

This project has three seeds in `seeds/`:

```
seeds/
├── raw_customers.csv    (10 rows — customer master data)
├── raw_orders.csv       (20 rows — order transactions)
└── raw_payments.csv     (20 rows — payment records per order)
```

## Running Seeds

```bash
# Load all seeds
dbt seed

# Load a specific seed
dbt seed --select raw_customers

# Full refresh (drop and recreate the table)
dbt seed --full-refresh
```

After `dbt seed`, you'll find tables in your DuckDB file:
- `main.raw_customers`
- `main.raw_orders`
- `main.raw_payments`

## Configuring Seeds

### In dbt_project.yml

```yaml
seeds:
  my_project:
    +schema: raw              # load seeds into a "raw" schema
    +quote_columns: false

    raw_customers:
      +column_types:          # override inferred types
        id: integer
        created_at: date
```

### With a schema.yml (documentation + tests on seeds)

Create `seeds/schema.yml`:

```yaml
version: 2

seeds:
  - name: raw_customers
    description: "Raw customer data loaded from the source system CSV export."
    columns:
      - name: id
        description: "Primary key — unique customer identifier."
        tests:
          - unique
          - not_null
      - name: email
        description: "Customer email address."
        tests:
          - not_null
      - name: created_at
        description: "Account creation timestamp."

  - name: raw_orders
    description: "Raw order transactions."
    columns:
      - name: id
        tests: [unique, not_null]
      - name: customer_id
        tests: [not_null]
      - name: status
        tests:
          - accepted_values:
              values: [completed, placed, shipped, returned]

  - name: raw_payments
    description: "Raw payment records, one per payment attempt."
    columns:
      - name: id
        tests: [unique, not_null]
      - name: order_id
        tests: [not_null]
```

Then test the seeds:

```bash
dbt test --select raw_customers raw_orders raw_payments
```

## How Seeds Relate to the Rest of the Project

Staging models reference seeds the same way they reference other models — using `ref()`:

```sql
-- models/staging/stg_customers.sql
SELECT
    id AS customer_id,
    lower(email) AS email,
    first_name || ' ' || last_name AS full_name,
    cast(created_at AS date) AS created_at
FROM {{ ref('raw_customers') }}   -- ref() works on seeds too
```

## When to Use Sources Instead

Once your raw data lives in a proper database table (loaded by an ingestion tool), replace the seed `ref()` with a `source()` call. See [07_sources.md](07_sources.md) for that pattern.

```sql
-- After migrating from seed to real source:
FROM {{ source('raw', 'customers') }}   -- instead of {{ ref('raw_customers') }}
```

## Senior Tips

- Put seeds in a `raw` or `seeds` schema, never the same schema as your models.
- Add `column_types` explicitly — dbt infers types from CSV values and can get it wrong (e.g., leading-zero zip codes become integers).
- Keep seed files small. If a CSV exceeds ~1000 rows, it belongs in the warehouse as a source table, not a seed.
- Commit seeds to git — they are source-controlled reference data.
