-- Only order.accessories is the stock-consumption source used by the
-- current application ledger. lines.accessories is a duplicate document/detail
-- representation and must not be added a second time to stock consumption.
delete from public.cv_order_accessories
where id like '%:line-accessory:%';
