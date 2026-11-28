do $$
declare r record; definition text;
begin
  for r in select oid from pg_proc where pronamespace='public'::regnamespace and proname in ('sync_cv_documents_from_workshop_state','sync_cv_procurement_from_workshop_state') loop
    definition := pg_get_functiondef(r.oid);
    definition := replace(definition, repeat(chr(92),2)||'d', '[0-9]');
    execute definition;
  end loop;
end $$;
update public.workshop_state set payload=payload where id=1;
