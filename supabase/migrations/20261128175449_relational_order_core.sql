create table if not exists public.cv_customers (
  id text primary key,
  name text not null,
  phone text not null default '',
  ice text,
  rc text
);

create table if not exists public.cv_orders (
  id text primary key,
  number text not null,
  customer_id text references public.cv_customers(id) on delete set null,
  customer_name text not null default '',
  status text not null check (status in ('draft','delivered','cancelled')),
  total_ttc numeric(14,2) not null check (total_ttc >= 0),
  created_at timestamptz,
  updated_at timestamptz
);

create index if not exists cv_orders_customer_id_idx on public.cv_orders(customer_id);
create index if not exists cv_orders_status_created_idx on public.cv_orders(status, created_at desc);
create index if not exists cv_orders_number_idx on public.cv_orders(number);

create table if not exists public.cv_order_lines (
  id text primary key,
  order_id text not null references public.cv_orders(id) on delete cascade,
  line_type text not null check (line_type in ('glass','service','accessory')),
  position integer not null check (position > 0),
  label text not null default '',
  width_mm numeric(12,2),
  height_mm numeric(12,2),
  quantity numeric(14,3),
  pieces numeric(14,3),
  unit text,
  price_per_m2 numeric(14,4),
  unit_price numeric(14,4),
  group_id text,
  source_data jsonb not null default '{}'::jsonb,
  unique(order_id, line_type, position)
);
create index if not exists cv_order_lines_order_idx on public.cv_order_lines(order_id);

create table if not exists public.cv_order_accessories (
  id text primary key,
  order_id text not null references public.cv_orders(id) on delete cascade,
  accessory_id text not null,
  label text not null,
  quantity numeric(14,3) not null check (quantity >= 0),
  position integer not null check (position > 0),
  unique(order_id, position)
);
create index if not exists cv_order_accessories_order_idx on public.cv_order_accessories(order_id);
create index if not exists cv_order_accessories_accessory_idx on public.cv_order_accessories(accessory_id);

create table if not exists public.cv_order_payments (
  id text primary key,
  order_id text not null references public.cv_orders(id) on delete cascade,
  method text not null check (method in ('Espèces','Virement','Chèque','Effet','Remise')),
  amount numeric(14,2) not null check (amount >= 0),
  status text not null check (status in ('pending','confirmed','cancelled')),
  payment_date date,
  due_date date,
  reference text
);
create index if not exists cv_order_payments_order_idx on public.cv_order_payments(order_id);
create index if not exists cv_order_payments_method_status_idx on public.cv_order_payments(method,status);

create table if not exists public.cv_order_refunds (
  id text primary key,
  order_id text not null references public.cv_orders(id) on delete cascade,
  method text not null check (method in ('Espèces','Virement','Chèque','Effet','Remise')),
  amount numeric(14,2) not null check (amount >= 0),
  status text not null check (status in ('pending','confirmed')),
  refund_date date
);
create index if not exists cv_order_refunds_order_idx on public.cv_order_refunds(order_id);

create table if not exists public.cv_order_avoirs (
  id text primary key,
  order_id text not null references public.cv_orders(id) on delete cascade,
  amount numeric(14,2) not null check (amount >= 0),
  avoir_date date not null,
  status text not null check (status in ('pending','settled'))
);
create index if not exists cv_order_avoirs_order_idx on public.cv_order_avoirs(order_id);

do $$
declare
  t text;
begin
  foreach t in array array[
    'cv_customers','cv_orders','cv_order_lines','cv_order_accessories',
    'cv_order_payments','cv_order_refunds','cv_order_avoirs'
  ] loop
    execute format('alter table public.%I enable row level security', t);
    execute format(
      'create policy %I on public.%I for all to authenticated using (((select auth.jwt())->''app_metadata''->>''role'') = ''admin'' and ((select auth.jwt())->''app_metadata''->>''application'') = ''cairo-verre'') with check (((select auth.jwt())->''app_metadata''->>''role'') = ''admin'' and ((select auth.jwt())->''app_metadata''->>''application'') = ''cairo-verre'')',
      t || '_admin_all', t
    );
    execute format('grant select, insert, update, delete on public.%I to authenticated', t);
  end loop;
end $$;

insert into public.cv_customers (id,name,phone,ice,rc)
select c->>'id', c->>'name', coalesce(c->>'phone',''), nullif(c->>'ice',''), nullif(c->>'rc','')
from public.workshop_state s
cross join lateral jsonb_array_elements(s.payload->'customers') c
where s.id=1
on conflict (id) do update set
  name=excluded.name, phone=excluded.phone, ice=excluded.ice, rc=excluded.rc;

insert into public.cv_orders (id,number,customer_id,customer_name,status,total_ttc,created_at,updated_at)
select
  o->>'id',
  o->>'number',
  (
    select case when count(*)=1 then min(c.id) else null end
    from public.cv_customers c
    where lower(btrim(c.name))=lower(btrim(coalesce(o->>'customer','')))
  ),
  coalesce(o->>'customer',''),
  o->>'status',
  (o->>'totalTTC')::numeric,
  nullif(o->>'createdAt','')::timestamptz,
  nullif(o->>'updatedAt','')::timestamptz
from public.workshop_state s
cross join lateral jsonb_array_elements(s.payload->'orders') o
where s.id=1
on conflict (id) do update set
  number=excluded.number,
  customer_id=excluded.customer_id,
  customer_name=excluded.customer_name,
  status=excluded.status,
  total_ttc=excluded.total_ttc,
  created_at=excluded.created_at,
  updated_at=excluded.updated_at;

insert into public.cv_order_lines
(id,order_id,line_type,position,label,width_mm,height_mm,quantity,pieces,unit,price_per_m2,unit_price,group_id,source_data)
select
  o->>'id' || ':' || src.line_type || ':' || item.ordinality::text,
  o->>'id',
  src.line_type,
  item.ordinality::integer,
  coalesce(item.value->>'label',item.value->>'name',''),
  nullif(item.value->>'widthMm','')::numeric,
  nullif(item.value->>'heightMm','')::numeric,
  nullif(item.value->>'quantity','')::numeric,
  nullif(item.value->>'pieces','')::numeric,
  item.value->>'unit',
  nullif(item.value->>'pricePerM2','')::numeric,
  nullif(item.value->>'unitPrice','')::numeric,
  item.value->>'groupId',
  item.value
from public.workshop_state s
cross join lateral jsonb_array_elements(s.payload->'orders') o
cross join lateral (values
  ('glass',o->'lines'->'glass'),
  ('service',o->'lines'->'services'),
  ('accessory',o->'lines'->'accessories')
) src(line_type, line_items)
cross join lateral jsonb_array_elements(coalesce(src.line_items,'[]'::jsonb)) with ordinality as item(value,ordinality)
where s.id=1
on conflict (id) do update set
  label=excluded.label,
  width_mm=excluded.width_mm,
  height_mm=excluded.height_mm,
  quantity=excluded.quantity,
  pieces=excluded.pieces,
  unit=excluded.unit,
  price_per_m2=excluded.price_per_m2,
  unit_price=excluded.unit_price,
  group_id=excluded.group_id,
  source_data=excluded.source_data;

insert into public.cv_order_accessories (id,order_id,accessory_id,label,quantity,position)
select
  o->>'id' || ':stock-accessory:' || item.ordinality::text,
  o->>'id',
  coalesce(item.value->>'accessoryId',''),
  coalesce(item.value->>'label',''),
  coalesce(nullif(item.value->>'quantity','')::numeric,0),
  item.ordinality::integer
from public.workshop_state s
cross join lateral jsonb_array_elements(s.payload->'orders') o
cross join lateral jsonb_array_elements(coalesce(o->'accessories','[]'::jsonb)) with ordinality as item(value,ordinality)
where s.id=1
on conflict (id) do update set
  accessory_id=excluded.accessory_id,
  label=excluded.label,
  quantity=excluded.quantity,
  position=excluded.position;

insert into public.cv_order_payments (id,order_id,method,amount,status,payment_date,due_date,reference)
select
  p->>'id', o->>'id', p->>'method', (p->>'amount')::numeric,
  coalesce(p->>'status','confirmed'),
  nullif(p->>'date','')::date,
  nullif(p->>'dueDate','')::date,
  p->>'reference'
from public.workshop_state s
cross join lateral jsonb_array_elements(s.payload->'orders') o
cross join lateral jsonb_array_elements(coalesce(o->'payments','[]'::jsonb)) p
where s.id=1
on conflict (id) do update set
  method=excluded.method, amount=excluded.amount, status=excluded.status,
  payment_date=excluded.payment_date, due_date=excluded.due_date, reference=excluded.reference;

insert into public.cv_order_refunds (id,order_id,method,amount,status,refund_date)
select
  r->>'id', o->>'id', r->>'method', (r->>'amount')::numeric,
  coalesce(r->>'status','pending'), nullif(r->>'date','')::date
from public.workshop_state s
cross join lateral jsonb_array_elements(s.payload->'orders') o
cross join lateral jsonb_array_elements(coalesce(o->'refunds','[]'::jsonb)) r
where s.id=1
on conflict (id) do update set
  method=excluded.method, amount=excluded.amount, status=excluded.status, refund_date=excluded.refund_date;

insert into public.cv_order_avoirs (id,order_id,amount,avoir_date,status)
select
  a->>'id', o->>'id', (a->>'amount')::numeric, (a->>'date')::date,
  coalesce(a->>'status','pending')
from public.workshop_state s
cross join lateral jsonb_array_elements(s.payload->'orders') o
cross join lateral jsonb_array_elements(coalesce(o->'avoirs','[]'::jsonb)) a
where s.id=1
on conflict (id) do update set
  amount=excluded.amount, avoir_date=excluded.avoir_date, status=excluded.status;
