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

  raise notice 'RELATIONAL PARITY PASSED: all parent and child row counts match the legacy payload.';
end $$;
