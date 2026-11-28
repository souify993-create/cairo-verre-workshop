-- Read-only cutover gate: compare every currently mirrored aggregate/child collection.
-- Run against the Cairo Verre Supabase project before changing the app's data source.
-- This script never writes or deletes business data.
do $$
declare
  p jsonb;
  expected bigint;
  actual bigint;
begin
  select payload into p from public.workshop_state where id = 1;
  if p is null then raise exception 'Missing legacy workshop_state row'; end if;

  select jsonb_array_length(coalesce(p->'orders','[]'::jsonb)) into expected;
  select count(*) into actual from public.cv_orders;
  if expected <> actual then raise exception 'orders mismatch: legacy %, relational %', expected, actual; end if;

  select jsonb_array_length(coalesce(p->'customers','[]'::jsonb)) into expected;
  select count(*) into actual from public.cv_customers;
  if expected <> actual then raise exception 'customers mismatch: legacy %, relational %', expected, actual; end if;

  select jsonb_array_length(coalesce(p->'employees','[]'::jsonb)) into expected;
  select count(*) into actual from public.cv_employees;
  if expected <> actual then raise exception 'employees mismatch: legacy %, relational %', expected, actual; end if;

  select jsonb_array_length(coalesce(p->'expenses','[]'::jsonb)) into expected;
  select count(*) into actual from public.cv_expenses;
  if expected <> actual then raise exception 'expenses mismatch: legacy %, relational %', expected, actual; end if;

  select jsonb_array_length(coalesce(p->'supplierInvoices','[]'::jsonb)) into expected;
  select count(*) into actual from public.cv_supplier_invoices;
  if expected <> actual then raise exception 'supplier invoices mismatch: legacy %, relational %', expected, actual; end if;

  select jsonb_array_length(coalesce(p->'independentInvoices','[]'::jsonb)) into expected;
  select count(*) into actual from public.cv_documents where source_kind = 'legacy_independent_invoice';
  if expected <> actual then raise exception 'independent invoices mismatch: legacy %, relational %', expected, actual; end if;

  select jsonb_array_length(coalesce(p->'drafts','[]'::jsonb)) into expected;
  select count(*) into actual from public.cv_documents where source_kind = 'legacy_draft';
  if expected <> actual then raise exception 'devis drafts mismatch: legacy %, relational %', expected, actual; end if;

  select jsonb_array_length(coalesce(p->'accessoryPurchases','[]'::jsonb)) into expected;
  select count(*) into actual from public.cv_accessory_stock_movements
    where movement_type = 'purchase' and source_data->>'source_collection' = 'accessoryPurchases';
  if expected <> actual then raise exception 'accessory purchase movements mismatch: legacy %, relational %', expected, actual; end if;

  select coalesce(sum(jsonb_array_length(coalesce(o->'lines'->'glass','[]'::jsonb))
                    + jsonb_array_length(coalesce(o->'lines'->'services','[]'::jsonb))
                    + jsonb_array_length(coalesce(o->'lines'->'accessories','[]'::jsonb))),0)
    into expected from jsonb_array_elements(coalesce(p->'orders','[]'::jsonb)) o;
  select count(*) into actual from public.cv_order_lines;
  if expected <> actual then raise exception 'order lines mismatch: legacy %, relational %', expected, actual; end if;

  select coalesce(sum(jsonb_array_length(coalesce(o->'accessories','[]'::jsonb))),0)
    into expected from jsonb_array_elements(coalesce(p->'orders','[]'::jsonb)) o;
  select count(*) into actual from public.cv_order_accessories;
  if expected <> actual then raise exception 'order accessories mismatch: legacy %, relational %', expected, actual; end if;

  select coalesce(sum(jsonb_array_length(coalesce(o->'payments','[]'::jsonb))),0)
    into expected from jsonb_array_elements(coalesce(p->'orders','[]'::jsonb)) o;
  select count(*) into actual from public.cv_order_payments;
  if expected <> actual then raise exception 'order payments mismatch: legacy %, relational %', expected, actual; end if;

  select coalesce(sum(jsonb_array_length(coalesce(o->'refunds','[]'::jsonb))),0)
    into expected from jsonb_array_elements(coalesce(p->'orders','[]'::jsonb)) o;
  select count(*) into actual from public.cv_order_refunds;
  if expected <> actual then raise exception 'order refunds mismatch: legacy %, relational %', expected, actual; end if;

  select coalesce(sum(jsonb_array_length(coalesce(o->'avoirs','[]'::jsonb))),0)
    into expected from jsonb_array_elements(coalesce(p->'orders','[]'::jsonb)) o;
  select count(*) into actual from public.cv_order_avoirs;
  if expected <> actual then raise exception 'order avoirs mismatch: legacy %, relational %', expected, actual; end if;

  select coalesce(sum(jsonb_array_length(coalesce(i->'lines','[]'::jsonb))),0)
    into expected from jsonb_array_elements(coalesce(p->'supplierInvoices','[]'::jsonb)) i;
  select count(*) into actual from public.cv_supplier_invoice_lines;
  if expected <> actual then raise exception 'supplier invoice lines mismatch: legacy %, relational %', expected, actual; end if;

  select coalesce(sum(jsonb_array_length(coalesce(i->'payments','[]'::jsonb))),0)
    into expected from jsonb_array_elements(coalesce(p->'supplierInvoices','[]'::jsonb)) i;
  select count(*) into actual from public.cv_supplier_payments;
  if expected <> actual then raise exception 'supplier payments mismatch: legacy %, relational %', expected, actual; end if;

  select coalesce(sum(jsonb_array_length(coalesce(w->'attendance','[]'::jsonb))),0)
    into expected from jsonb_array_elements(coalesce(p->'payrollWeeks','[]'::jsonb)) w;
  select count(*) into actual from public.cv_employee_attendance;
  if expected <> actual then raise exception 'attendance mismatch: legacy %, relational %', expected, actual; end if;

  select coalesce(sum(jsonb_array_length(coalesce(w->'advances','[]'::jsonb))),0)
    into expected from jsonb_array_elements(coalesce(p->'payrollWeeks','[]'::jsonb)) w;
  select count(*) into actual from public.cv_employee_advances;
  if expected <> actual then raise exception 'employee advances mismatch: legacy %, relational %', expected, actual; end if;

  select coalesce(sum(jsonb_array_length(coalesce(w->'salaryPayments','[]'::jsonb))),0)
    into expected from jsonb_array_elements(coalesce(p->'payrollWeeks','[]'::jsonb)) w;
  select count(*) into actual from public.cv_employee_salary_payments;
  if expected <> actual then raise exception 'salary payments mismatch: legacy %, relational %', expected, actual; end if;

  select coalesce(sum(
      jsonb_array_length(coalesce(d->'glass','[]'::jsonb))
    + jsonb_array_length(coalesce(d->'services','[]'::jsonb))
    + jsonb_array_length(coalesce(d->'accessories','[]'::jsonb))),0)
    into expected from jsonb_array_elements(coalesce(p->'drafts','[]'::jsonb)) d;
  select expected + coalesce((select sum(jsonb_array_length(coalesce(i->'lines','[]'::jsonb)))
    from jsonb_array_elements(coalesce(p->'independentInvoices','[]'::jsonb)) i),0) into expected;
  select count(*) into actual from public.cv_document_lines;
  if expected <> actual then raise exception 'document lines mismatch: legacy %, relational %', expected, actual; end if;


  -- Exact parent snapshots must remain recoverable until the relational read adapter is proven.
  if exists (
    select 1 from public.cv_orders r
    where not exists (select 1 from jsonb_array_elements(coalesce(p->'orders','[]'::jsonb)) s
      where s->>'id'=r.id and s=r.source_data)
  ) then raise exception 'order source snapshot mismatch'; end if;

  if exists (
    select 1 from public.cv_customers r
    where not exists (select 1 from jsonb_array_elements(coalesce(p->'customers','[]'::jsonb)) s
      where s->>'id'=r.id and s=r.source_data)
  ) then raise exception 'customer source snapshot mismatch'; end if;

  if exists (
    select 1 from public.cv_employees r
    where not exists (select 1 from jsonb_array_elements(coalesce(p->'employees','[]'::jsonb)) s
      where s->>'id'=r.id and s=r.source_data)
  ) then raise exception 'employee source snapshot mismatch'; end if;

  if exists (
    select 1 from public.cv_expenses r
    where not exists (select 1 from jsonb_array_elements(coalesce(p->'expenses','[]'::jsonb)) s
      where s->>'id'=r.id and s=r.source_data)
  ) then raise exception 'expense source snapshot mismatch'; end if;

  if exists (
    select 1 from public.cv_supplier_invoices r
    where not exists (select 1 from jsonb_array_elements(coalesce(p->'supplierInvoices','[]'::jsonb)) s
      where s->>'id'=r.id and s=r.source_data)
  ) then raise exception 'supplier invoice source snapshot mismatch'; end if;

  if exists (
    select 1 from public.cv_documents r
    where r.source_kind='legacy_draft'
      and not exists (select 1 from jsonb_array_elements(coalesce(p->'drafts','[]'::jsonb)) s
        where s->>'id'=r.source_id and s=r.source_data)
  ) then raise exception 'devis source snapshot mismatch'; end if;

  if exists (
    select 1 from public.cv_documents r
    where r.source_kind='legacy_independent_invoice'
      and not exists (select 1 from jsonb_array_elements(coalesce(p->'independentInvoices','[]'::jsonb)) s
        where s->>'id'=r.source_id and s=r.source_data)
  ) then raise exception 'independent invoice source snapshot mismatch'; end if;

  if exists (
    select 1 from public.cv_payroll_weeks r
    where not exists (select 1 from jsonb_array_elements(coalesce(p->'payrollWeeks','[]'::jsonb)) s
      where s->>'id'=r.id and s=r.source_data)
  ) then raise exception 'payroll week source snapshot mismatch'; end if;

  if exists (
    select 1 from public.cv_accessory_stock_movements r
    where r.movement_type='purchase'
      and r.source_data->>'source_collection'='accessoryPurchases'
      and not exists (select 1 from jsonb_array_elements(coalesce(p->'accessoryPurchases','[]'::jsonb)) s
        where s->>'id'=r.id
          and s->>'label'=r.label_snapshot
          and s->>'accessoryId'=r.accessory_id
          and nullif(s->>'quantity','')::numeric=r.quantity)
  ) then raise exception 'accessory purchase source snapshot mismatch'; end if;

  -- Every child row must retain its original line/payment/attendance object.
  if exists (select 1 from public.cv_order_lines where source_data is null)
    or exists (select 1 from public.cv_order_accessories where source_data is null)
    or exists (select 1 from public.cv_order_payments where source_data is null)
    or exists (select 1 from public.cv_order_refunds where source_data is null)
    or exists (select 1 from public.cv_order_avoirs where source_data is null)
    or exists (select 1 from public.cv_document_lines where source_data is null)
    or exists (select 1 from public.cv_supplier_invoice_lines where source_data is null)
    or exists (select 1 from public.cv_supplier_payments where source_data is null)
    or exists (select 1 from public.cv_employee_attendance where source_data is null)
    or exists (select 1 from public.cv_employee_advances where source_data is null)
    or exists (select 1 from public.cv_employee_salary_payments where source_data is null)
  then raise exception 'one or more child rows are missing source_data snapshots'; end if;

  raise notice 'RELATIONAL PARITY PASSED: row counts and exact source snapshots match.';
end $$;
