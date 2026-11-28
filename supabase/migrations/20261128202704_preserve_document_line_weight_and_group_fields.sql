alter table public.cv_document_lines
  add column if not exists weight numeric,
  add column if not exists group_id text;

update public.cv_document_lines
set weight = nullif(source_data->>'weight','')::numeric,
    group_id = nullif(source_data->>'groupId','')
where source_data is not null
  and (
    weight is distinct from nullif(source_data->>'weight','')::numeric
    or group_id is distinct from nullif(source_data->>'groupId','')
  );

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
      insert into cv_document_lines(document_id,line_kind,label,quantity,width_mm,height_mm,unit,unit_price,position,weight,group_id,source_data)
      values(doc_id,'glass',coalesce(l->>'label',''),nullif(l->>'quantity','')::numeric,nullif(l->>'widthMm','')::numeric,nullif(l->>'heightMm','')::numeric,'m²',nullif(l->>'pricePerM2','')::numeric,pos,nullif(l->>'weight','')::numeric,nullif(l->>'groupId',''),l);
      pos := pos+1;
    end loop;
    for l in select value from jsonb_array_elements(coalesce(d->'services','[]'::jsonb)) loop
      insert into cv_document_lines(document_id,line_kind,label,quantity,unit,unit_price,position,weight,group_id,source_data)
      values(doc_id,'service',coalesce(l->>'label',l->>'name',''),nullif(l->>'quantity','')::numeric,coalesce(l->>'unit',''),nullif(l->>'unitPrice','')::numeric,10000+pos,nullif(l->>'weight','')::numeric,nullif(l->>'groupId',''),l);
      pos := pos+1;
    end loop;
    for l in select value from jsonb_array_elements(coalesce(d->'accessories','[]'::jsonb)) loop
      insert into cv_document_lines(document_id,line_kind,label,quantity,unit,unit_price,position,weight,group_id,source_data)
      values(doc_id,'accessory',coalesce(l->>'label',l->>'name',''),nullif(l->>'quantity','')::numeric,coalesce(l->>'unit',''),nullif(l->>'unitPrice','')::numeric,20000+pos,nullif(l->>'weight','')::numeric,nullif(l->>'groupId',''),l);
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
      insert into cv_document_lines(document_id,line_kind,label,quantity,width_mm,height_mm,unit,unit_price,line_total,position,weight,group_id,source_data)
      values(doc_id,'item',coalesce(l->>'label',''),nullif(l->>'quantity','')::numeric,nullif(l->>'widthMm','')::numeric,nullif(l->>'heightMm','')::numeric,coalesce(l->>'unit',''),nullif(l->>'unitPrice','')::numeric,nullif(l->>'amount','')::numeric,pos,nullif(l->>'weight','')::numeric,nullif(l->>'groupId',''),l);
      pos := pos+1;
    end loop;
  end loop;
  return new;
end;
$$;

drop trigger if exists sync_cv_documents_after_workshop_state on public.workshop_state;
create trigger sync_cv_documents_after_workshop_state
after insert or update of payload on public.workshop_state
for each row execute function public.sync_cv_documents_from_workshop_state();

update public.workshop_state set payload=payload where id=1;

revoke execute on function public.sync_cv_documents_from_workshop_state() from public, anon, authenticated;
