-- Reconstruct the complete application payload from relational parent records.
-- Parent source_data is the lossless record snapshot; child tables remain independently
-- mirrored and parity-tested. No legacy singleton is read by this function.
create or replace function public.cv_build_relational_payload()
returns jsonb
language sql
stable
security definer
set search_path = ''
as $function$
  select jsonb_build_object(
    'version', 1,
    'orders', coalesce((select jsonb_agg(o.source_data order by o.id) from public.cv_orders o), '[]'::jsonb),
    'accessoryPurchases', coalesce((
      select jsonb_agg(
        (m.source_data - 'source_collection') ||
        jsonb_build_object(
          'id', coalesce(m.source_data ->> 'id', m.id),
          'accessoryId', coalesce(m.source_data ->> 'accessoryId', m.accessory_id),
          'label', coalesce(m.source_data ->> 'label', m.label_snapshot),
          'quantity', coalesce(m.source_data -> 'quantity', to_jsonb(m.quantity))
        ) order by m.id
      )
      from public.cv_accessory_stock_movements m
      where m.movement_type = 'purchase'
        and m.source_data ->> 'source_collection' = 'accessoryPurchases'
    ), '[]'::jsonb),
    'supplierInvoices', coalesce((select jsonb_agg(i.source_data order by i.id) from public.cv_supplier_invoices i), '[]'::jsonb),
    'expenses', coalesce((select jsonb_agg(e.source_data order by e.id) from public.cv_expenses e), '[]'::jsonb),
    'employees', coalesce((select jsonb_agg(e.source_data order by e.id) from public.cv_employees e), '[]'::jsonb),
    'payrollWeeks', coalesce((select jsonb_agg(w.source_data order by w.id) from public.cv_payroll_weeks w), '[]'::jsonb),
    'customers', coalesce((select jsonb_agg(c.source_data order by c.id) from public.cv_customers c), '[]'::jsonb),
    'independentInvoices', coalesce((
      select jsonb_agg(d.source_data order by d.id)
      from public.cv_documents d where d.source_kind = 'legacy_independent_invoice'
    ), '[]'::jsonb),
    'drafts', coalesce((
      select jsonb_agg(d.source_data order by d.id)
      from public.cv_documents d where d.source_kind = 'legacy_draft'
    ), '[]'::jsonb)
  );
$function$;

revoke all on function public.cv_build_relational_payload() from public, anon, authenticated;
