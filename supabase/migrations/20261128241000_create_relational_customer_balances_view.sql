create or replace view public.cv_customer_balances
with (security_invoker = true)
as
with order_amounts as (
  select
    o.customer_name as customer,
    sum(case when o.status='delivered' then greatest(coalesce(o.total_ttc,0),0) else 0 end) as total,
    sum(coalesce((
      select sum(greatest(coalesce(p.amount,0),0))
      from public.cv_order_payments p
      where p.order_id=o.id and p.status is distinct from 'cancelled'
    ),0))
    - sum(coalesce((
      select sum(greatest(coalesce(r.amount,0),0))
      from public.cv_order_refunds r
      where r.order_id=o.id and r.status='confirmed'
    ),0)) as paid,
    sum(case when o.status='delivered' then coalesce((
      select sum(greatest(coalesce(a.amount,0),0))
      from public.cv_order_avoirs a
      where a.order_id=o.id and a.status='pending'
    ),0) else 0 end) as pending_avoirs
  from public.cv_orders o
  where o.status<>'draft' and nullif(trim(o.customer_name),'') is not null
  group by o.customer_name
)
select
  customer,
  total,
  paid,
  greatest(0,total-paid) as remaining,
  greatest(coalesce(pending_avoirs,0),greatest(0,paid-total)) as credit
from order_amounts;
