-- Retire the legacy JSONB runtime only after the relational cutover and verified backups.
-- Keep the old table and functions temporarily for rollback/reference; do not drop data.
begin;

drop trigger if exists sync_cv_accessory_purchases_after_workshop_state on public.workshop_state;
drop trigger if exists sync_cv_customers_after_workshop_state on public.workshop_state;
drop trigger if exists sync_cv_documents_after_workshop_state on public.workshop_state;
drop trigger if exists sync_cv_orders_after_workshop_state on public.workshop_state;
drop trigger if exists sync_cv_payroll_after_workshop_state on public.workshop_state;
drop trigger if exists sync_cv_procurement_after_workshop_state on public.workshop_state;

revoke all on table public.workshop_state from public, anon, authenticated;

revoke all on function public.save_workshop_state(jsonb, bigint) from public, anon, authenticated;
revoke all on function public.save_workshop_state_merge(jsonb, jsonb) from public, anon, authenticated;

revoke all on function public.sync_cv_accessory_purchases_from_workshop_state() from public, anon, authenticated;
revoke all on function public.sync_cv_customers_from_workshop_state() from public, anon, authenticated;
revoke all on function public.sync_cv_documents_from_workshop_state() from public, anon, authenticated;
revoke all on function public.sync_cv_orders_from_workshop_state() from public, anon, authenticated;
revoke all on function public.sync_cv_payroll_from_workshop_state() from public, anon, authenticated;
revoke all on function public.sync_cv_procurement_from_workshop_state() from public, anon, authenticated;

comment on table public.workshop_state is
  'Retired legacy JSONB aggregate. Live application uses relational cv_* tables and relational RPCs. Preserved temporarily for rollback/reference; access revoked from browser roles.';

commit;
