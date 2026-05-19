# 12 — Hooks & Operations

## What Are Hooks?

Hooks are SQL statements that dbt runs before or after specific events. They let you execute arbitrary SQL at predictable points in the dbt lifecycle without creating a model.

| Hook | When it runs |
|------|-------------|
| `pre-hook` | Before each model runs |
| `post-hook` | After each model runs |
| `on-run-start` | Once at the start of `dbt run` |
| `on-run-end` | Once at the end of `dbt run` |

## on-run-start / on-run-end

Runs once per `dbt run` invocation. Useful for session setup and audit logging.

```yaml
# dbt_project.yml

on-run-start:
  - "SET timezone = 'UTC'"                    # session setting (Snowflake/Postgres)
  - "CREATE SCHEMA IF NOT EXISTS audit"       # ensure audit schema exists
  - >
    INSERT INTO audit.run_log (run_id, started_at, run_by)
    VALUES (
        '{{ invocation_id }}',
        current_timestamp,
        '{{ env_var("DBT_CLOUD_RUN_REASON", "local") }}'
    )

on-run-end:
  - >
    INSERT INTO audit.run_log (run_id, finished_at, status)
    VALUES (
        '{{ invocation_id }}',
        current_timestamp,
        '{{ "success" if flags.WHICH == "run" else "other" }}'
    )
```

## pre-hook and post-hook

### Model-level (in schema.yml or config block)

```sql
-- models/marts/fct_orders.sql

{{
    config(
        materialized='table',
        pre_hook=[
            "DROP TABLE IF EXISTS marts.fct_orders_backup",
            "CREATE TABLE IF NOT EXISTS marts.fct_orders_backup AS SELECT * FROM marts.fct_orders"
        ],
        post_hook=[
            "GRANT SELECT ON {{ this }} TO ROLE reporter",
            "ANALYZE {{ this }}"
        ]
    )
}}

SELECT ...
```

### Project-level (applies to all models in a folder)

```yaml
# dbt_project.yml

models:
  my_project:
    marts:
      +post_hook:
        - "GRANT SELECT ON {{ this }} TO ROLE bi_reader"
    staging:
      +post_hook:
        - "COMMENT ON TABLE {{ this }} IS 'Updated: {{ run_started_at }}'"
```

## Common Hook Use Cases

### 1. Grant permissions after model build

```yaml
# Grant SELECT to the BI tool role after every mart builds
models:
  my_project:
    marts:
      +post_hook: "GRANT SELECT ON {{ this }} TO ROLE looker_service"
```

### 2. Backup before rebuild

```sql
{{
    config(
        pre_hook="CREATE TABLE IF NOT EXISTS {{ this }}_backup AS SELECT * FROM {{ this }}"
    )
}}
```

### 3. Create indexes after table build (Postgres/Redshift)

```sql
{{
    config(
        post_hook=[
            "CREATE INDEX IF NOT EXISTS {{ this.name }}_customer_idx ON {{ this }} (customer_id)",
            "CREATE INDEX IF NOT EXISTS {{ this.name }}_date_idx ON {{ this }} (order_date)"
        ]
    )
}}
```

### 4. Audit logging

```yaml
on-run-start:
  - >
    INSERT INTO audit.pipeline_runs (invocation_id, started_at, git_sha)
    VALUES (
        '{{ invocation_id }}',
        current_timestamp,
        '{{ env_var("GIT_SHA", "unknown") }}'
    )
```

### 5. Call a stored procedure after build

```sql
{{
    config(
        post_hook="CALL refresh_materialized_view('mv_customer_summary')"
    )
}}
```

## Operations

Operations are one-off SQL scripts you run with `dbt run-operation`. They're like macros called from the command line, not materialized as models.

### Creating an Operation

```sql
-- macros/create_audit_table.sql

{% macro create_audit_table() %}
    CREATE TABLE IF NOT EXISTS audit.dbt_runs (
        invocation_id   VARCHAR NOT NULL,
        model_name      VARCHAR NOT NULL,
        started_at      TIMESTAMP NOT NULL,
        completed_at    TIMESTAMP,
        status          VARCHAR,
        rows_affected   BIGINT
    );
    {{ log("audit.dbt_runs table created", info=True) }}
{% endmacro %}
```

Run it:
```bash
dbt run-operation create_audit_table
```

### Useful One-Off Operations

```sql
-- macros/drop_old_relations.sql
-- Drop staging tables/views from a previous dbt version

{% macro drop_old_relations(schema, prefix) %}
    {% set query %}
        SELECT table_name
        FROM information_schema.tables
        WHERE table_schema = '{{ schema }}'
          AND table_name LIKE '{{ prefix }}%'
    {% endset %}
    {% set results = run_query(query) %}
    {% if execute %}
        {% for row in results %}
            {% set drop_sql = "DROP TABLE IF EXISTS " ~ schema ~ "." ~ row[0] %}
            {{ log("Dropping: " ~ row[0], info=True) }}
            {% do run_query(drop_sql) %}
        {% endfor %}
    {% endif %}
{% endmacro %}
```

```bash
dbt run-operation drop_old_relations --args '{"schema": "staging_old", "prefix": "stg_"}'
```

```sql
-- macros/clone_schema.sql
-- Clone prod schema to dev for local testing (Snowflake-specific)

{% macro clone_schema(source_schema, target_schema) %}
    CREATE OR REPLACE SCHEMA {{ target_schema }} CLONE {{ source_schema }};
    {{ log("Cloned " ~ source_schema ~ " to " ~ target_schema, info=True) }}
{% endmacro %}
```

```sql
-- macros/generate_dbt_schema_ddl.sql
-- Generate CREATE SCHEMA statements for all dbt schemas

{% macro generate_dbt_schema_ddl() %}
    {% set schemas = ['staging', 'marts', 'snapshots', 'audit'] %}
    {% for schema in schemas %}
        CREATE SCHEMA IF NOT EXISTS {{ schema }};
    {% endfor %}
{% endmacro %}
```

### Running Operations in Sequence

```bash
# Set up fresh environment
dbt run-operation generate_dbt_schema_ddl
dbt seed
dbt snapshot
dbt run
dbt test
```

## Hooks vs Operations: When to Use Each

| Situation | Use |
|-----------|-----|
| Grant permissions after every table build | `post-hook` in dbt_project.yml |
| Backup a critical table before rebuild | `pre-hook` in model config |
| Log the start of a pipeline run | `on-run-start` in dbt_project.yml |
| One-time schema setup | `run-operation` |
| Drop deprecated tables during migration | `run-operation` |
| Refresh a materialized view | `post-hook` |
| Seed a test database | `run-operation` |

## Senior Tips

- Hooks run inside the same transaction as the model (for adapters that support transactions). If a hook fails, the model fails too — keep hooks simple.
- Use `{{ invocation_id }}` in audit logs to correlate runs. It's unique per `dbt run` execution.
- Avoid complex logic in hooks — that logic belongs in models or macros. Hooks should be 1-2 SQL statements.
- `run-operation` is perfect for DBA-style tasks: schema setup, index creation, permission grants. Put them in a `setup/` or `admin/` macro directory.
- Test hooks in `dev` before applying to `prod`. A bad `pre-hook` that drops a backup table in production is a disaster.
