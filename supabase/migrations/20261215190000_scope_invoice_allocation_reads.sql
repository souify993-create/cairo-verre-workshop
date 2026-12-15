create or replace function public.cv_list_grouped_invoice_order_ids_with_any()
returns table(order_ids text[])
language plpgsql
security definer
set search_path to ''
as $function$
begin
  if auth.uid() is null
     or coalesce(auth.jwt() -> 'app_metadata' ->> 'role','') <> 'admin'
     or coalesce(auth.jwt() -> 'app_metadata' ->> 'application','') <> 'cairo-verre' then
    raise exception 'Admin access required' using errcode='42501';
  end if;
  return query
  select coalesce(array_agg(distinct a.order_id order by a.order_id),array[]::text[])
  from public.cv_customer_invoice_line_allocations a;
end;
$function$;

create or replace function public.cv_list_grouped_invoice_line_allocations(p_order_ids text[])
returns table(order_line_id text,order_id text,source_quantity numeric,amount_ttc numeric)
language plpgsql
security definer
set search_path to ''
as $function$
begin
  if auth.uid() is null
     or coalesce(auth.jwt() -> 'app_metadata' ->> 'role','') <> 'admin'
     or coalesce(auth.jwt() -> 'app_metadata' ->> 'application','') <> 'cairo-verre' then
    raise exception 'Admin access required' using errcode='42501';
  end if;
  if coalesce(cardinality(p_order_ids),0)=0 then return; end if;
  return query
  select a.order_line_id,a.order_id,
    round(sum(a.source_quantity),6),round(sum(a.amount_ttc),2)
  from public.cv_customer_invoice_line_allocations a
  where a.order_id=any(p_order_ids)
  group by a.order_line_id,a.order_id;
end;
$function$;

create or replace function public.cv_list_grouped_invoice_order_line_ids(p_order_ids text[])
returns table(order_id text,line_id text,line_type text,line_position integer)
language plpgsql
security definer
set search_path to ''
as $function$
begin
  if auth.uid() is null
     or coalesce(auth.jwt() -> 'app_metadata' ->> 'role','') <> 'admin'
     or coalesce(auth.jwt() -> 'app_metadata' ->> 'application','') <> 'cairo-verre' then
    raise exception 'Admin access required' using errcode='42501';
  end if;
  if coalesce(cardinality(p_order_ids),0)=0 then return; end if;
  return query
  select l.order_id,l.id,l.line_type,l.position
  from public.cv_order_lines l
  where l.order_id=any(p_order_ids)
  order by l.order_id,case l.line_type when 'glass' then 1 when 'service' then 2 else 3 end,l.position;
end;
$function$;

revoke all on function public.cv_list_grouped_invoice_order_ids_with_any() from public;
grant execute on function public.cv_list_grouped_invoice_order_ids_with_any() to authenticated;
revoke all on function public.cv_list_grouped_invoice_line_allocations(text[]) from public;
grant execute on function public.cv_list_grouped_invoice_line_allocations(text[]) to authenticated;
revoke all on function public.cv_list_grouped_invoice_order_line_ids(text[]) from public;
grant execute on function public.cv_list_grouped_invoice_order_line_ids(text[]) to authenticated;
