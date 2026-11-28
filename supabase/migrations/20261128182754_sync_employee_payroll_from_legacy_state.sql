create or replace function public.sync_cv_payroll_from_workshop_state()
returns trigger language plpgsql security definer set search_path=public as $$
declare e jsonb; p jsonb; a jsonb;
begin
  for e in select value from jsonb_array_elements(coalesce(new.payload->'employees','[]'::jsonb)) loop
    if coalesce(e->>'id','')='' then continue; end if;
    insert into cv_employees(id,name,phone,weekly_salary,active,source_data)
    values(e->>'id',coalesce(e->>'name',''),e->>'phone',coalesce(nullif(e->>'weeklySalary','')::numeric,0),coalesce((e->>'active')::boolean,true),e)
    on conflict(id) do update set name=excluded.name,phone=excluded.phone,weekly_salary=excluded.weekly_salary,active=excluded.active,source_data=excluded.source_data;
  end loop;
  for p in select value from jsonb_array_elements(coalesce(new.payload->'payrollWeeks','[]'::jsonb)) loop
    if coalesce(p->>'id','')='' or coalesce(p->>'weekStart','')='' then continue; end if;
    insert into cv_payroll_weeks(id,employee_id,week_start,source_data) values(p->>'id',p->>'employeeId',(p->>'weekStart')::date,p)
    on conflict(id) do update set employee_id=excluded.employee_id,week_start=excluded.week_start,source_data=excluded.source_data;
    delete from cv_employee_attendance where payroll_week_id=p->>'id';
    for a in select value from jsonb_array_elements(coalesce(p->'attendance','[]'::jsonb)) loop
      if coalesce(a->>'date','') !~ '^[0-9]{4}-[0-9]{2}-[0-9]{2}$' then continue; end if;
      insert into cv_employee_attendance(payroll_week_id,attendance_date,hours,source_data)
      values(p->>'id',(a->>'date')::date,coalesce(nullif(a->>'hours','')::numeric,0),a)
      on conflict(payroll_week_id,attendance_date) do update set hours=excluded.hours,source_data=excluded.source_data;
    end loop;
    delete from cv_employee_advances where payroll_week_id=p->>'id';
    for a in select value from jsonb_array_elements(coalesce(p->'advances','[]'::jsonb)) loop
      if coalesce(a->>'id','')='' then continue; end if;
      insert into cv_employee_advances(id,payroll_week_id,payment_date,amount,method,source_data)
      values(a->>'id',p->>'id',case when coalesce(a->>'date','') ~ '^[0-9]{4}-[0-9]{2}-[0-9]{2}$' then (a->>'date')::date else null end,coalesce(nullif(a->>'amount','')::numeric,0),a->>'method',a);
    end loop;
    delete from cv_employee_salary_payments where payroll_week_id=p->>'id';
    for a in select value from jsonb_array_elements(coalesce(p->'salaryPayments','[]'::jsonb)) loop
      if coalesce(a->>'id','')='' then continue; end if;
      insert into cv_employee_salary_payments(id,payroll_week_id,payment_date,amount,method,source_data)
      values(a->>'id',p->>'id',case when coalesce(a->>'date','') ~ '^[0-9]{4}-[0-9]{2}-[0-9]{2}$' then (a->>'date')::date else null end,coalesce(nullif(a->>'amount','')::numeric,0),a->>'method',a);
    end loop;
  end loop;
  return new;
end $$;
drop trigger if exists sync_cv_payroll_after_workshop_state on public.workshop_state;
create trigger sync_cv_payroll_after_workshop_state after insert or update of payload on public.workshop_state for each row execute function public.sync_cv_payroll_from_workshop_state();
update public.workshop_state set payload=payload where id=1;
