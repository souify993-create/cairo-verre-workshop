create or replace function public.cv_add_supplier_payment(
  p_invoice_id text,
  p_payment jsonb
)
returns jsonb
language plpgsql
security invoker
set search_path = ''
as $$
declare
  v_invoice public.cv_supplier_invoices%rowtype;
  v_existing public.cv_supplier_payments%rowtype;
  v_amount numeric(14,2);
  v_paid numeric(14,2);
  v_payment_id text;
  v_status text;
  v_method text;
begin
  if auth.uid() is null
     or coalesce(auth.jwt() -> 'app_metadata' ->> 'role', '') <> 'admin'
     or coalesce(auth.jwt() -> 'app_metadata' ->> 'application', '') <> 'cairo-verre' then
    raise exception 'Admin access required' using errcode = '42501';
  end if;

  if jsonb_typeof(p_payment) <> 'object'
     or nullif(p_payment->>'id','') is null
     or nullif(p_payment->>'date','') is null
     or nullif(p_payment->>'method','') is null
     or nullif(p_payment->>'amount','') is null then
    raise exception 'Invalid supplier payment' using errcode = '22023';
  end if;

  v_payment_id := p_payment->>'id';
  v_amount := (p_payment->>'amount')::numeric;
  v_status := coalesce(p_payment->>'status','confirmed');
  v_method := p_payment->>'method';

  if v_amount <= 0 or v_status not in ('pending','confirmed','cancelled')
     or v_method not in ('Espèces','Virement','Chèque','Effet')
     or (v_method in ('Chèque','Effet') and
         (nullif(p_payment->>'reference','') is null or nullif(p_payment->>'dueDate','') is null)) then
    raise exception 'Invalid supplier payment values' using errcode = '22023';
  end if;

  select * into v_invoice
  from public.cv_supplier_invoices
  where id = p_invoice_id
  for update;

  if not found then
    raise exception 'Supplier invoice not found' using errcode = 'P0002';
  end if;

  select * into v_existing
  from public.cv_supplier_payments
  where id = v_payment_id;

  if found then
    if v_existing.supplier_invoice_id = p_invoice_id
       and v_existing.source_data = p_payment then
      return v_existing.source_data;
    end if;
    raise exception 'Supplier payment idempotency key conflict' using errcode = '23505';
  end if;

  select coalesce(v_invoice.paid_amount,0) +
         coalesce(sum(p.amount) filter (where p.status in ('pending','confirmed')),0)
  into v_paid
  from public.cv_supplier_payments p
  where p.supplier_invoice_id = p_invoice_id;

  if v_paid + v_amount > coalesce(v_invoice.total_ttc,0) + 0.009 then
    raise exception 'Payment exceeds supplier invoice balance' using errcode = '22023';
  end if;

  insert into public.cv_supplier_payments
    (id, supplier_invoice_id, payment_date, amount, method, status, reference, source_data)
  values
    (v_payment_id, p_invoice_id, (p_payment->>'date')::date, v_amount,
     v_method, v_status, coalesce(p_payment->>'reference',p_payment->>'chequeNumber'),
     p_payment);

  return p_payment;
end;
$$;

revoke all on function public.cv_add_supplier_payment(text,jsonb) from public, anon;
grant execute on function public.cv_add_supplier_payment(text,jsonb) to authenticated;
