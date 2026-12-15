-- Additive, read-only owner preview. Does not touch order settings, counts or purchasing.
begin;
-- Owner-only estimates stay separate from actual trading terms and schedules.
create schema if not exists grocer_trial;
revoke all on schema grocer_trial from public, anon, authenticated;
create table if not exists grocer_trial.profiles (
  supplier_id bigint primary key references public.suppliers(id),
  reviewed date not null,
  lead_estimate integer check (lead_estimate between 0 and 60),
  minimum numeric check (minimum>=0),
  free_over numeric check (free_over>=0),
  evidence text not null
);
revoke all on grocer_trial.profiles from public, anon, authenticated;
create function public.grocer_shadow_v1() returns jsonb
-- service_role has no direct ledger privileges. This fixed, parameterless
-- SELECT is executable by service_role alone. Keep every relation qualified.
language sql stable security definer set search_path=pg_catalog,pg_temp as $pilot$
with clock as (
  select (now() at time zone 'Australia/Melbourne')::date as d
), sync as (
  select st.checked_at, st.last_error is null and st.checked_at between now()-interval '45 minutes' and now()
    and coalesce((select not partial and status='ok' and ran_at between now()-interval '45 minutes' and now()
      from public.square_poll_log where not dry_run order by ran_at desc limit 1),false) healthy
  from square_count_guard.state st where st.singleton
), purchases as (
  select supplier,invoice_date,invoice_date-lag(invoice_date) over(partition by supplier order by invoice_date) gap
  from (select distinct supplier,invoice_date from public.processed_invoices cross join clock
    where invoice_date between d-105 and d and invoice_number is not null
      and (booked_count>0 or line_count>0) and invoice_number !~* '^BR?O[0-9]+$') f
), frequency as (
  select supplier,count(*) bill_count,max(invoice_date) last_bill,
    case when count(*)>=4 then round((percentile_cont(.5) within group(order by gap))::numeric)::int end typical_days
  from purchases group by supplier
), billing as (
  select supplier,case when count(*)=2 and min(days)=max(days) and min(days) between 0 and 120
    then min(days) end observed_terms
  from (
    select supplier,days,row_number() over(partition by supplier order by invoice_date desc,invoice_number) rn
    from (select supplier,invoice_number,invoice_date,
      case when min(due_date)=max(due_date) then min(due_date)-invoice_date end days
      from public.processed_invoices cross join clock
      where invoice_date between d-105 and d and invoice_number is not null
        and (booked_count>0 or line_count>0) and invoice_number !~* '^BR?O[0-9]+$'
      group by supplier,invoice_number,invoice_date) bills
  ) recent where rn<=2 group by supplier
), pilot as (
  -- Closed list. New products need explicit review, even within Pantry.
  select i.id,i.name,i.count_unit,i.shelf_life_days, m.vendor,m.pack,m.unique_pack,
         m.sources, s.name supplier, f.typical_days,f.bill_count,f.last_bill,b.observed_terms,
         (select case when count(*)=1 and min(vi.upc) ~ '^[0-9]{8,14}$' then right(min(vi.upc),4) end
          from public.square_sync_map sm join public.square_variation_identity vi on vi.variation_id=sm.square_variation_id
          where sm.stock_item_id=i.id and sm.sync_inventory and vi.live) barcode_end,
         carton.carton_size,carton.carton_consistent,carton.smallest_qty, a.payment_terms, sch.lead_days,
         prof.reviewed,prof.lead_estimate,prof.minimum,prof.free_over,prof.evidence,sch.order_cycle_days,
         sch.order_days,sch.delivery_days,sch.cutoff_local,sch.schedule_confirmed_on,
         sch.min_order_value,sch.min_order_confirmed,sch.min_order_units,
         sch.free_delivery_over,sch.delivery_fee,sch.standing_order,
         p.pack_cost,p.last_seen_on,p.needs_review,p.pack_grams price_pack,
         exists(select 1 from public.square_sales_map sm where sm.active and sm.retail_stock_item_id=i.id and sm.retail_units_base=1)
         and not exists(select 1 from public.square_sales_map sm where sm.active and sm.retail_stock_item_id=i.id and sm.retail_units_base is distinct from 1) sale_unit_ok
  from public.stock_items i
  join lateral (select min(supplier_id) vendor,min(pack_grams) pack,
      count(distinct pack_grams)=1 and bool_and(pack_grams is not null) unique_pack,
      count(distinct supplier_id)+max((supplier_id is null)::int) sources
    from public.supplier_product_map where stock_item_id=i.id) m on true
  join public.suppliers s on s.id=m.vendor and s.id in (22,38,39,67)
  left join grocer_trial.profiles prof on prof.supplier_id=s.id and prof.reviewed between (select d-90 from clock) and (select d from clock)
  left join billing b on b.supplier=s.name
  left join frequency f on f.supplier=s.name
  left join lateral (
    select max(ctn) carton_size, min(il.qty) smallest_qty,
      count(*)=count(ctn) and count(distinct ctn)=1 and bool_and(mod(il.qty,nullif(ctn,0))=0) carton_consistent
    from public.invoice_lines il cross join clock
    cross join lateral (select substring(upper(il.description) from '[(]CTN[ ]*([0-9]{1,4})[)]')::int ctn) parsed
    where il.stock_item_id=i.id and il.supplier=s.name and il.booked and il.qty>0
      and il.invoice_date between d-105 and d
  ) carton on true
  left join public.supplier_accounts a on a.supplier_id=s.id
  left join public.supplier_schedules sch on sch.supplier_key=case s.id when 67 then 'unique' else lower(s.name) end
  left join lateral (select pack_cost,pack_grams,last_seen_on,needs_review from public.supplier_prices
    where stock_item_id=i.id and supplier=s.name and effective_from<= (select d from clock)
    order by last_seen_on desc nulls last,effective_from desc,id desc limit 1) p on true
  where i.id in (867,2224,2226,2227,2225,2223,1879,1883,1882,3283,863,865,866,861,862,868,2246,1535,1534,131,1530,133,135,140,142,143,145,1531,147,134,148,141,1117,806,1029,1473,2197,2196,807,798,799,1474,800,802,801,1920,1913,2195,1912,838,836,837,1480,1481,1488,2157,2134,1373,1375,1374,1396,2108,1414,1410,1411,1412,2128,1420,1416,1418,1427,1419,1417,1422,1421,1440,1423,1426)
    and i.is_active and not i.archived and i.department='Grocer' and i.inventory_mode='scan'
    and i.category in ('Pantry','Confectionery','Dry Goods','Pantry & Grocery')
    and i.grams_per_count_unit=1 and not coalesce(i.perishable_no_stock,false)
    and (i.shelf_life_days is null or i.shelf_life_days>=30)
), anchors as (
  -- A stocktake replaces the previous balance. Apply only strictly later
  -- movements, matching v_stock_on_hand including its ID tie-breaker.
  select p.id, a.occurred_at live_at,a.qty_base live_qty,a.source live_source,
    b.occurred_at prior_at,b.qty_base prior_qty
  from pilot p cross join clock
  left join lateral (
    select occurred_at,qty_base,source from public.stock_ledger
    where stock_item_id=p.id and movement_type='stocktake' and occurred_at<=now()
    order by occurred_at desc,id desc limit 1
  ) a on true
  left join lateral (
    select occurred_at,qty_base,source from public.stock_ledger
    where stock_item_id=p.id and movement_type='stocktake'
      and occurred_at<((d-28)::timestamp at time zone 'Australia/Melbourne')
      and created_at<((d-28)::timestamp at time zone 'Australia/Melbourne')
    order by occurred_at desc,id desc limit 1
  ) b on true
), movements as (
  select l.stock_item_id id,
    coalesce(max(a.live_qty),0)+coalesce(sum(l.qty_base) filter(
      where l.movement_type<>'stocktake' and (a.live_at is null or l.occurred_at>a.live_at)),0) balance,
    max(l.occurred_at) filter(where l.movement_type='stocktake') counted,
    max(l.occurred_at) filter(where l.movement_type='delivery') received,
    min(day) first_seen,
    -- Replay at the start of the last 28 complete local days. Late imports
    -- are unavailable at that point even when their invoice is backdated.
    min(day) filter(where known) prior_first,
    case when bool_or(known) then coalesce(max(a.prior_qty),0)+coalesce(sum(l.qty_base) filter(
      where known and l.movement_type<>'stocktake' and (a.prior_at is null or l.occurred_at>a.prior_at)),0) end prior_balance,
    -sum(l.qty_base) filter(where known and l.movement_type='sale' and day>=d-35) prior7,
    -sum(l.qty_base) filter(where known and l.movement_type='sale' and day>=d-56) prior28,
    -sum(l.qty_base) filter(where known and l.movement_type='sale' and day>=d-84) prior56,
    sum(l.qty_base) filter(where l.movement_type='delivery' and day>=d-28 and day<d) booked28,
    sum(abs(l.qty_base)) filter(where l.movement_type='delivery' and l.source like 'invoice:%'
      and (day>=d-7 or l.created_at>=((d-7)::timestamp at time zone 'Australia/Melbourne'))) invoiced_week,
    -sum(l.qty_base) filter(where l.movement_type='sale' and day>=d-7 and day<d) sold7,
    -sum(l.qty_base) filter(where l.movement_type='sale' and day>=d-28 and day<d) sold28,
    -sum(l.qty_base) filter(where l.movement_type='sale' and day>=d-56 and day<d) sold56
  from public.stock_ledger l join anchors a on a.id=l.stock_item_id cross join clock
  cross join lateral (select (l.occurred_at at time zone 'Australia/Melbourne')::date as day) dt
  cross join lateral (select day<d-28 and l.created_at<((d-28)::timestamp at time zone 'Australia/Melbourne') as known) k
  where l.stock_item_id in(select id from pilot) and l.occurred_at<=now()
  group by l.stock_item_id
), history as (
  -- Use local midnight for both the sale date and its arrival in the ledger.
  select p.id, start_day, start_day-min(day) filter(where available) age_days,
    coalesce(-sum(qty_base) filter(where available and day>=start_day-7 and movement_type='sale'),0) s7,
    coalesce(-sum(qty_base) filter(where available and day>=start_day-28 and movement_type='sale'),0) s28,
    coalesce(-sum(qty_base) filter(where available and day>=start_day-56 and movement_type='sale'),0) s56,
    coalesce(-sum(qty_base) filter(where day>=start_day and day<start_day+7 and movement_type='sale'),0) actual
  from pilot p cross join clock cross join generate_series(1,6) n
  cross join lateral (select d-7*n as start_day) w
  left join public.stock_ledger l on l.stock_item_id=p.id and l.occurred_at<=now() and l.created_at<=now()
  cross join lateral (select (l.occurred_at at time zone 'Australia/Melbourne')::date as day) dt
  cross join lateral (select day<start_day and l.created_at<(start_day::timestamp at time zone 'Australia/Melbourne') as available) k
  group by p.id,start_day
), weekly as (
  select id,jsonb_agg(jsonb_build_array(start_day,age_days,s7,s28,s56,actual) order by start_day desc) weeks
  from history group by id
), rows as (
  select p.*,
    coalesce((select healthy from sync),false) and a.live_at between now()-interval '7 days' and now()
      and m.balance between 0 and 9999 and m.balance=trunc(m.balance)
      and (select count(*) from public.square_sync_map z where z.sync_inventory and z.stock_item_id=p.id)=1
      and exists(select from square_count_guard.events e
        join public.square_sync_map sm on sm.square_variation_id=e.variation and sm.sync_inventory and sm.stock_item_id=e.item_id
        where e.item_id=p.id and e.outcome in ('imported','recovered') and e.counted_at=a.live_at
          and not exists(select from public.square_sync_map z where z.square_variation_id=e.variation and z.sync_inventory and z.stock_item_id<>p.id)
          and a.live_source='square-count:'||e.event_id and e.units=a.live_qty
          and not exists(select from square_count_guard.events h where h.variation=e.variation and h.outcome like 'review%'))
      and not exists(select from public.stock_ledger l where l.stock_item_id=p.id and l.movement_type<>'sale'
        and (l.occurred_at>a.live_at or (l.created_at>a.live_at and l.movement_type='delivery'))) square_ready,
    m.prior_first,m.prior_balance,coalesce(m.prior7,0) prior7,
    coalesce(m.prior28,0) prior28,coalesce(m.prior56,0) prior56,
    w.weeks,coalesce(m.booked28,0) booked28,coalesce(m.invoiced_week,0) invoiced_week,m.balance,m.counted,m.received,m.first_seen,coalesce(m.sold7,0) sold7,
    coalesce(m.sold28,0) sold28,coalesce(m.sold56,0) sold56,
    exists(select 1 from public.v_order_requests r where r.stock_item_id=p.id and r.effective_status='on_order') pending,
    exists(select 1 from public.delivery_tasks t where t.stock_item_id=p.id and t.status='open' and t.kind in ('count','boxsize')) issue
  from pilot p join anchors a using(id) left join movements m using(id) join weekly w using(id)
)
select jsonb_build_object('asof',now(),'sync_checked',(select checked_at from sync),'sync_ok',(select healthy from sync),'day',(select d from clock),'calendar',
  (select jsonb_object_agg(cal_date,day_type) from public.demand_calendar cross join clock
    where cal_date>=d and cal_date<d+153),'items',
  coalesce(jsonb_agg(to_jsonb(rows) order by supplier,name),'[]'::jsonb)) from rows
$pilot$;
revoke all on function public.grocer_shadow_v1() from public, anon, authenticated;
grant execute on function public.grocer_shadow_v1() to service_role;
commit;
