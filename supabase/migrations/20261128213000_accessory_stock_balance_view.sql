create or replace view public.cv_accessory_stock_balances
with (security_invoker = true)
as
with movements as (
  select
    m.accessory_id,
    m.label_snapshot as label,
    m.quantity as purchased,
    0::numeric as consumed
  from public.cv_accessory_stock_movements m
  where m.movement_type = 'purchase'

  union all

  select
    a.accessory_id,
    a.label,
    0::numeric as purchased,
    a.quantity as consumed
  from public.cv_order_accessories a
  join public.cv_orders o on o.id = a.order_id
  where o.status = 'delivered'
)
select
  accessory_id,
  coalesce(max(nullif(label, '')), accessory_id) as label,
  sum(purchased) as purchased,
  sum(consumed) as consumed,
  sum(purchased) - sum(consumed) as available
from movements
group by accessory_id;

comment on view public.cv_accessory_stock_balances is
'Derived accessory-only stock balance. Purchases increase stock; delivered orders consume stock. Glass purchases are intentionally excluded.';

grant select on public.cv_accessory_stock_balances to authenticated;
