# 07 — Sources

## What Are Sources?

Sources are database tables that exist in your warehouse but are loaded by an external tool (Fivetran, Airbyte, Stitch, custom ETL). You didn't create them with dbt — you reference them as-is.

Sources provide:
- A named, documented entry point for raw data
- Freshness checks (alerts when data stops arriving)
- Lineage that extends from external systems into your dbt DAG

**Seeds vs Sources:**
| | Seeds | Sources |
|--|-------|---------|
| Data stored | In git (CSV) | In the warehouse (loaded externally) |
| Best for | Small reference data | Large/live production data |
| Reference with | `{{ ref('raw_customers') }}` | `{{ source('raw', 'customers') }}` |
| Freshness checks | No | Yes |

## Defining Sources

Create `models/staging/sources.yml`:

```yaml
version: 2

sources:
  - name: raw                          # source namespace (logical grouping)
    description: "Raw tables loaded by Fivetran from the production PostgreSQL database."
    database: my_database              # optional: override database name
    schema: raw_data                   # schema where raw tables live

    tables:
      - name: customers
        description: "Customer master data from the CRM. Loaded every 6 hours."
        identifier: tbl_customers      # optional: actual table name if different from 'name'

        freshness:
          warn_after:  {count: 12, period: hour}
          error_after: {count: 24, period: hour}
        loaded_at_field: _fivetran_synced    # timestamp column dbt checks for freshness

        columns:
          - name: id
            description: "Primary key from source CRM."
            tests: [unique, not_null]
          - name: email
            tests: [not_null]

      - name: orders
        description: "Order transactions. Appended in real time."
        freshness:
          warn_after:  {count: 1, period: hour}
          error_after: {count: 6, period: hour}
        loaded_at_field: _fivetran_synced

      - name: payments
        description: "Payment records from the payment processor."
        freshness:
          warn_after:  {count: 2, period: hour}
          error_after: {count: 12, period: hour}
        loaded_at_field: _fivetran_synced
```

## Using Sources in Models

Replace `ref()` with `source()`:

```sql
-- models/staging/stg_customers.sql

SELECT
    id              AS customer_id,
    lower(email)    AS email,
    first_name || ' ' || last_name AS full_name,
    cast(created_at AS date) AS created_at
FROM {{ source('raw', 'customers') }}
--         ^^^     ^^^^^^^^^^^
--     source name  table name
```

The two arguments to `source()` are the `name:` and `tables.name:` from your `sources.yml`.

## Freshness Checks

Run freshness checks to verify your data pipeline is delivering data on time:

```bash
# Check freshness for all sources
dbt source freshness

# Check a specific source
dbt source freshness --select source:raw.customers
```

Output:
```
Found 3 sources
Freshness of raw.customers: 3 hours 42 minutes ago
  PASS (warn threshold: 12h, error threshold: 24h)
Freshness of raw.orders: 11 hours 15 minutes ago
  WARN (warn threshold: 1h exceeded)
Freshness of raw.payments: 2 hours 30 minutes ago
  PASS
```

Run this in your orchestrator (Airflow, Prefect) before running `dbt run`. If a source is stale, skip the run rather than propagating old data downstream.

## Source Overriding in dbt_project.yml

Set schema for all sources at once instead of per-source:

```yaml
# dbt_project.yml — this approach is less common but useful when
# the source schema name differs between dev and prod
sources:
  my_project:
    raw:
      +schema: "{{ env_var('RAW_SCHEMA', 'raw_data') }}"
```

## Sources in the Lineage Graph

When you define sources, they appear as entry nodes in the lineage graph:

```
[source: raw.customers] ──→ stg_customers ──→ dim_customers
[source: raw.orders]    ──→ stg_orders    ──→ fct_orders
[source: raw.payments]  ──→ stg_payments  ──┘
```

Without source definitions, the lineage graph starts at staging models and you lose visibility into where data comes from.

## Migrating from Seeds to Sources

If you started with seeds (like this project) and want to migrate to real sources:

1. Create `sources.yml` defining the source tables
2. Change staging models from `ref('raw_customers')` to `source('raw', 'customers')`
3. Delete the seed files (or keep them for dev/testing)
4. Run `dbt run --full-refresh` to rebuild

```bash
# Before migration — works with seeds
FROM {{ ref('raw_customers') }}

# After migration — works with real source tables
FROM {{ source('raw', 'customers') }}
```

## Multiple Sources (Real-World Setup)

In production, you'll often have multiple source systems:

```yaml
version: 2

sources:
  - name: crm                          # Salesforce via Fivetran
    schema: salesforce
    tables:
      - name: account
      - name: contact
      - name: opportunity

  - name: ecommerce                    # Shopify via Fivetran
    schema: shopify
    tables:
      - name: orders
      - name: order_line_items
      - name: customers

  - name: payments                     # Stripe via Fivetran
    schema: stripe
    tables:
      - name: charges
      - name: refunds
      - name: subscriptions

  - name: marketing                    # HubSpot via Fivetran
    schema: hubspot
    tables:
      - name: campaigns
      - name: email_events
```

## Source Selector Syntax

```bash
# Run models that depend on a source
dbt run --select source:raw+          # everything downstream of source 'raw'
dbt run --select source:raw.customers+  # everything downstream of raw.customers

# Test sources
dbt test --select source:raw
```

## Senior Tips

- Always define sources — never hardcode schema-qualified table names in models.
- Set `freshness` for every source that has a time-sensitive SLA. Running `dbt source freshness` in CI catches pipeline failures before analysts notice stale dashboards.
- Use `identifier` when the actual table name doesn't match your preferred naming (e.g., source table is `tbl_cust_v2`, you want to call it `customers`).
- Group sources by their system of origin, not by dbt layer. `source('crm', 'account')` is more meaningful than `source('raw', 'crm_account')`.
- In large projects, keep one `sources.yml` per source system, not one global file.
