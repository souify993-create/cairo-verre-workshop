-- These functions are invoked by trusted database triggers only.
-- They must not be callable as public PostgREST RPC endpoints.
revoke execute on function public.sync_cv_documents_from_workshop_state() from public, anon, authenticated;
revoke execute on function public.sync_cv_payroll_from_workshop_state() from public, anon, authenticated;
revoke execute on function public.sync_cv_procurement_from_workshop_state() from public, anon, authenticated;
