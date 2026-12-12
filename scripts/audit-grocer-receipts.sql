-- Read only. A delivery entered after a request can refer to older stock.
-- Check the actual goods and supplier paperwork before changing any request.
-- Ignore same-day time differences as invoice dates may lack a time.
with candidates as (
  select r.id, r.stock_item_id, r.requested_at, r.effective_closed_at,
    (r.requested_at at time zone 'Australia/Melbourne')::date as requested_day,
    (now() at time zone 'Australia/Melbourne')::date as today
  from public.v_order_requests r
  join public.stock_items i on i.id = r.stock_item_id
  where coalesce(r.department,i.department) = 'Grocer'
    and r.status in ('open','on_order') and r.effective_status = 'received'
    and r.effective_closed_by = 'delivery'
), evidence as (
  select c.*, (l.occurred_at at time zone 'Australia/Melbourne')::date as delivery_day
  from candidates c join public.stock_ledger l on l.stock_item_id = c.stock_item_id
    and l.created_at > c.requested_at and l.qty_base > 0 and l.movement_type = 'delivery'
)
select id as request_id, requested_day, min(delivery_day) as first_delivery_day,
  max(delivery_day) as last_delivery_day,
  (effective_closed_at at time zone 'Australia/Melbourne')::date as marked_received_day
from evidence
group by id, requested_day, effective_closed_at
having not bool_or(coalesce(delivery_day between requested_day and today,false))
order by requested_day, id;
