# 06 — Documentation

## Why Document in dbt?

dbt documentation is auto-generated from your `schema.yml` files and the model SQL itself. The result is a browsable data catalog with:
- Model descriptions
- Column-level descriptions
- A lineage graph (DAG visualization)
- Test coverage per column

Good documentation means analysts can self-serve — they don't need to ask an engineer "what does this column mean?"

## Generating and Serving Docs

```bash
# Generate documentation artifacts (creates target/catalog.json)
dbt docs generate

# Open the docs site in your browser (http://localhost:8080)
dbt docs serve

# Custom host/port
dbt docs serve --host 0.0.0.0 --port 9090
```

The docs site shows:
- All models, seeds, sources, snapshots
- Column descriptions and test coverage
- The interactive lineage graph (click any node to navigate)

## Adding Descriptions

### Model-level description

```yaml
# models/marts/schema.yml
version: 2

models:
  - name: fct_orders
    description: >
      One row per order. Grain: order_id.
      Joins stg_orders with aggregated payment data from stg_payments.
      Use this as the primary source for order-level revenue analysis.
      Excludes test orders (customer_id = -1).
```

### Column-level description

```yaml
    columns:
      - name: order_id
        description: "Primary key. Unique identifier for each order."

      - name: is_paid
        description: >
          True when at least one payment with status='success' exists for this order.
          False for orders with only pending or failed payment attempts.

      - name: amount_paid
        description: "Sum of all successful payment amounts for this order. 0 if unpaid."
```

### Using doc blocks (for long descriptions)

For longer, reusable descriptions, use doc blocks in `.md` files:

Create `models/docs.md`:
```markdown
{% docs order_status %}
Current status of the order in the fulfillment pipeline.

Possible values:
- `placed` — order received, not yet processed
- `shipped` — order dispatched to carrier
- `completed` — order delivered and accepted
- `returned` — customer returned the order

Source: maps directly from the orders system status field.
{% enddocs %}

{% docs customer_lifetime_value %}
Total monetary value of all orders placed by this customer across all time,
regardless of order status (includes returned orders).

For a revenue-adjusted LTV that excludes returns, use `completed_order_value` instead.
{% enddocs %}
```

Reference the doc block in `schema.yml`:
```yaml
- name: order_status
  description: "{{ doc('order_status') }}"

- name: lifetime_value
  description: "{{ doc('customer_lifetime_value') }}"
```

Doc blocks appear rendered in the docs site, not as raw markdown.

## Adding Project-Level Description

In `dbt_project.yml`:

```yaml
name: my_project
version: '1.0.0'
config-version: 2

# Shows as the project description in the docs site
description: >
  E-commerce analytics project. Transforms raw customer, order, and
  payment data into business-ready dimensions and facts for reporting.
```

## Documenting Seeds and Sources

```yaml
# seeds/schema.yml
version: 2

seeds:
  - name: raw_customers
    description: "Raw customer export from the CRM system. Refreshed daily."
    columns:
      - name: id
        description: "Customer identifier from the source CRM."
```

```yaml
# models/staging/sources.yml
version: 2

sources:
  - name: raw
    description: "Raw tables loaded by Fivetran from the production database."
    tables:
      - name: customers
        description: "Customer master data, refreshed every 6 hours."
        freshness:
          warn_after: {count: 12, period: hour}
          error_after: {count: 24, period: hour}
        loaded_at_field: _fivetran_synced
        columns:
          - name: id
            description: "Primary key from the source system."
```

## The Lineage Graph

The docs site's lineage graph shows the full DAG. You can:
- Click any node to see its description, columns, and tests
- Filter by model name, tag, or package
- See upstream/downstream dependencies

This is one of the most valuable features for new team members — they can trace data from source to dashboard without reading code.

## Tags for Filtering

Add tags to models for organized navigation in the docs:

```yaml
# schema.yml
models:
  - name: fct_orders
    config:
      tags: ['finance', 'daily', 'core']
```

Or in `dbt_project.yml` for bulk tagging:

```yaml
models:
  my_project:
    marts:
      +tags: ['marts']
    staging:
      +tags: ['staging']
```

Filter in docs site or CLI:
```bash
dbt run --select tag:daily
dbt docs generate --select tag:core
```

## Meta — Structured Metadata

Add structured metadata that appears in the docs and can be used by downstream tools:

```yaml
models:
  - name: fct_orders
    meta:
      owner: "analytics-team@company.com"
      sla: "99.9%"
      refresh_frequency: "daily at 6am UTC"
      downstream_dashboards:
        - "Revenue Dashboard (Looker)"
        - "Operations Report (Tableau)"
    columns:
      - name: order_amount
        meta:
          pii: false
          data_type: decimal
          business_owner: "Finance"
```

## Exposures (Documenting Downstream Consumers)

Tell dbt what uses your models — dashboards, ML models, reports:

```yaml
# models/exposures.yml
version: 2

exposures:
  - name: revenue_dashboard
    type: dashboard
    maturity: high
    url: https://looker.company.com/dashboards/42
    description: "Executive revenue dashboard. Updates daily."
    depends_on:
      - ref('fct_orders')
      - ref('dim_customers')
    owner:
      name: "Data Team"
      email: "data@company.com"

  - name: churn_prediction_model
    type: ml
    maturity: medium
    description: "ML model that predicts customer churn."
    depends_on:
      - ref('dim_customers')
    owner:
      name: "ML Team"
      email: "ml@company.com"
```

Exposures appear in the lineage graph as downstream leaf nodes, showing what breaks if you change a model.

## Senior Tips

- Write descriptions for every model and every column that isn't self-explanatory. "order_id" doesn't need a description; "is_paid" does.
- Use the `>` YAML block scalar for multi-line descriptions to keep them readable.
- The lineage graph is your most powerful onboarding tool. Keep it clean — every model should connect to the graph.
- Use `meta.owner` consistently — when something breaks at 2am, you need to know who owns the model.
- Use doc blocks (`.md` files) for business definitions that need to stay consistent across multiple models.
- `dbt docs generate` produces `target/catalog.json` — you can ingest this into data catalogs like DataHub, Atlan, or Metaphor.
