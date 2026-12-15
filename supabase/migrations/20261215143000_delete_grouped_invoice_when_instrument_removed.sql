create or replace function public.cv_update_grouped_customer_invoice_payment(p_payment_id text, p_action text)
returns table(payment_id text, invoice_id text, status text, amount numeric)
language plpgsql
security definer
set search_path to ''
as $function$
declare
  v_invoice_id text;
  v_status text;
  v_amount numeric(14,2);
  v_method text;
begin
  if auth.uid() is null
     or coalesce(auth.jwt() -> 'app_metadata' ->> 'role','') <> 'admin'
     or coalesce(auth.jwt() -> 'app_metadata' ->> 'application','') <> 'cairo-verre' then
    raise exception 'Admin access required' using errcode='42501';
  end if;
  if coalesce(trim(p_payment_id),'')='' or coalesce(p_action,'') not in ('confirmed','rejected','delete') then
    raise exception 'Action de règlement invalide' using errcode='22023';
  end if;

  select p.invoice_id into v_invoice_id
  from public.cv_customer_invoice_payments p where p.id=p_payment_id;
  if not found then raise exception 'Règlement introuvable' using errcode='P0002'; end if;

  perform i.id from public.cv_customer_invoices i where i.id=v_invoice_id for update;

  select p.status,p.amount,p.method into v_status,v_amount,v_method
  from public.cv_customer_invoice_payments p
  where p.id=p_payment_id and p.invoice_id=v_invoice_id for update;
  if not found then raise exception 'Règlement introuvable' using errcode='P0002'; end if;

  if p_action='confirmed' then
    if v_status='pending' then
      update public.cv_customer_invoice_payments set status='confirmed' where id=p_payment_id;
      v_status:='confirmed';
    elsif v_status is distinct from 'confirmed' then
      raise exception 'Ce règlement ne peut plus être confirmé' using errcode='22023';
    end if;
  elsif p_action='rejected' then
    if v_status<>'pending' or v_method not in ('Chèque','Effet') then
      raise exception 'Seul un chèque ou effet en attente peut être marqué rejeté' using errcode='22023';
    end if;
    update public.cv_customer_invoice_payments set status='rejected' where id=p_payment_id;
    v_status:='rejected';
  else
    if v_method not in ('Chèque','Effet') then
      raise exception 'La suppression globale de facture est réservée aux chèques et effets' using errcode='22023';
    end if;

    -- Removing one cheque/effect cancels the whole grouped invoice, including
    -- cash/transfer payments and every order/line allocation attached to it.
    delete from public.cv_customer_invoice_payment_allocations where invoice_id=v_invoice_id;
    delete from public.cv_customer_invoice_payments where invoice_id=v_invoice_id;
    delete from public.cv_customer_invoice_line_allocations where invoice_id=v_invoice_id;
    delete from public.cv_customer_invoice_orders where invoice_id=v_invoice_id;
    delete from public.cv_customer_invoices where id=v_invoice_id;
    v_status:='deleted';
  end if;

  return query select p_payment_id,v_invoice_id,v_status,v_amount;
end;
$function$;