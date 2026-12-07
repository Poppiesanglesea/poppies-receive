-- remove_notes — "Remove" for notes and calendar items added by mistake. 7 Dec 2026 (file dated 16 Dec, after 20261215).
-- STATUS: STAGED, NOT APPLIED. Apply only with Josh's yes. Order: this SQL, then Edge delivery-app v38, then merge.
-- Tests: db/tests/run_remove_notes_local.sh (disposable PostgreSQL 16+; never production).
--
-- Josh, 7 Dec: "Need the option to remove things that have been added to the calendar by accident".
-- Never places an order, emails a supplier, changes Square, stock, prices, invoices or the ledger.
--
-- What it does
--  * shift_notes (Use-by date, Heads-up, Unfinished job) and calendar_notes (Delivery or order, Reminder) get
--    removed_by / removed_at. Nothing is deleted: a removed note stays in its table and Josh's notes history shows it
--    as "Removed by …". A removed note no longer shows anywhere: Today, Coming up, the calendar (any day, past included).
--  * shift_note_remove / calendar_note_remove: the person who added the note, or Josh (owner key). Any state (open, done,
--    expired, stopped). Idempotent: a second remove answers already_removed with who did it.
--  * Done / Pin / Skip / Stop on a removed note are refused (409 removed).
-- Functions replaced (same signatures, md5 of each live body checked below, 7 Dec 2026): shift_note_json,
-- shift_notes_list, shift_note_done, shift_note_pin, shift_notes_history, calendar_note_on, calendar_note_mark,
-- calendar_note_stop, calendar_range. Two new functions. Two columns on each of the two tables (empty).
-- Rollback: db/rollback/20261216_remove_notes_rollback.sql (puts back every body byte for byte; refuses while any
-- note is removed, so a removed note can never reappear by accident).

do $guard$
declare
  want constant jsonb := '{
    "shift_note_json(shift_notes,date)": "1217dc4d608a44e4945f12305a7cb557",
    "shift_notes_list(timestamp with time zone)": "0e3cdb8c6eda14e149f293fb4a7f4116",
    "shift_note_done(bigint,text,boolean,timestamp with time zone)": "c3ee29c475cfbda399ab76d28e42d70c",
    "shift_note_pin(bigint,boolean,text,boolean,timestamp with time zone)": "1f5e60245cecdd82bf6359de1db366e5",
    "shift_notes_history(timestamp with time zone)": "a06fc0d4cabde72f2ba439f6ef195e32",
    "calendar_note_on(calendar_notes,date)": "d58a35ab55067292e82076f1bd8eb156",
    "calendar_note_mark(bigint,date,text,text,boolean,timestamp with time zone)": "5e85c49beac8d834b0582cb56def710b",
    "calendar_note_stop(bigint,text,boolean,timestamp with time zone)": "ace519fc1da42ef28f5774e73cc91481",
    "calendar_range(date,date,timestamp with time zone)": "8ee3ff1255f9a59e69c268ecddc618bd"}';
  k text; got text;
begin
  if exists (select 1 from information_schema.columns where table_schema = 'public'
              and table_name in ('shift_notes', 'calendar_notes') and column_name in ('removed_by', 'removed_at')) then
    raise exception 'remove_notes refused: already applied (removed_by/removed_at exist)';
  end if;
  for k in select jsonb_object_keys(want) loop
    select md5(prosrc) into got from pg_proc where oid = to_regprocedure('public.' || k);
    if got is distinct from want->>k then
      raise exception 'remove_notes refused: % is not the version this was written against (md5 %)', k, coalesce(got, 'missing');
    end if;
  end loop;
end $guard$;

-- 1. columns ----------------------------------------------------------------------------------------------------------
alter table public.shift_notes
  add column removed_by text check (removed_by is null or length(removed_by) between 1 and 40),
  add column removed_at timestamptz,
  add constraint shift_notes_removed check ((removed_at is null) = (removed_by is null));
alter table public.calendar_notes
  add column removed_by text check (removed_by is null or length(removed_by) between 1 and 40),
  add column removed_at timestamptz,
  add constraint calendar_notes_removed check ((removed_at is null) = (removed_by is null));

-- 2. shift notes ------------------------------------------------------------------------------------------------------
-- one note as JSON. state: removed | open | done_today | done | expired (as of p_today). (20261216: removed first)
create or replace function public.shift_note_json(n public.shift_notes, p_today date) returns jsonb
language sql stable security definer set search_path to 'public' as $$
  select jsonb_build_object('id', n.id, 'kind', n.kind, 'department', n.department, 'body', n.body, 'use_by', n.use_by,
           'stock_item_id', n.stock_item_id,
           'item', coalesce((select s.name from stock_items s where s.id = n.stock_item_id), n.item_text),
           'qty', n.qty, 'photo_path', n.photo_path, 'created_by', n.created_by, 'created_at', n.created_at,
           'pinned', n.pinned, 'done_by', n.done_by, 'done_at', n.done_at,
           'removed_by', n.removed_by, 'removed_at', n.removed_at,
           'urgent', n.kind = 'use_soon' and n.done_at is null and n.removed_at is null and n.use_by <= p_today,
           'hide_from', shift_note_hide_from(n),
           'state', case when n.removed_at is not null then 'removed'
                         when n.done_at is not null then case when shift_note_day(n.done_at) = p_today then 'done_today' else 'done' end
                         when shift_note_hide_from(n) <= p_today then 'expired' else 'open' end)
$$;

-- Today (20261213 body; 20261216: removed notes left out)
create or replace function public.shift_notes_list(p_now timestamptz default now()) returns jsonb
language sql stable security definer set search_path to 'public' as $$
  with d as (select shift_note_day(p_now) today),
  n as (select x.* from shift_notes x, d
         where x.removed_at is null   -- 20261216
           and ((x.done_at is null and (shift_note_hide_from(x) is null or shift_note_hide_from(x) > d.today)
                and (x.kind <> 'use_soon' or x.use_by <= d.today + 3))   -- calendar 2026-12-13: use-by window
            or (x.done_at is not null and shift_note_day(x.done_at) = d.today)))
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

create or replace function public.shift_note_done(p_id bigint, p_by text, p_owner boolean default false, p_now timestamptz default now())
returns jsonb
language plpgsql security definer set search_path to 'public' as $$
declare
  v_by text := left(btrim(coalesce(p_by, '')), 40);
  v_today date := shift_note_day(p_now);
  n shift_notes;
begin
  if not (order_staff_ok(v_by) or (p_owner and v_by = 'Josh')) then
    return shift_note_reply(400, jsonb_build_object('ok', false, 'code', 'invalid', 'error', 'Pick your name first.'));
  end if;
  select * into n from shift_notes where id = p_id for update;
  if not found then return shift_note_reply(404, jsonb_build_object('ok', false, 'code', 'not_found', 'error', 'Note not found.')); end if;
  if n.removed_at is not null then   -- 20261216
    return shift_note_reply(409, jsonb_build_object('ok', false, 'code', 'removed', 'error', 'This note was removed by ' || n.removed_by || '.'));
  end if;
  if n.done_at is not null then
    return shift_note_reply(200, jsonb_build_object('ok', true, 'already_done', true, 'note', shift_note_json(n, v_today)));
  end if;
  update shift_notes set done_by = v_by, done_at = p_now, pinned = false where id = p_id returning * into n;
  return shift_note_reply(200, jsonb_build_object('ok', true, 'note', shift_note_json(n, v_today)));
end $$;

create or replace function public.shift_note_pin(p_id bigint, p_pinned boolean, p_by text, p_owner boolean default false,
  p_now timestamptz default now()) returns jsonb
language plpgsql security definer set search_path to 'public' as $$
declare
  v_by text := left(btrim(coalesce(p_by, '')), 40);
  v_today date := shift_note_day(p_now);
  n shift_notes;
begin
  if p_pinned is null then return shift_note_reply(400, jsonb_build_object('ok', false, 'code', 'invalid', 'error', 'Pin or unpin?')); end if;
  if not (order_staff_ok(v_by) or (p_owner and v_by = 'Josh')) then
    return shift_note_reply(400, jsonb_build_object('ok', false, 'code', 'invalid', 'error', 'Pick your name first.'));
  end if;
  select * into n from shift_notes where id = p_id for update;
  if not found then return shift_note_reply(404, jsonb_build_object('ok', false, 'code', 'not_found', 'error', 'Note not found.')); end if;
  if n.removed_at is not null then   -- 20261216
    return shift_note_reply(409, jsonb_build_object('ok', false, 'code', 'removed', 'error', 'This note was removed by ' || n.removed_by || '.'));
  end if;
  if n.kind <> 'heads_up' then
    return shift_note_reply(400, jsonb_build_object('ok', false, 'code', 'invalid', 'error', 'Only Heads-ups can be pinned.'));
  end if;
  if n.done_at is not null then
    return shift_note_reply(409, jsonb_build_object('ok', false, 'code', 'already_done', 'error', 'This note is already done.',
                                                    'note', shift_note_json(n, v_today)));
  end if;
  if n.pinned = p_pinned then
    return shift_note_reply(200, jsonb_build_object('ok', true, 'unchanged', true, 'note', shift_note_json(n, v_today)));
  end if;
  update shift_notes set pinned = p_pinned, pinned_by = v_by, pinned_at = p_now where id = p_id returning * into n;
  return shift_note_reply(200, jsonb_build_object('ok', true, 'note', shift_note_json(n, v_today)));
end $$;

-- Josh's history: as before, plus notes removed in the last 30 days (20261216). Latest first.
create or replace function public.shift_notes_history(p_now timestamptz default now()) returns jsonb
language sql stable security definer set search_path to 'public' as $$
  with d as (select shift_note_day(p_now) today),
  h as (select x.*, case when x.removed_at is not null then shift_note_day(x.removed_at) + 1 else shift_note_hide_from(x) end gone
          from shift_notes x, d
         where (x.removed_at is not null and shift_note_day(x.removed_at) >= d.today - 30)
            or (x.removed_at is null and shift_note_hide_from(x) is not null
                and (x.done_at is not null or shift_note_hide_from(x) <= d.today)
                and shift_note_hide_from(x) - 1 >= d.today - 30))
  select jsonb_build_object('today', d.today, 'from', d.today - 30,
    'notes', coalesce((select jsonb_agg(shift_note_json(x, d.today) order by h.gone desc, h.id desc)
                         from h join shift_notes x on x.id = h.id), '[]'::jsonb))
  from d
$$;

-- remove a note added by mistake: the person who added it, or Josh (owner key). Any state. Idempotent.
create or replace function public.shift_note_remove(p_id bigint, p_by text, p_owner boolean default false, p_now timestamptz default now())
returns jsonb
language plpgsql security definer set search_path to 'public' as $$
declare
  v_by text := left(btrim(coalesce(p_by, '')), 40);
  v_today date := shift_note_day(p_now);
  n shift_notes;
begin
  if not (order_staff_ok(v_by) or (p_owner and v_by = 'Josh')) then
    return shift_note_reply(400, jsonb_build_object('ok', false, 'code', 'invalid', 'error', 'Pick your name first.'));
  end if;
  select * into n from shift_notes where id = p_id for update;
  if not found then return shift_note_reply(404, jsonb_build_object('ok', false, 'code', 'not_found', 'error', 'Note not found.')); end if;
  if n.removed_at is not null then
    return shift_note_reply(200, jsonb_build_object('ok', true, 'already_removed', true, 'removed_by', n.removed_by));
  end if;
  if not p_owner and v_by <> n.created_by then
    return shift_note_reply(403, jsonb_build_object('ok', false, 'code', 'not_yours',
      'error', 'Only ' || n.created_by || ' or Josh can remove this.'));
  end if;
  update shift_notes set removed_by = v_by, removed_at = p_now, pinned = false where id = p_id returning * into n;
  return shift_note_reply(200, jsonb_build_object('ok', true, 'removed_by', v_by, 'note', shift_note_json(n, v_today)));
end $$;

-- 3. calendar notes ---------------------------------------------------------------------------------------------------
-- shown on day d: as before, and never once removed (20261216), past days included
create or replace function public.calendar_note_on(n public.calendar_notes, d date) returns boolean
language sql stable set search_path to 'public' as $$
  select n.removed_at is null and calendar_note_occurs(n, d) and (n.stopped_at is null or d < shift_note_day(n.stopped_at)
    or exists (select 1 from calendar_note_days k where k.note_id = n.id and k.day = d))
$$;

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
  if n.removed_at is not null then   -- 20261216
    return shift_note_reply(409, jsonb_build_object('ok', false, 'code', 'removed', 'error', 'This note was removed by ' || n.removed_by || '.'));
  end if;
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
    return shift_note_reply(400, r || (case when n.repeat = 'once' then '{"error": "A one-day note can''t be skipped. Remove it instead."}'
                                          else '{"error": "That day has passed."}' end)::jsonb);
  end if;
  insert into calendar_note_days (note_id, day, action, by, at) values (p_id, p_day, p_action, v_by, p_now);
  return shift_note_reply(200, jsonb_build_object('ok', true, 'note', calendar_note_json(n, p_day, v_today)));
end $$;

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
  if n.removed_at is not null then   -- 20261216
    return shift_note_reply(409, jsonb_build_object('ok', false, 'code', 'removed', 'error', 'This note was removed by ' || n.removed_by || '.'));
  end if;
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

-- remove a calendar note added by mistake: gone from every day, past included. The adder or Josh. Idempotent.
create or replace function public.calendar_note_remove(p_id bigint, p_by text, p_owner boolean default false, p_now timestamptz default now())
returns jsonb
language plpgsql security definer set search_path to 'public' as $$
declare
  v_by text := left(btrim(coalesce(p_by, '')), 40);
  n calendar_notes;
begin
  if not (order_staff_ok(v_by) or (p_owner and v_by = 'Josh')) then
    return shift_note_reply(400, jsonb_build_object('ok', false, 'code', 'invalid', 'error', 'Pick your name first.'));
  end if;
  select * into n from calendar_notes where id = p_id for update;
  if not found then return shift_note_reply(404, jsonb_build_object('ok', false, 'code', 'not_found', 'error', 'Note not found.')); end if;
  if n.removed_at is not null then
    return shift_note_reply(200, jsonb_build_object('ok', true, 'already_removed', true, 'removed_by', n.removed_by));
  end if;
  if not p_owner and v_by <> n.created_by then
    return shift_note_reply(403, jsonb_build_object('ok', false, 'code', 'not_yours',
      'error', 'Only ' || n.created_by || ' or Josh can remove this.'));
  end if;
  update calendar_notes set removed_by = v_by, removed_at = p_now where id = p_id;
  return shift_note_reply(200, jsonb_build_object('ok', true, 'removed_by', v_by));
end $$;

-- calendar_range (20261215 body; 20261216: removed Use-by, Heads-up and Unfinished job notes left out. Calendar notes
-- are left out by calendar_note_on.)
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
                 from shift_notes x where x.kind = 'use_soon' and x.removed_at is null and x.use_by between p_from and p_to), '[]'::jsonb),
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
    'suppliers', to_jsonb(calendar_suppliers()),
    -- 20261215: Heads-up and Unfinished job notes on the day they were added (Melbourne), any state
    'shift', coalesce((select jsonb_agg(shift_note_json(x, v_today) || jsonb_build_object('day', shift_note_day(x.created_at))
                 order by x.created_at, x.id)
                 from shift_notes x where x.kind in ('heads_up', 'unfinished') and x.removed_at is null
                  and x.created_at >= (p_from::timestamp at time zone 'Australia/Melbourne')
                  and x.created_at < ((p_to + 1)::timestamp at time zone 'Australia/Melbourne')), '[]'::jsonb)));
end $$;

-- 4. privileges: service_role only ------------------------------------------------------------------------------------
do $g$
declare f text;
begin
  foreach f in array array['public.shift_note_json(public.shift_notes,date)', 'public.shift_notes_list(timestamptz)',
    'public.shift_note_done(bigint,text,boolean,timestamptz)', 'public.shift_note_pin(bigint,boolean,text,boolean,timestamptz)',
    'public.shift_notes_history(timestamptz)', 'public.shift_note_remove(bigint,text,boolean,timestamptz)',
    'public.calendar_note_on(public.calendar_notes,date)', 'public.calendar_note_mark(bigint,date,text,text,boolean,timestamptz)',
    'public.calendar_note_stop(bigint,text,boolean,timestamptz)', 'public.calendar_note_remove(bigint,text,boolean,timestamptz)',
    'public.calendar_range(date,date,timestamptz)'] loop
    execute format('revoke all on function %s from public, anon, authenticated', f);
    execute format('grant execute on function %s to service_role', f);
  end loop;
end $g$;
