with customers as (
    select * from {{ ref('stg_customers') }}
),

orders as (
    select * from {{ ref('stg_orders') }}
),

order_summary as (
    select
        customer_id,
        count(*)                                                    as total_orders,
        sum(amount)                                                 as lifetime_value,
        min(order_date)                                             as first_order_date,
        max(order_date)                                             as most_recent_order_date,
        sum(case when status = 'completed' then 1 else 0 end)       as completed_orders,
        sum(case when status = 'returned'  then 1 else 0 end)       as returned_orders
    from orders
    group by customer_id
)

select
    c.customer_id,
    c.first_name,
    c.last_name,
    c.full_name,
    c.email,
    c.created_at,
    coalesce(o.total_orders, 0)         as total_orders,
    coalesce(o.lifetime_value, 0)       as lifetime_value,
    coalesce(o.completed_orders, 0)     as completed_orders,
    coalesce(o.returned_orders, 0)      as returned_orders,
    o.first_order_date,
    o.most_recent_order_date
from customers c
left join order_summary o using (customer_id)
