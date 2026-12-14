-- Trial-phase adjustment: allow grouped invoices for orders with historical test payments/refunds.
-- Production business data cleanup and strict accounting validation will be reintroduced before go-live.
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
     or coalesce(trim(p_customer_name),'') = ''
     or p_invoice_date is null
     or coalesce(array_length(p_order_ids,1),0) < 1
     or coalesce(jsonb_typeof(p_payments),'') <> 'array'
     or coalesce(jsonb_typeof(coalesce(p_source_data,'{}'::jsonb)),'') <> 'object'
     or coalesce(jsonb_typeof(p_source_data->'orders'),'') <> 'array'
     or jsonb_array_length(p_source_data->'orders') <> cardinality(p_order_ids)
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

  -- Ensure the print snapshot is the current canonical order snapshot, not stale browser data.
  if exists (
    select 1
    from jsonb_array_elements(p_source_data->'orders') as s(value)
    left join public.cv_orders o on o.id=s.value->>'id'
    where o.id is null
      or not (o.id = any(p_order_ids))
      or s.value->>'number' is distinct from o.number
      or round(coalesce(nullif(s.value->>'totalTTC','')::numeric,-1),2) <> round(o.total_ttc,2)
      or coalesce(s.value->'lines','null'::jsonb) is distinct from coalesce(o.source_data->'lines','null'::jsonb)
  ) or (
    select count(distinct s.value->>'id')
    from jsonb_array_elements(p_source_data->'orders') as s(value)
  ) <> cardinality(p_order_ids) then
    raise exception 'Une commande a changé depuis son affichage. Rechargez la caisse avant de facturer.' using errcode = '40001';
  end if;

  if exists (
    select 1 from public.cv_customer_invoice_orders io
    where io.order_id = any(p_order_ids)
  ) then
    raise exception 'Une commande sélectionnée possède déjà une facture' using errcode = '23505';
  end if;

  -- Historical payments and refunds are test data during the trial phase.
  -- They do not block invoicing; selected orders are invoiced at their full TTC amount.

  select sum(round(o.total_ttc,2)), min(o.customer_name)
    into v_total, v_customer
  from public.cv_orders o
  where o.id = any(p_order_ids);

  if v_total <= 0 or v_customer is null then
    raise exception 'Le total de la facture doit être supérieur à zéro' using errcode = '22023';
  end if;

  if (
    select coalesce(sum(round((p->>'amount')::numeric,2)),0)
    from jsonb_array_elements(p_payments) p
  ) <> v_total then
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
    customer_snapshot,total_ht,total_tva,total_ttc,source_kind,source_id,source_data,created_at,updated_at
  ) values (
    p_invoice_id::uuid,'facture',v_invoice_number,p_invoice_date,'issued',v_customer_id,
    coalesce(p_source_data->'customer',jsonb_build_object('name',v_customer)),
    round(v_total/1.2,2),round(v_total-round(v_total/1.2,2),2),v_total,'grouped_customer_invoice',p_invoice_id,
    coalesce(p_source_data,'{}'::jsonb) || jsonb_build_object(
      'invoiceNumber',v_invoice_number,'invoiceDate',p_invoice_date,
      'customerName',v_customer,'totalTTC',v_total
    ),now(),now()
  );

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
