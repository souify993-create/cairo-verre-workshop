-- Exercises the relational-first writer inside a transaction and rolls everything back.
-- No synthetic customer or revision change is retained after this test.
begin;

select set_config(
  'request.jwt.claim.sub',
  (select id::text from auth.users
   where raw_app_meta_data ->> 'role' = 'admin'
     and raw_app_meta_data ->> 'application' = 'cairo-verre'
   order by created_at limit 1),
  true
);

select set_config(
  'request.jwt.claims',
  jsonb_build_object(
    'sub', (select id::text from auth.users
            where raw_app_meta_data ->> 'role' = 'admin'
              and raw_app_meta_data ->> 'application' = 'cairo-verre'
            order by created_at limit 1),
    'app_metadata', jsonb_build_object('role','admin','application','cairo-verre')
  )::text,
  true
);

do $test$
declare
  v_base jsonb;
  v_proposed jsonb;
  v_customer jsonb := jsonb_build_object(
    'id','relational-merge-rollback-test',
    'name','Rollback Test Customer',
    'phone','0000000000'
  );
  v_revision bigint;
begin
  v_base := public.cv_build_relational_payload();
  v_proposed := jsonb_set(
    v_base,
    '{customers}',
    (v_base -> 'customers') || jsonb_build_array(v_customer),
    true
  );

  select result.revision into v_revision
  from public.save_cv_relational_payload_merge(v_base, v_proposed) as result;

  if not exists (
    select 1 from public.cv_customers
    where id = 'relational-merge-rollback-test'
  ) then
    raise exception 'Relational writer did not insert the proposed customer';
  end if;

  if v_revision <= 0 then
    raise exception 'Relational revision did not advance';
  end if;
end;
$test$;

rollback;
