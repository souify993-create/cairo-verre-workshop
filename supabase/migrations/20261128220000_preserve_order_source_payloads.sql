alter table public.cv_customers
  add column if not exists source_data jsonb not null default '{}'::jsonb;
alter table public.cv_orders
  add column if not exists source_data jsonb not null default '{}'::jsonb;
alter table public.cv_order_accessories
  add column if not exists source_data jsonb not null default '{}'::jsonb;
alter table public.cv_order_payments
  add column if not exists source_data jsonb not null default '{}'::jsonb;
alter table public.cv_order_refunds
  add column if not exists source_data jsonb not null default '{}'::jsonb;
alter table public.cv_order_avoirs
  add column if not exists source_data jsonb not null default '{}'::jsonb;

update public.cv_customers c
set source_data = x.value
from public.workshop_state s
cross join lateral jsonb_array_elements(coalesce(s.payload->'customers','[]'::jsonb)) x(value)
where s.id=1 and x.value->>'id'=c.id and c.source_data='{}'::jsonb;

update public.cv_orders o
set source_data = x.value
from public.workshop_state s
cross join lateral jsonb_array_elements(coalesce(s.payload->'orders','[]'::jsonb)) x(value)
where s.id=1 and x.value->>'id'=o.id and o.source_data='{}'::jsonb;

update public.cv_order_accessories a
set source_data = x.value
from public.workshop_state s
cross join lateral jsonb_array_elements(coalesce(s.payload->'orders','[]'::jsonb)) o(value)
cross join lateral jsonb_array_elements(coalesce(o.value->'accessories','[]'::jsonb)) with ordinality as x(value,ordinality)
where s.id=1 and (o.value->>'id'||':stock-accessory:'||x.ordinality::text)=a.id
  and a.source_data='{}'::jsonb;

update public.cv_order_payments p
set source_data = x.value
from public.workshop_state s
cross join lateral jsonb_array_elements(coalesce(s.payload->'orders','[]'::jsonb)) o(value)
cross join lateral jsonb_array_elements(coalesce(o.value->'payments','[]'::jsonb)) x(value)
where s.id=1 and x.value->>'id'=p.id and p.source_data='{}'::jsonb;

update public.cv_order_refunds r
set source_data = x.value
from public.workshop_state s
cross join lateral jsonb_array_elements(coalesce(s.payload->'orders','[]'::jsonb)) o(value)
cross join lateral jsonb_array_elements(coalesce(o.value->'refunds','[]'::jsonb)) x(value)
where s.id=1 and x.value->>'id'=r.id and r.source_data='{}'::jsonb;

update public.cv_order_avoirs a
set source_data = x.value
from public.workshop_state s
cross join lateral jsonb_array_elements(coalesce(s.payload->'orders','[]'::jsonb)) o(value)
cross join lateral jsonb_array_elements(coalesce(o.value->'avoirs','[]'::jsonb)) x(value)
where s.id=1 and x.value->>'id'=a.id and a.source_data='{}'::jsonb;

comment on column public.cv_orders.source_data is 'Lossless legacy order snapshot retained during relational migration; not used for calculations.';
comment on column public.cv_order_payments.source_data is 'Lossless original payment fields retained for compatibility during migration.';
comment on column public.cv_order_accessories.source_data is 'Original accessory-use fields retained for compatibility during migration.';
