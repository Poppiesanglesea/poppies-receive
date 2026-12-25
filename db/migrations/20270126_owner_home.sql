-- Poppie's Owner (Phase 2, 25 Dec 2026). Reads and guarded changes behind the owner-home Edge function.
-- NOT APPLIED. Needs the staff app through 20270125, the reporting views, and poppies-kitchen db/001 to 004.
--  * Nothing existing is changed: new functions, one log table and one settings table.
--  * Only service_role can call these. The owner check is in the Edge function, before any of them run.
--  * owner_home_act is the only writer. It compares what Josh saw with what is there now, under a lock, and refuses
--    with 409 "changed" if they differ. The same op_id twice gives the first answer again.
--  * It never sends an order and never writes to Deputy, Square, Xero or Sonos.
do $$ begin
  if to_regclass('kitchen.passes') is null or to_regclass('kitchen.mail_checks') is null then raise exception 'owner_home needs poppies-kitchen db/001 to 004 first'; end if;
  if to_regprocedure('public.staff_shop_pass(text)') is null and to_regclass('public.calendar_notes') is null then raise exception 'owner_home needs the staff app migrations first'; end if;
end $$;

create table public.owner_home_ops (
  op_id  uuid primary key,
  action text not null,
  body   jsonb not null,
  reply  jsonb not null,
  at     timestamptz not null
);
create table public.owner_home_prefs (
  key        text primary key check (key in ('playlist')),
  value      text not null check (length(value) between 1 and 120),
  changed_at timestamptz not null
);
alter table public.owner_home_ops enable row level security;
alter table public.owner_home_prefs enable row level security;
revoke all on public.owner_home_ops, public.owner_home_prefs from public, anon, authenticated, service_role;

create function public.owner_home_day(p timestamptz) returns date
language sql immutable set search_path = '' as $$ select (p at time zone 'Australia/Melbourne')::date $$;

create function public.owner_home_dept(p text) returns text
language sql immutable set search_path = '' as $$
  select case when p in ('Cafe', 'Kitchen') then 'Cafe' when p in ('Grocer', 'Retail') then 'Grocer'
              when p in ('Gift Store', 'Garden', 'Gifts/Garden', 'Gift & Garden (unsplit)') then 'Gift & Garden'
              else 'Not allocated' end
$$;

-- What a device row looked like, so a change made from an old screen can be refused.
create function public.owner_home_device_tag(d kitchen.devices) returns text
language sql immutable set search_path = '' as $$
  select md5(jsonb_build_array(d.name, d.opens, to_jsonb(d.apps), d.locked_at is not null, d.revoked_at is not null)::text)
$$;

-- ---------- decisions. Each count stands alone: one that can't be read is null ("couldn't check"), never 0.
create function public.owner_home_decisions(p_now timestamptz default now()) returns jsonb
language plpgsql stable security definer set search_path = 'public', 'pg_temp' as $$
declare
  v jsonb := '{}'; n int; o timestamptz; j jsonb;
begin
  begin select count(*), min(created_at) into n, o from shift_notes x
          where x.done_at is null and x.removed_at is null and shift_note_is_question(x) and coalesce(shift_note_hide_from(x), 'infinity') > owner_home_day(p_now);
        v := v || jsonb_build_object('questions', jsonb_build_object('count', n, 'since', o));
  exception when others then v := v || '{"questions": null}'; end;
  begin select count(*), min(created_at) into n, o from delivery_tasks where status = 'open' and kind in ('hold', 'noprice', 'boxsize');
        v := v || jsonb_build_object('prices', jsonb_build_object('count', n, 'since', o));
  exception when others then v := v || '{"prices": null}'; end;
  begin select count(*), min(r.created_at) into n, o from new_stock_lines l join delivery_receipts r on r.id = l.receipt_id
          where not r.is_fixture and l.status in ('needs_josh', 'failed', 'square_created');
        v := v || jsonb_build_object('setup', jsonb_build_object('count', n, 'since', o));
  exception when others then v := v || '{"setup": null}'; end;
  begin select (select count(*) from v_new_stock_awaiting_price) + (select count(*) from v_retail_awaiting_price) into n;
        v := v || jsonb_build_object('square', jsonb_build_object('count', n));
  exception when others then v := v || '{"square": null}'; end;
  begin select count(*) into n from v_ingest_unmatched_open x where coalesce(canonical_department(x.department), 'Cafe') = 'Cafe';
        v := v || jsonb_build_object('cafe', jsonb_build_object('count', n));
  exception when others then v := v || '{"cafe": null}'; end;
  begin j := delivery_aged_jobs(4, p_now);
        v := v || jsonb_build_object('aged', jsonb_build_object('count', (j->>'total')::int, 'days', 4));
  exception when others then v := v || '{"aged": null}'; end;
  begin select count(*), min(sent_at) into n, o from kitchen.mail where kind = 'review' and seen_at is null;
        v := v || jsonb_build_object('email', jsonb_build_object('count', n, 'since', o));
  exception when others then v := v || '{"email": null}'; end;
  begin select count(*), min(logged) into n, o from staff_waste.entries where decision is null and movement is null;
        v := v || jsonb_build_object('waste', jsonb_build_object('count', n, 'since', o));
  exception when others then v := v || '{"waste": null}'; end;
  begin select count(*), min(created_at) into n, o from customer_enquiries where status = 'open' and removed_at is null;
        v := v || jsonb_build_object('enquiries', jsonb_build_object('count', n, 'since', o));
  exception when others then v := v || '{"enquiries": null}'; end;
  return v;
end $$;

-- ---------- requests: the two lists stay two lists. The page shows them together and says which is which.
create function public.owner_home_requests(p_now timestamptz default now()) returns jsonb
language sql stable security definer set search_path = 'public', 'pg_temp' as $$
  select jsonb_build_object(
    'shop', order_request_list_open(),
    'kitchen', coalesce((select jsonb_agg(jsonb_build_object('id', q.id, 'version', q.version, 'item', q.item, 'qty', q.qty, 'note', q.note,
        'area', q.area, 'supplier', q.supplier, 'status', q.status, 'requested_by', q.requested_by, 'requested_at', q.requested_at,
        'also', q.also, 'changed_by', q.changed_by, 'changed_at', q.changed_at) order by q.status = 'ordered', q.requested_at desc, q.id desc)
      from kitchen.requests q where q.status = 'open' or (q.status = 'ordered' and q.changed_at > p_now - interval '7 days')), '[]'))
$$;

-- ---------- deliveries: the raw parts. The Edge function works out each day with the kitchen app's own rules.
create function public.owner_home_deliveries(p_now timestamptz default now()) returns jsonb
language sql stable security definer set search_path = 'public', 'pg_temp' as $$
  select jsonb_build_object(
    'schedule', (select jsonb_build_object('id', s.id, 'loaded_at', s.loaded_at, 'doc', s.doc - 'staff') from kitchen.schedule s order by s.id desc limit 1),
    'mail', coalesce((select jsonb_agg(jsonb_build_object('id', m.message_id, 'sent_at', m.sent_at, 'supplier', m.supplier, 'order_no', m.order_no,
        'date', m.delivery_date, 'confirmed', m.confirmed, 'lines', m.lines) order by m.sent_at, m.message_id)
      from kitchen.mail m where m.kind = 'order' and m.delivery_date >= owner_home_day(p_now) - 30), '[]'),
    'mail_ok_at', (select max(at) from kitchen.mail_checks where ok),
    'shop', coalesce((select jsonb_agg(jsonb_build_object('supplier', x->>'save_as', 'days', x->'delivery_days', 'departments', x->'departments',
        'confirmed_on', x->'schedule_confirmed_on') order by x->>'save_as')
      from jsonb_array_elements(order_schedule_list()) x where jsonb_typeof(x->'delivery_days') = 'array' and not (x->>'orphan')::boolean), '[]'))
$$;

create function public.owner_home_email(p_now timestamptz default now()) returns jsonb
language sql stable security definer set search_path = 'public', 'pg_temp' as $$
  select jsonb_build_object(
    'ok_at', (select max(at) from kitchen.mail_checks where ok),
    'last', (select jsonb_build_object('at', c.at, 'ok', c.ok) from kitchen.mail_checks c order by c.at desc limit 1),
    'review', coalesce((select jsonb_agg(jsonb_build_object('id', m.message_id, 'sent_at', m.sent_at, 'supplier', m.supplier, 'subject', m.subject, 'reason', m.reason) order by m.sent_at desc)
      from (select * from kitchen.mail where kind = 'review' and seen_at is null order by sent_at desc limit 60) m), '[]'),
    'orders', coalesce((select jsonb_agg(jsonb_build_object('id', m.message_id, 'sent_at', m.sent_at, 'supplier', m.supplier, 'order_no', m.order_no,
        'date', m.delivery_date, 'confirmed', m.confirmed, 'lines', m.lines) order by m.sent_at desc)
      from (select * from kitchen.mail where kind = 'order' and delivery_date >= owner_home_day(p_now) - 3 order by sent_at desc limit 60) m), '[]'))
$$;

-- ---------- today
create function public.owner_home_today(p_now timestamptz default now()) returns jsonb
language sql stable security definer set search_path = 'public', 'pg_temp' as $$
  select jsonb_build_object('today', owner_home_day(p_now),
    'notes', coalesce((select jsonb_agg((shift_note_json(x, owner_home_day(p_now)) - 'photo_path') || jsonb_build_object('question', shift_note_is_question(x), 'photo', x.photo_path is not null)
        order by shift_note_is_question(x) desc, x.created_at)
      from shift_notes x where x.done_at is null and x.removed_at is null and coalesce(shift_note_hide_from(x), 'infinity') > owner_home_day(p_now)), '[]'),
    'jobs', coalesce((select jsonb_agg(z) from (select z from jsonb_array_elements(calendar_range(owner_home_day(p_now), owner_home_day(p_now) + 6, p_now)->'body'->'notes') z) q), '[]'),
    'waste', coalesce((select jsonb_agg(jsonb_build_object('op', w.op, 'logged', w.logged, 'item', w.item, 'department', w.department, 'qty', w.qty, 'unit', w.unit,
        'reason', w.reason, 'staff', w.staff, 'note', w.note, 'square_status', w.square_status, 'decision', w.decision, 'moved', w.movement is not null) order by w.logged desc)
      from (select * from staff_waste.entries where logged > p_now - interval '14 days' or (decision is null and movement is null) order by logged desc limit 100) w), '[]'))
$$;

-- ---------- team: finished days only, as Deputy last gave them to us. Never who is on now, never breaks.
create function public.owner_home_team(p_now timestamptz default now()) returns jsonb
language sql stable security definer set search_path = 'public', 'pg_temp' as $$
  with a as (select *, end_time is not null and not coalesce(is_in_progress, false) as finished from labour_shifts_api where not coalesce(discarded, false) and not coalesce(is_leave, false)
               and cal_date < owner_home_day(p_now) and cal_date >= owner_home_day(p_now) - 21),
  s as (select * from a where finished),
  d as (select cal_date from s group by cal_date order by cal_date desc limit 7)
  select jsonb_build_object(
    'synced_at', (select max(finished_at) from deputy_sync_runs where status = 'ok'),
    'last_run', (select jsonb_build_object('at', r.finished_at, 'ok', r.status = 'ok') from deputy_sync_runs r order by r.id desc limit 1),
    'covers_to', (select max(cal_date) from s),
    -- no finish time in Deputy: counted so it can be fixed there, never shown as a shift or as someone still working
    'unfinished', coalesce((select jsonb_agg(jsonb_build_object('date', q.cal_date, 'count', q.n) order by q.cal_date desc) from (select cal_date, count(*) n from a where not finished group by 1) q), '[]'),
    'approved_to', (select max(cal_date) from s where cal_date < coalesce((select min(cal_date) from a where not finished or not coalesce(time_approved, false)), 'infinity')),
    'days', coalesce((select jsonb_agg(jsonb_build_object('date', d.cal_date, 'shifts', (
        select jsonb_agg(jsonb_build_object('name', s.employee_name, 'area', s.area, 'department', owner_home_dept(s.area), 'start', s.start_time, 'end', s.end_time,
          'hours', s.total_time, 'approved', coalesce(s.time_approved, false)) order by s.start_time, s.employee_name) from s where s.cal_date = d.cal_date)) order by d.cal_date desc) from d), '[]'))
$$;

-- ---------- performance: every figure carries the dates it really covers, and compares the same number of days.
create function public.owner_home_performance(p_now timestamptz default now()) returns jsonb
language plpgsql stable security definer set search_path = 'public', 'pg_temp' as $$
declare
  v_today date := owner_home_day(p_now);
  v_refresh timestamptz; v_poll timestamptz; v_xero timestamptz; v_dep timestamptz;
  v_sales date; v_lab date; v_spend date; v_week date;
  v jsonb;
begin
  select max(refreshed_at) into v_refresh from reporting.refresh_log;
  select max(ran_at) into v_poll from square_poll_log where status = 'ok' and not coalesce(partial, false) and not coalesce(dry_run, false);
  select last_ok_at into v_xero from xero_sync_state where entity = 'Invoices';
  select max(finished_at) into v_dep from deputy_sync_runs where status = 'ok';
  -- the last whole day that both the Square sync and the summaries had finished with (null if either has never run)
  select max(cal_date) into v_sales from reporting.mv_daily_sales_dept
    where v_refresh is not null and v_poll is not null and cal_date < least(v_today, owner_home_day(v_refresh), owner_home_day(v_poll));
  select max(cal_date) into v_lab from labour_daily where cal_date <= v_sales;
  v_spend := case when v_xero is not null then least(v_today, owner_home_day(v_xero)) end;   -- least() alone would skip a null and call it today
  select max(week_start) into v_week from reporting.mv_weekly_dept_pnl where week_end <= v_sales;
  v := jsonb_build_object('today', v_today,
    'sources', jsonb_build_object('square', v_poll, 'summaries', v_refresh, 'deputy', v_dep, 'xero', v_xero));

  v := v || jsonb_build_object('sales', case when v_sales is null then null else (
    with x as (select cal_date, owner_home_dept(department) dept, sum(revenue_ex_gst) s from reporting.mv_daily_sales_dept where cal_date between v_sales - 55 and v_sales group by 1, 2),
    p as (select * from (values (7), (28)) t(days))
    select jsonb_build_object('to', v_sales, 'periods', (select jsonb_agg(jsonb_build_object('days', p.days, 'from', v_sales - p.days + 1, 'to', v_sales,
        'traded', (select count(distinct cal_date) from x where cal_date > v_sales - p.days),
        'before_from', v_sales - 2 * p.days + 1, 'before_to', v_sales - p.days,
        'before_traded', (select count(distinct cal_date) from x where cal_date <= v_sales - p.days and cal_date > v_sales - 2 * p.days),
        'departments', (select jsonb_agg(jsonb_build_object('department', q.dept, 'now', q.a, 'before', q.b) order by q.a desc nulls last) from (
           select dept, round(sum(s) filter (where cal_date > v_sales - p.days), 2) a, round(sum(s) filter (where cal_date <= v_sales - p.days and cal_date > v_sales - 2 * p.days), 2) b
             from x where cal_date > v_sales - 2 * p.days group by dept) q)) order by p.days) from p),
      'daily', (select jsonb_agg(jsonb_build_object('date', g.d::date, 'sales', (select round(sum(s), 2) from x where cal_date = g.d::date)) order by g.d)
                  from generate_series(v_sales - 13, v_sales, interval '1 day') g(d)))) end);

  -- labour beside sales for the same seven days, ending where the labour records end
  v := v || jsonb_build_object('labour', case when v_lab is null then null else (
    with l as (select cal_date, owner_home_dept(area) dept, sum(hours) h, sum(cost) c from labour_daily where cal_date between v_lab - 13 and v_lab group by 1, 2),
    s as (select cal_date, owner_home_dept(department) dept, sum(revenue_ex_gst) s from reporting.mv_daily_sales_dept where cal_date between v_lab - 13 and v_lab group by 1, 2)
    select jsonb_build_object('to', v_lab, 'from', v_lab - 6, 'before_from', v_lab - 13, 'before_to', v_lab - 7,
      'days', (select count(distinct cal_date) from l where cal_date > v_lab - 7), 'before_days', (select count(distinct cal_date) from l where cal_date <= v_lab - 7),
      'missing', (select count(*) from (select cal_date from s where cal_date > v_lab - 7 except select cal_date from l) m),
      'before_missing', (select count(*) from (select cal_date from s where cal_date <= v_lab - 7 except select cal_date from l) m),
      'departments', (select jsonb_agg(jsonb_build_object('department', d.dept, 'hours', round(d.h, 1), 'cost', round(d.c, 2), 'before_cost', round(d.bc, 2),
          'sales', (select round(sum(s.s), 2) from s where s.dept = d.dept and s.cal_date > v_lab - 7),
          'before_sales', (select round(sum(s.s), 2) from s where s.dept = d.dept and s.cal_date <= v_lab - 7)) order by d.c desc nulls last)
        from (select dept, sum(h) filter (where cal_date > v_lab - 7) h, sum(c) filter (where cal_date > v_lab - 7) c, sum(c) filter (where cal_date <= v_lab - 7) bc from l group by dept) d),
      'sales', (select round(sum(s.s), 2) from s where cal_date > v_lab - 7), 'before_sales', (select round(sum(s.s), 2) from s where cal_date <= v_lab - 7))) end);

  -- margin on items with a known cost only, for whole weeks
  v := v || jsonb_build_object('margin', case when v_week is null then null else (
    select jsonb_build_object('from', v_week, 'to', v_week + 6, 'before_from', v_week - 7, 'before_to', v_week - 1, 'departments', (
      select jsonb_agg(jsonb_build_object('department', q.dept, 'sales', q.r, 'costed', q.cr, 'cost', q.cg, 'before_sales', q.br, 'before_costed', q.bcr, 'before_cost', q.bcg) order by q.r desc nulls last)
      from (select owner_home_dept(department) dept, sum(revenue_ex_gst) filter (where week_start = v_week) r, sum(costed_revenue) filter (where week_start = v_week) cr,
                   sum(theoretical_cogs_costed) filter (where week_start = v_week) cg, sum(revenue_ex_gst) filter (where week_start = v_week - 7) br,
                   sum(costed_revenue) filter (where week_start = v_week - 7) bcr, sum(theoretical_cogs_costed) filter (where week_start = v_week - 7) bcg
              from reporting.mv_weekly_dept_pnl where week_start in (v_week, v_week - 7) and department in ('Cafe', 'Grocer', 'Gift Store', 'Garden') group by 1) q))) end);

  -- stock bills by bill date. Bills dated after today are counted apart and never added in.
  v := v || jsonb_build_object('spend', case when v_spend is null then null else (
    with b as (select cal_date, owner_home_dept(department) dept, sum(amount_net) a from v_xero_stock_purchases_daily where cal_date >= v_spend - 55 and cal_date <= v_today + 400 group by 1, 2)
    select jsonb_build_object('from', v_spend - 27, 'to', v_spend, 'before_from', v_spend - 55, 'before_to', v_spend - 28,
      'future', (select jsonb_build_object('days', count(distinct cal_date), 'amount', round(coalesce(sum(a), 0), 2)) from b where cal_date > v_today),
      'departments', (select jsonb_agg(jsonb_build_object('department', q.dept, 'now', q.n, 'before', q.p) order by q.n desc nulls last) from (
        select dept, round(sum(a) filter (where cal_date between v_spend - 27 and v_spend), 2) n, round(sum(a) filter (where cal_date < v_spend - 27), 2) p
          from b where cal_date <= v_spend group by dept) q))) end);
  return v;
end $$;

-- ---------- settings
create function public.owner_home_settings(p_now timestamptz default now()) returns jsonb
language sql stable security definer set search_path = 'public', 'pg_temp' as $$
  select jsonb_build_object(
    'devices', coalesce((select jsonb_agg(jsonb_build_object('id', d.id, 'tag', owner_home_device_tag(d), 'name', d.name, 'opens', d.opens, 'apps', to_jsonb(d.apps), 'pin', d.pin is not null,
        'paired_at', d.paired_at, 'last_seen', d.last_seen, 'locked', d.locked_at is not null, 'off', d.revoked_at is not null, 'buyer_until', case when d.buyer_until > p_now then d.buyer_until end)
        order by d.revoked_at is not null, d.name nulls last, d.paired_at) from kitchen.devices d where d.revoked_at is null or d.revoked_at > p_now - interval '30 days'), '[]'),
    'staff', to_jsonb(array(select btrim(x) from unnest(string_to_array((select value from app_config where key = 'delivery_staff_names'), ',')) with ordinality t(x, i) where btrim(x) <> '' order by i)),
    'kitchen_staff', (select s.doc->'staff' from kitchen.schedule s order by s.id desc limit 1),
    'repeating', coalesce((select jsonb_agg(jsonb_build_object('id', n.id, 'kind', n.kind, 'department', n.department, 'supplier', n.supplier, 'body', n.body, 'repeat', n.repeat,
        'weekdays', to_jsonb(n.weekdays), 'start_on', n.start_on, 'end_on', n.end_on, 'created_by', n.created_by) order by n.body, n.id)
      from calendar_notes n where n.repeat <> 'once' and n.stopped_at is null and n.removed_at is null and (n.end_on is null or n.end_on >= owner_home_day(p_now))), '[]'),
    'schedules', coalesce((select jsonb_agg(x - 'notes' - 'missing' - 'line_categories' - 'min_order_value' - 'min_order_confirmed' - 'lead_days' order by x->>'save_as')
      from jsonb_array_elements(order_schedule_list()) x where not (x->>'orphan')::boolean), '[]'),
    'playlist', (select value from owner_home_prefs where key = 'playlist'))
$$;

-- ---------- the one writer
create function public.owner_home_fail(p_http int, p_code text, p_error text) returns jsonb
language sql immutable set search_path = '' as $$
  select jsonb_build_object('http', p_http, 'body', jsonb_build_object('ok', false, 'code', p_code, 'error', p_error))
$$;

create function public.owner_home_act(p_op uuid, p_action text, p_body jsonb, p_now timestamptz default now()) returns jsonb
language plpgsql security definer set search_path = 'public', 'pg_temp' as $$
declare
  o owner_home_ops; r jsonb; n shift_notes; c calendar_notes; d kitchen.devices; m kitchen.mail; w staff_waste.entries;
  v_cur text; v_name text; v_names text[]; v_apps text[]; v_text text; j jsonb; k text;
  stale constant jsonb := owner_home_fail(409, 'changed', 'This changed since you opened it. Nothing was saved. Check what it says now and try again.');
  bad constant jsonb := owner_home_fail(400, 'invalid', 'That can''t be saved. Check the details and try again.');
  gone constant jsonb := owner_home_fail(404, 'missing', 'That isn''t there any more.');
begin
  if p_op is null or jsonb_typeof(p_body) is distinct from 'object' then return bad; end if;
  perform pg_advisory_xact_lock(hashtextextended('owner_home:' || p_op::text, 0));
  select * into o from owner_home_ops where op_id = p_op;
  if found then
    if o.action = p_action and o.body = p_body then return jsonb_set(o.reply, '{body,replayed}', 'true'); end if;
    return owner_home_fail(409, 'op_reused', 'That save was already used for something else. Try again.');
  end if;

  if p_action = 'shop_request' then
    if coalesce(p_body->>'to', '') not in ('open', 'on_order', 'received', 'cancelled') then return bad; end if;
    perform 1 from order_requests where id = (p_body->>'id')::bigint for update;
    if not found then return gone; end if;
    select effective_status into v_cur from v_order_requests where id = (p_body->>'id')::bigint;
    if v_cur is distinct from p_body->>'expect' then return stale; end if;
    r := order_request_set_status((p_body->>'id')::bigint, p_body->>'to', p_op, 'Josh');

  elsif p_action = 'kitchen_request' then
    if coalesce(p_body->>'do', '') not in ('ordered', 'undo', 'remove') then return bad; end if;
    r := kitchen.request_change(p_op, 'Josh', p_body->>'do', jsonb_build_array(jsonb_build_object('id', (p_body->>'id')::bigint, 'version', (p_body->>'version')::int)), null, p_now);

  elsif p_action in ('question', 'note_done') then
    select * into n from shift_notes where id = (p_body->>'id')::bigint for update;
    if not found then return gone; end if;
    if n.done_at is not null or n.removed_at is not null or n.body is distinct from p_body->>'expect' then return stale; end if;
    if (p_action = 'question') <> shift_note_is_question(n) then return bad; end if;
    v_text := btrim(coalesce(p_body->>'answer', ''));
    if length(v_text) > 200 or (p_action = 'note_done' and v_text <> '') then return bad; end if;
    if v_text <> '' then
      v_text := 'Josh to ' || n.created_by || ': ' || v_text;
      k := ' (You asked: ' || btrim(substr(n.body, 11)) || ')';
      v_text := v_text || case when length(v_text) + length(k) <= 280 then k else '' end;
      r := shift_note_add(p_op, 'heads_up', n.department, left(v_text, 280), null, null, null, null, null, 'Josh', true, p_now);
      if r->>'http' <> '200' then return r; end if;
    end if;
    r := shift_note_done(n.id, 'Josh', true, p_now);
    if r->>'http' <> '200' then raise exception 'question not closed'; end if;   -- takes the answer back too

  elsif p_action = 'mail_seen' then
    select * into m from kitchen.mail where message_id = p_body->>'id' for update;
    if not found or m.kind <> 'review' then return gone; end if;
    if m.seen_at is not null then return stale; end if;
    update kitchen.mail set seen_by = 'Josh', seen_at = p_now where message_id = m.message_id;
    r := '{"http": 200, "body": {"ok": true}}';

  elsif p_action = 'job_add' then
    r := calendar_note_add(p_op, p_body->>'kind', p_body->>'department', p_body->>'supplier', p_body->>'body', p_body->>'repeat',
           case when jsonb_typeof(p_body->'weekdays') = 'array' then array(select x::smallint from jsonb_array_elements_text(p_body->'weekdays') x) end,
           (p_body->>'start')::date, (p_body->>'end')::date, 'Josh', true, p_now);

  elsif p_action = 'job_stop' then
    select * into c from calendar_notes where id = (p_body->>'id')::bigint for update;
    if not found then return gone; end if;
    if c.stopped_at is not null or c.removed_at is not null or c.body is distinct from p_body->>'expect' then return stale; end if;
    r := calendar_note_stop(c.id, 'Josh', true, p_now);

  elsif p_action = 'schedule' then
    v_name := order_supplier_name(p_body->>'supplier');
    if v_name is null or jsonb_typeof(p_body->'set') is distinct from 'object' or jsonb_typeof(p_body->'expect') is distinct from 'object'
      or (select array_agg(x order by x) from jsonb_object_keys(p_body->'set') x) is distinct from (select array_agg(x order by x) from jsonb_object_keys(p_body->'expect') x) then return bad; end if;
    perform pg_advisory_xact_lock(hashtext('order_schedule:' || v_name));   -- the same lock order_schedule_upsert takes
    select x into j from jsonb_array_elements(order_schedule_list()) x where x->>'save_as' = p_body->>'supplier' and not (x->>'orphan')::boolean limit 1;
    if j is null then return gone; end if;
    for k in select jsonb_object_keys(p_body->'expect') loop
      if not j ? k then return bad; end if;
      if j->k is distinct from p_body->'expect'->k then return stale; end if;
    end loop;
    r := order_schedule_upsert(p_body->>'supplier', p_body->'set');

  elsif p_action = 'device' then
    select * into d from kitchen.devices where id = (p_body->>'id')::uuid for update;
    if not found then return gone; end if;
    if owner_home_device_tag(d) is distinct from p_body->>'tag' or d.revoked_at is not null then return stale; end if;
    if p_body->>'do' = 'save' then
      v_name := btrim(coalesce(p_body->>'name', ''));
      v_apps := array(select distinct x from jsonb_array_elements_text(p_body->'apps') x order by x);
      if length(v_name) not between 1 and 40 or cardinality(v_apps) = 0 or not v_apps <@ array['kitchen', 'shop']
        or coalesce(p_body->>'opens', '') not in ('home', 'grocer', 'garden', 'cafe', 'kitchen')
        or (p_body->>'opens' in ('grocer', 'garden') and not 'shop' = any(v_apps)) or (p_body->>'opens' in ('cafe', 'kitchen') and not 'kitchen' = any(v_apps)) then return bad; end if;
      update kitchen.devices set name = v_name, apps = v_apps, opens = p_body->>'opens', buyer_until = case when 'kitchen' = any(v_apps) then buyer_until end where id = d.id;
      if not 'shop' = any(v_apps) then delete from kitchen.passes where device_id = d.id; end if;
    elsif p_body->>'do' = 'lock' then
      if d.pin is null then return owner_home_fail(400, 'no_pin', 'This device has no PIN, so nobody could unlock it. Set a PIN on it first, or turn it off.'); end if;
      update kitchen.devices set locked_at = p_now, buyer_until = null where id = d.id;
      delete from kitchen.passes where device_id = d.id;
    elsif p_body->>'do' = 'off' then
      update kitchen.devices set revoked_at = p_now, buyer_until = null where id = d.id;
      delete from kitchen.passes where device_id = d.id;
    else return bad; end if;
    r := '{"http": 200, "body": {"ok": true}}';

  elsif p_action = 'staff' then
    select value into v_cur from app_config where key = 'delivery_staff_names' for update;
    v_names := array(select btrim(x) from unnest(string_to_array(v_cur, ',')) with ordinality t(x, i) where btrim(x) <> '' order by i);
    if to_jsonb(v_names) is distinct from p_body->'expect' then return stale; end if;
    v_name := btrim(coalesce(p_body->>'name', ''));
    if p_body->>'do' = 'add' then
      if length(v_name) not between 1 and 40 or v_name ~ '[,<>[:cntrl:]]' then return bad; end if;
      if exists (select 1 from unnest(v_names) x where lower(x) = lower(v_name)) then return owner_home_fail(409, 'exists', 'That name is already on the list.'); end if;
      v_names := v_names || v_name;
    elsif p_body->>'do' = 'remove' then
      if v_name = 'Josh' or not v_name = any(v_names) or cardinality(v_names) < 2 then return bad; end if;
      v_names := array_remove(v_names, v_name);
    else return bad; end if;
    update app_config set value = array_to_string(v_names, ',') where key = 'delivery_staff_names';
    r := jsonb_build_object('http', 200, 'body', jsonb_build_object('ok', true, 'staff', v_names));

  elsif p_action = 'waste' then
    if coalesce(p_body->>'decision', '') not in ('Checked', 'Void') then return bad; end if;
    select * into w from staff_waste.entries where op = (p_body->>'op')::uuid for update;
    if not found then return gone; end if;
    if w.decision is not null or w.movement is not null then return stale; end if;
    if not staff_waste_review(w.op, p_body->>'decision') then return stale; end if;
    r := '{"http": 200, "body": {"ok": true}}';

  elsif p_action = 'playlist' then
    perform pg_advisory_xact_lock(hashtext('owner_home_pref:playlist'));
    select value into v_cur from owner_home_prefs where key = 'playlist';
    if v_cur is distinct from p_body->>'expect' then return stale; end if;
    v_name := btrim(coalesce(p_body->>'name', ''));
    if length(v_name) not between 1 and 120 then return bad; end if;
    insert into owner_home_prefs values ('playlist', v_name, p_now) on conflict (key) do update set value = excluded.value, changed_at = excluded.changed_at;
    r := '{"http": 200, "body": {"ok": true}}';
  else return bad; end if;

  -- a refusal isn't kept, so the same tap can be tried again once it is sorted out
  if r->>'http' = '200' then
    r := jsonb_build_object('http', 200, 'body', jsonb_build_object('ok', true));
    insert into owner_home_ops values (p_op, p_action, p_body, r, p_now);
  end if;
  return r;
exception when invalid_text_representation or invalid_datetime_format or datetime_field_overflow or numeric_value_out_of_range or null_value_not_allowed then return bad;
end $$;

do $$ declare f record; begin
  for f in select p.oid::regprocedure sig from pg_proc p join pg_namespace s on s.oid = p.pronamespace where s.nspname = 'public' and p.proname like 'owner\_home\_%' loop
    execute format('revoke all on function %s from public, anon, authenticated, service_role', f.sig);
  end loop;
end $$;
grant execute on function public.owner_home_decisions(timestamptz), public.owner_home_requests(timestamptz), public.owner_home_deliveries(timestamptz), public.owner_home_email(timestamptz),
  public.owner_home_today(timestamptz), public.owner_home_team(timestamptz), public.owner_home_performance(timestamptz), public.owner_home_settings(timestamptz),
  public.owner_home_act(uuid, text, jsonb, timestamptz) to service_role;
