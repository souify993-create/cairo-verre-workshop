-- cv_order_lines are rebuilt during every relational workshop sync.
-- Keep invoice allocations as immutable snapshots without blocking that sync.
alter table public.cv_customer_invoice_line_allocations
  drop constraint if exists cv_customer_invoice_line_allocations_order_line_id_fkey;
