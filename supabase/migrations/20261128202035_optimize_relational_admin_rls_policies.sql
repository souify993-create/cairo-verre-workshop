-- Evaluate JWT claims once per statement rather than once per row.
do $$
declare
  p record;
  new_using text;
  new_check text;
begin
  for p in
    select schemaname, tablename, policyname, qual, with_check
    from pg_policies
    where schemaname='public'
      and tablename like 'cv\_%' escape '\'
      and coalesce(qual,'') like '%auth.jwt()%'
      and coalesce(qual,'') not like '%SELECT auth.jwt()%'
  loop
    new_using := replace(p.qual, 'auth.jwt()', '(select auth.jwt())');
    new_check := replace(p.with_check, 'auth.jwt()', '(select auth.jwt())');
    execute format(
      'alter policy %I on %I.%I using (%s) with check (%s)',
      p.policyname, p.schemaname, p.tablename, new_using, new_check
    );
  end loop;
end $$;
