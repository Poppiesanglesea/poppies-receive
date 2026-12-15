-- Additive, read-only owner preview. Does not touch order settings, counts or purchasing.
begin;
create function public.grocer_shadow_v1() returns jsonb
language sql stable security invoker set search_path=pg_catalog,public as $pilot$
with clock as (
  select (now() at time zone 'Australia/Melbourne')::date as d
), pilot as (
  -- Closed list. New products need explicit review, even within Pantry.
  select i.id,i.name,i.count_unit,i.shelf_life_days, m.vendor,m.pack,m.unique_pack,
         m.sources, s.name supplier, a.payment_terms, sch.lead_days,sch.order_cycle_days,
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
  select p.id, a.occurred_at live_at,a.qty_base live_qty,
    b.occurred_at prior_at,b.qty_base prior_qty
  from pilot p cross join clock
  left join lateral (
    select occurred_at,qty_base from public.stock_ledger
    where stock_item_id=p.id and movement_type='stocktake' and occurred_at<=now()
    order by occurred_at desc,id desc limit 1
  ) a on true
  left join lateral (
    select occurred_at,qty_base from public.stock_ledger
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
    min(l.occurred_at) first_seen,
    -- Replay at the start of the last 28 complete local days. Late imports
    -- are unavailable at that point even when their invoice is backdated.
    min(day) filter(where known) prior_first,
    case when bool_or(known) then coalesce(max(a.prior_qty),0)+coalesce(sum(l.qty_base) filter(
      where known and l.movement_type<>'stocktake' and (a.prior_at is null or l.occurred_at>a.prior_at)),0) end prior_balance,
    -sum(l.qty_base) filter(where known and l.movement_type='sale' and day>=d-35) prior7,
    -sum(l.qty_base) filter(where known and l.movement_type='sale' and day>=d-56) prior28,
    -sum(l.qty_base) filter(where known and l.movement_type='sale' and day>=d-84) prior56,
    sum(l.qty_base) filter(where l.movement_type='delivery' and day>=d-28 and day<d) booked28,
    sum(l.qty_base) filter(where l.movement_type='delivery' and day>=d-7 and l.source like 'invoice:%') invoiced_week,
    -sum(l.qty_base) filter(where l.movement_type='sale' and day>=d-7 and day<d) sold7,
    -sum(l.qty_base) filter(where l.movement_type='sale' and day>=d-28 and day<d) sold28,
    -sum(l.qty_base) filter(where l.movement_type='sale' and day>=d-56 and day<d) sold56
  from public.stock_ledger l join anchors a on a.id=l.stock_item_id cross join clock
  cross join lateral (select (l.occurred_at at time zone 'Australia/Melbourne')::date as day) dt
  cross join lateral (select day<d-28 and l.created_at<((d-28)::timestamp at time zone 'Australia/Melbourne') as known) k
  where l.stock_item_id in(select id from pilot) and l.occurred_at<=now()
  group by l.stock_item_id
), rows as (
  select p.*,m.prior_first,m.prior_balance,coalesce(m.prior7,0) prior7,
    coalesce(m.prior28,0) prior28,coalesce(m.prior56,0) prior56,
    coalesce(m.booked28,0) booked28,coalesce(m.invoiced_week,0) invoiced_week,m.balance,m.counted,m.received,m.first_seen,coalesce(m.sold7,0) sold7,
    coalesce(m.sold28,0) sold28,coalesce(m.sold56,0) sold56,
    exists(select 1 from public.v_order_requests r where r.stock_item_id=p.id and r.effective_status='on_order') pending,
    exists(select 1 from public.delivery_tasks t where t.stock_item_id=p.id and t.status='open' and t.kind in ('count','boxsize')) issue
  from pilot p left join movements m using(id)
)
select jsonb_build_object('asof',now(),'day',(select d from clock),'calendar',
  (select jsonb_object_agg(cal_date,day_type) from public.demand_calendar cross join clock
    where cal_date>=d and cal_date<d+153),'items',
  coalesce(jsonb_agg(to_jsonb(rows) order by supplier,name),'[]'::jsonb)) from rows
$pilot$;
revoke all on function public.grocer_shadow_v1() from public, anon, authenticated;
grant execute on function public.grocer_shadow_v1() to service_role;
commit;
