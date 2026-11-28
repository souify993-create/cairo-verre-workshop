create or replace function public.get_cv_relational_workshop_snapshot()
returns table (revision bigint, payload jsonb, updated_at timestamptz)
language plpgsql
stable
security definer
set search_path = ''
as $function$
begin
  if auth.uid() is null
     or coalesce(auth.jwt() -> 'app_metadata' ->> 'role', '') <> 'admin'
     or coalesce(auth.jwt() -> 'app_metadata' ->> 'application', '') <> 'cairo-verre' then
    raise exception 'Admin access required' using errcode = '42501';
  end if;

  return query
  select meta.revision, public.cv_build_relational_payload(), meta.updated_at
  from public.cv_workshop_meta meta
  where meta.id = 1;
end;
$function$;

revoke all on function public.get_cv_relational_workshop_snapshot() from public, anon;
grant execute on function public.get_cv_relational_workshop_snapshot() to authenticated;
