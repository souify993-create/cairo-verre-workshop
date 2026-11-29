-- Relational-first concurrency metadata and atomic merge RPC.
-- workshop_state is deliberately not read or written by this runtime path.
create table if not exists public.cv_workshop_meta (
  id smallint primary key default 1 check (id = 1),
  revision bigint not null default 0 check (revision >= 0),
  updated_at timestamptz not null default now(),
  updated_by uuid references auth.users(id)
);

alter table public.cv_workshop_meta enable row level security;
revoke all on table public.cv_workshop_meta from public, anon, authenticated;

insert into public.cv_workshop_meta (id, revision, updated_at)
select 1, state.revision, state.updated_at
from public.workshop_state state
where state.id = 1
on conflict (id) do nothing;

create or replace function public.save_cv_relational_payload_merge(
  p_base_payload jsonb,
  p_payload jsonb
)
returns table (revision bigint, payload jsonb, updated_at timestamptz)
language plpgsql
security definer
set search_path = ''
as $function$
declare
  v_current jsonb;
  v_merged jsonb;
  v_revision bigint;
  v_updated_at timestamptz;
begin
  if auth.uid() is null
     or coalesce(auth.jwt() -> 'app_metadata' ->> 'role', '') <> 'admin'
     or coalesce(auth.jwt() -> 'app_metadata' ->> 'application', '') <> 'cairo-verre' then
    raise exception 'Admin access required' using errcode = '42501';
  end if;

  if jsonb_typeof(p_base_payload) <> 'object'
     or jsonb_typeof(p_payload) <> 'object'
     or p_payload ->> 'version' <> '1'
     or p_base_payload ->> 'version' <> '1' then
    raise exception 'Invalid Cairo Verre relational payload' using errcode = '22023';
  end if;

  if exists (
    select 1
    from unnest(array[
      'orders','accessoryPurchases','supplierInvoices','expenses','employees',
      'payrollWeeks','customers','independentInvoices','drafts'
    ]) as collection(name)
    where jsonb_typeof(p_base_payload -> collection.name) <> 'array'
       or jsonb_typeof(p_payload -> collection.name) <> 'array'
  ) then
    raise exception 'Invalid Cairo Verre relational collections' using errcode = '22023';
  end if;

  -- Serialize all writers before reading the current relational snapshot.
  select meta.revision into v_revision
  from public.cv_workshop_meta meta
  where meta.id = 1
  for update;

  if not found then
    raise exception 'Cairo Verre relational metadata is not initialized' using errcode = 'P0002';
  end if;

  v_current := public.cv_build_relational_payload();

  v_merged := v_current || jsonb_build_object(
    'orders', public.merge_workshop_json_array(p_base_payload->'orders', p_payload->'orders', v_current->'orders', 'id', 'orders'),
    'accessoryPurchases', public.merge_workshop_json_array(p_base_payload->'accessoryPurchases', p_payload->'accessoryPurchases', v_current->'accessoryPurchases', 'id', 'accessoryPurchases'),
    'supplierInvoices', public.merge_workshop_json_array(p_base_payload->'supplierInvoices', p_payload->'supplierInvoices', v_current->'supplierInvoices', 'id', 'supplierInvoices'),
    'expenses', public.merge_workshop_json_array(p_base_payload->'expenses', p_payload->'expenses', v_current->'expenses', 'id', 'expenses'),
    'employees', public.merge_workshop_json_array(p_base_payload->'employees', p_payload->'employees', v_current->'employees', 'id', 'employees'),
    'payrollWeeks', public.merge_workshop_json_array(p_base_payload->'payrollWeeks', p_payload->'payrollWeeks', v_current->'payrollWeeks', 'id', 'payrollWeeks'),
    'customers', public.merge_workshop_json_array(p_base_payload->'customers', p_payload->'customers', v_current->'customers', 'id', 'customers'),
    'independentInvoices', public.merge_workshop_json_array(p_base_payload->'independentInvoices', p_payload->'independentInvoices', v_current->'independentInvoices', 'id', 'independentInvoices'),
    'drafts', public.merge_workshop_json_array(p_base_payload->'drafts', p_payload->'drafts', v_current->'drafts', 'id', 'drafts')
  );

  -- One database transaction covers all relational tables and the revision.
  perform public.cv_apply_relational_payload(v_merged);

  update public.cv_workshop_meta meta
  set revision = meta.revision + 1,
      updated_at = now(),
      updated_by = auth.uid()
  where meta.id = 1
  returning meta.revision, meta.updated_at
  into v_revision, v_updated_at;

  return query select v_revision, v_merged, v_updated_at;
end;
$function$;

revoke all on function public.save_cv_relational_payload_merge(jsonb, jsonb) from public, anon;
grant execute on function public.save_cv_relational_payload_merge(jsonb, jsonb) to authenticated;
