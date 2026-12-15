create or replace function public.cv_list_grouped_invoice_order_line_ids()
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
  return query
  select l.order_id,l.id,l.line_type,l.position
  from public.cv_order_lines l
  order by l.order_id,case l.line_type when 'glass' then 1 when 'service' then 2 else 3 end,l.position;
end;
$function$;

revoke all on function public.cv_list_grouped_invoice_order_line_ids() from public;
grant execute on function public.cv_list_grouped_invoice_order_line_ids() to authenticated;
