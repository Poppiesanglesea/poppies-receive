-- ordering_multi_schedule — one card per schedule when a supplier has more than one. 2 Dec 2026.
-- Why: one supplier can run two separate order runs (e.g. a produce form and a dairy/dry form with different cut-offs).
-- Before this, the calendar showed only the first schedule and the due board merged them into one card, hiding the
-- later cut-off.
--
-- What it does
--  * supplier_schedules.line_categories text[] (nullable, no default): stock_items.category values whose lines belong
--    to that schedule. Null = takes everything not claimed by another schedule of the same supplier.
--  * order_due_today: one row per due schedule (was one per supplier). Appends column schedule_label (the schedule's
--    own label, only when the supplier has more than one schedule). `supplier` is still the supplier name, so staff
--    requests, the Edge's "not ordering today" list and Copy order work as before.
--    Lines go to the due schedule that claims their category, else to the supplier's catch-all due schedule.
--    A suggested line (no staff request) whose category belongs to a schedule of the same supplier that is NOT due
--    that day is left off (it appears on that schedule's day). Staff requests are never left off.
--  * order_schedule_list: one entry per schedule row (was the first only). Adds schedule_label, save_as and
--    line_categories. Suppliers with one schedule look exactly as before (schedule_label null, save_as = name).
--  * order_schedule_upsert: anchored patch. When p_supplier is a schedule's own label, that schedule is edited
--    (otherwise the first schedule, as before). Returns that schedule's entry (by schedule_key).
-- Grants: all three stay execute for service_role only.
-- Mutations on apply: one new empty column, three function definitions, three function_backup rows.
-- Rollback: db/rollback/20261202_ordering_multi_schedule_rollback.sql

do $g$ begin
  if exists (select 1 from information_schema.columns where table_schema = 'public' and table_name = 'supplier_schedules'
              and column_name = 'line_categories') then
    raise exception 'ordering_multi_schedule refused: already applied (line_categories exists)';
  end if;
  if to_regprocedure('public.order_due_today(date,timestamptz)') is null or to_regprocedure('public.order_schedule_list()') is null
     or to_regprocedure('public.order_schedule_upsert(text,jsonb)') is null then
    raise exception 'ordering_multi_schedule refused: ordering_v1 functions missing';
  end if;
end $g$;

insert into public.function_backup (label, fn_name, signature, definition)
select 'pre-multi-schedule-2026-12-02', p.proname, p.oid::regprocedure::text, pg_get_functiondef(p.oid)
  from pg_proc p
 where p.pronamespace = 'public'::regnamespace and p.prokind = 'f'
   and p.proname in ('order_due_today', 'order_schedule_list', 'order_schedule_upsert');

alter table public.supplier_schedules add column line_categories text[];

-- ---------- schedule list: one entry per schedule
create or replace function public.order_schedule_list()
 returns jsonb
 language sql
 stable security definer
 set search_path to 'public'
as $function$
  with sc as (
    select sc.*, order_supplier_name(coalesce(sc.supplier_label, sc.supplier_key)) as sname from supplier_schedules sc),
  cnt as (select sname, count(*) as n from sc group by sname),
  rows as (
    select s.name, false as orphan, x.* from suppliers s
      left join lateral (select * from sc where sc.sname = s.name) x on true
     where not s.ad_hoc
    union all
    select sc.sname, true, sc.* from sc where not exists (select 1 from suppliers s where s.name = sc.sname and not s.ad_hoc))
  select coalesce(jsonb_agg(jsonb_build_object(
      'supplier', r.name, 'orphan', r.orphan, 'schedule_key', r.supplier_key, 'has_schedule', r.supplier_key is not null,
      'schedule_label', case when c.n > 1 then coalesce(r.supplier_label, r.supplier_key) end,
      'save_as', case when c.n > 1 then coalesce(r.supplier_label, r.supplier_key) else r.name end,
      'line_categories', r.line_categories,
      'order_days', r.order_days, 'cutoff_local', to_char(r.cutoff_local, 'HH24:MI'), 'delivery_days', r.delivery_days,
      'order_channel', r.order_channel, 'order_target', r.order_target, 'standing_order', r.standing_order,
      'standing_order_note', r.standing_order_note, 'departments', r.departments, 'schedule_confirmed_on', r.schedule_confirmed_on,
      'lead_days', r.lead_days, 'min_order_value', r.min_order_value, 'min_order_confirmed', r.min_order_confirmed,
      'notes', r.notes,
      'missing', to_jsonb(array_remove(array[
         case when r.order_days is null then 'order_days' end,
         case when r.cutoff_local is null then 'cutoff_local' end,
         case when r.order_channel is null then 'order_channel' end,
         case when r.delivery_days is null then 'delivery_days' end,
         case when r.departments is null then 'departments' end,
         case when r.schedule_confirmed_on is null then 'schedule_confirmed_on' end], null)))
    order by r.orphan, r.name, r.supplier_key), '[]'::jsonb)
    from rows r left join cnt c on c.sname = r.name
$function$;

-- ---------- upsert: a schedule's own label picks that schedule (anchored, asserted patch)
do $p$
declare v text; o1 text; n1 text; o2 text; n2 text;
begin
  v := pg_get_functiondef('public.order_schedule_upsert(text,jsonb)'::regprocedure);
  o1 := 'where order_supplier_name(coalesce(sc.supplier_label, sc.supplier_key)) = v_name order by sc.supplier_key limit 1;';
  n1 := 'where order_supplier_name(coalesce(sc.supplier_label, sc.supplier_key)) = v_name'
        || ' order by (coalesce(sc.supplier_label, sc.supplier_key) = btrim(p_supplier)) desc, sc.supplier_key limit 1;';
  o2 := $q$x->>'supplier' = v_name and not (x->>'orphan')::boolean$q$;
  n2 := $q$x->>'schedule_key' = v_key and not (x->>'orphan')::boolean$q$;
  if (length(v) - length(replace(v, o1, ''))) / length(o1) <> 1 or (length(v) - length(replace(v, o2, ''))) / length(o2) <> 1 then
    raise exception 'ordering_multi_schedule refused: order_schedule_upsert is not the expected definition';
  end if;
  execute replace(replace(v, o1, n1), o2, n2);
end $p$;

-- ---------- due today: one row per due schedule
drop function public.order_due_today(date, timestamptz);
create function public.order_due_today(p_date date default null::date, p_now timestamptz default now())
 returns table(supplier text, schedule_key text, weekday text, order_days text[], cutoff_local time without time zone,
               cutoff_at timestamptz, minutes_to_cutoff integer, cutoff_passed boolean, order_channel text, order_target text,
               min_order_value numeric, min_order_confirmed boolean, free_delivery_over numeric, delivery_fee numeric,
               standing_order boolean, standing_order_note text, delivery_days text[], departments text[], lead_days numeric,
               schedule_confirmed_on date, basket_estimate numeric, basket_lines integer, sheet_built_at timestamptz, lines jsonb,
               schedule_label text)
 language sql
 stable security definer
 set search_path to 'public'
as $function$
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
         case when due.n_sched > 1 then coalesce(due.supplier_label, due.supplier_key) end
    from due
   order by due.cut_at nulls last, due.name, due.supplier_key
$function$;

do $gr$
declare f text;
begin
  foreach f in array array['public.order_due_today(date,timestamptz)', 'public.order_schedule_list()', 'public.order_schedule_upsert(text,jsonb)'] loop
    execute format('revoke all on function %s from public, anon, authenticated', f);
    execute format('grant execute on function %s to service_role', f);
  end loop;
end $gr$;
