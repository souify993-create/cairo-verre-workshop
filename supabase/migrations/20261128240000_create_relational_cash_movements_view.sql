create or replace view public.cv_cash_movements
with (security_invoker = true)
as
select
  p.id as id,
  o.id as source_id,
  o.number as reference,
  p.method,
  case when p.method = 'Remise' then 'Sortie' else 'Entrée' end as direction,
  greatest(coalesce(p.amount,0),0) as amount,
  case when p.method = 'Remise' then 'Remise' else 'Paiement' end as kind,
  o.customer_name as counterparty,
  coalesce(p.due_date,p.payment_date) as movement_date
from public.cv_order_payments p
join public.cv_orders o on o.id=p.order_id
where p.status is distinct from 'cancelled'
  and p.status is distinct from 'pending'
  and not (p.status is null and p.method in ('Chèque','Effet'))
  and greatest(coalesce(p.amount,0),0)>0

union all

select
  r.id,
  o.id,
  o.number,
  r.method,
  'Sortie',
  greatest(coalesce(r.amount,0),0),
  'Remboursement',
  o.customer_name,
  r.refund_date
from public.cv_order_refunds r
join public.cv_orders o on o.id=r.order_id
where r.status='confirmed' and greatest(coalesce(r.amount,0),0)>0

union all

select
  'initial:'||i.id,
  i.id,
  coalesce(i.invoice_number,''),
  i.payment_method,
  'Sortie',
  greatest(coalesce(i.paid_amount,0),0),
  'Achat fournisseur',
  i.supplier_name_snapshot,
  null::date
from public.cv_supplier_invoices i
where greatest(coalesce(i.paid_amount,0),0)>0
  and i.payment_method is distinct from 'Non réglé'

union all

select
  p.id,
  i.id,
  coalesce(p.reference,i.invoice_number,''),
  p.method,
  'Sortie',
  greatest(coalesce(p.amount,0),0),
  'Achat fournisseur',
  i.supplier_name_snapshot,
  coalesce(p.due_date,p.payment_date)
from public.cv_supplier_payments p
join public.cv_supplier_invoices i on i.id=p.supplier_invoice_id
where p.status is distinct from 'pending'
  and p.status is distinct from 'cancelled'
  and not (p.status is null and p.method in ('Chèque','Effet'))
  and greatest(coalesce(p.amount,0),0)>0

union all

select
  a.id,
  a.payroll_week_id,
  w.week_start::text,
  'Espèces',
  'Sortie',
  greatest(coalesce(a.amount,0),0),
  'Avance salaire',
  e.name,
  a.payment_date
from public.cv_employee_advances a
join public.cv_payroll_weeks w on w.id=a.payroll_week_id
left join public.cv_employees e on e.id=w.employee_id

union all

select
  p.id,
  p.payroll_week_id,
  w.week_start::text,
  p.method,
  'Sortie',
  greatest(coalesce(p.amount,0),0),
  'Règlement salaire',
  e.name,
  p.payment_date
from public.cv_employee_salary_payments p
join public.cv_payroll_weeks w on w.id=p.payroll_week_id
left join public.cv_employees e on e.id=w.employee_id;
