# 08 — Macros & Jinja

## What is Jinja?

dbt model files are not plain SQL — they're Jinja templates that dbt compiles into SQL before running. Jinja allows you to write dynamic SQL with variables, conditionals, loops, and reusable functions (macros).

Jinja syntax in dbt:
- `{{ }}` — expressions (output a value)
- `{% %}` — statements (control flow, macro calls)
- `{# #}` — comments (not included in compiled SQL)

## Built-in dbt Jinja Variables

```sql
-- Current target name (dev, prod, etc.)
{{ target.name }}       -- "dev"
{{ target.schema }}     -- "main"
{{ target.database }}   -- "my_project"

-- Current model name
{{ this }}              -- relation object for the current model
{{ this.name }}         -- "fct_orders"
{{ this.schema }}       -- "marts"

-- Project name
{{ project_name }}      -- "my_project"

-- Environment variable
{{ env_var('MY_VAR') }}              -- errors if not set
{{ env_var('MY_VAR', 'default') }}   -- returns 'default' if not set
```

## Conditional Logic

Adapt SQL based on the target environment:

```sql
SELECT
    order_id,
    customer_id,
    order_amount,

    -- Only include PII in dev for debugging
    {% if target.name == 'dev' %}
    email,
    full_name,
    {% endif %}

    order_date
FROM {{ ref('stg_orders') }}

-- Limit rows in dev to avoid loading full dataset
{% if target.name != 'prod' %}
LIMIT 1000
{% endif %}
```

```sql
-- Dynamic schema based on environment
SELECT *
FROM {{ target.schema }}.some_external_table
```

## Writing Macros

Macros are reusable functions defined in `macros/*.sql` files. They work like SQL stored procedures but are compiled at build time.

### Simple Macro

```sql
-- macros/cents_to_dollars.sql
{% macro cents_to_dollars(column_name) %}
    round({{ column_name }} / 100.0, 2)
{% endmacro %}
```

Use it in a model:
```sql
SELECT
    order_id,
    {{ cents_to_dollars('amount_cents') }} AS amount_dollars
FROM {{ ref('stg_orders') }}
```

### Macro with Default Arguments

```sql
-- macros/safe_divide.sql
{% macro safe_divide(numerator, denominator, default=0) %}
    CASE
        WHEN {{ denominator }} = 0 OR {{ denominator }} IS NULL
        THEN {{ default }}
        ELSE {{ numerator }} / {{ denominator }}
    END
{% endmacro %}
```

```sql
SELECT
    {{ safe_divide('completed_orders', 'total_orders') }} AS completion_rate,
    {{ safe_divide('amount_paid', 'order_amount', 'NULL') }} AS payment_ratio
FROM {{ ref('dim_customers') }}
```

### Macro Generating a Full SELECT

```sql
-- macros/unpivot_status_counts.sql
-- Generates CASE WHEN counts for a list of statuses
{% macro status_counts(column_name, statuses) %}
    {% for status in statuses %}
    count(CASE WHEN {{ column_name }} = '{{ status }}' THEN 1 END) AS {{ status }}_count
    {%- if not loop.last %},{% endif %}
    {% endfor %}
{% endmacro %}
```

```sql
-- Usage in a model
SELECT
    customer_id,
    {{ status_counts('status', ['completed', 'placed', 'shipped', 'returned']) }}
FROM {{ ref('stg_orders') }}
GROUP BY customer_id
```

Compiles to:
```sql
SELECT
    customer_id,
    count(CASE WHEN status = 'completed' THEN 1 END) AS completed_count,
    count(CASE WHEN status = 'placed'    THEN 1 END) AS placed_count,
    count(CASE WHEN status = 'shipped'   THEN 1 END) AS shipped_count,
    count(CASE WHEN status = 'returned'  THEN 1 END) AS returned_count
FROM staging.stg_orders
GROUP BY customer_id
```

### Macro that Calls Another Macro

```sql
-- macros/get_column_values.sql
{% macro get_payment_methods() %}
    {% set query %}
        SELECT DISTINCT payment_method FROM {{ ref('stg_payments') }} ORDER BY 1
    {% endset %}
    {% set results = run_query(query) %}
    {% if execute %}
        {% set values = results.columns[0].values() %}
        {{ return(values) }}
    {% endif %}
{% endmacro %}
```

```sql
-- models/marts/payments_pivot.sql
-- Dynamically pivot payment methods (adds new methods automatically)
SELECT
    order_id,
    {% for method in get_payment_methods() %}
    sum(CASE WHEN payment_method = '{{ method }}' THEN amount END) AS {{ method }}_amount
    {%- if not loop.last %},{% endif %}
    {% endfor %}
FROM {{ ref('stg_payments') }}
GROUP BY order_id
```

## The `execute` Flag

The `execute` variable is `True` when dbt is actually running queries, `False` during parsing. Always guard `run_query()` calls with `{% if execute %}`:

```sql
{% macro get_values(table, column) %}
    {% set query = "SELECT DISTINCT " ~ column ~ " FROM " ~ table %}
    {% set results = run_query(query) %}
    {% if execute %}
        {{ return(results.columns[0].values()) }}
    {% else %}
        {{ return([]) }}
    {% endif %}
{% endmacro %}
```

## Jinja Loops

```sql
-- Generate UNION ALL from a list
{% set payment_methods = ['credit_card', 'paypal', 'bank_transfer'] %}

{% for method in payment_methods %}
SELECT
    '{{ method }}'  AS payment_method,
    count(*)        AS payment_count
FROM {{ ref('stg_payments') }}
WHERE payment_method = '{{ method }}'
{% if not loop.last %} UNION ALL {% endif %}
{% endfor %}
```

## Calling Macros from Other Macros (Jinja Namespace Patterns)

```sql
-- macros/generate_schema_name.sql
-- Override dbt's default schema generation logic.
-- By default dbt prepends the target schema: "main_staging" instead of "staging"
-- This macro makes schemas use their configured name directly.

{% macro generate_schema_name(custom_schema_name, node) -%}
    {%- set default_schema = target.schema -%}
    {%- if custom_schema_name is none -%}
        {{ default_schema }}
    {%- else -%}
        {{ custom_schema_name | trim }}
    {%- endif -%}
{%- endmacro %}
```

This is a commonly overridden macro in production projects to control schema naming.

## Debugging Macros

```bash
# Compile without running — see rendered SQL
dbt compile --select fct_orders
cat target/compiled/my_project/models/marts/fct_orders.sql

# Run a macro interactively
dbt run-operation my_macro_name --args '{"param": "value"}'
```

Add debug output inside macros:
```sql
{% macro my_macro(value) %}
    {{ log("my_macro called with: " ~ value, info=True) }}
    -- ... macro logic
{% endmacro %}
```

## Common Utility Macros to Write

```sql
-- macros/current_timestamp.sql
-- Portable current timestamp across adapters
{% macro current_timestamp() %}
    {% if target.type == 'duckdb' %}
        current_timestamp
    {% elif target.type == 'bigquery' %}
        CURRENT_TIMESTAMP()
    {% elif target.type == 'snowflake' %}
        CURRENT_TIMESTAMP()
    {% else %}
        NOW()
    {% endif %}
{% endmacro %}
```

```sql
-- macros/datediff.sql
{% macro datediff(first_date, second_date, datepart='day') %}
    {% if target.type == 'duckdb' %}
        datediff('{{ datepart }}', {{ first_date }}, {{ second_date }})
    {% elif target.type == 'bigquery' %}
        DATE_DIFF({{ second_date }}, {{ first_date }}, {{ datepart }})
    {% endif %}
{% endmacro %}
```

Note: `dbt-utils` already ships these as `{{ dbt.datediff() }}` — see [13_packages.md](13_packages.md).

## Senior Tips

- Don't put business logic in macros. Macros are for SQL patterns you repeat, not for domain rules.
- Use `dbt compile` constantly while writing macros — you need to see the compiled SQL to catch logic errors.
- Prefer `dbt-utils` package macros over writing your own for common patterns (date math, surrogate keys, pivoting). Don't reinvent the wheel.
- Always add `{% if execute %}` guard around `run_query()` calls — parsing crashes without it.
- Keep macros short. If a macro exceeds ~30 lines, it's probably doing too much and should be split.
