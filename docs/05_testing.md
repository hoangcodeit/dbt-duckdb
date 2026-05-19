# 05 — Testing

## Why Test in dbt?

Data tests catch bugs that code tests can't — they validate actual data, not logic. A model can compile and run without errors but still produce wrong results (duplicate keys, nulls in required columns, broken referential integrity). dbt tests catch these.

## Three Types of dbt Tests

| Type | Where | What it tests |
|------|-------|---------------|
| Schema tests (generic) | `schema.yml` | Columns: uniqueness, null, accepted values, relationships |
| Singular tests | `tests/*.sql` | Custom SQL that returns failing rows |
| Custom generic tests | `macros/` | Reusable parameterized test logic |

## Schema Tests (Generic Tests)

Defined in `schema.yml` alongside your models. dbt ships four built-in generic tests:

### 1. `unique` — No duplicate values

```yaml
- name: customer_id
  tests:
    - unique
```

Generated SQL (what dbt runs under the hood):
```sql
SELECT customer_id, count(*) AS n
FROM staging.stg_customers
GROUP BY customer_id
HAVING count(*) > 1
```
A non-empty result = test failure.

### 2. `not_null` — No null values

```yaml
- name: email
  tests:
    - not_null
```

### 3. `accepted_values` — Enum validation

```yaml
- name: status
  tests:
    - accepted_values:
        values: [completed, placed, shipped, returned]
```

Use `quote: false` for numeric values:
```yaml
- name: priority
  tests:
    - accepted_values:
        values: [1, 2, 3]
        quote: false
```

### 4. `relationships` — Referential integrity

Checks that every FK value exists in the referenced table:

```yaml
- name: customer_id
  tests:
    - relationships:
        to: ref('dim_customers')
        field: customer_id
```

This is the equivalent of a FK constraint — dbt enforces it at test time.

## Full schema.yml Example

```yaml
version: 2

models:
  - name: fct_orders
    description: "One row per order."
    columns:
      - name: order_id
        tests: [unique, not_null]

      - name: customer_id
        tests:
          - not_null
          - relationships:
              to: ref('dim_customers')
              field: customer_id

      - name: order_status
        tests:
          - accepted_values:
              values: [completed, placed, shipped, returned]

      - name: order_amount
        tests: [not_null]

      - name: is_paid
        tests: [not_null]
```

## Singular Tests (Custom SQL)

For business logic that doesn't fit a generic test, write plain SQL in `tests/`:

```sql
-- tests/assert_orders_have_positive_amount.sql
-- This test fails if any completed order has a zero or negative amount.
-- A non-empty result = failure.

SELECT order_id, order_amount
FROM {{ ref('fct_orders') }}
WHERE order_status = 'completed'
  AND order_amount <= 0
```

```sql
-- tests/assert_no_future_orders.sql
-- Orders must not have a future order_date.

SELECT order_id, order_date
FROM {{ ref('fct_orders') }}
WHERE order_date > current_date
```

```sql
-- tests/assert_payment_amount_matches_order.sql
-- Paid orders: amount_paid should be >= order_amount.

SELECT
    order_id,
    order_amount,
    amount_paid
FROM {{ ref('fct_orders') }}
WHERE is_paid = true
  AND amount_paid < order_amount
```

Run singular tests:
```bash
dbt test --select test_type:singular
```

## Custom Generic Tests (Reusable)

When you write the same singular test logic for multiple columns, extract it into a macro.

Create `macros/test_is_positive.sql`:

```sql
{% test is_positive(model, column_name) %}
    -- Returns rows where column_name is not positive — any row = failure.
    SELECT {{ column_name }}
    FROM {{ model }}
    WHERE {{ column_name }} <= 0
{% endtest %}
```

Use it in `schema.yml` like any built-in test:

```yaml
- name: order_amount
  tests:
    - is_positive

- name: lifetime_value
  tests:
    - is_positive
```

Another useful custom generic — test a column is within a range:

```sql
-- macros/test_between.sql
{% test between(model, column_name, min_value, max_value) %}
    SELECT {{ column_name }}
    FROM {{ model }}
    WHERE {{ column_name }} < {{ min_value }}
       OR {{ column_name }} > {{ max_value }}
{% endtest %}
```

```yaml
- name: payment_attempts
  tests:
    - between:
        min_value: 0
        max_value: 10
```

## Running Tests

```bash
# All tests
dbt test

# Tests for specific model
dbt test --select stg_customers

# Tests for a model + all upstream
dbt test --select +fct_orders

# Only schema (generic) tests
dbt test --select test_type:generic

# Only singular tests
dbt test --select test_type:singular

# Save failing rows to the warehouse (great for debugging)
dbt test --store-failures
```

When `--store-failures` is enabled, dbt creates a schema called `dbt_test__audit` and saves the failing rows there. Query them to understand what went wrong:

```sql
-- In DuckDB CLI or any SQL client
SELECT * FROM dbt_test__audit.not_null_stg_customers_email;
```

## Test Severity: warn vs error

By default, a failed test stops the run. You can downgrade to a warning:

```yaml
- name: amount_paid
  tests:
    - not_null:
        severity: warn          # logs a warning but doesn't fail the run
        # error_if: ">= 10"   # error only if >= 10 rows fail
        # warn_if: ">= 1"     # warn if >= 1 rows fail
```

Use `warn` for tests that represent known data quality issues you're tracking but can't fix yet.

## Model-level Tests (vs Column-level)

Some tests apply to the whole model, not a specific column:

```yaml
models:
  - name: fct_orders
    tests:
      - dbt_utils.equal_rowcount:    # requires dbt-utils package
          compare_model: ref('stg_orders')
    columns:
      - name: order_id
        tests: [unique, not_null]
```

## Testing Strategy by Layer

| Layer | Required Tests | Optional Tests |
|-------|---------------|----------------|
| Seeds | unique + not_null on PKs | accepted_values on enums |
| Staging | unique + not_null on PKs | accepted_values, not_null on FKs |
| Marts | unique + not_null on PKs, relationships | is_positive, between, singular business rules |

## Senior Tips

- Test every primary key for `unique` and `not_null` — always, no exceptions.
- Test every foreign key for `relationships` — it catches join bugs early.
- Use `--store-failures` during development; it's the fastest way to debug failed tests.
- Don't test columns that are guaranteed by the transformation (e.g., a `CASE WHEN` that always produces 'yes' or 'no' doesn't need `not_null`).
- Keep singular tests focused: one assertion per test file, named descriptively.
- Run `dbt test` in CI on every PR. A merge that breaks a test is a data incident waiting to happen.
