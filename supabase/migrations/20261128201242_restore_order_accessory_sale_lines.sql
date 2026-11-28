-- Restore the commercial accessory lines in cv_order_lines while keeping
-- cv_order_accessories as the independent stock-consumption representation.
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
    for payment in select value from jsonb_array_elements(coalesce(o->'payments','[]'::jsonb)) loop
      insert into public.cv_order_payments(id,order_id,method,amount,status,payment_date,due_date,reference,source_data)
      values(coalesce(payment->>'id',order_key||':payment:'||md5(payment::text)),order_key,coalesce(payment->>'method','Inconnu'),
        coalesce(nullif(payment->>'amount','')::numeric,0),coalesce(payment->>'status','confirmed'),
        nullif(payment->>'date','')::date,nullif(payment->>'dueDate','')::date,payment->>'reference',payment)
      on conflict(id) do update set order_id=excluded.order_id,method=excluded.method,amount=excluded.amount,status=excluded.status,
        payment_date=excluded.payment_date,due_date=excluded.due_date,reference=excluded.reference,source_data=excluded.source_data;
    end loop;
    for refund in select value from jsonb_array_elements(coalesce(o->'refunds','[]'::jsonb)) loop
      insert into public.cv_order_refunds(id,order_id,method,amount,status,refund_date,source_data)
      values(coalesce(refund->>'id',order_key||':refund:'||md5(refund::text)),order_key,coalesce(refund->>'method','Inconnu'),
        coalesce(nullif(refund->>'amount','')::numeric,0),coalesce(refund->>'status','confirmed'),nullif(refund->>'date','')::date,refund)
      on conflict(id) do update set order_id=excluded.order_id,method=excluded.method,amount=excluded.amount,
        status=excluded.status,refund_date=excluded.refund_date,source_data=excluded.source_data;
    end loop;
    for avoir in select value from jsonb_array_elements(coalesce(o->'avoirs','[]'::jsonb)) loop
      insert into public.cv_order_avoirs(id,order_id,amount,avoir_date,status,source_data)
      values(coalesce(avoir->>'id',order_key||':avoir:'||md5(avoir::text)),order_key,
        coalesce(nullif(avoir->>'amount','')::numeric,0),coalesce(nullif(avoir->>'date','')::date,current_date),
        coalesce(avoir->>'status','confirmed'),avoir)
      on conflict(id) do update set order_id=excluded.order_id,amount=excluded.amount,avoir_date=excluded.avoir_date,
        status=excluded.status,source_data=excluded.source_data;
    end loop;
  end loop;
  delete from public.cv_orders existing where not exists (
    select 1 from jsonb_array_elements(new.payload->'orders') item(value) where item.value->>'id'=existing.id
  );
  return new;
end;
$$;
drop trigger if exists sync_cv_orders_after_workshop_state on public.workshop_state;
create trigger sync_cv_orders_after_workshop_state after insert or update of payload on public.workshop_state
for each row execute function public.sync_cv_orders_from_workshop_state();
revoke all on function public.sync_cv_orders_from_workshop_state() from public, anon, authenticated;
update public.workshop_state set payload=payload where id=1;
