-- Grouped customer invoices created at the Caisse.
-- This migration is branch-only until explicitly reviewed and deployed.
create sequence if not exists public.cv_customer_invoice_number_seq;

create table if not exists public.cv_customer_invoices (
  id text primary key,
  invoice_number text not null unique,
  customer_name text not null,
  invoice_date date not null,
  total_ttc numeric(14,2) not null check (total_ttc > 0),
  source_data jsonb not null default '{}'::jsonb,
  created_at timestamptz not null default now()
);

create table if not exists public.cv_customer_invoice_orders (
  invoice_id text not null references public.cv_customer_invoices(id) on delete cascade,
  order_id text not null references public.cv_orders(id) on delete restrict,
  amount_ttc numeric(14,2) not null check (amount_ttc > 0),
  position integer not null check (position > 0),
  primary key (invoice_id, order_id),
  unique (order_id),
  unique (invoice_id, position)
);
create index if not exists cv_customer_invoice_orders_order_idx
  on public.cv_customer_invoice_orders(order_id);

create table if not exists public.cv_customer_invoice_payments (
  id text primary key,
  invoice_id text not null references public.cv_customer_invoices(id) on delete cascade,
  method text not null check (method in ('Espèces','Virement','Chèque','Effet')),
  amount numeric(14,2) not null check (amount > 0),
  status text not null check (status in ('pending','confirmed','cancelled')),
  payment_date date not null,
  due_date date,
  reference text
);
create index if not exists cv_customer_invoice_payments_invoice_idx
  on public.cv_customer_invoice_payments(invoice_id);
create index if not exists cv_customer_invoice_payments_method_status_idx
  on public.cv_customer_invoice_payments(method,status);

create table if not exists public.cv_customer_invoice_payment_allocations (
  payment_id text not null references public.cv_customer_invoice_payments(id) on delete cascade,
  invoice_id text not null,
  order_id text not null,
  amount numeric(14,2) not null check (amount > 0),
  primary key (payment_id, order_id),
  foreign key (invoice_id, order_id)
    references public.cv_customer_invoice_orders(invoice_id, order_id) on delete cascade
);
create index if not exists cv_customer_invoice_payment_allocations_order_idx
  on public.cv_customer_invoice_payment_allocations(order_id);

do $$
declare t text;
begin
  foreach t in array array[
    'cv_customer_invoices',
    'cv_customer_invoice_orders',
    'cv_customer_invoice_payments',
    'cv_customer_invoice_payment_allocations'
  ] loop
    execute format('alter table public.%I enable row level security', t);
    execute format(
      'create policy %I on public.%I for all to authenticated using (((select auth.jwt())->''app_metadata''->>''role'') = ''admin'' and ((select auth.jwt())->''app_metadata''->>''application'') = ''cairo-verre'') with check (((select auth.jwt())->''app_metadata''->>''role'') = ''admin'' and ((select auth.jwt())->''app_metadata''->>''application'') = ''cairo-verre'')',
      t || '_admin_all', t
    );
    execute format('grant select, insert, update, delete on public.%I to authenticated', t);
  end loop;
end $$;

create or replace function public.cv_create_grouped_customer_invoice(
  p_invoice_id text,
  p_customer_name text,
  p_invoice_date date,
  p_order_ids text[],
  p_payments jsonb,
  p_source_data jsonb default '{}'::jsonb
)
returns table (
  invoice_id text,
  invoice_number text,
  total_ttc numeric,
  payment_count integer
)
language plpgsql
security definer
set search_path = ''
as $function$
declare
  v_total numeric(14,2);
  v_customer text;
  v_customer_id text;
  v_invoice_number text;
  v_payment jsonb;
  v_payment_id text;
  v_method text;
  v_amount numeric(14,2);
  v_remaining numeric(14,2);
  v_available numeric(14,2);
  v_alloc numeric(14,2);
  v_order record;
  v_alloc_order record;
  v_position integer := 0;
  v_count integer := 0;
begin
  if auth.uid() is null
     or coalesce(auth.jwt() -> 'app_metadata' ->> 'role', '') <> 'admin'
     or coalesce(auth.jwt() -> 'app_metadata' ->> 'application', '') <> 'cairo-verre' then
    raise exception 'Admin access required' using errcode = '42501';
  end if;

  if coalesce(trim(p_invoice_id),'') !~* '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$'
     or p_invoice_date is null
     or coalesce(array_length(p_order_ids,1),0) < 1
     or coalesce(jsonb_typeof(p_payments),'') <> 'array'
     or coalesce(jsonb_typeof(coalesce(p_source_data,'{}'::jsonb)),'') <> 'object'
     or coalesce(jsonb_typeof(p_source_data->'orders'),'') <> 'array'
     or case when jsonb_typeof(p_source_data->'orders')='array' then jsonb_array_length(p_source_data->'orders') <> cardinality(p_order_ids) else true end
     or case when jsonb_typeof(p_payments)='array' then jsonb_array_length(p_payments) not between 1 and 2 else true end then
    raise exception 'Informations de facture invalides' using errcode = '22023';
  end if;

  if cardinality(p_order_ids) <> (select count(distinct x) from unnest(p_order_ids) x) then
    raise exception 'Une commande a été sélectionnée plusieurs fois' using errcode = '22023';
  end if;

  -- Lock all selected orders in stable order to prevent two cashiers invoicing them concurrently.
  perform o.id
  from public.cv_orders o
  where o.id = any(p_order_ids)
  order by o.id
  for update;

  if (select count(*) from public.cv_orders o where o.id = any(p_order_ids)) <> cardinality(p_order_ids) then
    raise exception 'Une commande sélectionnée est introuvable' using errcode = 'P0002';
  end if;

  if exists (
    select 1 from public.cv_orders o
    where o.id = any(p_order_ids)
      and (o.status <> 'delivered' or lower(trim(o.customer_name)) <> lower(trim(p_customer_name)))
  ) then
    raise exception 'Toutes les commandes doivent être livrées et appartenir au même client' using errcode = '22023';
  end if;

  if exists (
    select 1
    from jsonb_array_elements(p_source_data->'orders') s
    left join public.cv_orders o on o.id=s->>'id'
    where o.id is null
      or not (o.id = any(p_order_ids))
      or s->>'number' is distinct from o.number
      or round(coalesce(nullif(s->>'totalTTC','')::numeric,-1),2) <> round(o.total_ttc,2)
      or coalesce(s->'lines','null'::jsonb) is distinct from coalesce(o.source_data->'lines','null'::jsonb)
  ) or (
    select count(distinct s->>'id') from jsonb_array_elements(p_source_data->'orders') s
  ) <> cardinality(p_order_ids) then
    raise exception 'Une commande a changé depuis son affichage. Rechargez la caisse avant de facturer.' using errcode = '40001';
  end if;

  if exists (
    select 1 from public.cv_customer_invoice_orders io
    where io.order_id = any(p_order_ids)
  ) then
    raise exception 'Une commande sélectionnée possède déjà une facture' using errcode = '23505';
  end if;

  if exists (
    select 1 from public.cv_order_payments p
    where p.order_id = any(p_order_ids) and p.status is distinct from 'cancelled'
  ) or exists (
    select 1 from public.cv_order_refunds r
    where r.order_id = any(p_order_ids)
  ) then
    raise exception 'Une commande sélectionnée contient déjà un règlement ou un remboursement' using errcode = '23505';
  end if;

  select round(sum(o.total_ttc),2), min(o.customer_name)
    into v_total, v_customer
  from public.cv_orders o
  where o.id = any(p_order_ids);

  if v_total <= 0 or v_customer is null then
    raise exception 'Le total de la facture doit être supérieur à zéro' using errcode = '22023';
  end if;

  if round((
    select coalesce(sum(round((p->>'amount')::numeric,2)),0)
    from jsonb_array_elements(p_payments) p
  ),2) <> v_total then
    raise exception 'Le total des moyens de paiement doit être exactement égal au total de la facture' using errcode = '22023';
  end if;

  if exists (
    select 1 from jsonb_array_elements(p_payments) p
    where coalesce(p->>'method','') not in ('Espèces','Virement','Chèque','Effet')
       or coalesce((p->>'amount')::numeric,0) <= 0
       or coalesce(p->>'date','') !~ '^\d{4}-\d{2}-\d{2}$'
       or (
         p->>'method' in ('Chèque','Effet')
         and (coalesce(trim(p->>'reference'),'') = '' or coalesce(p->>'dueDate','') !~ '^\d{4}-\d{2}-\d{2}$')
       )
  ) then
    raise exception 'Détails du règlement invalides' using errcode = '22023';
  end if;

  loop
    v_invoice_number := 'FV-' || to_char(p_invoice_date,'YYYY') || '-' ||
      lpad(nextval('public.cv_customer_invoice_number_seq')::text,5,'0');
    exit when not exists(select 1 from public.cv_customer_invoices i where i.invoice_number=v_invoice_number)
      and not exists(select 1 from public.cv_documents d where d.document_number=v_invoice_number);
  end loop;

  insert into public.cv_customer_invoices(
    id, invoice_number, customer_name, invoice_date, total_ttc, source_data
  ) values (
    p_invoice_id, v_invoice_number, v_customer, p_invoice_date, v_total,
    coalesce(p_source_data,'{}'::jsonb) || jsonb_build_object(
      'id',p_invoice_id,'invoiceNumber',v_invoice_number,'invoiceDate',p_invoice_date,
      'customerName',v_customer,'totalTTC',v_total,'orderIds',to_jsonb(p_order_ids)
    )
  );

  select case when count(*)=1 then min(c.id) else null end
    into v_customer_id
  from public.cv_customers c
  where lower(trim(c.name))=lower(trim(v_customer));

  insert into public.cv_documents(
    id,document_type,document_number,document_date,status,customer_id,
    customer_snapshot,total_ttc,source_kind,source_id,source_data,created_at,updated_at
  ) values (
    p_invoice_id::uuid,'facture',v_invoice_number,p_invoice_date,'issued',v_customer_id,
    coalesce(p_source_data->'customer',jsonb_build_object('name',v_customer)),
    v_total,'grouped_customer_invoice',p_invoice_id,
    coalesce(p_source_data,'{}'::jsonb) || jsonb_build_object(
      'invoiceNumber',v_invoice_number,'invoiceDate',p_invoice_date,
      'customerName',v_customer,'totalTTC',v_total
    ),now(),now()
  );

  insert into public.cv_document_lines(
    document_id,line_kind,label,quantity,width_mm,height_mm,unit,unit_price,line_total,position,source_data
  )
  select
    p_invoice_id::uuid,l.line_type,l.label,coalesce(l.quantity,l.pieces),
    l.width_mm,l.height_mm,l.unit,
    case when l.line_type='glass' then l.price_per_m2 else l.unit_price end,
    round(case
      when l.line_type='glass' then coalesce(l.width_mm,0)*coalesce(l.height_mm,0)/1000000
        * coalesce(l.quantity,l.pieces,0)*coalesce(l.price_per_m2,0)
      else coalesce(l.quantity,l.pieces,0)*coalesce(l.unit_price,0)
    end,2),
    row_number() over(order by io.position,
      case l.line_type when 'glass' then 1 when 'service' then 2 else 3 end,l.position)::integer,
    l.source_data
  from public.cv_customer_invoice_orders io
  join public.cv_order_lines l on l.order_id=io.order_id
  where io.invoice_id=p_invoice_id;

  for v_order in
    select o.id, o.total_ttc
    from public.cv_orders o
    where o.id = any(p_order_ids)
    order by array_position(p_order_ids,o.id)
  loop
    v_position := v_position + 1;
    insert into public.cv_customer_invoice_orders(invoice_id,order_id,amount_ttc,position)
    values(p_invoice_id,v_order.id,round(v_order.total_ttc,2),v_position);
  end loop;

  for v_payment in select value from jsonb_array_elements(p_payments)
  loop
    v_method := v_payment->>'method';
    v_amount := round((v_payment->>'amount')::numeric,2);
    v_payment_id := coalesce(nullif(v_payment->>'id',''), pg_catalog.gen_random_uuid()::text);
    insert into public.cv_customer_invoice_payments(
      id,invoice_id,method,amount,status,payment_date,due_date,reference
    ) values (
      v_payment_id,p_invoice_id,v_method,v_amount,
      case when v_method in ('Chèque','Effet') then 'pending' else 'confirmed' end,
      (v_payment->>'date')::date,
      nullif(v_payment->>'dueDate','')::date,
      nullif(v_payment->>'reference','')
    );

    v_remaining := v_amount;
    for v_alloc_order in
      select io.order_id, io.amount_ttc,
        coalesce((
          select sum(a.amount)
          from public.cv_customer_invoice_payment_allocations a
          where a.invoice_id=io.invoice_id and a.order_id=io.order_id
        ),0) as already_allocated
      from public.cv_customer_invoice_orders io
      where io.invoice_id=p_invoice_id
      order by io.position
    loop
      v_available := greatest(0,v_alloc_order.amount_ttc-v_alloc_order.already_allocated);
      v_alloc := least(v_remaining,v_available);
      if v_alloc > 0 then
        insert into public.cv_customer_invoice_payment_allocations(payment_id,invoice_id,order_id,amount)
        values(v_payment_id,p_invoice_id,v_alloc_order.order_id,v_alloc);
        v_remaining := round(v_remaining-v_alloc,2);
      end if;
      exit when v_remaining <= 0.001;
    end loop;
    if v_remaining > 0.001 then
      raise exception 'Impossible de répartir le paiement sur les commandes' using errcode = '22023';
    end if;
    v_count := v_count + 1;
  end loop;

  return query select p_invoice_id,v_invoice_number,v_total,v_count;
end;
$function$;

revoke all on function public.cv_create_grouped_customer_invoice(text,text,date,text[],jsonb,jsonb) from public, anon;
grant execute on function public.cv_create_grouped_customer_invoice(text,text,date,text[],jsonb,jsonb) to authenticated;

create or replace function public.cv_add_grouped_customer_invoice_payments(
  p_invoice_id text,
  p_payments jsonb
)
returns table (
  invoice_id text,
  invoice_number text,
  total_ttc numeric,
  remaining_ttc numeric
)
language plpgsql
security definer
set search_path = ''
as $function$
declare
  v_invoice_number text;
  v_total numeric(14,2);
  v_active_total numeric(14,2);
  v_active_count integer;
  v_due numeric(14,2);
  v_payment jsonb;
  v_payment_id text;
  v_method text;
  v_amount numeric(14,2);
  v_remaining_payment numeric(14,2);
  v_available numeric(14,2);
  v_alloc numeric(14,2);
  v_alloc_order record;
begin
  if auth.uid() is null
     or coalesce(auth.jwt() -> 'app_metadata' ->> 'role', '') <> 'admin'
     or coalesce(auth.jwt() -> 'app_metadata' ->> 'application', '') <> 'cairo-verre' then
    raise exception 'Admin access required' using errcode = '42501';
  end if;

  if coalesce(trim(p_invoice_id),'') = ''
     or coalesce(jsonb_typeof(p_payments),'') <> 'array'
     or case when jsonb_typeof(p_payments)='array' then jsonb_array_length(p_payments) not between 1 and 2 else true end then
    raise exception 'Informations de règlement invalides' using errcode = '22023';
  end if;

  select i.invoice_number,i.total_ttc
    into v_invoice_number,v_total
  from public.cv_customer_invoices i
  where i.id=p_invoice_id
  for update;

  if not found then
    raise exception 'Facture introuvable' using errcode = 'P0002';
  end if;

  select count(*),coalesce(sum(p.amount),0)
    into v_active_count,v_active_total
  from public.cv_customer_invoice_payments p
  where p.invoice_id=p_invoice_id and p.status is distinct from 'cancelled';

  if v_active_count + jsonb_array_length(p_payments) > 2 then
    raise exception 'Une facture ne peut pas avoir plus de deux moyens de paiement actifs' using errcode = '22023';
  end if;

  v_due := round(v_total-v_active_total,2);
  if v_due <= 0 then
    raise exception 'Cette facture est déjà réglée' using errcode = '22023';
  end if;

  if round((
    select coalesce(sum(round((p->>'amount')::numeric,2)),0)
    from jsonb_array_elements(p_payments) p
  ),2) <> v_due then
    raise exception 'Le total des nouveaux paiements doit égaler exactement le reste dû' using errcode = '22023';
  end if;

  if exists (
    select 1 from jsonb_array_elements(p_payments) p
    where coalesce(p->>'method','') not in ('Espèces','Virement','Chèque','Effet')
       or coalesce((p->>'amount')::numeric,0) <= 0
       or coalesce(p->>'date','') !~ '^\d{4}-\d{2}-\d{2}-- Keep one instrument row in the cash journal, while allocating its value across orders
-- for customer balances. This prevents a cheque/effect being counted more than once.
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
    + sum(coalesce((
      select sum(greatest(coalesce(a.amount,0),0))
      from public.cv_customer_invoice_payment_allocations a
      join public.cv_customer_invoice_payments ip on ip.id=a.payment_id
      where a.order_id=o.id and ip.status is distinct from 'cancelled'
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
select customer,total,paid,greatest(0,total-paid) as remaining,
  greatest(coalesce(pending_avoirs,0),greatest(0,paid-total)) as credit
from order_amounts;

create or replace view public.cv_cash_movements
with (security_invoker = true)
as
select
  p.id as id,o.id as source_id,o.number as reference,p.method,
  case when p.method='Remise' then 'Sortie' else 'Entrée' end as direction,
  greatest(coalesce(p.amount,0),0) as amount,
  case when p.method='Remise' then 'Remise' else 'Paiement' end as kind,
  o.customer_name as counterparty,coalesce(p.due_date,p.payment_date) as movement_date
from public.cv_order_payments p
join public.cv_orders o on o.id=p.order_id
where p.status is distinct from 'cancelled'
  and p.status is distinct from 'pending'
  and not (p.status is null and p.method in ('Chèque','Effet'))
  and greatest(coalesce(p.amount,0),0)>0

union all

select p.id,i.id,i.invoice_number,p.method,'Entrée',greatest(coalesce(p.amount,0),0),
  'Paiement',i.customer_name,coalesce(p.due_date,p.payment_date)
from public.cv_customer_invoice_payments p
join public.cv_customer_invoices i on i.id=p.invoice_id
where p.status is distinct from 'cancelled'
  and p.status is distinct from 'pending'
  and greatest(coalesce(p.amount,0),0)>0

union all

select r.id,o.id,o.number,r.method,'Sortie',greatest(coalesce(r.amount,0),0),
  'Remboursement',o.customer_name,r.refund_date
from public.cv_order_refunds r
join public.cv_orders o on o.id=r.order_id
where r.status='confirmed' and greatest(coalesce(r.amount,0),0)>0

union all

select 'initial:'||i.id,i.id,coalesce(i.invoice_number,''),i.payment_method,'Sortie',
  greatest(coalesce(i.paid_amount,0),0),'Achat fournisseur',i.supplier_name_snapshot,null::date
from public.cv_supplier_invoices i
where greatest(coalesce(i.paid_amount,0),0)>0
  and i.payment_method is distinct from 'Non réglé'

union all

select p.id,i.id,coalesce(p.reference,i.invoice_number,''),p.method,'Sortie',
  greatest(coalesce(p.amount,0),0),'Achat fournisseur',i.supplier_name_snapshot,
  coalesce(p.due_date,p.payment_date)
from public.cv_supplier_payments p
join public.cv_supplier_invoices i on i.id=p.supplier_invoice_id
where p.status is distinct from 'pending'
  and p.status is distinct from 'cancelled'
  and not (p.status is null and p.method in ('Chèque','Effet'))
  and greatest(coalesce(p.amount,0),0)>0

union all

select a.id,a.payroll_week_id,w.week_start::text,'Espèces','Sortie',
  greatest(coalesce(a.amount,0),0),'Avance salaire',e.name,a.payment_date
from public.cv_employee_advances a
join public.cv_payroll_weeks w on w.id=a.payroll_week_id
left join public.cv_employees e on e.id=w.employee_id

union all

select p.id,p.payroll_week_id,w.week_start::text,p.method,'Sortie',
  greatest(coalesce(p.amount,0),0),'Règlement salaire',e.name,p.payment_date
from public.cv_employee_salary_payments p
join public.cv_payroll_weeks w on w.id=p.payroll_week_id
left join public.cv_employees e on e.id=w.employee_id;

     or coalesce(trim(p_customer_name),'') = ''
     or p_invoice_date is null
     or coalesce(array_length(p_order_ids,1),0) < 1
     or jsonb_typeof(p_payments) <> 'array'
     or jsonb_typeof(coalesce(p_source_data,'{}'::jsonb)) <> 'object'
     or jsonb_array_length(p_payments) not between 1 and 2 then
    raise exception 'Informations de facture invalides' using errcode = '22023';
  end if;

  if cardinality(p_order_ids) <> (select count(distinct x) from unnest(p_order_ids) x) then
    raise exception 'Une commande a été sélectionnée plusieurs fois' using errcode = '22023';
  end if;

  -- Lock all selected orders in stable order to prevent two cashiers invoicing them concurrently.
  perform o.id
  from public.cv_orders o
  where o.id = any(p_order_ids)
  order by o.id
  for update;

  if (select count(*) from public.cv_orders o where o.id = any(p_order_ids)) <> cardinality(p_order_ids) then
    raise exception 'Une commande sélectionnée est introuvable' using errcode = 'P0002';
  end if;

  if exists (
    select 1 from public.cv_orders o
    where o.id = any(p_order_ids)
      and (o.status <> 'delivered' or lower(trim(o.customer_name)) <> lower(trim(p_customer_name)))
  ) then
    raise exception 'Toutes les commandes doivent être livrées et appartenir au même client' using errcode = '22023';
  end if;

  if exists (
    select 1 from public.cv_customer_invoice_orders io
    where io.order_id = any(p_order_ids)
  ) then
    raise exception 'Une commande sélectionnée possède déjà une facture' using errcode = '23505';
  end if;

  if exists (
    select 1 from public.cv_order_payments p
    where p.order_id = any(p_order_ids) and p.status is distinct from 'cancelled'
  ) or exists (
    select 1 from public.cv_order_refunds r
    where r.order_id = any(p_order_ids)
  ) then
    raise exception 'Une commande sélectionnée contient déjà un règlement ou un remboursement' using errcode = '23505';
  end if;

  select round(sum(o.total_ttc),2), min(o.customer_name)
    into v_total, v_customer
  from public.cv_orders o
  where o.id = any(p_order_ids);

  if v_total <= 0 or v_customer is null then
    raise exception 'Le total de la facture doit être supérieur à zéro' using errcode = '22023';
  end if;

  if round((
    select coalesce(sum((p->>'amount')::numeric),0)
    from jsonb_array_elements(p_payments) p
  ),2) <> v_total then
    raise exception 'Le total des moyens de paiement doit être exactement égal au total de la facture' using errcode = '22023';
  end if;

  if exists (
    select 1 from jsonb_array_elements(p_payments) p
    where coalesce(p->>'method','') not in ('Espèces','Virement','Chèque','Effet')
       or coalesce((p->>'amount')::numeric,0) <= 0
       or coalesce(p->>'date','') !~ '^\d{4}-\d{2}-\d{2}$'
       or (
         p->>'method' in ('Chèque','Effet')
         and (coalesce(trim(p->>'reference'),'') = '' or coalesce(p->>'dueDate','') !~ '^\d{4}-\d{2}-\d{2}$')
       )
  ) then
    raise exception 'Détails du règlement invalides' using errcode = '22023';
  end if;

  loop
    v_invoice_number := 'FV-' || to_char(p_invoice_date,'YYYY') || '-' ||
      lpad(nextval('public.cv_customer_invoice_number_seq')::text,5,'0');
    exit when not exists(select 1 from public.cv_customer_invoices i where i.invoice_number=v_invoice_number)
      and not exists(select 1 from public.cv_documents d where d.document_number=v_invoice_number);
  end loop;

  insert into public.cv_customer_invoices(
    id, invoice_number, customer_name, invoice_date, total_ttc, source_data
  ) values (
    p_invoice_id, v_invoice_number, v_customer, p_invoice_date, v_total,
    coalesce(p_source_data,'{}'::jsonb) || jsonb_build_object(
      'id',p_invoice_id,'invoiceNumber',v_invoice_number,'invoiceDate',p_invoice_date,
      'customerName',v_customer,'totalTTC',v_total,'orderIds',to_jsonb(p_order_ids)
    )
  );

  select case when count(*)=1 then min(c.id) else null end
    into v_customer_id
  from public.cv_customers c
  where lower(trim(c.name))=lower(trim(v_customer));

  insert into public.cv_documents(
    id,document_type,document_number,document_date,status,customer_id,
    customer_snapshot,total_ttc,source_kind,source_id,source_data,created_at,updated_at
  ) values (
    p_invoice_id::uuid,'facture',v_invoice_number,p_invoice_date,'issued',v_customer_id,
    coalesce(p_source_data->'customer',jsonb_build_object('name',v_customer)),
    v_total,'grouped_customer_invoice',p_invoice_id,
    coalesce(p_source_data,'{}'::jsonb) || jsonb_build_object(
      'invoiceNumber',v_invoice_number,'invoiceDate',p_invoice_date,
      'customerName',v_customer,'totalTTC',v_total
    ),now(),now()
  );

  for v_order_line in
    select o.ordinality as order_position, l.value as line_data, 'glass'::text as line_kind,
      coalesce(l.value->>'label','Vitrage') as label,
      coalesce((l.value->>'quantity')::numeric,0) as quantity,
      nullif(l.value->>'widthMm','')::numeric as width_mm,
      nullif(l.value->>'heightMm','')::numeric as height_mm,
      'm²'::text as unit,
      coalesce((l.value->>'pricePerM2')::numeric,0) as unit_price,
      coalesce((l.value->>'widthMm')::numeric,0)*coalesce((l.value->>'heightMm')::numeric,0)/1000000
        * coalesce((l.value->>'quantity')::numeric,0)*coalesce((l.value->>'pricePerM2')::numeric,0) as line_total,
      l.ordinality as line_position
    from jsonb_array_elements(coalesce(p_source_data->'orders','[]'::jsonb)) with ordinality o(value,ordinality)
    cross join lateral jsonb_array_elements(coalesce(o.value->'lines'->'glass','[]'::jsonb)) with ordinality l(value,ordinality)
    union all
    select o.ordinality,l.value,'service',
      coalesce(l.value->>'name','Service'),
      coalesce((l.value->>'quantity')::numeric,0),
      nullif(l.value->>'widthMm','')::numeric,nullif(l.value->>'heightMm','')::numeric,
      coalesce(l.value->>'unit',''),
      coalesce((l.value->>'unitPrice')::numeric,0),
      coalesce((l.value->>'quantity')::numeric,0)*coalesce((l.value->>'unitPrice')::numeric,0),
      l.ordinality
    from jsonb_array_elements(coalesce(p_source_data->'orders','[]'::jsonb)) with ordinality o(value,ordinality)
    cross join lateral jsonb_array_elements(coalesce(o.value->'lines'->'services','[]'::jsonb)) with ordinality l(value,ordinality)
    union all
    select o.ordinality,l.value,'accessory',
      coalesce(l.value->>'label','Accessoire'),
      coalesce((l.value->>'quantity')::numeric,0),
      null::numeric,null::numeric,'unité',
      coalesce((l.value->>'unitPrice')::numeric,0),
      coalesce((l.value->>'quantity')::numeric,0)*coalesce((l.value->>'unitPrice')::numeric,0),
      l.ordinality
    from jsonb_array_elements(coalesce(p_source_data->'orders','[]'::jsonb)) with ordinality o(value,ordinality)
    cross join lateral jsonb_array_elements(coalesce(o.value->'lines'->'accessories','[]'::jsonb)) with ordinality l(value,ordinality)
    order by 1,11
  loop
    insert into public.cv_document_lines(
      document_id,line_kind,label,quantity,width_mm,height_mm,unit,unit_price,line_total,position,source_data
    ) values (
      p_invoice_id::uuid,v_order_line.line_kind,v_order_line.label,v_order_line.quantity,
      v_order_line.width_mm,v_order_line.height_mm,v_order_line.unit,v_order_line.unit_price,
      round(v_order_line.line_total,2),
      ((v_order_line.order_position-1)*100000+v_order_line.line_position)::integer,
      v_order_line.line_data
    );
  end loop;

  for v_order in
    select o.id, o.total_ttc
    from public.cv_orders o
    where o.id = any(p_order_ids)
    order by array_position(p_order_ids,o.id)
  loop
    v_position := v_position + 1;
    insert into public.cv_customer_invoice_orders(invoice_id,order_id,amount_ttc,position)
    values(p_invoice_id,v_order.id,round(v_order.total_ttc,2),v_position);
  end loop;

  for v_payment in select value from jsonb_array_elements(p_payments)
  loop
    v_method := v_payment->>'method';
    v_amount := round((v_payment->>'amount')::numeric,2);
    v_payment_id := coalesce(nullif(v_payment->>'id',''), pg_catalog.gen_random_uuid()::text);
    insert into public.cv_customer_invoice_payments(
      id,invoice_id,method,amount,status,payment_date,due_date,reference
    ) values (
      v_payment_id,p_invoice_id,v_method,v_amount,
      case when v_method in ('Chèque','Effet') then 'pending' else 'confirmed' end,
      (v_payment->>'date')::date,
      nullif(v_payment->>'dueDate','')::date,
      nullif(v_payment->>'reference','')
    );

    v_remaining := v_amount;
    for v_alloc_order in
      select io.order_id, io.amount_ttc,
        coalesce((
          select sum(a.amount)
          from public.cv_customer_invoice_payment_allocations a
          where a.invoice_id=io.invoice_id and a.order_id=io.order_id
        ),0) as already_allocated
      from public.cv_customer_invoice_orders io
      where io.invoice_id=p_invoice_id
      order by io.position
    loop
      v_available := greatest(0,v_alloc_order.amount_ttc-v_alloc_order.already_allocated);
      v_alloc := least(v_remaining,v_available);
      if v_alloc > 0 then
        insert into public.cv_customer_invoice_payment_allocations(payment_id,invoice_id,order_id,amount)
        values(v_payment_id,p_invoice_id,v_alloc_order.order_id,v_alloc);
        v_remaining := round(v_remaining-v_alloc,2);
      end if;
      exit when v_remaining <= 0.001;
    end loop;
    if v_remaining > 0.001 then
      raise exception 'Impossible de répartir le paiement sur les commandes' using errcode = '22023';
    end if;
    v_count := v_count + 1;
  end loop;

  return query select p_invoice_id,v_invoice_number,v_total,v_count;
end;
$function$;

revoke all on function public.cv_create_grouped_customer_invoice(text,text,date,text[],jsonb,jsonb) from public, anon;
grant execute on function public.cv_create_grouped_customer_invoice(text,text,date,text[],jsonb,jsonb) to authenticated;

-- Keep one instrument row in the cash journal, while allocating its value across orders
-- for customer balances. This prevents a cheque/effect being counted more than once.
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
    + sum(coalesce((
      select sum(greatest(coalesce(a.amount,0),0))
      from public.cv_customer_invoice_payment_allocations a
      join public.cv_customer_invoice_payments ip on ip.id=a.payment_id
      where a.order_id=o.id and ip.status is distinct from 'cancelled'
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
select customer,total,paid,greatest(0,total-paid) as remaining,
  greatest(coalesce(pending_avoirs,0),greatest(0,paid-total)) as credit
from order_amounts;

create or replace view public.cv_cash_movements
with (security_invoker = true)
as
select
  p.id as id,o.id as source_id,o.number as reference,p.method,
  case when p.method='Remise' then 'Sortie' else 'Entrée' end as direction,
  greatest(coalesce(p.amount,0),0) as amount,
  case when p.method='Remise' then 'Remise' else 'Paiement' end as kind,
  o.customer_name as counterparty,coalesce(p.due_date,p.payment_date) as movement_date
from public.cv_order_payments p
join public.cv_orders o on o.id=p.order_id
where p.status is distinct from 'cancelled'
  and p.status is distinct from 'pending'
  and not (p.status is null and p.method in ('Chèque','Effet'))
  and greatest(coalesce(p.amount,0),0)>0

union all

select p.id,i.id,i.invoice_number,p.method,'Entrée',greatest(coalesce(p.amount,0),0),
  'Paiement',i.customer_name,coalesce(p.due_date,p.payment_date)
from public.cv_customer_invoice_payments p
join public.cv_customer_invoices i on i.id=p.invoice_id
where p.status is distinct from 'cancelled'
  and p.status is distinct from 'pending'
  and greatest(coalesce(p.amount,0),0)>0

union all

select r.id,o.id,o.number,r.method,'Sortie',greatest(coalesce(r.amount,0),0),
  'Remboursement',o.customer_name,r.refund_date
from public.cv_order_refunds r
join public.cv_orders o on o.id=r.order_id
where r.status='confirmed' and greatest(coalesce(r.amount,0),0)>0

union all

select 'initial:'||i.id,i.id,coalesce(i.invoice_number,''),i.payment_method,'Sortie',
  greatest(coalesce(i.paid_amount,0),0),'Achat fournisseur',i.supplier_name_snapshot,null::date
from public.cv_supplier_invoices i
where greatest(coalesce(i.paid_amount,0),0)>0
  and i.payment_method is distinct from 'Non réglé'

union all

select p.id,i.id,coalesce(p.reference,i.invoice_number,''),p.method,'Sortie',
  greatest(coalesce(p.amount,0),0),'Achat fournisseur',i.supplier_name_snapshot,
  coalesce(p.due_date,p.payment_date)
from public.cv_supplier_payments p
join public.cv_supplier_invoices i on i.id=p.supplier_invoice_id
where p.status is distinct from 'pending'
  and p.status is distinct from 'cancelled'
  and not (p.status is null and p.method in ('Chèque','Effet'))
  and greatest(coalesce(p.amount,0),0)>0

union all

select a.id,a.payroll_week_id,w.week_start::text,'Espèces','Sortie',
  greatest(coalesce(a.amount,0),0),'Avance salaire',e.name,a.payment_date
from public.cv_employee_advances a
join public.cv_payroll_weeks w on w.id=a.payroll_week_id
left join public.cv_employees e on e.id=w.employee_id

union all

select p.id,p.payroll_week_id,w.week_start::text,p.method,'Sortie',
  greatest(coalesce(p.amount,0),0),'Règlement salaire',e.name,p.payment_date
from public.cv_employee_salary_payments p
join public.cv_payroll_weeks w on w.id=p.payroll_week_id
left join public.cv_employees e on e.id=w.employee_id;

       or (
         p->>'method' in ('Chèque','Effet')
         and (coalesce(trim(p->>'reference'),'') = '' or coalesce(p->>'dueDate','') !~ '^\d{4}-\d{2}-\d{2}-- Keep one instrument row in the cash journal, while allocating its value across orders
-- for customer balances. This prevents a cheque/effect being counted more than once.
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
    + sum(coalesce((
      select sum(greatest(coalesce(a.amount,0),0))
      from public.cv_customer_invoice_payment_allocations a
      join public.cv_customer_invoice_payments ip on ip.id=a.payment_id
      where a.order_id=o.id and ip.status is distinct from 'cancelled'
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
select customer,total,paid,greatest(0,total-paid) as remaining,
  greatest(coalesce(pending_avoirs,0),greatest(0,paid-total)) as credit
from order_amounts;

create or replace view public.cv_cash_movements
with (security_invoker = true)
as
select
  p.id as id,o.id as source_id,o.number as reference,p.method,
  case when p.method='Remise' then 'Sortie' else 'Entrée' end as direction,
  greatest(coalesce(p.amount,0),0) as amount,
  case when p.method='Remise' then 'Remise' else 'Paiement' end as kind,
  o.customer_name as counterparty,coalesce(p.due_date,p.payment_date) as movement_date
from public.cv_order_payments p
join public.cv_orders o on o.id=p.order_id
where p.status is distinct from 'cancelled'
  and p.status is distinct from 'pending'
  and not (p.status is null and p.method in ('Chèque','Effet'))
  and greatest(coalesce(p.amount,0),0)>0

union all

select p.id,i.id,i.invoice_number,p.method,'Entrée',greatest(coalesce(p.amount,0),0),
  'Paiement',i.customer_name,coalesce(p.due_date,p.payment_date)
from public.cv_customer_invoice_payments p
join public.cv_customer_invoices i on i.id=p.invoice_id
where p.status is distinct from 'cancelled'
  and p.status is distinct from 'pending'
  and greatest(coalesce(p.amount,0),0)>0

union all

select r.id,o.id,o.number,r.method,'Sortie',greatest(coalesce(r.amount,0),0),
  'Remboursement',o.customer_name,r.refund_date
from public.cv_order_refunds r
join public.cv_orders o on o.id=r.order_id
where r.status='confirmed' and greatest(coalesce(r.amount,0),0)>0

union all

select 'initial:'||i.id,i.id,coalesce(i.invoice_number,''),i.payment_method,'Sortie',
  greatest(coalesce(i.paid_amount,0),0),'Achat fournisseur',i.supplier_name_snapshot,null::date
from public.cv_supplier_invoices i
where greatest(coalesce(i.paid_amount,0),0)>0
  and i.payment_method is distinct from 'Non réglé'

union all

select p.id,i.id,coalesce(p.reference,i.invoice_number,''),p.method,'Sortie',
  greatest(coalesce(p.amount,0),0),'Achat fournisseur',i.supplier_name_snapshot,
  coalesce(p.due_date,p.payment_date)
from public.cv_supplier_payments p
join public.cv_supplier_invoices i on i.id=p.supplier_invoice_id
where p.status is distinct from 'pending'
  and p.status is distinct from 'cancelled'
  and not (p.status is null and p.method in ('Chèque','Effet'))
  and greatest(coalesce(p.amount,0),0)>0

union all

select a.id,a.payroll_week_id,w.week_start::text,'Espèces','Sortie',
  greatest(coalesce(a.amount,0),0),'Avance salaire',e.name,a.payment_date
from public.cv_employee_advances a
join public.cv_payroll_weeks w on w.id=a.payroll_week_id
left join public.cv_employees e on e.id=w.employee_id

union all

select p.id,p.payroll_week_id,w.week_start::text,p.method,'Sortie',
  greatest(coalesce(p.amount,0),0),'Règlement salaire',e.name,p.payment_date
from public.cv_employee_salary_payments p
join public.cv_payroll_weeks w on w.id=p.payroll_week_id
left join public.cv_employees e on e.id=w.employee_id;

     or coalesce(trim(p_customer_name),'') = ''
     or p_invoice_date is null
     or coalesce(array_length(p_order_ids,1),0) < 1
     or jsonb_typeof(p_payments) <> 'array'
     or jsonb_typeof(coalesce(p_source_data,'{}'::jsonb)) <> 'object'
     or jsonb_array_length(p_payments) not between 1 and 2 then
    raise exception 'Informations de facture invalides' using errcode = '22023';
  end if;

  if cardinality(p_order_ids) <> (select count(distinct x) from unnest(p_order_ids) x) then
    raise exception 'Une commande a été sélectionnée plusieurs fois' using errcode = '22023';
  end if;

  -- Lock all selected orders in stable order to prevent two cashiers invoicing them concurrently.
  perform o.id
  from public.cv_orders o
  where o.id = any(p_order_ids)
  order by o.id
  for update;

  if (select count(*) from public.cv_orders o where o.id = any(p_order_ids)) <> cardinality(p_order_ids) then
    raise exception 'Une commande sélectionnée est introuvable' using errcode = 'P0002';
  end if;

  if exists (
    select 1 from public.cv_orders o
    where o.id = any(p_order_ids)
      and (o.status <> 'delivered' or lower(trim(o.customer_name)) <> lower(trim(p_customer_name)))
  ) then
    raise exception 'Toutes les commandes doivent être livrées et appartenir au même client' using errcode = '22023';
  end if;

  if exists (
    select 1 from public.cv_customer_invoice_orders io
    where io.order_id = any(p_order_ids)
  ) then
    raise exception 'Une commande sélectionnée possède déjà une facture' using errcode = '23505';
  end if;

  if exists (
    select 1 from public.cv_order_payments p
    where p.order_id = any(p_order_ids) and p.status is distinct from 'cancelled'
  ) or exists (
    select 1 from public.cv_order_refunds r
    where r.order_id = any(p_order_ids)
  ) then
    raise exception 'Une commande sélectionnée contient déjà un règlement ou un remboursement' using errcode = '23505';
  end if;

  select round(sum(o.total_ttc),2), min(o.customer_name)
    into v_total, v_customer
  from public.cv_orders o
  where o.id = any(p_order_ids);

  if v_total <= 0 or v_customer is null then
    raise exception 'Le total de la facture doit être supérieur à zéro' using errcode = '22023';
  end if;

  if round((
    select coalesce(sum((p->>'amount')::numeric),0)
    from jsonb_array_elements(p_payments) p
  ),2) <> v_total then
    raise exception 'Le total des moyens de paiement doit être exactement égal au total de la facture' using errcode = '22023';
  end if;

  if exists (
    select 1 from jsonb_array_elements(p_payments) p
    where coalesce(p->>'method','') not in ('Espèces','Virement','Chèque','Effet')
       or coalesce((p->>'amount')::numeric,0) <= 0
       or coalesce(p->>'date','') !~ '^\d{4}-\d{2}-\d{2}$'
       or (
         p->>'method' in ('Chèque','Effet')
         and (coalesce(trim(p->>'reference'),'') = '' or coalesce(p->>'dueDate','') !~ '^\d{4}-\d{2}-\d{2}$')
       )
  ) then
    raise exception 'Détails du règlement invalides' using errcode = '22023';
  end if;

  loop
    v_invoice_number := 'FV-' || to_char(p_invoice_date,'YYYY') || '-' ||
      lpad(nextval('public.cv_customer_invoice_number_seq')::text,5,'0');
    exit when not exists(select 1 from public.cv_customer_invoices i where i.invoice_number=v_invoice_number)
      and not exists(select 1 from public.cv_documents d where d.document_number=v_invoice_number);
  end loop;

  insert into public.cv_customer_invoices(
    id, invoice_number, customer_name, invoice_date, total_ttc, source_data
  ) values (
    p_invoice_id, v_invoice_number, v_customer, p_invoice_date, v_total,
    coalesce(p_source_data,'{}'::jsonb) || jsonb_build_object(
      'id',p_invoice_id,'invoiceNumber',v_invoice_number,'invoiceDate',p_invoice_date,
      'customerName',v_customer,'totalTTC',v_total,'orderIds',to_jsonb(p_order_ids)
    )
  );

  select case when count(*)=1 then min(c.id) else null end
    into v_customer_id
  from public.cv_customers c
  where lower(trim(c.name))=lower(trim(v_customer));

  insert into public.cv_documents(
    id,document_type,document_number,document_date,status,customer_id,
    customer_snapshot,total_ttc,source_kind,source_id,source_data,created_at,updated_at
  ) values (
    p_invoice_id::uuid,'facture',v_invoice_number,p_invoice_date,'issued',v_customer_id,
    coalesce(p_source_data->'customer',jsonb_build_object('name',v_customer)),
    v_total,'grouped_customer_invoice',p_invoice_id,
    coalesce(p_source_data,'{}'::jsonb) || jsonb_build_object(
      'invoiceNumber',v_invoice_number,'invoiceDate',p_invoice_date,
      'customerName',v_customer,'totalTTC',v_total
    ),now(),now()
  );

  for v_order_line in
    select o.ordinality as order_position, l.value as line_data, 'glass'::text as line_kind,
      coalesce(l.value->>'label','Vitrage') as label,
      coalesce((l.value->>'quantity')::numeric,0) as quantity,
      nullif(l.value->>'widthMm','')::numeric as width_mm,
      nullif(l.value->>'heightMm','')::numeric as height_mm,
      'm²'::text as unit,
      coalesce((l.value->>'pricePerM2')::numeric,0) as unit_price,
      coalesce((l.value->>'widthMm')::numeric,0)*coalesce((l.value->>'heightMm')::numeric,0)/1000000
        * coalesce((l.value->>'quantity')::numeric,0)*coalesce((l.value->>'pricePerM2')::numeric,0) as line_total,
      l.ordinality as line_position
    from jsonb_array_elements(coalesce(p_source_data->'orders','[]'::jsonb)) with ordinality o(value,ordinality)
    cross join lateral jsonb_array_elements(coalesce(o.value->'lines'->'glass','[]'::jsonb)) with ordinality l(value,ordinality)
    union all
    select o.ordinality,l.value,'service',
      coalesce(l.value->>'name','Service'),
      coalesce((l.value->>'quantity')::numeric,0),
      nullif(l.value->>'widthMm','')::numeric,nullif(l.value->>'heightMm','')::numeric,
      coalesce(l.value->>'unit',''),
      coalesce((l.value->>'unitPrice')::numeric,0),
      coalesce((l.value->>'quantity')::numeric,0)*coalesce((l.value->>'unitPrice')::numeric,0),
      l.ordinality
    from jsonb_array_elements(coalesce(p_source_data->'orders','[]'::jsonb)) with ordinality o(value,ordinality)
    cross join lateral jsonb_array_elements(coalesce(o.value->'lines'->'services','[]'::jsonb)) with ordinality l(value,ordinality)
    union all
    select o.ordinality,l.value,'accessory',
      coalesce(l.value->>'label','Accessoire'),
      coalesce((l.value->>'quantity')::numeric,0),
      null::numeric,null::numeric,'unité',
      coalesce((l.value->>'unitPrice')::numeric,0),
      coalesce((l.value->>'quantity')::numeric,0)*coalesce((l.value->>'unitPrice')::numeric,0),
      l.ordinality
    from jsonb_array_elements(coalesce(p_source_data->'orders','[]'::jsonb)) with ordinality o(value,ordinality)
    cross join lateral jsonb_array_elements(coalesce(o.value->'lines'->'accessories','[]'::jsonb)) with ordinality l(value,ordinality)
    order by 1,11
  loop
    insert into public.cv_document_lines(
      document_id,line_kind,label,quantity,width_mm,height_mm,unit,unit_price,line_total,position,source_data
    ) values (
      p_invoice_id::uuid,v_order_line.line_kind,v_order_line.label,v_order_line.quantity,
      v_order_line.width_mm,v_order_line.height_mm,v_order_line.unit,v_order_line.unit_price,
      round(v_order_line.line_total,2),
      ((v_order_line.order_position-1)*100000+v_order_line.line_position)::integer,
      v_order_line.line_data
    );
  end loop;

  for v_order in
    select o.id, o.total_ttc
    from public.cv_orders o
    where o.id = any(p_order_ids)
    order by array_position(p_order_ids,o.id)
  loop
    v_position := v_position + 1;
    insert into public.cv_customer_invoice_orders(invoice_id,order_id,amount_ttc,position)
    values(p_invoice_id,v_order.id,round(v_order.total_ttc,2),v_position);
  end loop;

  for v_payment in select value from jsonb_array_elements(p_payments)
  loop
    v_method := v_payment->>'method';
    v_amount := round((v_payment->>'amount')::numeric,2);
    v_payment_id := coalesce(nullif(v_payment->>'id',''), pg_catalog.gen_random_uuid()::text);
    insert into public.cv_customer_invoice_payments(
      id,invoice_id,method,amount,status,payment_date,due_date,reference
    ) values (
      v_payment_id,p_invoice_id,v_method,v_amount,
      case when v_method in ('Chèque','Effet') then 'pending' else 'confirmed' end,
      (v_payment->>'date')::date,
      nullif(v_payment->>'dueDate','')::date,
      nullif(v_payment->>'reference','')
    );

    v_remaining := v_amount;
    for v_alloc_order in
      select io.order_id, io.amount_ttc,
        coalesce((
          select sum(a.amount)
          from public.cv_customer_invoice_payment_allocations a
          where a.invoice_id=io.invoice_id and a.order_id=io.order_id
        ),0) as already_allocated
      from public.cv_customer_invoice_orders io
      where io.invoice_id=p_invoice_id
      order by io.position
    loop
      v_available := greatest(0,v_alloc_order.amount_ttc-v_alloc_order.already_allocated);
      v_alloc := least(v_remaining,v_available);
      if v_alloc > 0 then
        insert into public.cv_customer_invoice_payment_allocations(payment_id,invoice_id,order_id,amount)
        values(v_payment_id,p_invoice_id,v_alloc_order.order_id,v_alloc);
        v_remaining := round(v_remaining-v_alloc,2);
      end if;
      exit when v_remaining <= 0.001;
    end loop;
    if v_remaining > 0.001 then
      raise exception 'Impossible de répartir le paiement sur les commandes' using errcode = '22023';
    end if;
    v_count := v_count + 1;
  end loop;

  return query select p_invoice_id,v_invoice_number,v_total,v_count;
end;
$function$;

revoke all on function public.cv_create_grouped_customer_invoice(text,text,date,text[],jsonb,jsonb) from public, anon;
grant execute on function public.cv_create_grouped_customer_invoice(text,text,date,text[],jsonb,jsonb) to authenticated;

-- Keep one instrument row in the cash journal, while allocating its value across orders
-- for customer balances. This prevents a cheque/effect being counted more than once.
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
    + sum(coalesce((
      select sum(greatest(coalesce(a.amount,0),0))
      from public.cv_customer_invoice_payment_allocations a
      join public.cv_customer_invoice_payments ip on ip.id=a.payment_id
      where a.order_id=o.id and ip.status is distinct from 'cancelled'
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
select customer,total,paid,greatest(0,total-paid) as remaining,
  greatest(coalesce(pending_avoirs,0),greatest(0,paid-total)) as credit
from order_amounts;

create or replace view public.cv_cash_movements
with (security_invoker = true)
as
select
  p.id as id,o.id as source_id,o.number as reference,p.method,
  case when p.method='Remise' then 'Sortie' else 'Entrée' end as direction,
  greatest(coalesce(p.amount,0),0) as amount,
  case when p.method='Remise' then 'Remise' else 'Paiement' end as kind,
  o.customer_name as counterparty,coalesce(p.due_date,p.payment_date) as movement_date
from public.cv_order_payments p
join public.cv_orders o on o.id=p.order_id
where p.status is distinct from 'cancelled'
  and p.status is distinct from 'pending'
  and not (p.status is null and p.method in ('Chèque','Effet'))
  and greatest(coalesce(p.amount,0),0)>0

union all

select p.id,i.id,i.invoice_number,p.method,'Entrée',greatest(coalesce(p.amount,0),0),
  'Paiement',i.customer_name,coalesce(p.due_date,p.payment_date)
from public.cv_customer_invoice_payments p
join public.cv_customer_invoices i on i.id=p.invoice_id
where p.status is distinct from 'cancelled'
  and p.status is distinct from 'pending'
  and greatest(coalesce(p.amount,0),0)>0

union all

select r.id,o.id,o.number,r.method,'Sortie',greatest(coalesce(r.amount,0),0),
  'Remboursement',o.customer_name,r.refund_date
from public.cv_order_refunds r
join public.cv_orders o on o.id=r.order_id
where r.status='confirmed' and greatest(coalesce(r.amount,0),0)>0

union all

select 'initial:'||i.id,i.id,coalesce(i.invoice_number,''),i.payment_method,'Sortie',
  greatest(coalesce(i.paid_amount,0),0),'Achat fournisseur',i.supplier_name_snapshot,null::date
from public.cv_supplier_invoices i
where greatest(coalesce(i.paid_amount,0),0)>0
  and i.payment_method is distinct from 'Non réglé'

union all

select p.id,i.id,coalesce(p.reference,i.invoice_number,''),p.method,'Sortie',
  greatest(coalesce(p.amount,0),0),'Achat fournisseur',i.supplier_name_snapshot,
  coalesce(p.due_date,p.payment_date)
from public.cv_supplier_payments p
join public.cv_supplier_invoices i on i.id=p.supplier_invoice_id
where p.status is distinct from 'pending'
  and p.status is distinct from 'cancelled'
  and not (p.status is null and p.method in ('Chèque','Effet'))
  and greatest(coalesce(p.amount,0),0)>0

union all

select a.id,a.payroll_week_id,w.week_start::text,'Espèces','Sortie',
  greatest(coalesce(a.amount,0),0),'Avance salaire',e.name,a.payment_date
from public.cv_employee_advances a
join public.cv_payroll_weeks w on w.id=a.payroll_week_id
left join public.cv_employees e on e.id=w.employee_id

union all

select p.id,p.payroll_week_id,w.week_start::text,p.method,'Sortie',
  greatest(coalesce(p.amount,0),0),'Règlement salaire',e.name,p.payment_date
from public.cv_employee_salary_payments p
join public.cv_payroll_weeks w on w.id=p.payroll_week_id
left join public.cv_employees e on e.id=w.employee_id;
)
       )
  ) then
    raise exception 'Détails du règlement invalides' using errcode = '22023';
  end if;

  for v_payment in select value from jsonb_array_elements(p_payments)
  loop
    v_method := v_payment->>'method';
    v_amount := round((v_payment->>'amount')::numeric,2);
    v_payment_id := coalesce(nullif(v_payment->>'id',''), pg_catalog.gen_random_uuid()::text);

    insert into public.cv_customer_invoice_payments(
      id,invoice_id,method,amount,status,payment_date,due_date,reference
    ) values (
      v_payment_id,p_invoice_id,v_method,v_amount,
      case when v_method in ('Chèque','Effet') then 'pending' else 'confirmed' end,
      (v_payment->>'date')::date,
      nullif(v_payment->>'dueDate','')::date,
      nullif(v_payment->>'reference','')
    );

    v_remaining_payment := v_amount;
    for v_alloc_order in
      select io.order_id,io.amount_ttc,
        coalesce((
          select sum(a.amount)
          from public.cv_customer_invoice_payment_allocations a
          join public.cv_customer_invoice_payments existing_payment on existing_payment.id=a.payment_id
          where a.invoice_id=io.invoice_id
            and a.order_id=io.order_id
            and existing_payment.status is distinct from 'cancelled'
        ),0) as already_allocated
      from public.cv_customer_invoice_orders io
      where io.invoice_id=p_invoice_id
      order by io.position
    loop
      v_available := greatest(0,v_alloc_order.amount_ttc-v_alloc_order.already_allocated);
      v_alloc := least(v_remaining_payment,v_available);
      if v_alloc > 0 then
        insert into public.cv_customer_invoice_payment_allocations(payment_id,invoice_id,order_id,amount)
        values(v_payment_id,p_invoice_id,v_alloc_order.order_id,v_alloc);
        v_remaining_payment := round(v_remaining_payment-v_alloc,2);
      end if;
      exit when v_remaining_payment <= 0.001;
    end loop;
    if v_remaining_payment > 0.001 then
      raise exception 'Impossible de répartir le règlement sur les commandes' using errcode = '22023';
    end if;
  end loop;

  return query select p_invoice_id,v_invoice_number,v_total,0::numeric;
end;
$function$;

revoke all on function public.cv_add_grouped_customer_invoice_payments(text,jsonb) from public, anon;
grant execute on function public.cv_add_grouped_customer_invoice_payments(text,jsonb) to authenticated;

-- Keep one instrument row in the cash journal, while allocating its value across orders
-- for customer balances. This prevents a cheque/effect being counted more than once.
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
    + sum(coalesce((
      select sum(greatest(coalesce(a.amount,0),0))
      from public.cv_customer_invoice_payment_allocations a
      join public.cv_customer_invoice_payments ip on ip.id=a.payment_id
      where a.order_id=o.id and ip.status is distinct from 'cancelled'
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
select customer,total,paid,greatest(0,total-paid) as remaining,
  greatest(coalesce(pending_avoirs,0),greatest(0,paid-total)) as credit
from order_amounts;

create or replace view public.cv_cash_movements
with (security_invoker = true)
as
select
  p.id as id,o.id as source_id,o.number as reference,p.method,
  case when p.method='Remise' then 'Sortie' else 'Entrée' end as direction,
  greatest(coalesce(p.amount,0),0) as amount,
  case when p.method='Remise' then 'Remise' else 'Paiement' end as kind,
  o.customer_name as counterparty,coalesce(p.due_date,p.payment_date) as movement_date
from public.cv_order_payments p
join public.cv_orders o on o.id=p.order_id
where p.status is distinct from 'cancelled'
  and p.status is distinct from 'pending'
  and not (p.status is null and p.method in ('Chèque','Effet'))
  and greatest(coalesce(p.amount,0),0)>0

union all

select p.id,i.id,i.invoice_number,p.method,'Entrée',greatest(coalesce(p.amount,0),0),
  'Paiement',i.customer_name,coalesce(p.due_date,p.payment_date)
from public.cv_customer_invoice_payments p
join public.cv_customer_invoices i on i.id=p.invoice_id
where p.status is distinct from 'cancelled'
  and p.status is distinct from 'pending'
  and greatest(coalesce(p.amount,0),0)>0

union all

select r.id,o.id,o.number,r.method,'Sortie',greatest(coalesce(r.amount,0),0),
  'Remboursement',o.customer_name,r.refund_date
from public.cv_order_refunds r
join public.cv_orders o on o.id=r.order_id
where r.status='confirmed' and greatest(coalesce(r.amount,0),0)>0

union all

select 'initial:'||i.id,i.id,coalesce(i.invoice_number,''),i.payment_method,'Sortie',
  greatest(coalesce(i.paid_amount,0),0),'Achat fournisseur',i.supplier_name_snapshot,null::date
from public.cv_supplier_invoices i
where greatest(coalesce(i.paid_amount,0),0)>0
  and i.payment_method is distinct from 'Non réglé'

union all

select p.id,i.id,coalesce(p.reference,i.invoice_number,''),p.method,'Sortie',
  greatest(coalesce(p.amount,0),0),'Achat fournisseur',i.supplier_name_snapshot,
  coalesce(p.due_date,p.payment_date)
from public.cv_supplier_payments p
join public.cv_supplier_invoices i on i.id=p.supplier_invoice_id
where p.status is distinct from 'pending'
  and p.status is distinct from 'cancelled'
  and not (p.status is null and p.method in ('Chèque','Effet'))
  and greatest(coalesce(p.amount,0),0)>0

union all

select a.id,a.payroll_week_id,w.week_start::text,'Espèces','Sortie',
  greatest(coalesce(a.amount,0),0),'Avance salaire',e.name,a.payment_date
from public.cv_employee_advances a
join public.cv_payroll_weeks w on w.id=a.payroll_week_id
left join public.cv_employees e on e.id=w.employee_id

union all

select p.id,p.payroll_week_id,w.week_start::text,p.method,'Sortie',
  greatest(coalesce(p.amount,0),0),'Règlement salaire',e.name,p.payment_date
from public.cv_employee_salary_payments p
join public.cv_payroll_weeks w on w.id=p.payroll_week_id
left join public.cv_employees e on e.id=w.employee_id;

     or coalesce(trim(p_customer_name),'') = ''
     or p_invoice_date is null
     or coalesce(array_length(p_order_ids,1),0) < 1
     or jsonb_typeof(p_payments) <> 'array'
     or jsonb_typeof(coalesce(p_source_data,'{}'::jsonb)) <> 'object'
     or jsonb_array_length(p_payments) not between 1 and 2 then
    raise exception 'Informations de facture invalides' using errcode = '22023';
  end if;

  if cardinality(p_order_ids) <> (select count(distinct x) from unnest(p_order_ids) x) then
    raise exception 'Une commande a été sélectionnée plusieurs fois' using errcode = '22023';
  end if;

  -- Lock all selected orders in stable order to prevent two cashiers invoicing them concurrently.
  perform o.id
  from public.cv_orders o
  where o.id = any(p_order_ids)
  order by o.id
  for update;

  if (select count(*) from public.cv_orders o where o.id = any(p_order_ids)) <> cardinality(p_order_ids) then
    raise exception 'Une commande sélectionnée est introuvable' using errcode = 'P0002';
  end if;

  if exists (
    select 1 from public.cv_orders o
    where o.id = any(p_order_ids)
      and (o.status <> 'delivered' or lower(trim(o.customer_name)) <> lower(trim(p_customer_name)))
  ) then
    raise exception 'Toutes les commandes doivent être livrées et appartenir au même client' using errcode = '22023';
  end if;

  if exists (
    select 1 from public.cv_customer_invoice_orders io
    where io.order_id = any(p_order_ids)
  ) then
    raise exception 'Une commande sélectionnée possède déjà une facture' using errcode = '23505';
  end if;

  if exists (
    select 1 from public.cv_order_payments p
    where p.order_id = any(p_order_ids) and p.status is distinct from 'cancelled'
  ) or exists (
    select 1 from public.cv_order_refunds r
    where r.order_id = any(p_order_ids)
  ) then
    raise exception 'Une commande sélectionnée contient déjà un règlement ou un remboursement' using errcode = '23505';
  end if;

  select round(sum(o.total_ttc),2), min(o.customer_name)
    into v_total, v_customer
  from public.cv_orders o
  where o.id = any(p_order_ids);

  if v_total <= 0 or v_customer is null then
    raise exception 'Le total de la facture doit être supérieur à zéro' using errcode = '22023';
  end if;

  if round((
    select coalesce(sum((p->>'amount')::numeric),0)
    from jsonb_array_elements(p_payments) p
  ),2) <> v_total then
    raise exception 'Le total des moyens de paiement doit être exactement égal au total de la facture' using errcode = '22023';
  end if;

  if exists (
    select 1 from jsonb_array_elements(p_payments) p
    where coalesce(p->>'method','') not in ('Espèces','Virement','Chèque','Effet')
       or coalesce((p->>'amount')::numeric,0) <= 0
       or coalesce(p->>'date','') !~ '^\d{4}-\d{2}-\d{2}$'
       or (
         p->>'method' in ('Chèque','Effet')
         and (coalesce(trim(p->>'reference'),'') = '' or coalesce(p->>'dueDate','') !~ '^\d{4}-\d{2}-\d{2}$')
       )
  ) then
    raise exception 'Détails du règlement invalides' using errcode = '22023';
  end if;

  loop
    v_invoice_number := 'FV-' || to_char(p_invoice_date,'YYYY') || '-' ||
      lpad(nextval('public.cv_customer_invoice_number_seq')::text,5,'0');
    exit when not exists(select 1 from public.cv_customer_invoices i where i.invoice_number=v_invoice_number)
      and not exists(select 1 from public.cv_documents d where d.document_number=v_invoice_number);
  end loop;

  insert into public.cv_customer_invoices(
    id, invoice_number, customer_name, invoice_date, total_ttc, source_data
  ) values (
    p_invoice_id, v_invoice_number, v_customer, p_invoice_date, v_total,
    coalesce(p_source_data,'{}'::jsonb) || jsonb_build_object(
      'id',p_invoice_id,'invoiceNumber',v_invoice_number,'invoiceDate',p_invoice_date,
      'customerName',v_customer,'totalTTC',v_total,'orderIds',to_jsonb(p_order_ids)
    )
  );

  select case when count(*)=1 then min(c.id) else null end
    into v_customer_id
  from public.cv_customers c
  where lower(trim(c.name))=lower(trim(v_customer));

  insert into public.cv_documents(
    id,document_type,document_number,document_date,status,customer_id,
    customer_snapshot,total_ttc,source_kind,source_id,source_data,created_at,updated_at
  ) values (
    p_invoice_id::uuid,'facture',v_invoice_number,p_invoice_date,'issued',v_customer_id,
    coalesce(p_source_data->'customer',jsonb_build_object('name',v_customer)),
    v_total,'grouped_customer_invoice',p_invoice_id,
    coalesce(p_source_data,'{}'::jsonb) || jsonb_build_object(
      'invoiceNumber',v_invoice_number,'invoiceDate',p_invoice_date,
      'customerName',v_customer,'totalTTC',v_total
    ),now(),now()
  );

  for v_order_line in
    select o.ordinality as order_position, l.value as line_data, 'glass'::text as line_kind,
      coalesce(l.value->>'label','Vitrage') as label,
      coalesce((l.value->>'quantity')::numeric,0) as quantity,
      nullif(l.value->>'widthMm','')::numeric as width_mm,
      nullif(l.value->>'heightMm','')::numeric as height_mm,
      'm²'::text as unit,
      coalesce((l.value->>'pricePerM2')::numeric,0) as unit_price,
      coalesce((l.value->>'widthMm')::numeric,0)*coalesce((l.value->>'heightMm')::numeric,0)/1000000
        * coalesce((l.value->>'quantity')::numeric,0)*coalesce((l.value->>'pricePerM2')::numeric,0) as line_total,
      l.ordinality as line_position
    from jsonb_array_elements(coalesce(p_source_data->'orders','[]'::jsonb)) with ordinality o(value,ordinality)
    cross join lateral jsonb_array_elements(coalesce(o.value->'lines'->'glass','[]'::jsonb)) with ordinality l(value,ordinality)
    union all
    select o.ordinality,l.value,'service',
      coalesce(l.value->>'name','Service'),
      coalesce((l.value->>'quantity')::numeric,0),
      nullif(l.value->>'widthMm','')::numeric,nullif(l.value->>'heightMm','')::numeric,
      coalesce(l.value->>'unit',''),
      coalesce((l.value->>'unitPrice')::numeric,0),
      coalesce((l.value->>'quantity')::numeric,0)*coalesce((l.value->>'unitPrice')::numeric,0),
      l.ordinality
    from jsonb_array_elements(coalesce(p_source_data->'orders','[]'::jsonb)) with ordinality o(value,ordinality)
    cross join lateral jsonb_array_elements(coalesce(o.value->'lines'->'services','[]'::jsonb)) with ordinality l(value,ordinality)
    union all
    select o.ordinality,l.value,'accessory',
      coalesce(l.value->>'label','Accessoire'),
      coalesce((l.value->>'quantity')::numeric,0),
      null::numeric,null::numeric,'unité',
      coalesce((l.value->>'unitPrice')::numeric,0),
      coalesce((l.value->>'quantity')::numeric,0)*coalesce((l.value->>'unitPrice')::numeric,0),
      l.ordinality
    from jsonb_array_elements(coalesce(p_source_data->'orders','[]'::jsonb)) with ordinality o(value,ordinality)
    cross join lateral jsonb_array_elements(coalesce(o.value->'lines'->'accessories','[]'::jsonb)) with ordinality l(value,ordinality)
    order by 1,11
  loop
    insert into public.cv_document_lines(
      document_id,line_kind,label,quantity,width_mm,height_mm,unit,unit_price,line_total,position,source_data
    ) values (
      p_invoice_id::uuid,v_order_line.line_kind,v_order_line.label,v_order_line.quantity,
      v_order_line.width_mm,v_order_line.height_mm,v_order_line.unit,v_order_line.unit_price,
      round(v_order_line.line_total,2),
      ((v_order_line.order_position-1)*100000+v_order_line.line_position)::integer,
      v_order_line.line_data
    );
  end loop;

  for v_order in
    select o.id, o.total_ttc
    from public.cv_orders o
    where o.id = any(p_order_ids)
    order by array_position(p_order_ids,o.id)
  loop
    v_position := v_position + 1;
    insert into public.cv_customer_invoice_orders(invoice_id,order_id,amount_ttc,position)
    values(p_invoice_id,v_order.id,round(v_order.total_ttc,2),v_position);
  end loop;

  for v_payment in select value from jsonb_array_elements(p_payments)
  loop
    v_method := v_payment->>'method';
    v_amount := round((v_payment->>'amount')::numeric,2);
    v_payment_id := coalesce(nullif(v_payment->>'id',''), pg_catalog.gen_random_uuid()::text);
    insert into public.cv_customer_invoice_payments(
      id,invoice_id,method,amount,status,payment_date,due_date,reference
    ) values (
      v_payment_id,p_invoice_id,v_method,v_amount,
      case when v_method in ('Chèque','Effet') then 'pending' else 'confirmed' end,
      (v_payment->>'date')::date,
      nullif(v_payment->>'dueDate','')::date,
      nullif(v_payment->>'reference','')
    );

    v_remaining := v_amount;
    for v_alloc_order in
      select io.order_id, io.amount_ttc,
        coalesce((
          select sum(a.amount)
          from public.cv_customer_invoice_payment_allocations a
          where a.invoice_id=io.invoice_id and a.order_id=io.order_id
        ),0) as already_allocated
      from public.cv_customer_invoice_orders io
      where io.invoice_id=p_invoice_id
      order by io.position
    loop
      v_available := greatest(0,v_alloc_order.amount_ttc-v_alloc_order.already_allocated);
      v_alloc := least(v_remaining,v_available);
      if v_alloc > 0 then
        insert into public.cv_customer_invoice_payment_allocations(payment_id,invoice_id,order_id,amount)
        values(v_payment_id,p_invoice_id,v_alloc_order.order_id,v_alloc);
        v_remaining := round(v_remaining-v_alloc,2);
      end if;
      exit when v_remaining <= 0.001;
    end loop;
    if v_remaining > 0.001 then
      raise exception 'Impossible de répartir le paiement sur les commandes' using errcode = '22023';
    end if;
    v_count := v_count + 1;
  end loop;

  return query select p_invoice_id,v_invoice_number,v_total,v_count;
end;
$function$;

revoke all on function public.cv_create_grouped_customer_invoice(text,text,date,text[],jsonb,jsonb) from public, anon;
grant execute on function public.cv_create_grouped_customer_invoice(text,text,date,text[],jsonb,jsonb) to authenticated;

-- Keep one instrument row in the cash journal, while allocating its value across orders
-- for customer balances. This prevents a cheque/effect being counted more than once.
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
    + sum(coalesce((
      select sum(greatest(coalesce(a.amount,0),0))
      from public.cv_customer_invoice_payment_allocations a
      join public.cv_customer_invoice_payments ip on ip.id=a.payment_id
      where a.order_id=o.id and ip.status is distinct from 'cancelled'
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
select customer,total,paid,greatest(0,total-paid) as remaining,
  greatest(coalesce(pending_avoirs,0),greatest(0,paid-total)) as credit
from order_amounts;

create or replace view public.cv_cash_movements
with (security_invoker = true)
as
select
  p.id as id,o.id as source_id,o.number as reference,p.method,
  case when p.method='Remise' then 'Sortie' else 'Entrée' end as direction,
  greatest(coalesce(p.amount,0),0) as amount,
  case when p.method='Remise' then 'Remise' else 'Paiement' end as kind,
  o.customer_name as counterparty,coalesce(p.due_date,p.payment_date) as movement_date
from public.cv_order_payments p
join public.cv_orders o on o.id=p.order_id
where p.status is distinct from 'cancelled'
  and p.status is distinct from 'pending'
  and not (p.status is null and p.method in ('Chèque','Effet'))
  and greatest(coalesce(p.amount,0),0)>0

union all

select p.id,i.id,i.invoice_number,p.method,'Entrée',greatest(coalesce(p.amount,0),0),
  'Paiement',i.customer_name,coalesce(p.due_date,p.payment_date)
from public.cv_customer_invoice_payments p
join public.cv_customer_invoices i on i.id=p.invoice_id
where p.status is distinct from 'cancelled'
  and p.status is distinct from 'pending'
  and greatest(coalesce(p.amount,0),0)>0

union all

select r.id,o.id,o.number,r.method,'Sortie',greatest(coalesce(r.amount,0),0),
  'Remboursement',o.customer_name,r.refund_date
from public.cv_order_refunds r
join public.cv_orders o on o.id=r.order_id
where r.status='confirmed' and greatest(coalesce(r.amount,0),0)>0

union all

select 'initial:'||i.id,i.id,coalesce(i.invoice_number,''),i.payment_method,'Sortie',
  greatest(coalesce(i.paid_amount,0),0),'Achat fournisseur',i.supplier_name_snapshot,null::date
from public.cv_supplier_invoices i
where greatest(coalesce(i.paid_amount,0),0)>0
  and i.payment_method is distinct from 'Non réglé'

union all

select p.id,i.id,coalesce(p.reference,i.invoice_number,''),p.method,'Sortie',
  greatest(coalesce(p.amount,0),0),'Achat fournisseur',i.supplier_name_snapshot,
  coalesce(p.due_date,p.payment_date)
from public.cv_supplier_payments p
join public.cv_supplier_invoices i on i.id=p.supplier_invoice_id
where p.status is distinct from 'pending'
  and p.status is distinct from 'cancelled'
  and not (p.status is null and p.method in ('Chèque','Effet'))
  and greatest(coalesce(p.amount,0),0)>0

union all

select a.id,a.payroll_week_id,w.week_start::text,'Espèces','Sortie',
  greatest(coalesce(a.amount,0),0),'Avance salaire',e.name,a.payment_date
from public.cv_employee_advances a
join public.cv_payroll_weeks w on w.id=a.payroll_week_id
left join public.cv_employees e on e.id=w.employee_id

union all

select p.id,p.payroll_week_id,w.week_start::text,p.method,'Sortie',
  greatest(coalesce(p.amount,0),0),'Règlement salaire',e.name,p.payment_date
from public.cv_employee_salary_payments p
join public.cv_payroll_weeks w on w.id=p.payroll_week_id
left join public.cv_employees e on e.id=w.employee_id;
