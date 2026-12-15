alter table public.cv_customer_invoice_payments
  drop constraint if exists cv_customer_invoice_payments_status_check;
alter table public.cv_customer_invoice_payments
  add constraint cv_customer_invoice_payments_status_check
  check (status = any (array['pending'::text,'confirmed'::text,'cancelled'::text,'rejected'::text]));

create or replace function public.cv_update_grouped_customer_invoice_payment(p_payment_id text,p_action text)
returns table(payment_id text,invoice_id text,status text,amount numeric)
language plpgsql
security definer
set search_path to ''
as $function$
declare
  v_invoice_id text;
  v_status text;
  v_amount numeric(14,2);
  v_method text;
begin
  if auth.uid() is null
     or coalesce(auth.jwt() -> 'app_metadata' ->> 'role','') <> 'admin'
     or coalesce(auth.jwt() -> 'app_metadata' ->> 'application','') <> 'cairo-verre' then
    raise exception 'Admin access required' using errcode='42501';
  end if;
  if coalesce(trim(p_payment_id),'')='' or coalesce(p_action,'') not in ('confirmed','rejected','delete') then
    raise exception 'Action de règlement invalide' using errcode='22023';
  end if;

  select p.invoice_id into v_invoice_id
  from public.cv_customer_invoice_payments p where p.id=p_payment_id;
  if not found then raise exception 'Règlement introuvable' using errcode='P0002'; end if;

  perform i.id from public.cv_customer_invoices i where i.id=v_invoice_id for update;

  select p.status,p.amount,p.method into v_status,v_amount,v_method
  from public.cv_customer_invoice_payments p
  where p.id=p_payment_id and p.invoice_id=v_invoice_id for update;
  if not found then raise exception 'Règlement introuvable' using errcode='P0002'; end if;

  if p_action='confirmed' then
    if v_status='pending' then
      update public.cv_customer_invoice_payments set status='confirmed' where id=p_payment_id;
      v_status:='confirmed';
    elsif v_status is distinct from 'confirmed' then
      raise exception 'Ce règlement ne peut plus être confirmé' using errcode='22023';
    end if;
  elsif p_action='rejected' then
    if v_status<>'pending' or v_method not in ('Chèque','Effet') then
      raise exception 'Seul un chèque ou effet en attente peut être marqué rejeté' using errcode='22023';
    end if;
    update public.cv_customer_invoice_payments set status='rejected' where id=p_payment_id;
    v_status:='rejected';
  else
    delete from public.cv_customer_invoice_payments where id=p_payment_id;
    v_status:='deleted';
  end if;

  return query select p_payment_id,v_invoice_id,v_status,v_amount;
end;
$function$;

create or replace function public.cv_add_grouped_customer_invoice_payments(p_invoice_id text,p_payments jsonb)
returns table(invoice_id text,invoice_number text,total_ttc numeric,remaining_ttc numeric)
language plpgsql
security definer
set search_path to ''
as $function$
declare
  v_invoice_number text;
  v_total numeric(14,2);
  v_active_total numeric(14,2);
  v_due numeric(14,2);
  v_new_total numeric(14,2);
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
     or coalesce(auth.jwt() -> 'app_metadata' ->> 'role','') <> 'admin'
     or coalesce(auth.jwt() -> 'app_metadata' ->> 'application','') <> 'cairo-verre' then
    raise exception 'Admin access required' using errcode='42501';
  end if;
  if coalesce(trim(p_invoice_id),'')='' or coalesce(jsonb_typeof(p_payments),'')<>'array'
     or jsonb_array_length(p_payments) not between 1 and 2 then
    raise exception 'Informations de règlement invalides' using errcode='22023';
  end if;

  select i.invoice_number,i.total_ttc into v_invoice_number,v_total
  from public.cv_customer_invoices i where i.id=p_invoice_id for update;
  if not found then raise exception 'Facture introuvable' using errcode='P0002'; end if;

  select coalesce(sum(p.amount),0) into v_active_total
  from public.cv_customer_invoice_payments p
  where p.invoice_id=p_invoice_id and p.status not in ('cancelled','rejected');
  v_due := round(v_total-v_active_total,2);
  if v_due<=0 then raise exception 'Cette facture est déjà réglée' using errcode='22023'; end if;

  select coalesce(sum(round((p->>'amount')::numeric,2)),0) into v_new_total
  from jsonb_array_elements(p_payments) p;
  if v_new_total<=0 or v_new_total>v_due then
    raise exception 'Le règlement dépasse le reste à payer de la facture' using errcode='22023';
  end if;

  if exists(
    select 1 from jsonb_array_elements(p_payments) p
    where coalesce(p->>'method','') not in ('Espèces','Virement','Chèque','Effet')
      or coalesce((p->>'amount')::numeric,0)<=0
      or coalesce(p->>'date','') !~ '^\d{4}-\d{2}-\d{2}$'
      or (p->>'method' in ('Chèque','Effet')
        and (coalesce(trim(p->>'reference'),'')='' or coalesce(p->>'dueDate','') !~ '^\d{4}-\d{2}-\d{2}$'))
  ) then
    raise exception 'Détails du règlement invalides' using errcode='22023';
  end if;

  for v_payment in select value from jsonb_array_elements(p_payments)
  loop
    v_method:=v_payment->>'method';
    v_amount:=round((v_payment->>'amount')::numeric,2);
    v_payment_id:=coalesce(nullif(v_payment->>'id',''),pg_catalog.gen_random_uuid()::text);
    insert into public.cv_customer_invoice_payments(id,invoice_id,method,amount,status,payment_date,due_date,reference)
    values(v_payment_id,p_invoice_id,v_method,v_amount,
      case when v_method in ('Chèque','Effet') then 'pending' else 'confirmed' end,
      (v_payment->>'date')::date,nullif(v_payment->>'dueDate','')::date,nullif(v_payment->>'reference',''));

    v_remaining_payment:=v_amount;
    for v_alloc_order in
      select io.order_id,io.amount_ttc,
        coalesce((select sum(a.amount) from public.cv_customer_invoice_payment_allocations a
          join public.cv_customer_invoice_payments ep on ep.id=a.payment_id
          where a.invoice_id=io.invoice_id and a.order_id=io.order_id
            and ep.status not in ('cancelled','rejected')),0) already_allocated
      from public.cv_customer_invoice_orders io
      where io.invoice_id=p_invoice_id order by io.position
    loop
      v_available:=greatest(0,v_alloc_order.amount_ttc-v_alloc_order.already_allocated);
      v_alloc:=least(v_remaining_payment,v_available);
      if v_alloc>0 then
        insert into public.cv_customer_invoice_payment_allocations(payment_id,invoice_id,order_id,amount)
        values(v_payment_id,p_invoice_id,v_alloc_order.order_id,v_alloc);
        v_remaining_payment:=round(v_remaining_payment-v_alloc,2);
      end if;
      exit when v_remaining_payment<=0;
    end loop;
    if v_remaining_payment>0.001 then
      raise exception 'Impossible de répartir le règlement sur les commandes' using errcode='22023';
    end if;
  end loop;

  return query select p_invoice_id,v_invoice_number,v_total,round(v_due-v_new_total,2);
end;
$function$;


revoke all on function public.cv_update_grouped_customer_invoice_payment(text,text) from public;
grant execute on function public.cv_update_grouped_customer_invoice_payment(text,text) to authenticated;
