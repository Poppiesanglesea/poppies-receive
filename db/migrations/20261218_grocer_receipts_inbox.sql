-- Grocer effective receipt dates and read-only owner inbox. No stock, price or request writes.
-- Keep view shape and existing manual closures. Backfilled old stock does not satisfy a later request.
-- A pre-entered delivery counts from its ledger timestamp, never from the earlier import.
do $guard$ begin
  if md5(pg_get_viewdef('public.v_order_requests'::regclass,true)) <> 'bf59b1eca64e02e5546fb06ac065898e'
     or md5(pg_get_functiondef('public.order_request_json(bigint)'::regprocedure)) <> '140bf2467a6bbd169f0e0fee10ec204f'
     or to_regprocedure('public.grocer_owner_inbox()') is not null then
    raise exception 'Grocer baseline changed. Review before applying.';
  end if;
end $guard$;

create or replace view public.v_order_requests as
select r.id,r.stock_item_id,r.free_text,r.supplier,r.supplier_source,r.department,
  r.qty_hint,r.note,r.requested_by,r.requested_at,r.status,
  case when d.received_at is not null then 'received' else r.status end as effective_status,
  coalesce(d.received_at,r.closed_at) as effective_closed_at,
  case when d.received_at is not null then 'delivery' else r.closed_by end as effective_closed_by
from public.order_requests r
left join public.stock_items i on i.id=r.stock_item_id
left join lateral (
  -- Invoices only carry a local day. Keep the later booking requirement even on the same day.
  select min(case when coalesce(r.department,i.department)='Grocer'
                  then greatest(l.created_at,l.occurred_at) else l.created_at end) as received_at
  from public.stock_ledger l
  where r.status in ('open','on_order') and r.stock_item_id is not null
    and l.stock_item_id=r.stock_item_id and l.movement_type='delivery' and l.qty_base>0
    and l.created_at>r.requested_at
    and (coalesce(r.department,i.department) is distinct from 'Grocer' or
      (l.occurred_at>=date_trunc('day',r.requested_at,'Australia/Melbourne')
       and l.occurred_at<=now()))
) d on true;

CREATE OR REPLACE FUNCTION public.order_request_json(p_id bigint)
 RETURNS jsonb
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO 'public', 'pg_temp'
AS $function$
  select jsonb_build_object('id', r.id, 'stock_item_id', r.stock_item_id, 'name', coalesce(s.name, r.free_text),
           'free_text', r.free_text, 'supplier', r.supplier, 'supplier_source', r.supplier_source,
           'department', coalesce(r.department, s.department), 'qty_hint', r.qty_hint, 'note', r.note,
           'requested_by', r.requested_by, 'requested_at', r.requested_at, 'status', r.effective_status,
           'expected_day', case when r.effective_status in ('open','on_order') and coalesce(r.department,s.department)='Grocer' then
             (select (min(l.occurred_at) at time zone 'Australia/Melbourne')::date from public.stock_ledger l
               where l.stock_item_id=r.stock_item_id and l.movement_type='delivery' and l.qty_base>0
                 and l.created_at>r.requested_at and l.occurred_at>now()) end,
           'closed_at', r.effective_closed_at, 'closed_by', r.effective_closed_by)
    from v_order_requests r left join stock_items s on s.id = r.stock_item_id
   where r.id = p_id
$function$;

create function public.grocer_owner_inbox() returns jsonb
language sql stable security definer set search_path = public,pg_temp
as $inbox$
with pending as (
  select r.id,coalesce(i.name,r.free_text,'Stock request') as product,r.requested_at,r.supplier,r.effective_status,
    bad.days
  from public.v_order_requests r left join public.stock_items i on i.id=r.stock_item_id
  left join lateral (
    select max((l.occurred_at at time zone 'Australia/Melbourne')::date) as days
    from public.stock_ledger l
    where l.stock_item_id=r.stock_item_id and l.movement_type='delivery' and l.qty_base>0
      and l.created_at>r.requested_at and (l.occurred_at>now() or
        l.occurred_at<date_trunc('day',r.requested_at,'Australia/Melbourne'))
  ) bad on true
  where r.effective_status in ('open','on_order') and coalesce(r.department,i.department)='Grocer'
), jobs as (
  select j.jobname, latest.status,latest.start_time from cron.job j
  cross join lateral (select d.status,d.start_time from cron.job_run_details d
    where d.jobid=j.jobid and d.status in ('succeeded','failed') order by d.start_time desc limit 1) latest
  where j.active and j.jobname in ('poll_square_orders','sync_square_catalog_daily','produce-price-sweep',
    'packaged-price-sweep','invoice_reader_xero_recovery','order-sheet-snapshot','new-stock-sweep')
), items(priority,kind,title,detail,day,request_id) as (
  select 1,'job',jobname,'Latest scheduled run failed',(start_time at time zone 'Australia/Melbourne')::date,null::bigint from jobs where status='failed'
  union all
  select 1,'job','Daily engine',steps_failed::text||' steps failed',(ran_at at time zone 'Australia/Melbourne')::date,null
    from (select steps_failed,ran_at from public.engine_runs order by ran_at desc limit 1) e where steps_failed>0
  union all
  select 2,'held',coalesce(nullif(supplier_folder,''),'Supplier unknown'),coalesce(department,'Unassigned')||' · '||case when hold_reason ilike '%no quantity printed%' then 'Missing quantity on invoice' else 'Invoice held for review' end,
    (received_at at time zone 'Australia/Melbourne')::date,null
    from public.invoice_ingest_queue where status='held' and (department in ('Grocer','Cafe') or department is null)
  union all
  select 3,'gap',supplier,'Check bill '||coalesce(bill_number,'number unavailable')||' against Deliveries',bill_date,null
    from public.v_invoice_intake_overdue
  union all
  select case when days is null then 6 else 4 end,
    case when days>(now() at time zone 'Australia/Melbourne')::date then 'expected'
         when days is not null then 'earlier' when nullif(trim(supplier),'') is null then 'supplier' else 'age' end,
    product,coalesce(supplier,'No supplier')||' · requested '||to_char(requested_at at time zone 'Australia/Melbourne','DD Mon'),
    coalesce(days,(requested_at at time zone 'Australia/Melbourne')::date),id
  from pending where days is not null or nullif(trim(supplier),'') is null or (effective_status='open' and requested_at<=now()-interval '7 days')
  union all
  select 5,'line',supplier,description,last_seen,null from public.v_ingest_backlog_lines
    where department='Grocer' and last_seen >= (now() at time zone 'Australia/Melbourne')::date-14
  union all
  select 6,'enquiry','Customer follow-up',count(*)::text||' open for at least 7 days',min((created_at at time zone 'Australia/Melbourne')::date),null
    from public.customer_enquiries where removed_at is null and status in ('open','on_order','arrived') and created_at <=now()-interval '7 days' having count(*)>0
)
select jsonb_build_object('checked_at',now(),'items',coalesce(jsonb_agg(to_jsonb(items) order by priority,day,title,request_id),'[]'::jsonb)) from items
$inbox$;
revoke all on function public.grocer_owner_inbox() from public,anon,authenticated;
grant execute on function public.grocer_owner_inbox() to service_role;

do $check$ begin
  if has_function_privilege('anon','public.grocer_owner_inbox()','execute')
     or has_function_privilege('authenticated','public.grocer_owner_inbox()','execute')
     or not has_function_privilege('service_role','public.grocer_owner_inbox()','execute')
     or jsonb_typeof(public.grocer_owner_inbox()->'items') is distinct from 'array' then
    raise exception 'Inbox access or response failed';
  end if;
  if exists(select 1 from public.v_order_requests where effective_status in ('open','on_order')
    and department='Grocer' and stock_item_id is not null group by stock_item_id having count(*)>1) then
    raise exception 'Would expose duplicate open requests';
  end if;
end $check$;
