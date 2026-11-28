-- Keep the authenticated relational snapshot structurally identical to the
-- browser's relational adapter. Older supplier invoice snapshots may omit
-- the optional payments array; the adapter correctly rebuilds it as [].
-- No business records are modified by this migration.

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
    'supplierInvoices', coalesce((
      select jsonb_agg(
        i.source_data || jsonb_build_object(
          'lines', coalesce((
            select jsonb_agg(l.source_data order by l.position)
            from public.cv_supplier_invoice_lines l
            where l.supplier_invoice_id = i.id
          ), '[]'::jsonb),
          'payments', coalesce((
            select jsonb_agg(p.source_data order by p.position)
            from public.cv_supplier_payments p
            where p.supplier_invoice_id = i.id
          ), '[]'::jsonb)
        ) order by i.id
      )
      from public.cv_supplier_invoices i
    ), '[]'::jsonb),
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
