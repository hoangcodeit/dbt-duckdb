# 13 — Packages

## What Are dbt Packages?

dbt packages are reusable collections of models, macros, and tests that the community has published. Instead of writing common transformations from scratch, install a package and use battle-tested code.

The main package registry: [hub.getdbt.com](https://hub.getdbt.com)

## Installing Packages

Create `packages.yml` in your project root:

```yaml
packages:
  - package: dbt-labs/dbt_utils
    version: 1.3.0

  - package: calogica/dbt_expectations
    version: 0.10.4

  - package: dbt-labs/dbt_date
    version: 0.10.1

  # Install from GitHub (for unreleased versions)
  - git: "https://github.com/dbt-labs/dbt-utils.git"
    revision: main
```

Then install:
```bash
dbt deps                # install all packages
dbt deps --upgrade      # upgrade to latest compatible versions
```

Packages install to the `dbt_packages/` directory (add this to `.gitignore`).

## dbt-utils — The Most Important Package

`dbt-labs/dbt_utils` is effectively part of the dbt standard library. Install it on every project.

### Surrogate Keys

Generate a hash-based primary key from one or more columns:

```sql
SELECT
    {{ dbt_utils.generate_surrogate_key(['order_id', 'payment_id']) }} AS payment_key,
    order_id,
    payment_id,
    amount
FROM {{ ref('stg_payments') }}
```

Produces a consistent MD5/SHA hash. Useful when you need a stable key across systems.

### Date Spine (fill time series gaps)

```sql
WITH date_spine AS (
    {{ dbt_utils.date_spine(
        datepart="day",
        start_date="cast('2023-01-01' as date)",
        end_date="cast('2023-12-31' as date)"
    ) }}
),

daily_orders AS (
    SELECT order_date, count(*) AS order_count, sum(order_amount) AS revenue
    FROM {{ ref('fct_orders') }}
    GROUP BY order_date
)

SELECT
    d.date_day,
    coalesce(o.order_count, 0) AS order_count,
    coalesce(o.revenue, 0.0)   AS revenue
FROM date_spine d
LEFT JOIN daily_orders o ON d.date_day = o.order_date
ORDER BY d.date_day
```

### Pivot

Turn row values into columns:

```sql
SELECT *
FROM (
    {{ dbt_utils.pivot(
        'payment_method',
        dbt_utils.get_column_values(ref('stg_payments'), 'payment_method'),
        agg='sum',
        then_value='amount',
        else_value='0',
        quote_identifiers=false
    ) }}
    FROM {{ ref('stg_payments') }}
    GROUP BY order_id
)
```

### get_column_values (dynamic values from the warehouse)

```sql
-- Fetch distinct status values from the actual data
{% set statuses = dbt_utils.get_column_values(
    table=ref('stg_orders'),
    column='status'
) %}

-- Use them dynamically
{% for status in statuses %}
    count(CASE WHEN status = '{{ status }}' THEN 1 END) AS {{ status }}_count
    {% if not loop.last %},{% endif %}
{% endfor %}
```

### union_relations (UNION ALL multiple tables)

```sql
-- Combine multiple similar tables into one
{{ dbt_utils.union_relations(
    relations=[
        ref('stg_orders_2021'),
        ref('stg_orders_2022'),
        ref('stg_orders_2023')
    ]
) }}
```

### Useful Test Macros from dbt-utils

```yaml
# In schema.yml
models:
  - name: fct_orders
    tests:
      # Verify row count matches source
      - dbt_utils.equal_rowcount:
          compare_model: ref('stg_orders')

      # Verify expression is true for all rows
      - dbt_utils.expression_is_true:
          expression: "order_amount >= 0"

      # Unique combination of columns (composite key)
      - dbt_utils.unique_combination_of_columns:
          combination_of_columns:
            - customer_id
            - order_date

    columns:
      - name: order_amount
        tests:
          # Value in range
          - dbt_utils.accepted_range:
              min_value: 0
              max_value: 10000

          # Not null proportion (allow up to 5% nulls)
          - dbt_utils.not_null_proportion:
              at_least: 0.95

      - name: customer_id
        tests:
          # FK check across multiple columns
          - dbt_utils.relationships_where:
              to: ref('dim_customers')
              field: customer_id
              from_condition: "order_status != 'test'"
```

## dbt-expectations — Data Quality Tests

Inspired by Great Expectations. Adds many more test types:

```yaml
columns:
  - name: email
    tests:
      # Regex pattern match
      - dbt_expectations.expect_column_values_to_match_regex:
          regex: "^[a-zA-Z0-9._%+-]+@[a-zA-Z0-9.-]+\\.[a-zA-Z]{2,}$"

  - name: order_amount
    tests:
      # Value is between min and max
      - dbt_expectations.expect_column_values_to_be_between:
          min_value: 0.01
          max_value: 99999.99
          strictly: true

      # Distribution check: mean within range
      - dbt_expectations.expect_column_mean_to_be_between:
          min_value: 50
          max_value: 500

  - name: order_date
    tests:
      # No future dates
      - dbt_expectations.expect_column_values_to_be_of_type:
          column_type: date

models:
  - name: fct_orders
    tests:
      # Row count within expected range
      - dbt_expectations.expect_table_row_count_to_be_between:
          min_value: 1
          max_value: 1000000

      # Row count didn't shrink dramatically (detect bad data loads)
      - dbt_expectations.expect_table_row_count_to_equal_other_table:
          compare_model: ref('stg_orders')
```

## dbt-date — Date Utilities

```sql
-- Date dimension table
{{ dbt_date.get_date_dimension("2020-01-01", "2030-12-31") }}
```

```sql
-- Convenience functions
SELECT
    {{ dbt_date.week_start('order_date') }}     AS week_start,
    {{ dbt_date.month_name('order_date') }}     AS month_name,
    {{ dbt_date.day_of_week('order_date') }}    AS day_of_week,
    {{ dbt_date.is_weekend('order_date') }}     AS is_weekend
FROM {{ ref('fct_orders') }}
```

## Codegen — Auto-generate YAML

```yaml
packages:
  - package: dbt-labs/codegen
    version: 0.12.1
```

```bash
# Auto-generate schema.yml from a model (saves typing)
dbt run-operation codegen.generate_model_yaml --args '{"model_names": ["fct_orders"]}'

# Generate source YAML from database tables
dbt run-operation codegen.generate_source --args '{"schema_name": "raw_data"}'

# Generate base models from source tables
dbt run-operation codegen.generate_base_model --args '{"source_name": "raw", "table_name": "customers"}'
```

This is a huge time saver when onboarding a new source — run `generate_source` and `generate_base_model` to scaffold staging models instantly.

## Using packages.yml in This Project

```yaml
# packages.yml (add to project root)
packages:
  - package: dbt-labs/dbt_utils
    version: 1.3.0
  - package: calogica/dbt_expectations
    version: 0.10.4
  - package: dbt-labs/codegen
    version: 0.12.1
```

```bash
dbt deps
```

Then try:
```bash
# Generate YAML for existing models
dbt run-operation codegen.generate_model_yaml --args '{"model_names": ["dim_customers", "fct_orders"]}'

# Surrogate key in a model
# Add {{ dbt_utils.generate_surrogate_key(['order_id']) }} to fct_orders.sql
```

## Senior Tips

- Always pin package versions (`version: 1.3.0`, not `">=1.0.0"`). Unpinned packages break when the registry updates.
- Add `dbt_packages/` to `.gitignore` — install from `packages.yml`, don't commit the package code.
- `dbt-utils` is mandatory. Install it before writing any macros — most utility macros already exist there.
- Use `codegen` for initial scaffolding only. Edit the generated YAML to add proper descriptions.
- Check `dbt_expectations` for tests before writing custom singular tests — it probably already has what you need.
- Run `dbt deps` in your CI pipeline before `dbt run` so fresh environments get the packages.
