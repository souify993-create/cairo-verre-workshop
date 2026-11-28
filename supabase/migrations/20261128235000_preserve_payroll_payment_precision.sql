alter table public.cv_employee_salary_payments
  alter column amount type numeric(18,8)
  using amount::numeric(18,8);
update public.workshop_state set payload=payload where id=1;
