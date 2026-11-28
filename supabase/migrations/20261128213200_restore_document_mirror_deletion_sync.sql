-- Restore deletion reconciliation for document mirrors.
-- The later document-line metadata migration replaced the sync function without
-- carrying forward the stale-draft cleanup. Keep workshop_state authoritative.

do $migration$
declare
  definition text;
  patched text;
begin
  select pg_get_functiondef('public.sync_cv_documents_from_workshop_state()'::regprocedure)
    into definition;

  if position('delete from cv_documents existing' in definition) = 0 then
    patched := replace(
      definition,
      E'  return new;\nend;',
      E'  delete from cv_documents existing\n'
      || E'  where existing.source_kind = ''legacy_draft''\n'
      || E'    and not exists (\n'
      || E'      select 1 from jsonb_array_elements(coalesce(new.payload->''drafts'',''[]''::jsonb)) item(value)\n'
      || E'      where item.value->>''id'' = existing.source_id\n'
      || E'    );\n'
      || E'  delete from cv_documents existing\n'
      || E'  where existing.source_kind = ''legacy_independent_invoice''\n'
      || E'    and not exists (\n'
      || E'      select 1 from jsonb_array_elements(coalesce(new.payload->''independentInvoices'',''[]''::jsonb)) item(value)\n'
      || E'      where item.value->>''id'' = existing.source_id\n'
      || E'    );\n\n'
      || E'  return new;\nend;'
    );

    if patched = definition then
      raise exception 'Could not safely patch document mirror cleanup function';
    end if;

    execute patched;
  end if;
end
$migration$;

-- Reconcile only through the existing trusted trigger; source JSON is unchanged.
update public.workshop_state set payload = payload where id = 1;
