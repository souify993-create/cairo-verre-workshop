-- Extract the existing JSON-mirror trigger bodies into reusable payload routines.
-- The trigger entry points remain unchanged and continue to synchronize legacy writes.
-- This is a preparatory step for the future atomic relational writer; no data is changed.

do $migration$
declare
  v_trigger_name text;
  v_helper_name text;
  v_definition text;
  v_helper_definition text;
  v_wrapper_definition text;
  v_oid oid;
  v_names text[] := array[
    'sync_cv_accessory_purchases_from_workshop_state',
    'sync_cv_customers_from_workshop_state',
    'sync_cv_documents_from_workshop_state',
    'sync_cv_orders_from_workshop_state',
    'sync_cv_payroll_from_workshop_state',
    'sync_cv_procurement_from_workshop_state'
  ];
begin
  foreach v_trigger_name in array v_names loop
    select p.oid
      into v_oid
    from pg_proc p
    join pg_namespace n on n.oid = p.pronamespace
    where n.nspname = 'public'
      and p.proname = v_trigger_name
      and pg_get_function_identity_arguments(p.oid) = '';

    if v_oid is null then
      raise exception 'Required trigger function public.%() is missing', v_trigger_name;
    end if;

    v_helper_name := replace(v_trigger_name, '_from_workshop_state', '_from_payload');
    v_definition := pg_get_functiondef(v_oid);

    v_helper_definition := replace(
      v_definition,
      'FUNCTION public.' || v_trigger_name || '()',
      'FUNCTION public.' || v_helper_name || '(p_payload jsonb)'
    );
    v_helper_definition := replace(v_helper_definition, 'RETURNS trigger', 'RETURNS void');
    v_helper_definition := replace(v_helper_definition, 'new.payload', 'p_payload');
    v_helper_definition := replace(v_helper_definition, 'return new;', 'return;');

    if v_helper_definition = v_definition
       or position('RETURNS trigger' in v_helper_definition) > 0
       or position('new.payload' in v_helper_definition) > 0
       or position('return new;' in v_helper_definition) > 0 then
      raise exception 'Could not safely extract trigger body for %', v_trigger_name;
    end if;

    execute v_helper_definition;

    execute format(
      'revoke all on function public.%I(jsonb) from public, anon, authenticated',
      v_helper_name
    );

    v_wrapper_definition := format(
      'create or replace function public.%I() returns trigger
       language plpgsql security definer set search_path = ''''
       as $wrapper$
       begin
         perform public.%I(new.payload);
         return new;
       end;
       $wrapper$;',
      v_trigger_name,
      v_helper_name
    );
    execute v_wrapper_definition;
  end loop;
end
$migration$;
