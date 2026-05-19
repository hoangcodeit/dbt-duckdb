with orders as (
    select * from {{ ref('stg_orders') }}
),

payments as (
    select * from {{ ref('stg_payments') }}
),

payment_summary as (
    select
        order_id,
        sum(case when payment_status = 'success' then amount else 0 end)    as amount_paid,
        count(*)                                                             as payment_attempts,
        max(payment_method)                                                  as payment_method,
        max(payment_status)                                                  as payment_status
    from payments
    group by order_id
)

select
    o.order_id,
    o.customer_id,
    o.order_date,
    o.status                                as order_status,
    o.amount                                as order_amount,
    coalesce(p.amount_paid, 0)              as amount_paid,
    coalesce(p.payment_attempts, 0)         as payment_attempts,
    p.payment_method,
    p.payment_status,
    case when p.payment_status = 'success' then true else false end as is_paid
from orders o
left join payment_summary p using (order_id)
