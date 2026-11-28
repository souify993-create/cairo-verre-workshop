-- Keep the normalized accessory purchase ledger in sync with the existing
-- workshop_state source without changing any application calculation or UI flow.
-- Both supplier-invoice accessory purchases and direct Stock-page entries are
-- already represented in payload.accessoryPurchases.
update public.cv_accessory_stock_movements
set source_data = coalesce(source_data, '{}'::jsonb)
  || jsonb_build_object('source_collection', 'accessoryPurchases')
where movement_type = 'purchase';

create or replace function public.sync_cv_accessory_purchases_from_workshop_state()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
begin
  if jsonb_typeof(new.payload -> 'accessoryPurchases') <> 'array' then
    raise exception 'Invalid accessoryPurchases collection' using errcode = '22023';
  end if;

  insert into public.cv_accessory_stock_movements
    (id, accessory_id, label_snapshot, movement_type, quantity, movement_date, source_data)
  select
    item.value ->> 'id',
    item.value ->> 'accessoryId',
    coalesce(nullif(item.value ->> 'label', ''), item.value ->> 'accessoryId', 'Accessoire'),
    'purchase',
    (item.value ->> 'quantity')::numeric,
    null,
    item.value || jsonb_build_object('source_collection', 'accessoryPurchases')
  from jsonb_array_elements(new.payload -> 'accessoryPurchases') as item(value)
  where nullif(item.value ->> 'id', '') is not null
    and nullif(item.value ->> 'accessoryId', '') is not null
    and coalesce(item.value ->> 'quantity', '') ~ '^-?[0-9]+(\\.[0-9]+)?$'
  on conflict (id) do update
    set accessory_id = excluded.accessory_id,
        label_snapshot = excluded.label_snapshot,
        movement_type = excluded.movement_type,
        quantity = excluded.quantity,
        source_data = excluded.source_data
    where public.cv_accessory_stock_movements.source_data ->> 'source_collection' = 'accessoryPurchases';

  delete from public.cv_accessory_stock_movements as movement
  where movement.source_data ->> 'source_collection' = 'accessoryPurchases'
    and not exists (
      select 1
      from jsonb_array_elements(new.payload -> 'accessoryPurchases') as item(value)
      where item.value ->> 'id' = movement.id
    );

  return new;
end;
$$;

drop trigger if exists sync_cv_accessory_purchases_after_workshop_state on public.workshop_state;
create trigger sync_cv_accessory_purchases_after_workshop_state
after insert or update of payload on public.workshop_state
for each row
execute function public.sync_cv_accessory_purchases_from_workshop_state();

revoke all on function public.sync_cv_accessory_purchases_from_workshop_state() from public, anon, authenticated;
