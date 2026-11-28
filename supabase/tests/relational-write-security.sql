-- Security contract for the internal relational apply layer.
-- Read-only: checks function ACLs and that all payload helpers exist.

do $$
declare
  helper_name text;
  helper_names text[] := array[
    'sync_cv_accessory_purchases_from_payload',
    'sync_cv_customers_from_payload',
    'sync_cv_documents_from_payload',
    'sync_cv_orders_from_payload',
    'sync_cv_payroll_from_payload',
    'sync_cv_procurement_from_payload'
  ];
begin
  if has_function_privilege('anon', 'public.cv_apply_relational_payload(jsonb)', 'EXECUTE')
     or has_function_privilege('authenticated', 'public.cv_apply_relational_payload(jsonb)', 'EXECUTE') then
    raise exception 'Browser roles must not execute the internal relational apply entrypoint';
  end if;

  if has_function_privilege('anon', 'public.cv_build_relational_payload()', 'EXECUTE')
     or has_function_privilege('authenticated', 'public.cv_build_relational_payload()', 'EXECUTE') then
    raise exception 'Browser roles must not execute the internal relational snapshot builder';
  end if;

  if has_function_privilege('anon', 'public.get_cv_relational_workshop_snapshot()', 'EXECUTE')
     or not has_function_privilege('authenticated', 'public.get_cv_relational_workshop_snapshot()', 'EXECUTE') then
    raise exception 'Relational snapshot RPC grants are incorrect';
  end if;

  if has_function_privilege('anon', 'public.save_cv_relational_payload_merge(jsonb,jsonb)', 'EXECUTE')
     or not has_function_privilege('authenticated', 'public.save_cv_relational_payload_merge(jsonb,jsonb)', 'EXECUTE') then
    raise exception 'Relational merge RPC grants are incorrect';
  end if;

  if has_table_privilege('anon', 'public.cv_workshop_meta', 'SELECT')
     or has_table_privilege('authenticated', 'public.cv_workshop_meta', 'SELECT') then
    raise exception 'Browser roles must not read relational metadata directly';
  end if;

  foreach helper_name in array helper_names loop
    if to_regprocedure('public.' || helper_name || '(jsonb)') is null then
      raise exception 'Missing internal payload helper: %', helper_name;
    end if;
    if has_function_privilege('anon', 'public.' || helper_name || '(jsonb)', 'EXECUTE')
       or has_function_privilege('authenticated', 'public.' || helper_name || '(jsonb)', 'EXECUTE') then
      raise exception 'Browser role can execute internal payload helper: %', helper_name;
    end if;
  end loop;
end;
$$;
