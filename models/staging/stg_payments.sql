with source as (
    select * from {{ ref('raw_payments') }}
)

select
    id                              as payment_id,
    order_id,
    lower(payment_method)           as payment_method,
    cast(amount as decimal(10,2))   as amount,
    lower(status)                   as payment_status
from source
