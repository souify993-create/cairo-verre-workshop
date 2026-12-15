create or replace function public.cv_update_grouped_customer_invoice_payment(p_payment_id text, p_action text)
returns table(payment_id text, invoice_id text, status text, amount numeric)
language plpgsql security definer set search_path to ''
as $function$
declare v_invoice_id text; v_status text; v_amount numeric(14,2); v_method text;
begin
  if auth.uid() is null or coalesce(auth.jwt() -> 'app_metadata' ->> 'role','') <> 'admin' or coalesce(auth.jwt() -> 'app_metadata' ->> 'application','') <> 'cairo-verre' then raise exception 'Admin access required' using errcode='42501'; end if;
  if coalesce(trim(p_payment_id),'')='' or coalesce(p_action,'') not in ('confirmed','rejected','delete') then raise exception 'Action de règlement invalide' using errcode='22023'; end if;
  select p.invoice_id into v_invoice_id from public.cv_customer_invoice_payments as p where p.id=p_payment_id;
  if not found then raise exception 'Règlement introuvable' using errcode='P0002'; end if;
  perform i.id from public.cv_customer_invoices as i where i.id=v_invoice_id for update;
  select p.status,p.amount,p.method into v_status,v_amount,v_method from public.cv_customer_invoice_payments as p where p.id=p_payment_id and p.invoice_id=v_invoice_id for update;
  if not found then raise exception 'Règlement introuvable' using errcode='P0002'; end if;
  if p_action='confirmed' then
    if v_status='pending' then update public.cv_customer_invoice_payments as p set status='confirmed' where p.id=p_payment_id; v_status:='confirmed'; elsif v_status is distinct from 'confirmed' then raise exception 'Ce règlement ne peut plus être confirmé' using errcode='22023'; end if;
  elsif p_action='rejected' then
    if v_status<>'pending' or v_method not in ('Chèque','Effet') then raise exception 'Seul un chèque ou effet en attente peut être marqué rejeté' using errcode='22023'; end if;
    update public.cv_customer_invoice_payments as p set status='rejected' where p.id=p_payment_id; v_status:='rejected';
  else
    if v_method not in ('Chèque','Effet') then raise exception 'La suppression globale de facture est réservée aux chèques et effets' using errcode='22023'; end if;
    delete from public.cv_customer_invoice_payment_allocations as pa where pa.invoice_id=v_invoice_id;
    delete from public.cv_customer_invoice_payments as p where p.invoice_id=v_invoice_id;
    delete from public.cv_customer_invoice_line_allocations as la where la.invoice_id=v_invoice_id;
    delete from public.cv_customer_invoice_orders as io where io.invoice_id=v_invoice_id;
    delete from public.cv_customer_invoices as i where i.id=v_invoice_id;
    v_status:='deleted';
  end if;
  return query select p_payment_id,v_invoice_id,v_status,v_amount;
end;
$function$;
revoke all on function public.cv_update_grouped_customer_invoice_payment(text,text) from public, anon;
grant execute on function public.cv_update_grouped_customer_invoice_payment(text,text) to authenticated;
create or replace view public.cv_customer_balances with (security_invoker = true) as
with order_amounts as (
  select o.customer_name as customer,
    sum(case when o.status='delivered' then greatest(coalesce(o.total_ttc,0),0) else 0 end) as total,
    sum(coalesce((select sum(greatest(coalesce(p.amount,0),0)) from public.cv_order_payments p where p.order_id=o.id and p.status is distinct from 'cancelled'),0))
    + sum(coalesce((select sum(greatest(coalesce(a.amount,0),0)) from public.cv_customer_invoice_payment_allocations a join public.cv_customer_invoice_payments ip on ip.id=a.payment_id where a.order_id=o.id and ip.status is distinct from 'cancelled' and ip.status is distinct from 'rejected'),0))
    - sum(coalesce((select sum(greatest(coalesce(r.amount,0),0)) from public.cv_order_refunds r where r.order_id=o.id and r.status='confirmed'),0)) as paid,
    sum(case when o.status='delivered' then coalesce((select sum(greatest(coalesce(a.amount,0),0)) from public.cv_order_avoirs a where a.order_id=o.id and a.status='pending'),0) else 0 end) as pending_avoirs
  from public.cv_orders o where o.status<>'draft' and nullif(trim(o.customer_name),'') is not null group by o.customer_name
)
select customer,total,paid,greatest(0,total-paid) as remaining,greatest(coalesce(pending_avoirs,0),greatest(0,paid-total)) as credit from order_amounts;