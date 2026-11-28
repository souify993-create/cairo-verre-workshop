-- Preserve the exact order of nested arrays when rebuilding the legacy UI model.
alter table public.cv_order_payments add column if not exists position integer not null default 0;
alter table public.cv_order_refunds add column if not exists position integer not null default 0;
alter table public.cv_order_avoirs add column if not exists position integer not null default 0;
alter table public.cv_supplier_payments add column if not exists position integer not null default 0;
alter table public.cv_employee_attendance add column if not exists position integer not null default 0;
alter table public.cv_employee_advances add column if not exists position integer not null default 0;
alter table public.cv_employee_salary_payments add column if not exists position integer not null default 0;

create or replace function public.sync_cv_orders_from_workshop_state()
returns trigger language plpgsql security definer set search_path = ''
as $$
declare
  o jsonb; line jsonb; payment jsonb; refund jsonb; avoir jsonb; accessory jsonb;
  order_key text; idx integer; customer_key text; customer_matches integer;
begin
  if jsonb_typeof(new.payload -> 'orders') <> 'array' then
    raise exception 'Invalid orders collection' using errcode = '22023';
  end if;
  for o in select value from jsonb_array_elements(new.payload -> 'orders') loop
    order_key := o ->> 'id';
    if coalesce(order_key,'') = '' then continue; end if;
    customer_key := null;
    select count(*), min(c.id) into customer_matches, customer_key
    from public.cv_customers c where lower(trim(c.name))=lower(trim(coalesce(o->>'customer','')));
    if customer_matches <> 1 then customer_key := null; end if;
    insert into public.cv_orders(id,number,customer_id,customer_name,status,total_ttc,created_at,updated_at,source_data)
    values(order_key,coalesce(o->>'number',order_key),customer_key,coalesce(o->>'customer','Client inconnu'),
      coalesce(o->>'status','draft'),coalesce(nullif(o->>'totalTTC','')::numeric,0),
      nullif(o->>'createdAt','')::timestamptz,nullif(o->>'updatedAt','')::timestamptz,o)
    on conflict(id) do update set number=excluded.number,customer_id=excluded.customer_id,
      customer_name=excluded.customer_name,status=excluded.status,total_ttc=excluded.total_ttc,
      created_at=excluded.created_at,updated_at=excluded.updated_at,source_data=excluded.source_data;

    delete from public.cv_order_lines where order_id=order_key;
    delete from public.cv_order_accessories where order_id=order_key;
    delete from public.cv_order_payments where order_id=order_key;
    delete from public.cv_order_refunds where order_id=order_key;
    delete from public.cv_order_avoirs where order_id=order_key;

    idx:=0;
    for line in select value from jsonb_array_elements(coalesce(o#>'{lines,glass}','[]'::jsonb)) loop
      idx:=idx+1;
      insert into public.cv_order_lines(id,order_id,line_type,position,label,width_mm,height_mm,quantity,pieces,unit,price_per_m2,unit_price,group_id,source_data)
      values(order_key||':glass:'||idx,order_key,'glass',idx,coalesce(line->>'label','Verre'),
        nullif(line->>'widthMm','')::numeric,nullif(line->>'heightMm','')::numeric,
        nullif(line->>'quantity','')::numeric,nullif(line->>'pieces','')::numeric,
        coalesce(line->>'unit','m²'),nullif(line->>'pricePerM2','')::numeric,
        nullif(line->>'unitPrice','')::numeric,line->>'groupId',line);
    end loop;
    idx:=0;
    for line in select value from jsonb_array_elements(coalesce(o#>'{lines,services}','[]'::jsonb)) loop
      idx:=idx+1;
      insert into public.cv_order_lines(id,order_id,line_type,position,label,width_mm,height_mm,quantity,pieces,unit,price_per_m2,unit_price,group_id,source_data)
      values(order_key||':service:'||idx,order_key,'service',idx,coalesce(line->>'name',line->>'label','Service'),
        nullif(line->>'widthMm','')::numeric,nullif(line->>'heightMm','')::numeric,
        nullif(line->>'quantity','')::numeric,nullif(line->>'pieces','')::numeric,line->>'unit',
        nullif(line->>'pricePerM2','')::numeric,nullif(line->>'unitPrice','')::numeric,line->>'groupId',line);
    end loop;
    idx:=0;
    for line in select value from jsonb_array_elements(coalesce(o#>'{lines,accessories}','[]'::jsonb)) loop
      idx:=idx+1;
      insert into public.cv_order_lines(id,order_id,line_type,position,label,width_mm,height_mm,quantity,pieces,unit,price_per_m2,unit_price,group_id,source_data)
      values(order_key||':accessory:'||idx,order_key,'accessory',idx,coalesce(line->>'label',line->>'name','Accessoire'),
        nullif(line->>'widthMm','')::numeric,nullif(line->>'heightMm','')::numeric,
        nullif(line->>'quantity','')::numeric,nullif(line->>'pieces','')::numeric,
        coalesce(line->>'unit','unité'),nullif(line->>'pricePerM2','')::numeric,
        nullif(line->>'unitPrice','')::numeric,line->>'groupId',line);
    end loop;
    idx:=0;
    for accessory in select value from jsonb_array_elements(coalesce(o->'accessories','[]'::jsonb)) loop
      idx:=idx+1;
      insert into public.cv_order_accessories(id,order_id,accessory_id,label,quantity,position,source_data)
      values(order_key||':stock-accessory:'||idx,order_key,coalesce(accessory->>'accessoryId',accessory->>'id','accessoire-inconnu'),
        coalesce(accessory->>'label','Accessoire'),coalesce(nullif(accessory->>'quantity','')::numeric,0),idx,accessory);
    end loop;
    idx:=0;
    for payment in select value from jsonb_array_elements(coalesce(o->'payments','[]'::jsonb)) loop
      idx:=idx+1;
      insert into public.cv_order_payments(id,order_id,position,method,amount,status,payment_date,due_date,reference,source_data)
      values(coalesce(payment->>'id',order_key||':payment:'||md5(payment::text)),order_key,idx,coalesce(payment->>'method','Inconnu'),
        coalesce(nullif(payment->>'amount','')::numeric,0),coalesce(payment->>'status','confirmed'),
        nullif(payment->>'date','')::date,nullif(payment->>'dueDate','')::date,payment->>'reference',payment)
      on conflict(id) do update set order_id=excluded.order_id,position=excluded.position,method=excluded.method,
        amount=excluded.amount,status=excluded.status,payment_date=excluded.payment_date,due_date=excluded.due_date,
        reference=excluded.reference,source_data=excluded.source_data;
    end loop;
    idx:=0;
    for refund in select value from jsonb_array_elements(coalesce(o->'refunds','[]'::jsonb)) loop
      idx:=idx+1;
      insert into public.cv_order_refunds(id,order_id,position,method,amount,status,refund_date,source_data)
      values(coalesce(refund->>'id',order_key||':refund:'||md5(refund::text)),order_key,idx,coalesce(refund->>'method','Inconnu'),
        coalesce(nullif(refund->>'amount','')::numeric,0),coalesce(refund->>'status','confirmed'),nullif(refund->>'date','')::date,refund)
      on conflict(id) do update set order_id=excluded.order_id,position=excluded.position,method=excluded.method,
        amount=excluded.amount,status=excluded.status,refund_date=excluded.refund_date,source_data=excluded.source_data;
    end loop;
    idx:=0;
    for avoir in select value from jsonb_array_elements(coalesce(o->'avoirs','[]'::jsonb)) loop
      idx:=idx+1;
      insert into public.cv_order_avoirs(id,order_id,position,amount,avoir_date,status,source_data)
      values(coalesce(avoir->>'id',order_key||':avoir:'||md5(avoir::text)),order_key,idx,
        coalesce(nullif(avoir->>'amount','')::numeric,0),coalesce(nullif(avoir->>'date','')::date,current_date),
        coalesce(avoir->>'status','confirmed'),avoir)
      on conflict(id) do update set order_id=excluded.order_id,position=excluded.position,amount=excluded.amount,
        avoir_date=excluded.avoir_date,status=excluded.status,source_data=excluded.source_data;
    end loop;
  end loop;
  delete from public.cv_orders existing where not exists (
    select 1 from jsonb_array_elements(new.payload->'orders') item(value) where item.value->>'id'=existing.id
  );
  return new;
end;
$$;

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
  for e in select value from jsonb_array_elements(coalesce(new.payload->'expenses','[]'::jsonb)) loop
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
    select 1 from jsonb_array_elements(coalesce(new.payload->'supplierInvoices','[]'::jsonb)) item(value)
    where item.value->>'id' = existing.id
  );
  delete from cv_expenses existing
  where not exists (
    select 1 from jsonb_array_elements(coalesce(new.payload->'expenses','[]'::jsonb)) item(value)
    where item.value->>'id' = existing.id
  );
  delete from cv_suppliers s
  where not exists (select 1 from cv_supplier_invoices i where i.supplier_id=s.id);
  return new;
end $$;

create or replace function public.sync_cv_payroll_from_workshop_state()
returns trigger language plpgsql security definer set search_path=public as $$
declare e jsonb; p jsonb; a jsonb; pos integer;
begin
  for e in select value from jsonb_array_elements(coalesce(new.payload->'employees','[]'::jsonb)) loop
    if coalesce(e->>'id','')='' then continue; end if;
    insert into cv_employees(id,name,phone,weekly_salary,active,source_data)
    values(e->>'id',coalesce(e->>'name',''),e->>'phone',coalesce(nullif(e->>'weeklySalary','')::numeric,0),coalesce((e->>'active')::boolean,true),e)
    on conflict(id) do update set name=excluded.name,phone=excluded.phone,weekly_salary=excluded.weekly_salary,active=excluded.active,source_data=excluded.source_data;
  end loop;
  for p in select value from jsonb_array_elements(coalesce(new.payload->'payrollWeeks','[]'::jsonb)) loop
    if coalesce(p->>'id','')='' or coalesce(p->>'weekStart','')='' then continue; end if;
    insert into cv_payroll_weeks(id,employee_id,week_start,source_data) values(p->>'id',p->>'employeeId',(p->>'weekStart')::date,p)
    on conflict(id) do update set employee_id=excluded.employee_id,week_start=excluded.week_start,source_data=excluded.source_data;
    delete from cv_employee_attendance where payroll_week_id=p->>'id';
    pos:=0;
    for a in select value from jsonb_array_elements(coalesce(p->'attendance','[]'::jsonb)) loop
      if coalesce(a->>'date','') !~ '^[0-9]{4}-[0-9]{2}-[0-9]{2}$' then continue; end if;
      pos:=pos+1;
      insert into cv_employee_attendance(payroll_week_id,attendance_date,hours,position,source_data)
      values(p->>'id',(a->>'date')::date,coalesce(nullif(a->>'hours','')::numeric,0),pos,a)
      on conflict(payroll_week_id,attendance_date) do update set hours=excluded.hours,position=excluded.position,source_data=excluded.source_data;
    end loop;
    delete from cv_employee_advances where payroll_week_id=p->>'id';
    pos:=0;
    for a in select value from jsonb_array_elements(coalesce(p->'advances','[]'::jsonb)) loop
      if coalesce(a->>'id','')='' then continue; end if;
      pos:=pos+1;
      insert into cv_employee_advances(id,payroll_week_id,payment_date,amount,method,position,source_data)
      values(a->>'id',p->>'id',case when coalesce(a->>'date','') ~ '^[0-9]{4}-[0-9]{2}-[0-9]{2}$' then (a->>'date')::date else null end,
        coalesce(nullif(a->>'amount','')::numeric,0),a->>'method',pos,a);
    end loop;
    delete from cv_employee_salary_payments where payroll_week_id=p->>'id';
    pos:=0;
    for a in select value from jsonb_array_elements(coalesce(p->'salaryPayments','[]'::jsonb)) loop
      if coalesce(a->>'id','')='' then continue; end if;
      pos:=pos+1;
      insert into cv_employee_salary_payments(id,payroll_week_id,payment_date,amount,method,position,source_data)
      values(a->>'id',p->>'id',case when coalesce(a->>'date','') ~ '^[0-9]{4}-[0-9]{2}-[0-9]{2}$' then (a->>'date')::date else null end,
        coalesce(nullif(a->>'amount','')::numeric,0),a->>'method',pos,a);
    end loop;
  end loop;

  delete from cv_payroll_weeks existing
  where not exists (
    select 1 from jsonb_array_elements(coalesce(new.payload->'payrollWeeks','[]'::jsonb)) item(value)
    where item.value->>'id' = existing.id
  );
  update cv_employees e
  set active=false, source_data=e.source_data || jsonb_build_object('archivedFromLegacy',true)
  where not exists (
    select 1 from jsonb_array_elements(coalesce(new.payload->'employees','[]'::jsonb)) item(value)
    where item.value->>'id' = e.id
  );
  delete from cv_employees e
  where not exists (
    select 1 from jsonb_array_elements(coalesce(new.payload->'employees','[]'::jsonb)) item(value)
    where item.value->>'id' = e.id
  )
  and not exists (select 1 from cv_payroll_weeks w where w.employee_id=e.id);
  return new;
end $$;

revoke all on function public.sync_cv_orders_from_workshop_state() from public, anon, authenticated;
revoke all on function public.sync_cv_procurement_from_workshop_state() from public, anon, authenticated;
revoke all on function public.sync_cv_payroll_from_workshop_state() from public, anon, authenticated;

update public.workshop_state set payload=payload where id=1;
