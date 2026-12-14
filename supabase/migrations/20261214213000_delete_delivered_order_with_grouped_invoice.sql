create or replace function public.cv_delete_delivered_order(p_order_id text)
returns table(deleted_order_id text, deleted_invoice_id text)
language plpgsql
security definer
set search_path = ''
as $function$
declare
  v_invoice_id text;
  v_invoice_order_count integer;
begin
  if auth.uid() is null
     or coalesce(auth.jwt() -> 'app_metadata' ->> 'role', '') <> 'admin'
     or coalesce(auth.jwt() -> 'app_metadata' ->> 'application', '') <> 'cairo-verre' then
    raise exception 'Admin access required' using errcode = '42501';
  end if;

  if coalesce(trim(p_order_id), '') = '' then
    raise exception 'Commande invalide' using errcode = '22023';
  end if;

  perform 1 from public.cv_orders where id = p_order_id for update;
  if not found then
    raise exception 'Commande introuvable ou déjà supprimée' using errcode = 'P0002';
  end if;

  select io.invoice_id into v_invoice_id
  from public.cv_customer_invoice_orders io
  where io.order_id = p_order_id
  limit 1;

  if v_invoice_id is not null then
    perform 1 from public.cv_customer_invoices where id = v_invoice_id for update;
    select count(*) into v_invoice_order_count
    from public.cv_customer_invoice_orders
    where invoice_id = v_invoice_id;

    if v_invoice_order_count > 1 then
      raise exception 'Cette commande appartient à une facture regroupant plusieurs commandes. Pour préserver le montant et les règlements de cette facture, traitez la facture complète avant de supprimer cette commande.'
        using errcode = '23503';
    end if;

    delete from public.cv_documents
    where source_kind = 'grouped_customer_invoice'
      and source_id = v_invoice_id;
    delete from public.cv_customer_invoices where id = v_invoice_id;
  end if;

  delete from public.cv_orders where id = p_order_id;

  update public.cv_workshop_meta
  set revision = revision + 1,
      updated_at = now(),
      updated_by = auth.uid()
  where id = 1;

  return query select p_order_id, v_invoice_id;
end;
$function$;

revoke all on function public.cv_delete_delivered_order(text) from public;
grant execute on function public.cv_delete_delivered_order(text) to authenticated;
