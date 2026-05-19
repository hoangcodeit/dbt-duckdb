with source as (
    select * from {{ ref('raw_customers') }}
)

select
    id                                  as customer_id,
    first_name,
    last_name,
    first_name || ' ' || last_name      as full_name,
    lower(email)                        as email,
    cast(created_at as date)            as created_at
from source
