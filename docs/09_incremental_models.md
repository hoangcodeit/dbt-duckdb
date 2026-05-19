# 09 — Incremental Models

## Why Incremental?

Table models rebuild from scratch on every run. For large tables (billions of rows), rebuilding takes hours. Incremental models process only **new or changed rows**, dramatically reducing build time.

**Use incremental when:**
- Table has millions+ rows
- New data arrives regularly (daily/hourly loads)
- Full refresh takes more than a few minutes
- The source data has a reliable timestamp or monotonic ID

**Don't use incremental when:**
- Data is small (full rebuild is fast anyway)
- Historical rows change frequently (hard to detect updates)
- You're still prototyping (incremental logic adds complexity)

## How Incremental Works

On the first run: dbt runs the full query and creates the table.

On subsequent runs: dbt adds a `WHERE` clause to your model to filter only new rows, then inserts them into the existing table.

```
First run:   SELECT * FROM source                    → CREATE TABLE fct_events
Second run:  SELECT * FROM source WHERE ts > max(ts) → INSERT INTO fct_events
```

## Basic Incremental Model

```sql
-- models/marts/fct_events.sql

{{
    config(
        materialized='incremental',
        unique_key='event_id'           -- used for MERGE strategy (optional)
    )
}}

SELECT
    event_id,
    customer_id,
    event_type,
    event_timestamp,
    page_url,
    properties
FROM {{ ref('stg_events') }}

{% if is_incremental() %}
    -- This WHERE clause is only added on incremental runs
    -- On first run (full build), this block is ignored
    WHERE event_timestamp > (
        SELECT max(event_timestamp) FROM {{ this }}
    )
{% endif %}
```

`{{ this }}` refers to the current table in the database (the one being appended to).
`is_incremental()` is `True` on runs after the first one, and `False` on the first run or `--full-refresh`.

## Incremental Strategies

### 1. `append` (default for most adapters)

New rows are inserted. No deduplication. Use when source data is append-only and event IDs are unique.

```sql
{{
    config(
        materialized='incremental',
        incremental_strategy='append'
    )
}}
```

### 2. `merge` (upsert)

Matches on `unique_key`. Updates existing rows, inserts new ones. Use when source rows can be updated (e.g., order status changes).

```sql
{{
    config(
        materialized='incremental',
        unique_key='order_id',
        incremental_strategy='merge'
    )
}}

SELECT
    order_id,
    customer_id,
    status,           -- this can change: placed → shipped → completed
    amount,
    updated_at
FROM {{ ref('stg_orders') }}

{% if is_incremental() %}
WHERE updated_at > (SELECT max(updated_at) FROM {{ this }})
{% endif %}
```

On merge runs, dbt generates:
```sql
MERGE INTO marts.fct_orders AS target
USING (SELECT ...) AS source
ON target.order_id = source.order_id
WHEN MATCHED THEN UPDATE SET status = source.status, ...
WHEN NOT MATCHED THEN INSERT (order_id, ...) VALUES (source.order_id, ...)
```

### 3. `delete+insert` (DuckDB/Snowflake/BigQuery)

Deletes matching rows by `unique_key` partition, then inserts. More reliable than merge for some adapters.

```sql
{{
    config(
        materialized='incremental',
        unique_key='order_id',
        incremental_strategy='delete+insert'
    )
}}
```

## DuckDB-Specific: Incremental with DuckDB

DuckDB supports `append` and `merge` strategies:

```sql
{{
    config(
        materialized='incremental',
        unique_key='order_id',
        incremental_strategy='merge'
    )
}}
```

For `append`-only (no unique key needed):

```sql
{{
    config(
        materialized='incremental',
        incremental_strategy='append'
    )
}}

SELECT
    payment_id,
    order_id,
    amount,
    payment_status,
    created_at
FROM {{ ref('stg_payments') }}

{% if is_incremental() %}
WHERE created_at > (SELECT max(created_at) FROM {{ this }})
{% endif %}
```

## Full Refresh

When schema changes, or when you want to rebuild the entire table:

```bash
# Force full rebuild (ignores incremental logic)
dbt run --full-refresh --select fct_events

# Full refresh everything
dbt run --full-refresh
```

Triggering full refresh automatically when schema changes:

```sql
{{
    config(
        materialized='incremental',
        unique_key='event_id',
        on_schema_change='sync_all_columns'  -- auto full refresh on schema change
        -- options: 'ignore', 'fail', 'append_new_columns', 'sync_all_columns'
    )
}}
```

## Handling Late-Arriving Data

Data sometimes arrives late (e.g., payment records for yesterday's orders arrive today). Use a lookback window instead of filtering by max timestamp:

```sql
{% if is_incremental() %}
-- Reprocess the last 3 days to catch late-arriving records
WHERE event_date >= (SELECT max(event_date) - interval '3 days' FROM {{ this }})
{% endif %}
```

This trades efficiency for correctness — you process some already-seen rows, but you don't miss late arrivals.

## Partitioning with Incremental (BigQuery/Snowflake pattern)

On BigQuery, combine incremental with partition pruning:

```sql
{{
    config(
        materialized='incremental',
        partition_by={
            'field': 'event_date',
            'data_type': 'date',
            'granularity': 'day'
        },
        incremental_strategy='insert_overwrite'   -- overwrite only affected partitions
    )
}}

SELECT
    event_id,
    cast(event_timestamp AS date) AS event_date,
    customer_id,
    event_type
FROM {{ ref('stg_events') }}

{% if is_incremental() %}
WHERE event_date >= date_sub(current_date(), interval 3 day)
{% endif %}
```

## Testing Incremental Models

```bash
# Run incremental (processes only new rows)
dbt run --select fct_events

# Verify row count increased
dbt run --select fct_events && dbt test --select fct_events

# Force full rebuild
dbt run --full-refresh --select fct_events

# Compile to see what WHERE clause gets added
dbt compile --select fct_events
```

## Senior Tips

- Always add `{% if is_incremental() %}` — without it, every run rebuilds the full table, defeating the purpose.
- Test your `is_incremental()` filter on a small dataset before applying to production.
- Use `merge` for mutable records (orders with changing status), `append` for immutable events (clicks, logins).
- Monitor the incremental filter — if `max(timestamp)` in your table is stale (from a bad run), you'll reprocess too much or miss data. Add alerts for row counts.
- Keep a `loaded_at` column (`current_timestamp`) in your incremental models so you can debug which rows were processed when.
- Incremental models make testing harder: a full-refresh test in CI + an incremental test with a synthetic "existing" table is the thorough approach.
- If you're not sure whether to use incremental, don't. Add it when rebuild time becomes a real problem, not in anticipation.
