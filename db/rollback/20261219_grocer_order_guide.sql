-- Restore the pre-guide RPCs. Retain the nullable derived cache column (the former INSERT lists 14 values).
do $guard$ begin
  if position('grocer-guide-v1' in pg_get_functiondef('public.order_sheet_refresh()'::regprocedure))=0 or
     position('grocer-guide-v1' in pg_get_functiondef('public.order_due_today(date,timestamptz)'::regprocedure))=0 then
    raise exception 'Verify ordering versions before reverting';
  end if;
end $guard$;
select pg_advisory_xact_lock(hashtext('order_sheet_refresh'));
CREATE OR REPLACE FUNCTION public.order_due_today(p_date date DEFAULT NULL::date, p_now timestamp with time zone DEFAULT now())
 RETURNS TABLE(supplier text, schedule_key text, weekday text, order_days text[], cutoff_local time without time zone, cutoff_at timestamp with time zone, minutes_to_cutoff integer, cutoff_passed boolean, order_channel text, order_target text, min_order_value numeric, min_order_confirmed boolean, free_delivery_over numeric, delivery_fee numeric, standing_order boolean, standing_order_note text, delivery_days text[], departments text[], lead_days numeric, schedule_confirmed_on date, basket_estimate numeric, basket_lines integer, sheet_built_at timestamp with time zone, lines jsonb, schedule_label text, check_shelves boolean)
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
  with d as (select coalesce(p_date, (p_now at time zone 'Australia/Melbourne')::date) as day),
  sched as (
    select sn.name, sc.supplier_key, sc.supplier_label, sc.line_categories, count(*) over (partition by sn.name) as n_sched
      from supplier_schedules sc
      cross join lateral (select order_supplier_name(coalesce(sc.supplier_label, sc.supplier_key)) as name) sn),
  due as (
    select s.name, s.n_sched, sc.*, (d.day + sc.cutoff_local) at time zone 'Australia/Melbourne' as cut_at, d.day,
           row_number() over (partition by s.name order by (sc.line_categories is not null), sc.supplier_key) as catch_rank
      from sched s
      join supplier_schedules sc on sc.supplier_key = s.supplier_key
      cross join d
     where sc.order_days @> array[order_weekday(d.day)]),
  sheet as (
    select o.*, si.category as cat from order_sheet_snapshot o left join stock_items si on si.id = o.stock_item_id
     where o.sname in (select name from due)),
  req as (
    select r.*, coalesce(si.name, r.free_text) as item_name, si.category as cat from v_order_requests r
      left join stock_items si on si.id = r.stock_item_id
     where r.effective_status in ('open', 'on_order') and r.supplier in (select name from due)),
  lines as (
    select rt.skey, jsonb_build_object(
             'source', case when exists (select 1 from req where req.supplier = x.sname and req.stock_item_id = x.stock_item_id) then 'both' else 'suggested' end,
             'stock_item_id', x.stock_item_id, 'name', x.name, 'needs_order', x.needs_order,
             'order_packs', x.order_packs, 'pack_label', x.pack_label, 'pack_size', x.pack_size, 'count_unit', x.count_unit,
             'on_hand', case when x.planning_basis = 'stock' then x.on_hand end,
             'hold_reason', case when x.order_hold_reason <> 'above reorder point' then x.order_hold_reason end,
             'planning_basis', x.planning_basis, 'last_delivery', x.last_delivery, 'line_value', x.line_value,
             'check_count', x.planning_basis <> 'stock' or x.order_hold_reason is not null,
             'requests', coalesce((select jsonb_agg(order_request_json(req.id) order by req.requested_at) from req
                                    where req.supplier = x.sname and req.stock_item_id = x.stock_item_id), '[]'::jsonb)) as line,
           x.needs_order as need, x.line_value as value, 0 as ord, x.name as sort_name
      from sheet x
      cross join lateral (select
          coalesce((select dd.supplier_key from due dd where dd.name = x.sname and x.cat is not null and dd.line_categories @> array[x.cat]
                     order by dd.supplier_key limit 1),
                   (select dd.supplier_key from due dd where dd.name = x.sname and dd.catch_rank = 1)) as skey,
          x.cat is not null
            and exists (select 1 from sched s2 where s2.name = x.sname and s2.line_categories @> array[x.cat]
                          and not exists (select 1 from due dd where dd.supplier_key = s2.supplier_key))
            and not exists (select 1 from due dd where dd.name = x.sname and dd.line_categories @> array[x.cat]) as elsewhere) rt
     where not (rt.elsewhere and not exists (select 1 from req where req.supplier = x.sname and req.stock_item_id = x.stock_item_id))
    union all
    select rt.skey, jsonb_build_object('source', 'staff', 'stock_item_id', q.stock_item_id, 'name', q.item_name,
             'needs_order', null, 'order_packs', null, 'hold_reason', null, 'check_count', true,
             'requests', jsonb_build_array(order_request_json(q.id))),
           false, null, 1, q.item_name
      from req q
      cross join lateral (select
          coalesce((select dd.supplier_key from due dd where dd.name = q.supplier and q.cat is not null and dd.line_categories @> array[q.cat]
                     order by dd.supplier_key limit 1),
                   (select dd.supplier_key from due dd where dd.name = q.supplier and dd.catch_rank = 1)) as skey) rt
     where q.stock_item_id is null or not exists (select 1 from sheet x where x.sname = q.supplier and x.stock_item_id = q.stock_item_id))
  select due.name, due.supplier_key, order_weekday(due.day), due.order_days, due.cutoff_local, due.cut_at,
         case when due.cut_at is not null then floor(extract(epoch from (due.cut_at - p_now)) / 60)::int end,
         due.cut_at is not null and p_now >= due.cut_at,
         due.order_channel, due.order_target, due.min_order_value, due.min_order_confirmed, due.free_delivery_over,
         due.delivery_fee, due.standing_order, due.standing_order_note, due.delivery_days, due.departments, due.lead_days,
         due.schedule_confirmed_on,
         (select sum(l.value) from lines l where l.skey = due.supplier_key and l.need and l.value is not null),
         (select count(*)::int from lines l where l.skey = due.supplier_key and l.need and l.value is not null),
         (select m.built_at from order_sheet_snapshot_meta m where m.id = 1),
         coalesce((select jsonb_agg(l.line order by l.ord, (l.line->>'source') = 'both' desc, l.need desc, l.sort_name)
                     from lines l where l.skey = due.supplier_key), '[]'::jsonb),
         case when due.n_sched > 1 then coalesce(due.supplier_label, due.supplier_key) end, due.check_shelves
    from due
   order by due.cut_at nulls last, due.name, due.supplier_key
$function$;
CREATE OR REPLACE FUNCTION public.order_sheet_refresh()
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare t0 timestamptz := clock_timestamp(); n int;
begin
  perform pg_advisory_xact_lock(hashtext('order_sheet_refresh'));
  delete from order_sheet_snapshot;
  with o as materialized (
    select o.stock_item_id, o.name, o.supplier, o.count_unit, o.on_hand, o.needs_order, o.order_packs, o.pack_label,
           o.pack_size, o.line_value, o.order_hold_reason, o.planning_basis, o.last_delivery
      from v_supplier_order_sheet o
     where o.supplier is not null
       and (o.needs_order or (o.order_hold_reason is not null and o.order_hold_reason <> 'above reorder point'))),
  sn as (select distinct o.supplier, order_supplier_name(o.supplier) as n from o)
  insert into order_sheet_snapshot
  select o.stock_item_id, o.name, o.supplier, sn.n, o.count_unit, o.on_hand, o.needs_order, o.order_packs, o.pack_label,
         o.pack_size, o.line_value, o.order_hold_reason, o.planning_basis, o.last_delivery
    from o join sn on sn.supplier = o.supplier;
  get diagnostics n = row_count;
  insert into order_sheet_snapshot_meta (id, built_at, lines, ms)
  values (1, now(), n, (extract(epoch from clock_timestamp() - t0) * 1000)::int)
  on conflict (id) do update set built_at = excluded.built_at, lines = excluded.lines, ms = excluded.ms;
  return jsonb_build_object('ok', true, 'lines', n, 'ms', (extract(epoch from clock_timestamp() - t0) * 1000)::int);
end $function$;
