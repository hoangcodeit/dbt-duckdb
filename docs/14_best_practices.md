# 14 — Best Practices (Senior dbt Patterns)

## Project Structure

### Recommended Folder Layout

```
my_project/
├── analyses/
├── macros/
│   ├── tests/              # custom generic tests
│   └── utils/              # utility macros
├── models/
│   ├── staging/            # 1:1 with sources
│   │   ├── crm/            # group by source system
│   │   │   ├── _crm__sources.yml
│   │   │   ├── _crm__models.yml
│   │   │   ├── stg_crm__customers.sql
│   │   │   └── stg_crm__opportunities.sql
│   │   └── ecommerce/
│   │       ├── _ecommerce__sources.yml
│   │       ├── _ecommerce__models.yml
│   │       ├── stg_ecommerce__orders.sql
│   │       └── stg_ecommerce__payments.sql
│   ├── intermediate/        # complex multi-source joins
│   │   ├── _intermediate__models.yml
│   │   └── int_orders_with_payments.sql
│   └── marts/
│       ├── finance/
│       │   ├── _finance__models.yml
│       │   ├── dim_customers.sql
│       │   └── fct_orders.sql
│       └── marketing/
│           ├── _marketing__models.yml
│           └── fct_campaigns.sql
├── seeds/
├── snapshots/
├── tests/                  # singular tests
├── packages.yml
├── dbt_project.yml
└── profiles.yml
```

The `_<folder>__models.yml` convention (leading underscore, double underscore) keeps YAML files sorted at the top in file browsers and makes it clear they're meta-files, not models.

## Naming Conventions

| Resource | Convention | Example |
|----------|-----------|---------|
| Staging models | `stg_<source>__<entity>` | `stg_crm__customers` |
| Intermediate models | `int_<entity>_<verb>` | `int_orders_enriched` |
| Fact tables | `fct_<event/process>` | `fct_orders`, `fct_page_views` |
| Dimension tables | `dim_<entity>` | `dim_customers`, `dim_products` |
| Snapshots | `<entity>_snapshot` | `orders_snapshot` |
| Primary keys | `<entity>_id` | `customer_id`, `order_id` |
| Boolean columns | `is_<condition>` | `is_paid`, `is_active` |
| Timestamps | `<event>_at` | `created_at`, `shipped_at` |
| Dates | `<event>_date` | `order_date`, `birth_date` |

## Model Design Rules

### 1. One staging model per source table

Never combine two source tables in a staging model. Staging = clean, not join.

```sql
-- WRONG: stg_orders_with_customers.sql
SELECT o.*, c.email FROM raw_orders o JOIN raw_customers c ON ...

-- RIGHT: separate stg_orders.sql and stg_customers.sql
-- Joins happen in intermediate or marts
```

### 2. Always use ref() and source()

```sql
-- WRONG: hardcoded table name
SELECT * FROM dev_db.staging.stg_customers

-- RIGHT
SELECT * FROM {{ ref('stg_customers') }}
```

### 3. CTE pattern — final SELECT should be obvious

```sql
-- Structure every mart with named CTEs + final
WITH source_a AS (SELECT * FROM {{ ref('stg_a') }}),
     source_b AS (SELECT * FROM {{ ref('stg_b') }}),

     transformed AS (
         SELECT a.id, a.name, b.amount
         FROM source_a a JOIN source_b b USING (id)
     ),

     final AS (
         SELECT * FROM transformed WHERE amount > 0
     )

SELECT * FROM final
```

### 4. Explicit column lists in marts

```sql
-- WRONG in marts — expose everything
SELECT * FROM stg_customers

-- RIGHT — explicit columns control the API surface
SELECT
    customer_id,
    email,
    full_name,
    created_at,
    lifetime_value
FROM customer_orders
```

### 5. Ephemeral models for shared CTEs

When multiple models need the same complex intermediate query:

```sql
-- models/intermediate/int_orders_enriched.sql
{{
    config(materialized='ephemeral')  -- compiled as a CTE, not stored
}}

SELECT
    o.order_id,
    o.customer_id,
    o.order_date,
    o.amount,
    c.email,
    c.full_name
FROM {{ ref('stg_orders') }} o
JOIN {{ ref('stg_customers') }} c USING (customer_id)
```

Models that reference this get it inlined as a CTE — no storage cost, no separate query.

## Testing Standards

### Minimum test coverage (non-negotiable)

Every model must have:
1. `unique` + `not_null` on every primary key
2. `not_null` on every required foreign key
3. `accepted_values` on every status/enum column

```yaml
# Always — this is the floor, not the ceiling
- name: order_id
  tests: [unique, not_null]
- name: customer_id
  tests: [not_null]
- name: order_status
  tests:
    - accepted_values:
        values: [completed, placed, shipped, returned]
```

### Test in CI, catch in dev

```bash
# Run before every PR merge
dbt build                   # dbt build = dbt run + dbt test together
dbt build --select state:modified+  # only what changed + downstream
```

`dbt build` is better than `dbt run && dbt test` — it runs tests immediately after each model, stopping early if a test fails.

## Environment Management

### Never hardcode environment-specific values

```sql
-- WRONG
WHERE created_at > '2023-01-01'   -- hardcoded date

-- RIGHT — use a variable
WHERE created_at > '{{ var("start_date", "2020-01-01") }}'
```

```bash
# Override at runtime
dbt run --vars '{"start_date": "2023-06-01"}'
```

### Dev vs Prod schemas

```yaml
# dbt_project.yml — custom schema name macro controls this
models:
  my_project:
    staging:
      +schema: staging      # → "main_staging" in dev, "staging" in prod
    marts:
      +schema: marts        # → "main_marts" in dev, "marts" in prod
```

Override the schema macro (see [08_macros_and_jinja.md](08_macros_and_jinja.md)) to remove the `target.schema` prefix in production.

### Limit data in dev

```sql
{% if target.name == 'dev' %}
    -- Sample last 90 days in dev to keep builds fast
    WHERE order_date >= current_date - interval '90 days'
{% endif %}
```

## CI/CD Pipeline

### GitHub Actions example

```yaml
# .github/workflows/dbt_ci.yml
name: dbt CI

on:
  pull_request:
    branches: [main]

jobs:
  dbt-build:
    runs-on: ubuntu-latest
    steps:
      - uses: actions/checkout@v3

      - name: Set up Python
        uses: actions/setup-python@v4
        with:
          python-version: '3.11'

      - name: Install dependencies
        run: |
          pip install dbt-duckdb
          dbt deps

      - name: dbt build (modified models + downstream)
        run: |
          dbt build --select state:modified+ --defer --state ./prod-artifacts/
        env:
          DBT_PROFILES_DIR: .

      - name: Upload artifacts
        uses: actions/upload-artifact@v3
        with:
          name: dbt-artifacts
          path: target/
```

The `--defer --state ./prod-artifacts/` pattern:
- Downloads production artifacts (manifest.json)
- Uses prod tables for models not being rebuilt
- Only rebuilds what changed in this PR

### Slim CI with `state:modified`

```bash
# In CI — only run models changed in this PR + their downstream dependencies
dbt build --select state:modified+

# In production deploy — run everything
dbt build
```

## Debugging Workflow

```bash
# 1. Compile and read the SQL (no DB round trip)
dbt compile --select fct_orders
cat target/compiled/my_project/models/marts/fct_orders.sql

# 2. Run with debug output
dbt run --select fct_orders --debug 2>&1 | head -100

# 3. Store failing test rows for inspection
dbt test --store-failures --select fct_orders
# Then query: SELECT * FROM dbt_test__audit.not_null_fct_orders_customer_id

# 4. Check what dbt sees
dbt ls --select fct_orders+       # downstream of fct_orders
dbt ls --select +fct_orders       # upstream of fct_orders

# 5. Run a quick interactive query
duckdb data/dev.duckdb "SELECT count(*), max(order_date) FROM marts.fct_orders"
```

## Performance Optimization

### Order of operations

```bash
# Optimal production run order
dbt source freshness               # bail if data is stale
dbt snapshot                       # capture SCD2 before transformations
dbt seed --full-refresh            # only if seeds changed
dbt build --exclude tag:slow       # fast models first
dbt build --select tag:slow        # heavy models last (can parallelize separately)
```

### Model-level optimization

```sql
-- Add sort keys for frequently filtered columns (Redshift/BigQuery)
{{
    config(
        materialized='table',
        sort='order_date',
        dist='customer_id'
    )
}}
```

```sql
-- Use ephemeral for intermediate transforms with no reuse
{{
    config(materialized='ephemeral')
}}
```

### Thread tuning

```yaml
# profiles.yml — more threads = more parallel model builds
dev:
  threads: 4    # good for local dev (don't hammer your laptop)
prod:
  threads: 8    # safe for most warehouses
```

## Documentation Habits

- Write a model description before you write the SQL. It forces you to articulate what the model does.
- Add column descriptions for any column where the name alone isn't obvious.
- Keep descriptions in the YAML, not in SQL comments. SQL comments don't appear in the docs site.
- Use `meta.owner` on every mart model. Ownership makes incident response faster.
- Update descriptions when you change models. Stale docs are worse than no docs.

## Common Anti-Patterns to Avoid

| Anti-pattern | Problem | Better approach |
|--------------|---------|----------------|
| `SELECT *` in marts | Schema changes break downstream silently | Explicit column list |
| Joins in staging | Coupling sources prematurely | One source per staging model |
| Business logic in staging | Wrong layer, hard to test | Move to intermediate or marts |
| Hardcoded schema names | Breaks in different environments | `ref()`, `source()`, `{{ target.schema }}` |
| No tests on primary keys | Silent duplicates corrupt aggregations | Always `unique` + `not_null` on PKs |
| Giant models | Hard to debug, slow to rebuild | Split into smaller CTEs or intermediate models |
| Incremental without `is_incremental()` | Every run rebuilds the full table | Always add the `{% if is_incremental() %}` block |
| No freshness checks | Stale data served as current | Add `freshness` to every source with an SLA |
