alter table public.cv_orders
  alter column total_ttc type numeric(18,5)
  using total_ttc::numeric(18,5);
alter table public.cv_documents
  alter column total_ttc type numeric(18,5)
  using total_ttc::numeric(18,5);
update public.workshop_state set payload=payload where id=1;
