# 10 — Snapshots (SCD Type 2)

## What Are Snapshots?

Snapshots capture the historical state of a mutable table over time. They implement **Slowly Changing Dimensions Type 2 (SCD2)** — the practice of keeping historical records when data changes.

**The problem:** Your source `orders` table updates the `status` column in place. After an order moves from `placed` → `shipped` → `completed`, you only see the current state. You can't answer "what was the status of order #42 on January 15th?"

**The solution:** Snapshots add metadata columns to track when each version of a row was valid:
- `dbt_valid_from` — when this row became the current version
- `dbt_valid_to` — when this row was superseded (NULL = currently active)
- `dbt_scd_id` — unique ID for each snapshot row
- `dbt_updated_at` — when the snapshot was last updated

## Creating a Snapshot

Snapshots live in the `snapshots/` directory:

```sql
-- snapshots/orders_snapshot.sql

{% snapshot orders_snapshot %}

{{
    config(
        target_database='my_project',
        target_schema='snapshots',
        unique_key='order_id',

        strategy='timestamp',           -- detect changes by timestamp
        updated_at='updated_at'         -- column to compare
    )
}}

SELECT
    order_id,
    customer_id,
    status,
    amount,
    updated_at
FROM {{ ref('stg_orders') }}

{% endsnapshot %}
```

## Snapshot Strategies

### 1. Timestamp Strategy (preferred)

Detects changes by comparing a timestamp column. Requires an `updated_at` column in the source.

```sql
{{
    config(
        strategy='timestamp',
        unique_key='order_id',
        updated_at='updated_at'
    )
}}
```

Use when: your source table has a reliable `updated_at` timestamp.

### 2. Check Strategy (fallback)

Detects changes by comparing specific column values. No timestamp required.

```sql
{{
    config(
        strategy='check',
        unique_key='order_id',
        check_cols=['status', 'amount']     -- columns to watch for changes
        -- check_cols='all'                 -- watch ALL columns
    )
}}
```

Use when: source has no `updated_at` column but you know which columns change.

**Warning:** `check_cols='all'` compares every column on every run — expensive for wide tables.

## Running Snapshots

```bash
# Run all snapshots
dbt snapshot

# Run a specific snapshot
dbt snapshot --select orders_snapshot

# Snapshots are separate from models — dbt run does NOT run snapshots
# You must run dbt snapshot explicitly
```

## What the Snapshot Table Looks Like

After running `dbt snapshot` twice (first run + status change):

| order_id | status    | amount | dbt_valid_from      | dbt_valid_to        | dbt_scd_id |
|----------|-----------|--------|---------------------|---------------------|------------|
| 1        | placed    | 99.99  | 2023-01-01 10:00:00 | 2023-01-02 14:30:00 | abc123     |
| 1        | shipped   | 99.99  | 2023-01-02 14:30:00 | 2023-01-05 09:00:00 | def456     |
| 1        | completed | 99.99  | 2023-01-05 09:00:00 | NULL                | ghi789     |
| 2        | placed    | 45.00  | 2023-01-01 11:00:00 | NULL                | jkl012     |

- Order 1 has 3 rows — one per status change. `dbt_valid_to = NULL` is the current version.
- Order 2 has 1 row — hasn't changed yet.

## Querying Snapshot Data

```sql
-- Current state of all orders (same as source table)
SELECT * FROM snapshots.orders_snapshot
WHERE dbt_valid_to IS NULL;

-- Historical state: what was the status on a specific date?
SELECT *
FROM snapshots.orders_snapshot
WHERE order_id = 1
  AND dbt_valid_from <= '2023-01-03'
  AND (dbt_valid_to > '2023-01-03' OR dbt_valid_to IS NULL);

-- How many orders were in 'placed' status on Jan 2nd?
SELECT count(*)
FROM snapshots.orders_snapshot
WHERE status = 'placed'
  AND dbt_valid_from <= '2023-01-02'
  AND (dbt_valid_to > '2023-01-02' OR dbt_valid_to IS NULL);

-- Average time from placed to shipped
SELECT
    order_id,
    datediff('day',
        min(CASE WHEN status = 'placed'  THEN dbt_valid_from END),
        min(CASE WHEN status = 'shipped' THEN dbt_valid_from END)
    ) AS days_to_ship
FROM snapshots.orders_snapshot
GROUP BY order_id
HAVING min(CASE WHEN status = 'shipped' THEN dbt_valid_from END) IS NOT NULL;
```

## Using Snapshots in Downstream Models

Reference snapshots with `ref()` like any other model:

```sql
-- models/marts/fct_order_status_history.sql

SELECT
    order_id,
    customer_id,
    status,
    amount,
    dbt_valid_from  AS status_started_at,
    dbt_valid_to    AS status_ended_at,
    dbt_valid_to IS NULL AS is_current
FROM {{ ref('orders_snapshot') }}
ORDER BY order_id, dbt_valid_from
```

## Snapshot for Customer Data (Address Changes)

A real SCD2 use case — tracking customer address changes:

```sql
-- snapshots/customers_snapshot.sql

{% snapshot customers_snapshot %}

{{
    config(
        target_schema='snapshots',
        unique_key='customer_id',
        strategy='timestamp',
        updated_at='updated_at'
    )
}}

SELECT
    customer_id,
    email,
    first_name,
    last_name,
    shipping_address,
    city,
    country,
    updated_at
FROM {{ ref('stg_customers') }}

{% endsnapshot %}
```

Now you can answer: "What address did customer 42 have when they placed order #789?"

```sql
SELECT s.shipping_address
FROM {{ ref('fct_orders') }} o
JOIN {{ ref('customers_snapshot') }} s
    ON o.customer_id = s.customer_id
    AND o.order_date BETWEEN s.dbt_valid_from AND coalesce(s.dbt_valid_to, current_timestamp)
WHERE o.order_id = 789
```

## Practical Example for This Project

The current project uses seeds (static CSVs), so snapshots would be taken once and never change. To demonstrate snapshots properly:

```bash
# 1. Run snapshot (captures current state)
dbt snapshot --select orders_snapshot

# 2. Simulate a data update (change an order's status in the seed/source)
# In production: source DB updates would be detected automatically

# 3. Run snapshot again (detects changes, adds new rows)
dbt snapshot --select orders_snapshot

# 4. Query history
duckdb data/dev.duckdb "SELECT * FROM snapshots.orders_snapshot ORDER BY order_id, dbt_valid_from"
```

## Senior Tips

- Use the timestamp strategy whenever possible — it's faster and more reliable than `check_cols`.
- Run snapshots on a schedule (hourly/daily) in your orchestrator. The more frequently you snapshot, the finer your historical granularity.
- Snapshots append rows — they never delete. Your snapshot table grows with every run. Plan for storage.
- Add a `dbt_snapshot_at` column via post-hook to track when the snapshot run occurred (different from `updated_at`).
- Don't snapshot everything — only tables where history matters. Every snapshot has storage and runtime cost.
- Test snapshots: write singular tests that verify `dbt_valid_to IS NULL` rows count equals the distinct `unique_key` count (every entity has exactly one current row).
- In production, snapshots are typically the first thing to run in your pipeline: `dbt snapshot && dbt run && dbt test`.
