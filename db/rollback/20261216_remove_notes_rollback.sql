-- Rollback of 20261216_remove_notes (7 Dec 2026). Puts back the nine function bodies byte for byte (generated with
-- pg_get_functiondef from the pre-migration functions, whose md5s match live 7 Dec 2026), drops the two new functions
-- and the removed_by/removed_at columns. Refuses while any note is removed, so a removed note can't reappear.
do $guard$ begin
  if to_regprocedure('public.shift_note_remove(bigint,text,boolean,timestamptz)') is null then
    raise exception 'remove_notes rollback refused: not applied';
  end if;
  if exists (select 1 from public.shift_notes where removed_at is not null)
     or exists (select 1 from public.calendar_notes where removed_at is not null) then
    raise exception 'remove_notes rollback refused: some notes are removed; rolling back would show them again';
  end if;
end $guard$;
drop function public.shift_note_remove(bigint,text,boolean,timestamptz);
drop function public.calendar_note_remove(bigint,text,boolean,timestamptz);
CREATE OR REPLACE FUNCTION public.shift_note_json(n shift_notes, p_today date)
 RETURNS jsonb
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
  select jsonb_build_object('id', n.id, 'kind', n.kind, 'department', n.department, 'body', n.body, 'use_by', n.use_by,
           'stock_item_id', n.stock_item_id,
           'item', coalesce((select s.name from stock_items s where s.id = n.stock_item_id), n.item_text),
           'qty', n.qty, 'photo_path', n.photo_path, 'created_by', n.created_by, 'created_at', n.created_at,
           'pinned', n.pinned, 'done_by', n.done_by, 'done_at', n.done_at,
           'urgent', n.kind = 'use_soon' and n.done_at is null and n.use_by <= p_today,
           'hide_from', shift_note_hide_from(n),
           'state', case when n.done_at is not null then case when shift_note_day(n.done_at) = p_today then 'done_today' else 'done' end
                         when shift_note_hide_from(n) <= p_today then 'expired' else 'open' end)
$function$

;

CREATE OR REPLACE FUNCTION public.shift_notes_list(p_now timestamp with time zone DEFAULT now())
 RETURNS jsonb
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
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
$function$

;

CREATE OR REPLACE FUNCTION public.shift_note_done(p_id bigint, p_by text, p_owner boolean DEFAULT false, p_now timestamp with time zone DEFAULT now())
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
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
  if n.done_at is not null then
    return shift_note_reply(200, jsonb_build_object('ok', true, 'already_done', true, 'note', shift_note_json(n, v_today)));
  end if;
  update shift_notes set done_by = v_by, done_at = p_now, pinned = false where id = p_id returning * into n;
  return shift_note_reply(200, jsonb_build_object('ok', true, 'note', shift_note_json(n, v_today)));
end $function$

;

CREATE OR REPLACE FUNCTION public.shift_note_pin(p_id bigint, p_pinned boolean, p_by text, p_owner boolean DEFAULT false, p_now timestamp with time zone DEFAULT now())
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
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
end $function$

;

CREATE OR REPLACE FUNCTION public.shift_notes_history(p_now timestamp with time zone DEFAULT now())
 RETURNS jsonb
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
  with d as (select shift_note_day(p_now) today),
  h as (select x.* from shift_notes x, d
         where shift_note_hide_from(x) is not null
           and (x.done_at is not null or shift_note_hide_from(x) <= d.today)
           and shift_note_hide_from(x) - 1 >= d.today - 30)
  select jsonb_build_object('today', d.today, 'from', d.today - 30,
    'notes', coalesce((select jsonb_agg(shift_note_json(h::shift_notes, d.today) order by shift_note_hide_from(h::shift_notes) desc, h.id desc) from h), '[]'::jsonb))
  from d
$function$

;

CREATE OR REPLACE FUNCTION public.calendar_note_on(n calendar_notes, d date)
 RETURNS boolean
 LANGUAGE sql
 STABLE
 SET search_path TO 'public'
AS $function$
  select calendar_note_occurs(n, d) and (n.stopped_at is null or d < shift_note_day(n.stopped_at)
    or exists (select 1 from calendar_note_days k where k.note_id = n.id and k.day = d))
$function$

;

CREATE OR REPLACE FUNCTION public.calendar_note_mark(p_id bigint, p_day date, p_action text, p_by text, p_owner boolean DEFAULT false, p_now timestamp with time zone DEFAULT now())
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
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
end $function$

;

CREATE OR REPLACE FUNCTION public.calendar_note_stop(p_id bigint, p_by text, p_owner boolean DEFAULT false, p_now timestamp with time zone DEFAULT now())
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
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
end $function$

;

CREATE OR REPLACE FUNCTION public.calendar_range(p_from date, p_to date, p_now timestamp with time zone DEFAULT now())
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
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
    'suppliers', to_jsonb(calendar_suppliers()),
    -- 20261215: Heads-up and Unfinished job notes on the day they were added (Melbourne), any state
    'shift', coalesce((select jsonb_agg(shift_note_json(x, v_today) || jsonb_build_object('day', shift_note_day(x.created_at))
                 order by x.created_at, x.id)
                 from shift_notes x where x.kind in ('heads_up', 'unfinished')
                  and x.created_at >= (p_from::timestamp at time zone 'Australia/Melbourne')
                  and x.created_at < ((p_to + 1)::timestamp at time zone 'Australia/Melbourne')), '[]'::jsonb)));
end $function$

;

alter table public.shift_notes drop constraint shift_notes_removed, drop column removed_by, drop column removed_at;
alter table public.calendar_notes drop constraint calendar_notes_removed, drop column removed_by, drop column removed_at;
do $g$
declare f text;
begin
  foreach f in array array['public.shift_note_json(public.shift_notes,date)', 'public.shift_notes_list(timestamptz)',
    'public.shift_note_done(bigint,text,boolean,timestamptz)', 'public.shift_note_pin(bigint,boolean,text,boolean,timestamptz)',
    'public.shift_notes_history(timestamptz)', 'public.calendar_note_on(public.calendar_notes,date)',
    'public.calendar_note_mark(bigint,date,text,text,boolean,timestamptz)', 'public.calendar_note_stop(bigint,text,boolean,timestamptz)',
    'public.calendar_range(date,date,timestamptz)'] loop
    execute format('revoke all on function %s from public, anon, authenticated', f);
    execute format('grant execute on function %s to service_role', f);
  end loop;
end $g$;
