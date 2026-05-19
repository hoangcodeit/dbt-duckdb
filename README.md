# dbt-DuckDB Learning Project

A hands-on dbt project using DuckDB as the warehouse. Covers every major dbt feature from seeds to snapshots, written from a senior practitioner's perspective.

## Quick Start

```bash
cd dbt-duckdb
source .venv/bin/activate        # activate venv (WSL2/Linux)
dbt debug                        # verify connection
dbt seed                         # load raw CSV data
dbt run                          # build all models
dbt test                         # run all tests
dbt docs generate && dbt docs serve  # open docs in browser
```

## Project Data Model

```
seeds/                     raw CSV files (source of truth for this project)
  raw_customers.csv
  raw_orders.csv
  raw_payments.csv
        │
        ▼
models/staging/            clean + rename + cast
  stg_customers
  stg_orders
  stg_payments
        │
        ▼
models/marts/              business-ready facts and dimensions
  dim_customers            one row per customer with lifetime metrics
  fct_orders               one row per order with payment details
```

## Learning Path (read in order)

| # | Guide | What You Learn |
|---|-------|----------------|
| 01 | [Getting Started](docs/01_getting_started.md) | Install, configure, first run |
| 02 | [Seeds](docs/02_seeds.md) | Load raw data from CSV files |
| 03 | [Staging Layer](docs/03_staging_layer.md) | Clean, rename, cast raw data |
| 04 | [Marts Layer](docs/04_marts_layer.md) | Facts, dimensions, business logic |
| 05 | [Testing](docs/05_testing.md) | Schema tests, singular tests, custom generics |
| 06 | [Documentation](docs/06_documentation.md) | dbt docs, descriptions, lineage graph |
| 07 | [Sources](docs/07_sources.md) | Connect to live database tables |
| 08 | [Macros & Jinja](docs/08_macros_and_jinja.md) | Reusable SQL, Jinja templating |
| 09 | [Incremental Models](docs/09_incremental_models.md) | Process only new/changed rows |
| 10 | [Snapshots](docs/10_snapshots.md) | Track slowly changing dimensions (SCD Type 2) |
| 11 | [Analyses & Exposures](docs/11_analyses_and_exposures.md) | Ad-hoc SQL, downstream dependencies |
| 12 | [Hooks & Operations](docs/12_hooks_and_operations.md) | Pre/post-run SQL, one-off operations |
| 13 | [Packages](docs/13_packages.md) | dbt-utils, dbt-expectations, community packages |
| 14 | [Best Practices](docs/14_best_practices.md) | Naming, structure, CI/CD, senior patterns |

## Key Commands Reference

```bash
# Run specific models
dbt run --select stg_customers
dbt run --select +fct_orders          # fct_orders + all its upstream models
dbt run --select fct_orders+          # fct_orders + all its downstream models
dbt run --select staging.*            # all models in staging folder

# Testing
dbt test --select stg_customers
dbt test --store-failures             # save failed rows to the warehouse

# Inspection
dbt ls                                # list all resources
dbt ls --select source:*             # list all sources
dbt ls --resource-type model         # list models only

# Compilation (no execution, just SQL output)
dbt compile --select fct_orders
cat target/compiled/my_project/models/marts/fct_orders.sql

# Full refresh (re-build from scratch, ignores incremental logic)
dbt run --full-refresh
```
