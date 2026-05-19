# 01 — Getting Started

## What is dbt?

dbt (data build tool) is a transformation framework that lets you write SQL `SELECT` statements and handles the rest: creating tables/views, running tests, generating documentation, and managing dependencies between models.

**dbt's mental model:**
- You write `SELECT` statements (models)
- dbt wraps them in `CREATE TABLE AS` or `CREATE VIEW AS`
- dbt resolves the order to run them (DAG)
- dbt runs tests, generates docs, tracks lineage

## Installation

```bash
# Create a virtual environment (do this once)
python -m venv .venv
source .venv/bin/activate          # Linux/WSL2
# .venv\Scripts\activate           # Windows PowerShell

# Install dbt with DuckDB adapter
pip install dbt-duckdb

# Verify
dbt --version
```

## Project Structure

After `dbt init my_project`, you get:

```
my_project/
├── dbt_project.yml        # project config (name, model paths, materializations)
├── profiles.yml           # database connection (usually lives in ~/.dbt/)
├── models/                # your SQL transformations
│   └── example/
├── seeds/                 # raw CSV files to load
├── tests/                 # custom (singular) test SQL files
├── macros/                # reusable Jinja/SQL functions
├── analyses/              # ad-hoc SQL (not materialized)
├── snapshots/             # SCD Type 2 history tracking
└── target/                # compiled SQL + artifacts (gitignore this)
```

## dbt_project.yml Explained

```yaml
name: my_project
version: '1.0.0'
config-version: 2

profile: my_project      # must match a profile in profiles.yml

# Tell dbt where to find each resource type
model-paths: ["models"]
seed-paths: ["seeds"]
test-paths: ["tests"]
macro-paths: ["macros"]
snapshot-paths: ["snapshots"]
analysis-paths: ["analyses"]

target-path: "target"    # compiled SQL goes here

# Model-level defaults (can be overridden per model)
models:
  my_project:
    staging:
      +materialized: view      # all staging models are views
      +schema: staging         # saved to the "staging" schema
    marts:
      +materialized: table     # all mart models are tables
      +schema: marts
```

## profiles.yml Explained

This file lives at `~/.dbt/profiles.yml` (global) or in your project root (local).

```yaml
my_project:
  target: dev           # default target
  outputs:
    dev:
      type: duckdb
      path: data/dev.duckdb    # path to the DuckDB file
      threads: 4               # parallel execution threads

    prod:
      type: duckdb
      path: data/prod.duckdb
      threads: 8
```

For other warehouses, the `type` changes (`bigquery`, `snowflake`, `redshift`, `postgres`, etc.) and the connection params differ — but your model SQL stays identical.

## Your First Run

```bash
# 1. Verify everything is wired up
dbt debug
# Expect: "All checks passed!"

# 2. Load seed data (CSV → database tables)
dbt seed
# Creates: raw_customers, raw_orders, raw_payments tables

# 3. Build all models
dbt run
# Creates: stg_customers, stg_orders, stg_payments (views)
#          dim_customers, fct_orders (tables)

# 4. Run all tests
dbt test
# Runs uniqueness, not-null, accepted-values checks

# 5. Generate and browse docs
dbt docs generate
dbt docs serve              # opens http://localhost:8080
```

## The ref() Function — Most Important Concept

`ref()` is how dbt models reference each other. Never hardcode table names.

```sql
-- WRONG — hardcoded table name breaks in prod
SELECT * FROM dev.staging.stg_customers

-- RIGHT — ref() resolves the correct schema/database at runtime
SELECT * FROM {{ ref('stg_customers') }}
```

Why `ref()` matters:
1. dbt builds a dependency graph → runs models in correct order
2. Works in dev and prod (resolves to the right schema automatically)
3. Shows lineage in the docs graph

## Selectors — Run Only What You Need

```bash
# Run one model
dbt run --select stg_customers

# Run a model + everything upstream of it (its dependencies)
dbt run --select +fct_orders

# Run a model + everything downstream of it (things that depend on it)
dbt run --select stg_customers+

# Run all models in a folder
dbt run --select staging.*

# Run models with a specific tag
dbt run --select tag:daily

# Exclude something
dbt run --select staging.* --exclude stg_payments
```

## What Happens When You Run dbt?

1. dbt reads all `.sql` files in `models/`
2. Parses `{{ ref() }}` and `{{ source() }}` calls to build a DAG
3. Topologically sorts the DAG (no circular dependencies)
4. For each model, compiles Jinja → plain SQL
5. Executes `CREATE TABLE/VIEW AS <your SELECT>`
6. Writes compiled SQL to `target/compiled/` and run results to `target/run/`

## Common Errors

| Error | Cause | Fix |
|-------|-------|-----|
| `Could not find profile` | profiles.yml missing or wrong name | Check profile name matches `dbt_project.yml` |
| `Relation not found` | Referenced model not built yet | Run upstream model first, or use `dbt run --select +model_name` |
| `Compilation error` | Bad Jinja syntax | Check `{{ }}` blocks, run `dbt compile` to see rendered SQL |
| `Test failed` | Data quality issue | Run `dbt test --store-failures` to see failing rows |
