-- Single internal entry point for mirroring a complete payload into relational tables.
-- Kept uncallable by browser roles; the future authenticated merge RPC will invoke it
-- only after validating and merging the proposed records against relational state.

create or replace function public.cv_apply_relational_payload(p_payload jsonb)
returns void
language plpgsql
security definer
set search_path = ''
as $function$
begin
  if jsonb_typeof(p_payload) <> 'object'
     or p_payload ->> 'version' <> '1'
     or jsonb_typeof(p_payload -> 'customers') <> 'array'
     or jsonb_typeof(p_payload -> 'orders') <> 'array'
     or jsonb_typeof(p_payload -> 'drafts') <> 'array'
     or jsonb_typeof(p_payload -> 'independentInvoices') <> 'array'
     or jsonb_typeof(p_payload -> 'accessoryPurchases') <> 'array'
     or jsonb_typeof(p_payload -> 'supplierInvoices') <> 'array'
     or jsonb_typeof(p_payload -> 'expenses') <> 'array'
     or jsonb_typeof(p_payload -> 'employees') <> 'array'
     or jsonb_typeof(p_payload -> 'payrollWeeks') <> 'array' then
    raise exception 'Invalid Cairo Verre relational payload' using errcode = '22023';
  end if;

  -- Parent dependencies first: customers, employees/payroll and suppliers/procurement.
  perform public.sync_cv_customers_from_payload(p_payload);
  perform public.sync_cv_payroll_from_payload(p_payload);
  perform public.sync_cv_procurement_from_payload(p_payload);

  -- Orders and documents reference the parent records above.
  perform public.sync_cv_orders_from_payload(p_payload);
  perform public.sync_cv_documents_from_payload(p_payload);
  perform public.sync_cv_accessory_purchases_from_payload(p_payload);
end;
$function$;

revoke all on function public.cv_apply_relational_payload(jsonb) from public, anon, authenticated;
