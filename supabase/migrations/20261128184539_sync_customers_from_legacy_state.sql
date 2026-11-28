create or replace function public.sync_cv_customers_from_workshop_state()
returns trigger
language plpgsql
security definer
set search_path = public
as $function$
declare c jsonb;
begin
  if jsonb_typeof(new.payload->'customers') is not null
     and jsonb_typeof(new.payload->'customers') <> 'array' then
    raise exception 'Invalid customers collection' using errcode='22023';
  end if;

  for c in select value from jsonb_array_elements(coalesce(new.payload->'customers','[]'::jsonb)) loop
    if coalesce(c->>'id','')='' then continue; end if;
    insert into public.cv_customers(id,name,phone,ice,rc,source_data)
    values(c->>'id',coalesce(c->>'name',''),c->>'phone',c->>'ice',c->>'rc',c)
    on conflict(id) do update set
      name=excluded.name,
      phone=excluded.phone,
      ice=excluded.ice,
      rc=excluded.rc,
      source_data=excluded.source_data;
  end loop;

  delete from public.cv_customers existing
  where not exists (
    select 1 from jsonb_array_elements(coalesce(new.payload->'customers','[]'::jsonb)) item(value)
    where item.value->>'id'=existing.id
  );

  return new;
end
$function$;

drop trigger if exists sync_cv_customers_after_workshop_state on public.workshop_state;
create trigger sync_cv_customers_after_workshop_state
after insert or update of payload on public.workshop_state
for each row execute function public.sync_cv_customers_from_workshop_state();

revoke all on function public.sync_cv_customers_from_workshop_state() from public, anon, authenticated;

update public.workshop_state set payload=payload where id=1;
