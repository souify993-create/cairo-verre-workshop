-- Keep relational mirrors consistent when legacy records are edited or deleted.
-- The legacy JSONB aggregate remains authoritative until the application cutover.

create or replace function public.sync_cv_documents_from_workshop_state()
returns trigger
language plpgsql
security definer
set search_path = public
as $$
declare
  d jsonb;
  l jsonb;
  doc_id uuid;
  pos integer;
  doc_date date;
  created_ts timestamptz;
  updated_ts timestamptz;
begin
  for d in select value from jsonb_array_elements(coalesce(new.payload->'drafts','[]'::jsonb))
  loop
    if coalesce(d->>'id','') = '' then continue; end if;
    doc_id := (d->>'id')::uuid;
    doc_date := case when coalesce(d->>'createdAt','') ~ '^[0-9]{4}-[0-9]{2}-[0-9]{2}' then (d->>'createdAt')::date else null end;
    created_ts := case when coalesce(d->>'createdAt','') <> '' then (d->>'createdAt')::timestamptz else null end;
    insert into cv_documents(id,document_type,document_number,document_date,status,customer_snapshot,total_ttc,source_kind,source_id,source_data,created_at,updated_at)
    values(doc_id,'devis',coalesce(d->>'number',d->>'id'),doc_date,'draft',jsonb_build_object('name',coalesce(d->>'customer','')),nullif(d->>'total','')::numeric,'legacy_draft',d->>'id',d,created_ts,created_ts)
    on conflict(source_kind,source_id) do update set document_number=excluded.document_number,document_date=excluded.document_date,status=excluded.status,customer_snapshot=excluded.customer_snapshot,total_ttc=excluded.total_ttc,source_data=excluded.source_data,updated_at=excluded.updated_at;
    delete from cv_document_lines where document_id=doc_id;
    pos := 0;
    for l in select value from jsonb_array_elements(coalesce(d->'glass','[]'::jsonb)) loop
      insert into cv_document_lines(document_id,line_kind,label,quantity,width_mm,height_mm,unit,unit_price,position,source_data)
      values(doc_id,'glass',coalesce(l->>'label',''),nullif(l->>'quantity','')::numeric,nullif(l->>'widthMm','')::numeric,nullif(l->>'heightMm','')::numeric,'m²',nullif(l->>'pricePerM2','')::numeric,pos,l);
      pos := pos+1;
    end loop;
    for l in select value from jsonb_array_elements(coalesce(d->'services','[]'::jsonb)) loop
      insert into cv_document_lines(document_id,line_kind,label,quantity,unit,unit_price,position,source_data)
      values(doc_id,'service',coalesce(l->>'label',l->>'name',''),nullif(l->>'quantity','')::numeric,coalesce(l->>'unit',''),nullif(l->>'unitPrice','')::numeric,10000+pos,l);
      pos := pos+1;
    end loop;
    for l in select value from jsonb_array_elements(coalesce(d->'accessories','[]'::jsonb)) loop
      insert into cv_document_lines(document_id,line_kind,label,quantity,unit,unit_price,position,source_data)
      values(doc_id,'accessory',coalesce(l->>'label',l->>'name',''),nullif(l->>'quantity','')::numeric,coalesce(l->>'unit',''),nullif(l->>'unitPrice','')::numeric,20000+pos,l);
      pos := pos+1;
    end loop;
  end loop;

  for d in select value from jsonb_array_elements(coalesce(new.payload->'independentInvoices','[]'::jsonb))
  loop
    if coalesce(d->>'id','') = '' then continue; end if;
    doc_id := (d->>'id')::uuid;
    doc_date := case when coalesce(d->>'invoiceDate','') ~ '^[0-9]{4}-[0-9]{2}-[0-9]{2}$' then (d->>'invoiceDate')::date else null end;
    created_ts := case when coalesce(d->>'createdAt','') <> '' then (d->>'createdAt')::timestamptz else null end;
    updated_ts := case when coalesce(d->>'updatedAt','') <> '' then (d->>'updatedAt')::timestamptz else created_ts end;
    insert into cv_documents(id,document_type,document_number,document_date,status,customer_snapshot,total_ttc,source_kind,source_id,source_data,created_at,updated_at)
    values(doc_id,'facture',coalesce(d->>'invoiceNumber',d->>'id'),doc_date,'issued',coalesce(d->'customer','{}'::jsonb),nullif(d->>'totalTTC','')::numeric,'legacy_independent_invoice',d->>'id',d,created_ts,updated_ts)
    on conflict(source_kind,source_id) do update set document_number=excluded.document_number,document_date=excluded.document_date,customer_snapshot=excluded.customer_snapshot,total_ttc=excluded.total_ttc,source_data=excluded.source_data,updated_at=excluded.updated_at;
    delete from cv_document_lines where document_id=doc_id;
    pos := 0;
    for l in select value from jsonb_array_elements(coalesce(d->'lines','[]'::jsonb)) loop
      insert into cv_document_lines(document_id,line_kind,label,quantity,width_mm,height_mm,unit,unit_price,line_total,position,source_data)
      values(doc_id,'item',coalesce(l->>'label',''),nullif(l->>'quantity','')::numeric,nullif(l->>'widthMm','')::numeric,nullif(l->>'heightMm','')::numeric,coalesce(l->>'unit',''),nullif(l->>'unitPrice','')::numeric,nullif(l->>'amount','')::numeric,pos,l);
      pos := pos+1;
    end loop;
  end loop;

  delete from cv_documents existing
  where existing.source_kind = 'legacy_draft'
    and not exists (
      select 1 from jsonb_array_elements(coalesce(new.payload->'drafts','[]'::jsonb)) item(value)
      where item.value->>'id' = existing.source_id
    );
  delete from cv_documents existing
  where existing.source_kind = 'legacy_independent_invoice'
    and not exists (
      select 1 from jsonb_array_elements(coalesce(new.payload->'independentInvoices','[]'::jsonb)) item(value)
      where item.value->>'id' = existing.source_id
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
    for p in select value from jsonb_array_elements(coalesce(i->'payments','[]'::jsonb)) loop
      if coalesce(p->>'id','')='' then continue; end if;
      insert into cv_supplier_payments(id,supplier_invoice_id,payment_date,due_date,amount,method,status,reference,source_data)
      values(p->>'id',i->>'id',
        case when coalesce(p->>'date','') ~ '^[0-9]{4}-[0-9]{2}-[0-9]{2},p->>'method',p->>'status',coalesce(p->>'reference',p->>'chequeNumber'),p);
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
declare e jsonb; p jsonb; a jsonb;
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
    for a in select value from jsonb_array_elements(coalesce(p->'attendance','[]'::jsonb)) loop
      if coalesce(a->>'date','') !~ '^[0-9]{4}-[0-9]{2}-[0-9]{2}$' then continue; end if;
      insert into cv_employee_attendance(payroll_week_id,attendance_date,hours,source_data)
      values(p->>'id',(a->>'date')::date,coalesce(nullif(a->>'hours','')::numeric,0),a)
      on conflict(payroll_week_id,attendance_date) do update set hours=excluded.hours,source_data=excluded.source_data;
    end loop;
    delete from cv_employee_advances where payroll_week_id=p->>'id';
    for a in select value from jsonb_array_elements(coalesce(p->'advances','[]'::jsonb)) loop
      if coalesce(a->>'id','')='' then continue; end if;
      insert into cv_employee_advances(id,payroll_week_id,payment_date,amount,method,source_data)
      values(a->>'id',p->>'id',case when coalesce(a->>'date','') ~ '^[0-9]{4}-[0-9]{2}-[0-9]{2}$' then (a->>'date')::date else null end,coalesce(nullif(a->>'amount','')::numeric,0),a->>'method',a);
    end loop;
    delete from cv_employee_salary_payments where payroll_week_id=p->>'id';
    for a in select value from jsonb_array_elements(coalesce(p->'salaryPayments','[]'::jsonb)) loop
      if coalesce(a->>'id','')='' then continue; end if;
      insert into cv_employee_salary_payments(id,payroll_week_id,payment_date,amount,method,source_data)
      values(a->>'id',p->>'id',case when coalesce(a->>'date','') ~ '^[0-9]{4}-[0-9]{2}-[0-9]{2}$' then (a->>'date')::date else null end,coalesce(nullif(a->>'amount','')::numeric,0),a->>'method',a);
    end loop;
  end loop;

  -- Deleted payroll weeks are removed with their attendance and payment children.
  delete from cv_payroll_weeks existing
  where not exists (
    select 1 from jsonb_array_elements(coalesce(new.payload->'payrollWeeks','[]'::jsonb)) item(value)
    where item.value->>'id' = existing.id
  );

  -- Employees removed from the active source are archived if payroll history still refers to them.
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

-- Reconcile all mirrors once using the current authoritative payload.
update public.workshop_state set payload=payload where id=1;
 then (p->>'date')::date else null end,
        case when coalesce(p->>'dueDate','') ~ '^[0-9]{4}-[0-9]{2}-[0-9]{2},p->>'method',p->>'status',coalesce(p->>'reference',p->>'chequeNumber'),p);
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
declare e jsonb; p jsonb; a jsonb;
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
    for a in select value from jsonb_array_elements(coalesce(p->'attendance','[]'::jsonb)) loop
      if coalesce(a->>'date','') !~ '^[0-9]{4}-[0-9]{2}-[0-9]{2}$' then continue; end if;
      insert into cv_employee_attendance(payroll_week_id,attendance_date,hours,source_data)
      values(p->>'id',(a->>'date')::date,coalesce(nullif(a->>'hours','')::numeric,0),a)
      on conflict(payroll_week_id,attendance_date) do update set hours=excluded.hours,source_data=excluded.source_data;
    end loop;
    delete from cv_employee_advances where payroll_week_id=p->>'id';
    for a in select value from jsonb_array_elements(coalesce(p->'advances','[]'::jsonb)) loop
      if coalesce(a->>'id','')='' then continue; end if;
      insert into cv_employee_advances(id,payroll_week_id,payment_date,amount,method,source_data)
      values(a->>'id',p->>'id',case when coalesce(a->>'date','') ~ '^[0-9]{4}-[0-9]{2}-[0-9]{2}$' then (a->>'date')::date else null end,coalesce(nullif(a->>'amount','')::numeric,0),a->>'method',a);
    end loop;
    delete from cv_employee_salary_payments where payroll_week_id=p->>'id';
    for a in select value from jsonb_array_elements(coalesce(p->'salaryPayments','[]'::jsonb)) loop
      if coalesce(a->>'id','')='' then continue; end if;
      insert into cv_employee_salary_payments(id,payroll_week_id,payment_date,amount,method,source_data)
      values(a->>'id',p->>'id',case when coalesce(a->>'date','') ~ '^[0-9]{4}-[0-9]{2}-[0-9]{2}$' then (a->>'date')::date else null end,coalesce(nullif(a->>'amount','')::numeric,0),a->>'method',a);
    end loop;
  end loop;

  -- Deleted payroll weeks are removed with their attendance and payment children.
  delete from cv_payroll_weeks existing
  where not exists (
    select 1 from jsonb_array_elements(coalesce(new.payload->'payrollWeeks','[]'::jsonb)) item(value)
    where item.value->>'id' = existing.id
  );

  -- Employees removed from the active source are archived if payroll history still refers to them.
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

-- Reconcile all mirrors once using the current authoritative payload.
update public.workshop_state set payload=payload where id=1;
 then (p->>'dueDate')::date else null end,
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
declare e jsonb; p jsonb; a jsonb;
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
    for a in select value from jsonb_array_elements(coalesce(p->'attendance','[]'::jsonb)) loop
      if coalesce(a->>'date','') !~ '^[0-9]{4}-[0-9]{2}-[0-9]{2}$' then continue; end if;
      insert into cv_employee_attendance(payroll_week_id,attendance_date,hours,source_data)
      values(p->>'id',(a->>'date')::date,coalesce(nullif(a->>'hours','')::numeric,0),a)
      on conflict(payroll_week_id,attendance_date) do update set hours=excluded.hours,source_data=excluded.source_data;
    end loop;
    delete from cv_employee_advances where payroll_week_id=p->>'id';
    for a in select value from jsonb_array_elements(coalesce(p->'advances','[]'::jsonb)) loop
      if coalesce(a->>'id','')='' then continue; end if;
      insert into cv_employee_advances(id,payroll_week_id,payment_date,amount,method,source_data)
      values(a->>'id',p->>'id',case when coalesce(a->>'date','') ~ '^[0-9]{4}-[0-9]{2}-[0-9]{2}$' then (a->>'date')::date else null end,coalesce(nullif(a->>'amount','')::numeric,0),a->>'method',a);
    end loop;
    delete from cv_employee_salary_payments where payroll_week_id=p->>'id';
    for a in select value from jsonb_array_elements(coalesce(p->'salaryPayments','[]'::jsonb)) loop
      if coalesce(a->>'id','')='' then continue; end if;
      insert into cv_employee_salary_payments(id,payroll_week_id,payment_date,amount,method,source_data)
      values(a->>'id',p->>'id',case when coalesce(a->>'date','') ~ '^[0-9]{4}-[0-9]{2}-[0-9]{2}$' then (a->>'date')::date else null end,coalesce(nullif(a->>'amount','')::numeric,0),a->>'method',a);
    end loop;
  end loop;

  -- Deleted payroll weeks are removed with their attendance and payment children.
  delete from cv_payroll_weeks existing
  where not exists (
    select 1 from jsonb_array_elements(coalesce(new.payload->'payrollWeeks','[]'::jsonb)) item(value)
    where item.value->>'id' = existing.id
  );

  -- Employees removed from the active source are archived if payroll history still refers to them.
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

-- Reconcile all mirrors once using the current authoritative payload.
update public.workshop_state set payload=payload where id=1;
