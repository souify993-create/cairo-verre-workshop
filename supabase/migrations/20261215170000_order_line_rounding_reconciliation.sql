-- Keep existing invoice snapshots untouched while reconciling the tracking ledger to each linked order's canonical TTC.
with per_order as (
  select io.invoice_id,io.order_id,io.amount_ttc,
    round(coalesce(sum(a.amount_ttc),0),2) as allocated_total,
    (array_agg(a.order_line_id order by a.position desc))[1] as last_line_id
  from public.cv_customer_invoice_orders io
  join public.cv_customer_invoice_line_allocations a
    on a.invoice_id=io.invoice_id and a.order_id=io.order_id
  group by io.invoice_id,io.order_id,io.amount_ttc
)
update public.cv_customer_invoice_line_allocations a
set amount_ttc=round(a.amount_ttc+(p.amount_ttc-p.allocated_total),2)
from per_order p
where a.invoice_id=p.invoice_id and a.order_id=p.order_id
  and a.order_line_id=p.last_line_id
  and abs(p.amount_ttc-p.allocated_total)>0.001;

create or replace function public.cv_create_partial_grouped_customer_invoice(
  p_invoice_id text,
  p_customer_name text,
  p_invoice_date date,
  p_order_ids text[],
  p_allocations jsonb,
  p_payments jsonb,
  p_source_data jsonb default '{}'::jsonb
)
returns table(invoice_id text,invoice_number text,total_ttc numeric,payment_count integer)
language plpgsql
security definer
set search_path to ''
as $function$
declare
  v_total numeric(14,2) := 0;
  v_customer text;
  v_customer_id text;
  v_invoice_number text;
  v_payment jsonb;
  v_allocation jsonb;
  v_payment_id text;
  v_method text;
  v_amount numeric(14,2);
  v_remaining numeric(14,2);
  v_available numeric(14,2);
  v_alloc numeric(14,2);
  v_position integer := 0;
  v_count integer := 0;
  v_order_id text;
  v_line_id text;
  v_line_type text;
  v_source_quantity numeric(14,6);
  v_display_quantity numeric(14,6);
  v_original_source_quantity numeric(14,6);
  v_original_display_quantity numeric(14,6);
  v_existing_source_quantity numeric(14,6);
  v_existing_amount numeric(14,2);
  v_original_amount numeric(14,2);
  v_remaining_source_quantity numeric(14,6);
  v_remaining_amount numeric(14,2);
  v_expected_amount numeric(14,2);
  v_expected_display_quantity numeric(14,6);
  v_order_alloc record;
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
     or coalesce(jsonb_typeof(p_allocations),'') <> 'array'
     or jsonb_array_length(p_allocations) < 1
     or coalesce(jsonb_typeof(p_payments),'') <> 'array'
     or jsonb_array_length(p_payments) not between 1 and 2
     or coalesce(jsonb_typeof(p_source_data),'') <> 'object'
     or coalesce(jsonb_typeof(p_source_data->'orders'),'') <> 'array'
     or jsonb_array_length(p_source_data->'orders') <> cardinality(p_order_ids)
     or p_source_data->'allocations' is distinct from p_allocations then
    raise exception 'Informations de facture partielle invalides' using errcode = '22023';
  end if;

  if cardinality(p_order_ids) <> (select count(distinct x) from unnest(p_order_ids) x) then
    raise exception 'Une commande a été sélectionnée plusieurs fois' using errcode = '22023';
  end if;

  perform o.id from public.cv_orders o
  where o.id=any(p_order_ids) order by o.id for update;

  if (select count(*) from public.cv_orders o where o.id=any(p_order_ids)) <> cardinality(p_order_ids) then
    raise exception 'Une commande sélectionnée est introuvable' using errcode = 'P0002';
  end if;

  if exists (
    select 1 from public.cv_orders o
    where o.id=any(p_order_ids)
      and (o.status <> 'delivered' or lower(trim(o.customer_name)) <> lower(trim(p_customer_name)))
  ) then
    raise exception 'Toutes les commandes doivent être livrées et appartenir au même client' using errcode = '22023';
  end if;

  if exists (
    select 1
    from jsonb_array_elements(p_source_data->'orders') s(value)
    left join public.cv_orders o on o.id=s.value->>'id'
    where o.id is null or not (o.id=any(p_order_ids))
      or s.value->>'number' is distinct from o.number
      or round(coalesce(nullif(s.value->>'totalTTC','')::numeric,-1),2) <> round(o.total_ttc,2)
      or coalesce(s.value->'lines','null'::jsonb) is distinct from coalesce(o.source_data->'lines','null'::jsonb)
  ) then
    raise exception 'Une commande a changé depuis son affichage. Rechargez la caisse.' using errcode = '40001';
  end if;

  if (select count(distinct s.value->>'id') from jsonb_array_elements(p_source_data->'orders') s(value)) <> cardinality(p_order_ids)
     or (select count(distinct a.value->>'orderId') from jsonb_array_elements(p_allocations) a(value)) <> cardinality(p_order_ids)
     or exists(select 1 from jsonb_array_elements(p_allocations) a(value) where not ((a.value->>'orderId')=any(p_order_ids))) then
    raise exception 'Les commandes et les lignes sélectionnées ne correspondent pas' using errcode = '22023';
  end if;

  -- Validate each requested slice against the canonical order line and all earlier invoices.
  for v_allocation in select value from jsonb_array_elements(p_allocations)
  loop
    v_order_id := v_allocation->>'orderId';
    v_line_id := v_allocation->>'orderLineId';
    v_source_quantity := round((v_allocation->>'allocatedSourceQuantity')::numeric,6);
    v_display_quantity := round((v_allocation->>'quantity')::numeric,6);
    v_amount := round((v_allocation->>'amount')::numeric,2);

    select l.line_type,coalesce(l.quantity,l.pieces),
      case when l.line_type='glass'
        then (coalesce(l.width_mm,0)+20)*(coalesce(l.height_mm,0)+20)/1000000*coalesce(l.quantity,l.pieces,0)
        else coalesce(l.quantity,l.pieces)
      end,
      round(case when l.line_type='glass'
        then (coalesce(l.width_mm,0)+20)*(coalesce(l.height_mm,0)+20)/1000000
          * coalesce(l.quantity,l.pieces,0)*coalesce(l.price_per_m2,0)
        else coalesce(l.quantity,l.pieces,0)*coalesce(l.unit_price,0)
      end,2)
      + case when l.id=(
        select l2.id from public.cv_order_lines l2
        where l2.order_id=l.order_id
          and round(case when l2.line_type='glass'
            then (coalesce(l2.width_mm,0)+20)*(coalesce(l2.height_mm,0)+20)/1000000
              * coalesce(l2.quantity,l2.pieces,0)*coalesce(l2.price_per_m2,0)
            else coalesce(l2.quantity,l2.pieces,0)*coalesce(l2.unit_price,0)
          end,2)>0
        order by case l2.line_type when 'glass' then 1 when 'service' then 2 else 3 end desc,l2.position desc
        limit 1
      ) then round(o.total_ttc-(
        select coalesce(sum(round(case when l3.line_type='glass'
          then (coalesce(l3.width_mm,0)+20)*(coalesce(l3.height_mm,0)+20)/1000000
            * coalesce(l3.quantity,l3.pieces,0)*coalesce(l3.price_per_m2,0)
          else coalesce(l3.quantity,l3.pieces,0)*coalesce(l3.unit_price,0)
        end,2)),0)
        from public.cv_order_lines l3 where l3.order_id=l.order_id
      ),2) else 0 end
    into v_line_type,v_original_source_quantity,v_original_display_quantity,v_original_amount
    from public.cv_order_lines l
    join public.cv_orders o on o.id=l.order_id
    where l.id=v_line_id and l.order_id=v_order_id
    for update of l;

    if not found or v_source_quantity <= 0 or v_display_quantity <= 0 or v_amount <= 0
       or v_line_type is distinct from (v_allocation->>'lineKind') then
      raise exception 'Ligne de commande invalide' using errcode = '22023';
    end if;

    select coalesce(sum(a.source_quantity),0),coalesce(sum(a.amount_ttc),0)
      into v_existing_source_quantity,v_existing_amount
    from public.cv_customer_invoice_line_allocations a
    where a.order_line_id=v_line_id;

    v_remaining_source_quantity := round(v_original_source_quantity-v_existing_source_quantity,6);
    v_remaining_amount := round(v_original_amount-v_existing_amount,2);
    if v_source_quantity > v_remaining_source_quantity+0.000001 or v_amount > v_remaining_amount+0.001 then
      raise exception 'Une partie de cette ligne a déjà été facturée. Rechargez la caisse.' using errcode = '23505';
    end if;

    if v_source_quantity >= v_remaining_source_quantity-0.000001 then
      v_expected_amount := v_remaining_amount;
    else
      v_expected_amount := round(v_original_amount*v_source_quantity/nullif(v_original_source_quantity,0),2);
    end if;
    v_expected_display_quantity := round(v_original_display_quantity*v_source_quantity/nullif(v_original_source_quantity,0),6);
    if abs(v_amount-v_expected_amount)>0.01 or abs(v_display_quantity-v_expected_display_quantity)>0.00001 then
      raise exception 'La quantité ou le montant partiel ne correspond pas à la ligne originale' using errcode = '22023';
    end if;

    v_total := round(v_total+v_amount,2);
  end loop;

  if v_total <= 0 then
    raise exception 'Le total de la facture doit être supérieur à zéro' using errcode = '22023';
  end if;

  if (select coalesce(sum(round((p->>'amount')::numeric,2)),0) from jsonb_array_elements(p_payments) p) <> v_total then
    raise exception 'Le total des moyens de paiement doit être exactement égal au total de la facture' using errcode = '22023';
  end if;

  if exists (
    select 1 from jsonb_array_elements(p_payments) p
    where coalesce(p->>'method','') not in ('Espèces','Virement','Chèque','Effet')
      or coalesce((p->>'amount')::numeric,0)<=0
      or coalesce(p->>'date','') !~ '^\d{4}-\d{2}-\d{2}$'
      or (p->>'method' in ('Chèque','Effet')
        and (coalesce(trim(p->>'reference'),'')='' or coalesce(p->>'dueDate','') !~ '^\d{4}-\d{2}-\d{2}$'))
  ) then
    raise exception 'Détails du règlement invalides' using errcode = '22023';
  end if;

  loop
    v_invoice_number := 'FA' || nextval('public.cv_customer_invoice_fa_number_seq')::text;
    exit when not exists(select 1 from public.cv_customer_invoices i where i.invoice_number=v_invoice_number)
      and not exists(select 1 from public.cv_documents d where d.document_number=v_invoice_number);
  end loop;

  insert into public.cv_customer_invoices(id,invoice_number,customer_name,invoice_date,total_ttc,source_data)
  values(p_invoice_id,v_invoice_number,trim(p_customer_name),p_invoice_date,v_total,
    p_source_data || jsonb_build_object('id',p_invoice_id,'invoiceNumber',v_invoice_number,
      'invoiceDate',p_invoice_date,'customerName',trim(p_customer_name),'totalTTC',v_total,'orderIds',to_jsonb(p_order_ids)));

  select case when count(*)=1 then min(c.id) else null end into v_customer_id
  from public.cv_customers c where lower(trim(c.name))=lower(trim(p_customer_name));

  insert into public.cv_documents(
    id,document_type,document_number,document_date,status,customer_id,customer_snapshot,
    total_ht,total_tva,total_ttc,source_kind,source_id,source_data,created_at,updated_at
  ) values(
    p_invoice_id::uuid,'facture',v_invoice_number,p_invoice_date,'issued',v_customer_id,
    coalesce(p_source_data->'customer',jsonb_build_object('name',trim(p_customer_name))),
    round(v_total/1.2,2),round(v_total-round(v_total/1.2,2),2),v_total,
    'grouped_customer_invoice',p_invoice_id,
    p_source_data || jsonb_build_object('invoiceNumber',v_invoice_number,'invoiceDate',p_invoice_date,
      'customerName',trim(p_customer_name),'totalTTC',v_total),now(),now()
  );

  insert into public.cv_customer_invoice_orders(invoice_id,order_id,amount_ttc,position)
  select p_invoice_id,a.value->>'orderId',round(sum((a.value->>'amount')::numeric),2),
    array_position(p_order_ids,a.value->>'orderId')
  from jsonb_array_elements(p_allocations) a(value)
  group by a.value->>'orderId';

  v_position := 0;
  for v_allocation in select value from jsonb_array_elements(p_allocations)
  loop
    v_position := v_position+1;
    v_order_id := v_allocation->>'orderId';
    v_line_id := v_allocation->>'orderLineId';
    insert into public.cv_customer_invoice_line_allocations(
      invoice_id,order_id,order_line_id,line_kind,source_quantity,display_quantity,amount_ttc,position,source_data
    )
    select p_invoice_id,v_order_id,l.id,l.line_type,
      round((v_allocation->>'allocatedSourceQuantity')::numeric,6),
      round((v_allocation->>'quantity')::numeric,6),
      round((v_allocation->>'amount')::numeric,2),v_position,
      coalesce(l.source_data,'{}'::jsonb) || jsonb_build_object(
        'partialInvoice',true,'orderNumber',o.number,'allocatedSourceQuantity',(v_allocation->>'allocatedSourceQuantity')::numeric,
        'displayQuantity',(v_allocation->>'quantity')::numeric,'amount',(v_allocation->>'amount')::numeric)
    from public.cv_order_lines l join public.cv_orders o on o.id=l.order_id
    where l.id=v_line_id and l.order_id=v_order_id;

    insert into public.cv_document_lines(
      document_id,line_kind,label,quantity,width_mm,height_mm,unit,unit_price,line_total,position,source_data
    )
    select p_invoice_id::uuid,l.line_type,l.label,
      round((v_allocation->>'quantity')::numeric,6),l.width_mm,l.height_mm,l.unit,
      case when l.line_type='glass' then l.price_per_m2 else l.unit_price end,
      round((v_allocation->>'amount')::numeric,2),v_position,
      coalesce(l.source_data,'{}'::jsonb) || jsonb_build_object(
        'orderNumber',o.number,'orderId',o.id,'partialInvoice',true,
        'sourceQuantity',(v_allocation->>'allocatedSourceQuantity')::numeric)
    from public.cv_order_lines l join public.cv_orders o on o.id=l.order_id
    where l.id=v_line_id and l.order_id=v_order_id;
  end loop;

  for v_payment in select value from jsonb_array_elements(p_payments)
  loop
    v_method := v_payment->>'method';
    v_amount := round((v_payment->>'amount')::numeric,2);
    v_payment_id := coalesce(nullif(v_payment->>'id',''),pg_catalog.gen_random_uuid()::text);
    insert into public.cv_customer_invoice_payments(id,invoice_id,method,amount,status,payment_date,due_date,reference)
    values(v_payment_id,p_invoice_id,v_method,v_amount,
      case when v_method in ('Chèque','Effet') then 'pending' else 'confirmed' end,
      (v_payment->>'date')::date,nullif(v_payment->>'dueDate','')::date,nullif(v_payment->>'reference',''));

    v_remaining := v_amount;
    for v_order_alloc in
      select io.order_id,io.amount_ttc,
        coalesce((select sum(a.amount) from public.cv_customer_invoice_payment_allocations a
          join public.cv_customer_invoice_payments ep on ep.id=a.payment_id
          where a.invoice_id=io.invoice_id and a.order_id=io.order_id
            and ep.status is distinct from 'cancelled'),0) already_allocated
      from public.cv_customer_invoice_orders io
      where io.invoice_id=p_invoice_id order by io.position
    loop
      v_available := greatest(0,v_order_alloc.amount_ttc-v_order_alloc.already_allocated);
      v_alloc := least(v_remaining,v_available);
      if v_alloc>0 then
        insert into public.cv_customer_invoice_payment_allocations(payment_id,invoice_id,order_id,amount)
        values(v_payment_id,p_invoice_id,v_order_alloc.order_id,v_alloc);
        v_remaining := round(v_remaining-v_alloc,2);
      end if;
      exit when v_remaining<=0;
    end loop;
    if v_remaining>0.001 then
      raise exception 'Impossible de répartir le règlement sur les commandes' using errcode='22023';
    end if;
    v_count := v_count+1;
  end loop;

  return query select p_invoice_id,v_invoice_number,v_total,v_count;
end;
$function$;

