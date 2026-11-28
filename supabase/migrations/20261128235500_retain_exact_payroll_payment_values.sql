alter table public.cv_employee_salary_payments
  alter column amount type numeric
  using amount::numeric;
update public.workshop_state set payload=payload where id=1;
