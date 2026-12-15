insert into public.cv_suppliers(id,name,source_data)
select lower(trim(v.name)), trim(v.name), jsonb_build_object('legacySupplierName', trim(v.name))
from (values
  ('GCMS ACCESSOIRES'),
  ('BATI VERRE'),
  ('DETROIT GLASS'),
  ('GLAS COM'),
  ('LEHNIN'),
  ('ORIMEX'),
  ('STE R-VERRE'),
  ('ZAJKOM')
) as v(name)
where not exists (
  select 1 from public.cv_suppliers existing
  where lower(trim(existing.name)) = lower(trim(v.name))
)
on conflict (id) do nothing;

CREATE OR REPLACE FUNCTION public.sync_cv_procurement_from_payload(p_payload jsonb)
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare i jsonb; l jsonb; p jsonb; e jsonb; supplier_key text; pos integer;
begin
  for i in select value from jsonb_array_elements(coalesce(p_payload->'supplierInvoices','[]'::jsonb)) loop
    if coalesce(i->>'id','')='' then continue; end if;
    supplier_key := lower(trim(coalesce(i->>'supplier','')));
    if supplier_key<>'' then
      insert into cv_suppliers(id,name,source_data) values(supplier_key,trim(i->>'supplier'),jsonb_build_object('legacySupplierName',trim(i->>'supplier')))
      on conflict(id) do update set name=excluded.name;
    end if;
    insert into cv_supplier_invoices(id,supplier_id,supplier_name_snapshot,invoice_number,invoice_date,category,total_ht,total_tva,total_ttc,paid_amount,payment_method,discount_percent,cheque_number,cheque_date,source_data)
    values(i->>'id',nullif(supplier_key,''),coalesce(i->>'supplier',''),i->>'invoiceNumber',
      case when coalesce(i->>'date','') ~ '^[0-9]{4}-[0-9]{2}-[0-9]{2}$' then (i->>'date')::date else null end,
      i->>'category',nullif(i->>'totalHT','')::numeric,nullif(i->>'totalTVA','')::numeric,
      nullif(i->>'totalTTC','')::numeric,nullif(i->>'paidAmount','')::numeric,i->>'paymentMethod',
      nullif(i->>'discountPercent','')::numeric,i->>'chequeNumber',
      case when coalesce(i->>'chequeDate','') ~ '^[0-9]{4}-[0-9]{2}-[0-9]{2}$' then (i->>'chequeDate')::date else null end,i)
    on conflict(id) do update set supplier_id=excluded.supplier_id,supplier_name_snapshot=excluded.supplier_name_snapshot,
      invoice_number=excluded.invoice_number,invoice_date=excluded.invoice_date,category=excluded.category,
      total_ht=excluded.total_ht,total_tva=excluded.total_tva,total_ttc=excluded.total_ttc,
      paid_amount=excluded.paid_amount,payment_method=excluded.payment_method,discount_percent=excluded.discount_percent,
      cheque_number=excluded.cheque_number,cheque_date=excluded.cheque_date,source_data=excluded.source_data;
    delete from cv_supplier_invoice_lines where supplier_invoice_id=i->>'id';
    pos:=0;
    for l in select value from jsonb_array_elements(coalesce(i->'lines','[]'::jsonb)) loop
      insert into cv_supplier_invoice_lines(supplier_invoice_id,kind,label,width_mm,height_mm,quantity,unit,unit_price,position,source_data)
      values(i->>'id',coalesce(l->>'kind','other'),coalesce(l->>'label',''),nullif(l->>'widthMm','')::numeric,
        nullif(l->>'heightMm','')::numeric,nullif(l->>'quantity','')::numeric,l->>'unit',
        nullif(l->>'unitPrice','')::numeric,pos,l);
      pos:=pos+1;
    end loop;
    delete from cv_supplier_payments where supplier_invoice_id=i->>'id';
    pos:=0;
    for p in select value from jsonb_array_elements(coalesce(i->'payments','[]'::jsonb)) loop
      if coalesce(p->>'id','')='' then continue; end if;
      pos:=pos+1;
      insert into cv_supplier_payments(id,supplier_invoice_id,position,payment_date,due_date,amount,method,status,reference,source_data)
      values(p->>'id',i->>'id',pos,
        case when coalesce(p->>'date','') ~ '^[0-9]{4}-[0-9]{2}-[0-9]{2}$' then (p->>'date')::date else null end,
        case when coalesce(p->>'dueDate','') ~ '^[0-9]{4}-[0-9]{2}-[0-9]{2}$' then (p->>'dueDate')::date else null end,
        coalesce(nullif(p->>'amount','')::numeric,0),p->>'method',p->>'status',coalesce(p->>'reference',p->>'chequeNumber'),p);
    end loop;
  end loop;
  for e in select value from jsonb_array_elements(coalesce(p_payload->'expenses','[]'::jsonb)) loop
    if coalesce(e->>'id','')='' then continue; end if;
    insert into cv_expenses(id,name,category,amount,frequency,start_date,payment_method,source_data)
    values(e->>'id',coalesce(e->>'name',''),e->>'category',coalesce(nullif(e->>'amount','')::numeric,0),e->>'frequency',
      case when coalesce(e->>'startDate','') ~ '^[0-9]{4}-[0-9]{2}-[0-9]{2}$' then (e->>'startDate')::date else null end,
      e->>'paymentMethod',e)
    on conflict(id) do update set name=excluded.name,category=excluded.category,amount=excluded.amount,
      frequency=excluded.frequency,start_date=excluded.start_date,payment_method=excluded.payment_method,source_data=excluded.source_data;
  end loop;

  delete from cv_supplier_invoices existing
  where not exists (
    select 1 from jsonb_array_elements(coalesce(p_payload->'supplierInvoices','[]'::jsonb)) item(value)
    where item.value->>'id' = existing.id
  );
  delete from cv_expenses existing
  where not exists (
    select 1 from jsonb_array_elements(coalesce(p_payload->'expenses','[]'::jsonb)) item(value)
    where item.value->>'id' = existing.id
  );
  -- Supplier directory entries are independent of purchase invoices and must persist.
  return;
end $function$
;

CREATE OR REPLACE FUNCTION public.cv_add_supplier_payment(p_invoice_id text, p_payment jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
 SET search_path TO ''
AS $function$
declare
  v_invoice public.cv_supplier_invoices%rowtype;
  v_existing public.cv_supplier_payments%rowtype;
  v_amount numeric(14,2);
  v_paid numeric(14,2);
  v_payment_id text;
  v_status text;
  v_method text;
begin
  if auth.uid() is null
     or coalesce(auth.jwt() -> 'app_metadata' ->> 'role', '') <> 'admin'
     or coalesce(auth.jwt() -> 'app_metadata' ->> 'application', '') <> 'cairo-verre' then
    raise exception 'Admin access required' using errcode = '42501';
  end if;

  if jsonb_typeof(p_payment) <> 'object'
     or nullif(p_payment->>'id','') is null
     or nullif(p_payment->>'date','') is null
     or nullif(p_payment->>'method','') is null
     or nullif(p_payment->>'amount','') is null then
    raise exception 'Invalid supplier payment' using errcode = '22023';
  end if;

  v_payment_id := p_payment->>'id';
  v_amount := (p_payment->>'amount')::numeric;
  v_status := coalesce(p_payment->>'status','confirmed');
  v_method := p_payment->>'method';

  if v_amount <= 0 or v_status not in ('pending','confirmed','cancelled')
     or v_method not in ('Espèces','Virement','Chèque','Effet')
     or (v_method in ('Chèque','Effet') and
         (nullif(p_payment->>'reference','') is null or nullif(p_payment->>'dueDate','') is null)) then
    raise exception 'Invalid supplier payment values' using errcode = '22023';
  end if;

  select * into v_invoice
  from public.cv_supplier_invoices
  where id = p_invoice_id
  for update;

  if not found then
    raise exception 'Supplier invoice not found' using errcode = 'P0002';
  end if;

  select * into v_existing
  from public.cv_supplier_payments
  where id = v_payment_id;

  if found then
    if v_existing.supplier_invoice_id = p_invoice_id
       and v_existing.source_data = p_payment then
      return v_existing.source_data;
    end if;
    raise exception 'Supplier payment idempotency key conflict' using errcode = '23505';
  end if;

  if coalesce(v_invoice.paid_amount,0) > 0.009
     or exists (
       select 1 from public.cv_supplier_payments existing_payment
       where existing_payment.supplier_invoice_id = p_invoice_id
         and existing_payment.status in ('pending','confirmed')
     ) then
    raise exception 'A supplier invoice can have only one payment' using errcode = '22023';
  end if;

  select coalesce(v_invoice.paid_amount,0) +
         coalesce(sum(p.amount) filter (where p.status in ('pending','confirmed')),0)
  into v_paid
  from public.cv_supplier_payments p
  where p.supplier_invoice_id = p_invoice_id;

  if v_paid + v_amount > coalesce(v_invoice.total_ttc,0) + 0.009 then
    raise exception 'Payment exceeds supplier invoice balance' using errcode = '22023';
  end if;

  insert into public.cv_supplier_payments
    (id, supplier_invoice_id, payment_date, amount, method, status, reference, source_data)
  values
    (v_payment_id, p_invoice_id, (p_payment->>'date')::date, v_amount,
     v_method, v_status, coalesce(p_payment->>'reference',p_payment->>'chequeNumber'),
     p_payment);

  return p_payment;
end;
$function$
;
