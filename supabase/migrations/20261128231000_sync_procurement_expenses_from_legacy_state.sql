create or replace function public.sync_cv_procurement_from_workshop_state()
returns trigger language plpgsql security definer set search_path=public as $$
declare i jsonb; l jsonb; p jsonb; e jsonb; supplier_key text; pos integer;
begin
  for i in select value from jsonb_array_elements(coalesce(new.payload->'supplierInvoices','[]'::jsonb)) loop
    if coalesce(i->>'id','')='' then continue; end if;
    supplier_key := lower(trim(coalesce(i->>'supplier','')));
    if supplier_key<>'' then
      insert into cv_suppliers(id,name,source_data) values(supplier_key,trim(i->>'supplier'),jsonb_build_object('legacySupplierName',trim(i->>'supplier')))
      on conflict(id) do update set name=excluded.name;
    end if;
    insert into cv_supplier_invoices(id,supplier_id,supplier_name_snapshot,invoice_number,invoice_date,category,total_ht,total_tva,total_ttc,paid_amount,payment_method,discount_percent,cheque_number,cheque_date,source_data)
    values(i->>'id',nullif(supplier_key,''),coalesce(i->>'supplier',''),i->>'invoiceNumber',
      case when coalesce(i->>'date','') ~ '^\\d{4}-\\d{2}-\\d{2}$' then (i->>'date')::date else null end,
      i->>'category',nullif(i->>'totalHT','')::numeric,nullif(i->>'totalTVA','')::numeric,
      nullif(i->>'totalTTC','')::numeric,nullif(i->>'paidAmount','')::numeric,i->>'paymentMethod',
      nullif(i->>'discountPercent','')::numeric,i->>'chequeNumber',
      case when coalesce(i->>'chequeDate','') ~ '^\\d{4}-\\d{2}-\\d{2}$' then (i->>'chequeDate')::date else null end,i)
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
    for p in select value from jsonb_array_elements(coalesce(i->'payments','[]'::jsonb)) loop
      if coalesce(p->>'id','')='' then continue; end if;
      insert into cv_supplier_payments(id,supplier_invoice_id,payment_date,amount,method,status,reference,source_data)
      values(p->>'id',i->>'id',
        case when coalesce(p->>'date','') ~ '^\\d{4}-\\d{2}-\\d{2}$' then (p->>'date')::date else null end,
        coalesce(nullif(p->>'amount','')::numeric,0),p->>'method',p->>'status',coalesce(p->>'reference',p->>'chequeNumber'),p);
    end loop;
  end loop;
  for e in select value from jsonb_array_elements(coalesce(new.payload->'expenses','[]'::jsonb)) loop
    if coalesce(e->>'id','')='' then continue; end if;
    insert into cv_expenses(id,name,category,amount,frequency,start_date,payment_method,source_data)
    values(e->>'id',coalesce(e->>'name',''),e->>'category',coalesce(nullif(e->>'amount','')::numeric,0),e->>'frequency',
      case when coalesce(e->>'startDate','') ~ '^\\d{4}-\\d{2}-\\d{2}$' then (e->>'startDate')::date else null end,
      e->>'paymentMethod',e)
    on conflict(id) do update set name=excluded.name,category=excluded.category,amount=excluded.amount,
      frequency=excluded.frequency,start_date=excluded.start_date,payment_method=excluded.payment_method,source_data=excluded.source_data;
  end loop;
  return new;
end $$;
drop trigger if exists sync_cv_procurement_after_workshop_state on public.workshop_state;
create trigger sync_cv_procurement_after_workshop_state after insert or update of payload on public.workshop_state
for each row execute function public.sync_cv_procurement_from_workshop_state();
update public.workshop_state set payload=payload where id=1;
