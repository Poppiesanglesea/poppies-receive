-- calendar_notes — calendar of use-by dates, delivery/order notes and reminders. 6 Dec 2026 (file dated 13 Dec, after 20261212).
-- STATUS: STAGED, NOT APPLIED. Apply only with Josh's yes. Order: this SQL, then Edge delivery-app v35, then merge.
-- Handover: docs/handover-2026-12-13-calendar.md
-- Tests: db/tests/run_calendar_local.sh (disposable PostgreSQL 16+; never production).
--
-- Never places an order, emails a supplier, changes Square, stock, prices, invoices or the ledger.
--
-- Josh, 6 Dec: "a calendar type section, so when a delivery lands and someone puts in a used by date, there is a visual
-- calendar like in apple calendar with a note on the future date. Or if someone wants to order something in we can add a
-- standing delivery note or a one off delivery note." He took all 8 recommended choices (plan 6 Dec 2026).
--
-- What it adds (on top of 20261207/08/09 shift notes and 20261130 ordering, all applied)
--  * table calendar_notes: a delivery/order note or other reminder, on one day ('once') or repeating every week or every
--    2 weeks on chosen weekdays, from a start date, optionally until an end date. Anyone on the staff list can add one
--    (name stored); the adder or Josh can stop it. Never deleted (stopped_at instead).
--  * table calendar_note_days: Done or Skipped for one day of a note. One row per note and day.
--  * calendar_range(from, to): for each day in the range, the Use soon notes due (by use-by date, any state), the
--    calendar notes that fall on it (with that day's Done/Skipped), and the suppliers whose ordering schedule lists that
--    weekday as a delivery day (supplier_schedules.delivery_days; read only).
--  * calendar_note_add (op_id replay, like shift_note_add), calendar_note_mark (done / skip one day), calendar_note_stop.
--  * shift_notes_list (same signature and reply shape): an open Use soon note shows on Today from 3 days before its use-by
--    date (use_by <= today + 3) instead of from the day it was added. Nothing else in it changes. The calendar shows
--    all of them. Replaces the 20261207 body (md5 checked below).
-- Mutations on apply: two new tables, new functions, shift_notes_list replaced. No existing row changes.
-- Rollback: db/rollback/20261213_calendar_notes_rollback.sql (puts back shift_notes_list byte for byte; drops empty
-- tables, keeps tables with rows as *_archived).

do $guard$ begin
  if to_regprocedure('public.order_staff_ok(text)') is null or to_regprocedure('public.order_supplier_name(text)') is null then
    raise exception 'calendar_notes refused: 20261130_ordering_v1_01 is not applied';
  end if;
  if not exists (select 1 from pg_trigger where tgrelid = 'public.shift_notes'::regclass and tgname = 'shift_notes_use_soon_item') then
    raise exception 'calendar_notes refused: 20261208_shift_notes_use_soon_item is not applied';
  end if;
  if to_regclass('public.calendar_notes') is not null or to_regclass('public.calendar_notes_archived') is not null then
    raise exception 'calendar_notes refused: already applied (or an archived copy exists)';
  end if;
  -- the shift_notes_list body this replaces must be the 20261207 one (md5 of prosrc, checked live 6 Dec 2026)
  if (select md5(prosrc) from pg_proc where oid = to_regprocedure('public.shift_notes_list(timestamptz)'))
       is distinct from '0acc3034c2c28ad08af4fe5a1a7cc5aa' then
    raise exception 'calendar_notes refused: shift_notes_list is not the 20261207 version';
  end if;
end $guard$;

-- 1. tables -----------------------------------------------------------------------------------------------------------
create table public.calendar_notes (
  id bigint generated always as identity primary key,
  kind text not null check (kind in ('delivery', 'reminder')),
  department text check (department is null or department in ('Cafe', 'Grocer', 'Gift Store', 'Garden')),
  supplier text check (supplier is null or (supplier = btrim(supplier) and length(supplier) between 1 and 80)),
  body text not null check (body = btrim(body) and length(body) between 1 and 280),
  repeat text not null check (repeat in ('once', 'weekly', 'fortnightly')),
  weekdays smallint[] check (weekdays is null or (cardinality(weekdays) between 1 and 7 and weekdays <@ array[1,2,3,4,5,6,7]::smallint[])),
  start_on date not null,
  end_on date,
  created_by text not null check (length(created_by) between 1 and 40),
  created_at timestamptz not null default now(),
  stopped_by text check (stopped_by is null or length(stopped_by) between 1 and 40),
  stopped_at timestamptz,
  op_id uuid not null unique,
  op_body jsonb not null,
  constraint calendar_notes_days check ((repeat = 'once') = (weekdays is null)),
  constraint calendar_notes_once_end check (repeat <> 'once' or end_on is null),
  constraint calendar_notes_end check (end_on is null or end_on >= start_on),
  constraint calendar_notes_stop check ((stopped_at is null) = (stopped_by is null))
);
comment on table public.calendar_notes is 'Calendar: delivery/order notes and reminders, one day or repeating weekly/fortnightly. Read and written only through calendar_* functions (Edge delivery-app). 6 Dec 2026.';

create table public.calendar_note_days (
  note_id bigint not null references public.calendar_notes(id),
  day date not null,
  action text not null check (action in ('done', 'skipped')),
  by text not null check (length(by) between 1 and 40),
  at timestamptz not null default now(),
  primary key (note_id, day)
);
comment on table public.calendar_note_days is 'Done or Skipped for one day of a calendar note. 6 Dec 2026.';

alter table public.calendar_notes enable row level security;
alter table public.calendar_note_days enable row level security;
revoke all on public.calendar_notes, public.calendar_note_days from public, anon, authenticated;

-- 2. functions --------------------------------------------------------------------------------------------------------
-- does note n fall on day d? (ignores stopping; see calendar_note_on)
-- fortnightly counts weeks from the Monday of the start date's week, so "every 2 weeks on Tue and Fri" keeps both days
-- in the same week.
create or replace function public.calendar_note_occurs(n public.calendar_notes, d date) returns boolean
language sql immutable set search_path to 'public' as $$
  select d >= n.start_on and (n.end_on is null or d <= n.end_on) and case n.repeat
    when 'once' then d = n.start_on
    when 'weekly' then extract(isodow from d)::smallint = any(n.weekdays)
    when 'fortnightly' then extract(isodow from d)::smallint = any(n.weekdays)
      and ((d - (n.start_on - (extract(isodow from n.start_on)::int - 1))) / 7) % 2 = 0
    else false end
$$;

-- shown on day d: falls on d and was not stopped before d (stopped today hides today's too, unless it was already marked)
create or replace function public.calendar_note_on(n public.calendar_notes, d date) returns boolean
language sql stable set search_path to 'public' as $$
  select calendar_note_occurs(n, d) and (n.stopped_at is null or d < shift_note_day(n.stopped_at)
    or exists (select 1 from calendar_note_days k where k.note_id = n.id and k.day = d))
$$;

-- one note on one day as JSON. state: open | done | skipped | missed (a past day left open)
create or replace function public.calendar_note_json(n public.calendar_notes, d date, p_today date) returns jsonb
language sql stable security definer set search_path to 'public' as $$
  select jsonb_build_object('id', n.id, 'day', d, 'kind', n.kind, 'department', n.department, 'supplier', n.supplier,
           'body', n.body, 'repeat', n.repeat, 'weekdays', to_jsonb(n.weekdays), 'start_on', n.start_on, 'end_on', n.end_on,
           'created_by', n.created_by, 'created_at', n.created_at, 'stopped', n.stopped_at is not null,
           'state', coalesce(k.action, case when d < p_today then 'missed' else 'open' end),
           'marked_by', k.by, 'marked_at', k.at)
  from (select 1) one left join calendar_note_days k on k.note_id = n.id and k.day = d
$$;

-- the suppliers that can be named on a note: every ordering schedule's supplier, by its app name
create or replace function public.calendar_suppliers() returns text[]
language sql stable security definer set search_path to 'public' as $$
  select coalesce(array_agg(distinct nm order by nm), '{}')
  from (select order_supplier_name(coalesce(sc.supplier_label, sc.supplier_key)) nm from supplier_schedules sc) s
  where nm is not null and btrim(nm) <> ''
$$;

-- the calendar from p_from to p_to (at most 42 days; from 40 days ago up to about a year ahead). Melbourne dates.
create or replace function public.calendar_range(p_from date, p_to date, p_now timestamptz default now()) returns jsonb
language plpgsql stable security definer set search_path to 'public' as $$
declare
  v_today date := shift_note_day(p_now);
begin
  if p_from is null or p_to is null or p_to < p_from or p_to - p_from > 41 then
    return shift_note_reply(400, jsonb_build_object('ok', false, 'code', 'invalid', 'error', 'Pick up to 6 weeks.'));
  end if;
  if p_from < v_today - 40 or p_to > v_today + 400 then
    return shift_note_reply(400, jsonb_build_object('ok', false, 'code', 'invalid', 'error', 'The calendar goes back 40 days and about a year ahead.'));
  end if;
  return shift_note_reply(200, jsonb_build_object('ok', true, 'today', v_today, 'from', p_from, 'to', p_to,
    'use_by', coalesce((select jsonb_agg(shift_note_json(x, v_today) order by x.use_by, x.id)
                 from shift_notes x where x.kind = 'use_soon' and x.use_by between p_from and p_to), '[]'::jsonb),
    'notes', coalesce((select jsonb_agg(calendar_note_json(n, g.d::date, v_today) order by g.d, n.kind, n.id)
                 from generate_series(p_from, p_to, interval '1 day') g(d)
                 join calendar_notes n on n.start_on <= g.d::date and (n.end_on is null or n.end_on >= g.d::date)
                where calendar_note_on(n, g.d::date)), '[]'::jsonb),
    -- weekday (Mon..Sun) -> suppliers that usually deliver then. One name per supplier (two schedules of one supplier
    -- show once); the schedule's own label when the supplier has one schedule.
    'deliveries', coalesce((select jsonb_object_agg(w.wd, w.names) from (
                 select wd, jsonb_agg(label order by label) names from (
                   select distinct dd.wd, case when count(*) over (partition by s.nm, dd.wd) > 1 then s.nm else s.lbl end label
                   from (select order_supplier_name(coalesce(sc.supplier_label, sc.supplier_key)) nm,
                                coalesce(nullif(btrim(sc.supplier_label), ''), sc.supplier_key) lbl, sc.delivery_days
                           from supplier_schedules sc where sc.delivery_days is not null) s
                   cross join lateral unnest(s.delivery_days) dd(wd)
                   where dd.wd in ('Mon','Tue','Wed','Thu','Fri','Sat','Sun')) z
                 group by wd) w), '{}'::jsonb),
    'suppliers', to_jsonb(calendar_suppliers())));
end $$;

-- add a note. Returns {http, body}. Idempotent per op_id.
create or replace function public.calendar_note_add(p_op_id uuid, p_kind text, p_department text, p_supplier text, p_body text,
  p_repeat text, p_weekdays smallint[], p_start date, p_end date, p_by text, p_owner boolean default false,
  p_now timestamptz default now()) returns jsonb
language plpgsql security definer set search_path to 'public' as $$
declare
  v_by text := left(btrim(coalesce(p_by, '')), 40);
  v_text text := case when shift_note_blank(p_body) then '' else btrim(p_body) end;
  v_dept text := nullif(btrim(coalesce(p_department, '')), '');
  v_sup text := case when shift_note_blank(p_supplier) then null else btrim(p_supplier) end;
  v_days smallint[] := case when p_weekdays is null then null else (select array_agg(distinct x order by x) from unnest(p_weekdays) x) end;
  v_today date := shift_note_day(p_now);
  v_op jsonb; o calendar_notes; v_id bigint; bad constant text := 'invalid';
  r jsonb := jsonb_build_object('ok', false, 'code', 'invalid');
begin
  if p_op_id is null then return shift_note_reply(400, r || '{"error": "Missing op_id."}'); end if;
  if not (order_staff_ok(v_by) or (p_owner and v_by = 'Josh')) then
    return shift_note_reply(400, r || '{"error": "Pick your name first."}');
  end if;
  v_op := jsonb_build_object('kind', p_kind, 'department', v_dept, 'supplier', v_sup, 'body', v_text, 'repeat', p_repeat,
            'weekdays', to_jsonb(v_days), 'start', p_start, 'end', p_end, 'by', v_by);
  perform pg_advisory_xact_lock(hashtext('calendar_note_op:' || p_op_id::text));
  select * into o from calendar_notes where op_id = p_op_id;
  if found then
    if o.op_body = v_op then
      return shift_note_reply(200, jsonb_build_object('ok', true, 'replayed', true, 'note', calendar_note_json(o,
        (select min(g.d)::date from generate_series(o.start_on, o.start_on + 13, interval '1 day') g(d) where calendar_note_occurs(o, g.d::date)), v_today)));
    end if;
    return shift_note_reply(409, jsonb_build_object('ok', false, 'code', 'op_conflict', 'error', 'This was already sent with different details.'));
  end if;
  if p_kind is null or p_kind not in ('delivery', 'reminder') then
    return shift_note_reply(400, r || '{"error": "Pick Delivery or order note, or Other reminder."}');
  end if;
  if v_dept is not null and v_dept not in ('Cafe', 'Grocer', 'Gift Store', 'Garden') then
    return shift_note_reply(400, r || '{"error": "Unknown department."}');
  end if;
  if v_sup is not null and not (v_sup = any(calendar_suppliers())) then
    return shift_note_reply(400, r || '{"error": "Pick the supplier from the list."}');
  end if;
  if v_text = '' then return shift_note_reply(400, r || '{"error": "Type the note first."}'); end if;
  if length(v_text) > 280 then return shift_note_reply(400, r || '{"error": "Keep the note to 280 characters."}'); end if;
  if p_repeat is null or p_repeat not in ('once', 'weekly', 'fortnightly') then
    return shift_note_reply(400, r || '{"error": "Pick One day, Every week or Every 2 weeks."}');
  end if;
  if p_start is null then return shift_note_reply(400, r || '{"error": "Pick the date."}'); end if;
  if p_start < v_today then return shift_note_reply(400, r || '{"error": "That date has passed. Pick today or later."}'); end if;
  if p_start > v_today + 366 then return shift_note_reply(400, r || '{"error": "Pick a date within a year."}'); end if;
  if p_repeat = 'once' then
    if v_days is not null or p_end is not null then
      return shift_note_reply(400, r || '{"error": "A one-day note has no weekdays or end date."}');
    end if;
  else
    if v_days is null or cardinality(v_days) = 0 or not (v_days <@ array[1,2,3,4,5,6,7]::smallint[]) then
      return shift_note_reply(400, r || '{"error": "Pick the day or days of the week."}');
    end if;
    if p_end is not null and p_end < p_start then
      return shift_note_reply(400, r || '{"error": "The end date is before the start date."}');
    end if;
    if p_end is not null and p_end > v_today + 731 then
      return shift_note_reply(400, r || '{"error": "Pick an end date within 2 years, or no end date."}');
    end if;
    -- at least one day must fall between start and end (checked over the first 2 weeks, enough for either repeat)
    if not exists (select 1 from generate_series(p_start, least(coalesce(p_end, p_start + 13), p_start + 13), interval '1 day') g(d)
                    where extract(isodow from g.d)::smallint = any(v_days)
                      and (p_repeat = 'weekly' or ((g.d::date - (p_start - (extract(isodow from p_start)::int - 1))) / 7) % 2 = 0)) then
      return shift_note_reply(400, r || '{"error": "None of those weekdays fall between the start and end dates."}');
    end if;
  end if;
  insert into calendar_notes (kind, department, supplier, body, repeat, weekdays, start_on, end_on, created_by, created_at, op_id, op_body)
  values (p_kind, v_dept, v_sup, v_text, p_repeat, case when p_repeat = 'once' then null else v_days end, p_start, p_end, v_by, p_now, p_op_id, v_op)
  returning * into o;
  -- the reply carries the first day it shows
  return shift_note_reply(200, jsonb_build_object('ok', true, 'note', calendar_note_json(o,
    (select min(g.d)::date from generate_series(o.start_on, o.start_on + 13, interval '1 day') g(d) where calendar_note_occurs(o, g.d::date)), v_today)));
end $$;

-- Done or Skip one day of a note. Idempotent: a day already marked answers already_marked with who and what.
-- Done: today or up to 7 days back. Skip: today or a future day (not a one-day note's only day: Stop it instead).
create or replace function public.calendar_note_mark(p_id bigint, p_day date, p_action text, p_by text, p_owner boolean default false,
  p_now timestamptz default now()) returns jsonb
language plpgsql security definer set search_path to 'public' as $$
declare
  v_by text := left(btrim(coalesce(p_by, '')), 40);
  v_today date := shift_note_day(p_now);
  n calendar_notes; k calendar_note_days;
  r jsonb := jsonb_build_object('ok', false, 'code', 'invalid');
begin
  if p_action is null or p_action not in ('done', 'skipped') then return shift_note_reply(400, r || '{"error": "Done or skip?"}'); end if;
  if not (order_staff_ok(v_by) or (p_owner and v_by = 'Josh')) then return shift_note_reply(400, r || '{"error": "Pick your name first."}'); end if;
  select * into n from calendar_notes where id = p_id for update;
  if not found then return shift_note_reply(404, jsonb_build_object('ok', false, 'code', 'not_found', 'error', 'Note not found.')); end if;
  if p_day is null or not calendar_note_occurs(n, p_day) then
    return shift_note_reply(400, r || '{"error": "This note isn''t on that day."}');
  end if;
  select * into k from calendar_note_days where note_id = p_id and day = p_day;
  if found then
    return shift_note_reply(200, jsonb_build_object('ok', true, 'already_marked', true, 'note', calendar_note_json(n, p_day, v_today)));
  end if;
  if not calendar_note_on(n, p_day) then
    return shift_note_reply(409, jsonb_build_object('ok', false, 'code', 'stopped', 'error', 'This note was stopped.'));
  end if;
  if p_action = 'done' and (p_day > v_today or p_day < v_today - 7) then
    return shift_note_reply(400, r || '{"error": "Tick it Done on the day."}');
  end if;
  if p_action = 'skipped' and (p_day < v_today or n.repeat = 'once') then
    return shift_note_reply(400, r || (case when n.repeat = 'once' then '{"error": "A one-day note can''t be skipped. Stop it instead."}'
                                          else '{"error": "That day has passed."}' end)::jsonb);
  end if;
  insert into calendar_note_days (note_id, day, action, by, at) values (p_id, p_day, p_action, v_by, p_now);
  return shift_note_reply(200, jsonb_build_object('ok', true, 'note', calendar_note_json(n, p_day, v_today)));
end $$;

-- Stop a note: it no longer shows from today on (days already marked keep their record). The person who added it, or
-- Josh (owner key), can stop it. Idempotent.
create or replace function public.calendar_note_stop(p_id bigint, p_by text, p_owner boolean default false, p_now timestamptz default now())
returns jsonb
language plpgsql security definer set search_path to 'public' as $$
declare
  v_by text := left(btrim(coalesce(p_by, '')), 40);
  v_today date := shift_note_day(p_now);
  n calendar_notes;
begin
  if not (order_staff_ok(v_by) or (p_owner and v_by = 'Josh')) then
    return shift_note_reply(400, jsonb_build_object('ok', false, 'code', 'invalid', 'error', 'Pick your name first.'));
  end if;
  select * into n from calendar_notes where id = p_id for update;
  if not found then return shift_note_reply(404, jsonb_build_object('ok', false, 'code', 'not_found', 'error', 'Note not found.')); end if;
  if n.stopped_at is not null then
    return shift_note_reply(200, jsonb_build_object('ok', true, 'already_stopped', true, 'stopped_by', n.stopped_by));
  end if;
  if not p_owner and v_by <> n.created_by then
    return shift_note_reply(403, jsonb_build_object('ok', false, 'code', 'not_yours',
      'error', 'Only ' || n.created_by || ' or Josh can stop this note.'));
  end if;
  update calendar_notes set stopped_by = v_by, stopped_at = p_now where id = p_id;
  return shift_note_reply(200, jsonb_build_object('ok', true, 'stopped_by', v_by));
end $$;

-- 3. Today: an open Use soon note shows from 3 days before its use-by date (replaces the 20261207 body; only the
-- use_soon window line is new) ------------------------------------------------------------------------------------------
create or replace function public.shift_notes_list(p_now timestamptz default now()) returns jsonb
language sql stable security definer set search_path to 'public' as $$
  with d as (select shift_note_day(p_now) today),
  n as (select x.* from shift_notes x, d
         where (x.done_at is null and (shift_note_hide_from(x) is null or shift_note_hide_from(x) > d.today)
                and (x.kind <> 'use_soon' or x.use_by <= d.today + 3))   -- calendar 2026-12-13: use-by window
            or (x.done_at is not null and shift_note_day(x.done_at) = d.today))
  select jsonb_build_object('today', d.today, 'now', p_now,
    'open', coalesce((select jsonb_agg(shift_note_json(n::shift_notes, d.today)
              order by case n.kind when 'use_soon' then 0 when 'unfinished' then 1 else 2 end,
                       n.use_by nulls last,
                       case when n.kind = 'heads_up' then not n.pinned end,
                       case when n.kind = 'heads_up' then -extract(epoch from n.created_at) else extract(epoch from n.created_at) end,
                       n.id)
             from n where n.done_at is null), '[]'::jsonb),
    'done_today', coalesce((select jsonb_agg(shift_note_json(n::shift_notes, d.today) order by n.done_at desc, n.id)
             from n where n.done_at is not null), '[]'::jsonb))
  from d
$$;

-- 4. privileges: service_role only ------------------------------------------------------------------------------------
do $g$
declare f text;
begin
  foreach f in array array['public.calendar_note_occurs(public.calendar_notes,date)', 'public.calendar_note_on(public.calendar_notes,date)',
    'public.calendar_note_json(public.calendar_notes,date,date)', 'public.calendar_suppliers()', 'public.calendar_range(date,date,timestamptz)',
    'public.calendar_note_add(uuid,text,text,text,text,text,smallint[],date,date,text,boolean,timestamptz)',
    'public.calendar_note_mark(bigint,date,text,text,boolean,timestamptz)', 'public.calendar_note_stop(bigint,text,boolean,timestamptz)',
    'public.shift_notes_list(timestamptz)'] loop
    execute format('revoke all on function %s from public, anon, authenticated', f);
    execute format('grant execute on function %s to service_role', f);
  end loop;
end $g$;
do $r$ begin
  if exists (select 1 from pg_roles where rolname = 'service_role') then
    grant select, insert, update on public.calendar_notes to service_role;
    grant select, insert on public.calendar_note_days to service_role;
    revoke delete, truncate on public.calendar_notes, public.calendar_note_days from service_role;
  end if;
end $r$;
