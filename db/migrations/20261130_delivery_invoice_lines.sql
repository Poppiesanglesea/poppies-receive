-- delivery_invoice_lines — what came in on one invoice, for the Recent deliveries list (30 Nov 2026).
-- STATUS: STAGED, NOT APPLIED. Needs Josh's yes. Tests: db/tests/delivery_invoice_lines_test.sql (local, rolled back).
-- Read-only: one STABLE function, no table, no data change. service_role only; covered by delivery_app_selfcheck
-- (delivery_% functions). The Edge route GET /recent-deliveries/:source_id calls it with p_owner = the caller's owner key.
--
-- Returns null when the invoice has no retail line (same rule as delivery_recent_list: Grocer, Gift Store, Garden),
-- else {source_id, supplier, invoice_number, invoice_date, lines[], open_jobs, total_ex (owner only)}.
-- Each line: line_no, description, qty, unit, department, sku, status, stock_item_id, stock_name, and for the owner only
-- unit_price_ex_gst and line_total_ex_gst. Staff never receive cost fields (they are left out, not nulled).
-- status: 'booked' (booked to stock), 'waiting' (an unresolved waiting line, the same test delivery_recent_list uses for
-- its "waiting" count), else 'not_booked'.
-- Rollback: db/rollback/20261130_delivery_invoice_lines_rollback.sql
do $rerun$ begin
  if to_regprocedure('public.delivery_invoice_lines(text,boolean)') is not null then
    raise exception 'delivery_invoice_lines refused: it already exists. Roll it back first to re-apply.';
  end if;
  if to_regclass('public.invoice_lines') is null or to_regclass('public.ingest_unmatched') is null
     or to_regclass('public.delivery_tasks') is null or to_regprocedure('public.delivery_app_selfcheck()') is null then
    raise exception 'delivery_invoice_lines refused: a table or function it reads is missing';
  end if;
end $rerun$;

create function public.delivery_invoice_lines(p_source_id text, p_owner boolean default false) returns jsonb
language sql stable security definer set search_path to 'public', 'pg_temp' as $$
  with l as (
    select l.*, s.name as stock_name,
           case when l.booked then 'booked'
                when exists (select 1 from ingest_unmatched u
                              where u.resolved_at is null and u.source_tag = 'invoice:' || l.source_id
                                and regexp_replace(u.description, '\s*\[UNRESOLVED UNIT:[^\]]*\]$', '') = l.description)
                  then 'waiting'
                else 'not_booked' end as status
      from invoice_lines l
      left join stock_items s on s.id = l.stock_item_id
     where l.source_id = p_source_id and l.department in ('Grocer', 'Gift Store', 'Garden'))
  select case when not exists (select 1 from l) then null else jsonb_build_object(
    'source_id', p_source_id,
    'supplier', (select max(supplier) from l),
    'invoice_number', (select max(invoice_number) from l),
    'invoice_date', (select max(invoice_date) from l),
    'open_jobs', (select count(*) from delivery_tasks t where t.source_id = p_source_id and t.status = 'open'),
    'lines', (select jsonb_agg(
                jsonb_build_object('line_no', l.line_no, 'description', l.description, 'qty', l.qty, 'unit', l.unit,
                                   'department', l.department, 'sku', l.sku, 'status', l.status,
                                   'stock_item_id', case when l.booked then l.stock_item_id end,
                                   'stock_name', case when l.booked then l.stock_name end)
                || case when p_owner then jsonb_build_object('unit_price_ex_gst', l.unit_price_ex_gst,
                                                             'line_total_ex_gst', l.line_total_ex_gst)
                        else '{}'::jsonb end
                order by l.line_no, l.id) from l))
    || case when p_owner then jsonb_build_object('total_ex', (select sum(line_total_ex_gst) from l)) else '{}'::jsonb end
  end
$$;

revoke all on function public.delivery_invoice_lines(text, boolean) from public, anon, authenticated;
grant execute on function public.delivery_invoice_lines(text, boolean) to service_role;
