-- Tests for migrations/20261213_calendar_notes.sql. Run as: 20261207 + 08 + 09 + 20261213 + this file in ONE transaction;
-- always raises CAL-RESULTS at the end, so everything rolls back. Synthetic rows only. "Today" is Sunday 6 Dec 2026
-- (Melbourne) unless a step says otherwise.
create temp table cal_results (n serial, name text, pass boolean, detail text);
create or replace function pg_temp.ck(p_name text, p_pass boolean, p_detail text default null) returns void language sql as
  $$ insert into cal_results (name, pass, detail) values (p_name, coalesce(p_pass, false), p_detail) $$;
insert into stock_items (name, department) values ('CAL Ricotta 1kg', 'Cafe');
insert into suppliers (name) values ('CAL Pfd'), ('CAL Bio');
insert into supplier_schedules (supplier_key, supplier_label, delivery_days) values
  ('CAL Pfd', 'CAL Pfd', array['Tue']), ('CAL Bio', 'CAL Bio (fruit)', array['Mon','Thu']), ('cal bio 2', 'CAL Bio', array['Thu']),
  ('cal none', 'CAL None', null);

do $t$
declare
  sun constant timestamptz := '2026-12-06 10:00+11';
  r jsonb; ok boolean; once_id bigint; wk bigint; fn bigint; fn2 bigint; ric bigint; u1 bigint; u2 bigint;
  days text[];
  bad constant text := 'invalid';
begin
  select id into ric from stock_items where name = 'CAL Ricotta 1kg';
  -- add --------------------------------------------------------------------------------------------------------------
  r := calendar_note_add('00000000-0000-4000-8000-00000000c001', 'delivery', 'Cafe', 'CAL Pfd', '  Wedding: 40 rolls  ', 'once', null,
                         date '2026-12-08', null, 'Local A', false, sun);
  once_id := (r->'body'->'note'->>'id')::bigint;
  perform pg_temp.ck('one-day note saved, trimmed, first day returned', r->>'http' = '200' and r->'body'->'note'->>'body' = 'Wedding: 40 rolls'
    and r->'body'->'note'->>'day' = '2026-12-08' and r->'body'->'note'->>'state' = 'open' and r->'body'->'note'->>'supplier' = 'CAL Pfd', r::text);
  r := calendar_note_add('00000000-0000-4000-8000-00000000c001', 'delivery', 'Cafe', 'CAL Pfd', 'Wedding: 40 rolls', 'once', null,
                         date '2026-12-08', null, 'Local A', false, sun);
  perform pg_temp.ck('retry replays the same note', (r->'body'->>'replayed')::boolean and (r->'body'->'note'->>'id')::bigint = once_id, r::text);
  r := calendar_note_add('00000000-0000-4000-8000-00000000c001', 'delivery', 'Cafe', 'CAL Pfd', 'Wedding: 41 rolls', 'once', null,
                         date '2026-12-08', null, 'Local A', false, sun);
  perform pg_temp.ck('same op_id, different details: op_conflict', r->>'http' = '409' and r->'body'->>'code' = 'op_conflict', r::text);
  r := calendar_note_add('00000000-0000-4000-8000-00000000c002', 'delivery', null, null, 'Check PFD order', 'weekly', array[2,2]::smallint[],
                         date '2026-12-06', null, 'Local B', false, sun);
  wk := (r->'body'->'note'->>'id')::bigint;
  perform pg_temp.ck('weekly Tue saved, first day Tue 8, weekdays deduped', r->>'http' = '200' and r->'body'->'note'->>'day' = '2026-12-08'
    and r->'body'->'note'->'weekdays' = '[2]'::jsonb, r::text);
  r := calendar_note_add('00000000-0000-4000-8000-00000000c002', 'delivery', null, null, 'Check PFD order', 'weekly', array[2,2]::smallint[],
                         date '2026-12-06', null, 'Local B', false, sun);
  perform pg_temp.ck('retry of a weekly note answers its first day (Tue 8), not the start date', (r->'body'->>'replayed')::boolean
    and (r->'body'->'note'->>'id')::bigint = wk and r->'body'->'note'->>'day' = '2026-12-08' and r->'body'->'note'->>'state' = 'open', r::text);
  r := calendar_note_add(gen_random_uuid(), 'reminder', 'Garden', null, 'Water the hanging baskets', 'fortnightly', array[5]::smallint[],
                         date '2026-12-11', null, 'Local A', false, sun);
  fn := (r->'body'->'note'->>'id')::bigint;
  perform pg_temp.ck('fortnightly Fri saved', r->>'http' = '200' and r->'body'->'note'->>'day' = '2026-12-11', r::text);
  r := calendar_note_add(gen_random_uuid(), 'reminder', null, null, 'Mon and Fri fortnight', 'fortnightly', array[5,1]::smallint[],
                         date '2026-12-09', date '2027-01-31', 'Josh', true, sun);
  fn2 := (r->'body'->'note'->>'id')::bigint;
  perform pg_temp.ck('owner Josh can add; fortnightly Mon+Fri from Wed 9 starts Fri 11', r->>'http' = '200' and r->'body'->'note'->>'day' = '2026-12-11'
    and r->'body'->'note'->'weekdays' = '[1, 5]'::jsonb, r::text);
  perform pg_temp.ck('fortnightly Fri: 11 and 25 Dec, not 18', (select array_agg(d::date order by d) from generate_series(date '2026-12-01', date '2026-12-31', interval '1 day') d
    where calendar_note_occurs((select x from calendar_notes x where id = fn), d::date)) = array[date '2026-12-11', date '2026-12-25']);
  perform pg_temp.ck('fortnightly Mon+Fri counts weeks from the Monday: Fri 11, Mon 21, Fri 25',
    (select array_agg(d::date order by d) from generate_series(date '2026-12-01', date '2026-12-31', interval '1 day') d
      where calendar_note_occurs((select x from calendar_notes x where id = fn2), d::date)) = array[date '2026-12-11', date '2026-12-21', date '2026-12-25']);
  perform pg_temp.ck('fortnightly respects the end date', not calendar_note_occurs((select x from calendar_notes x where id = fn2), date '2027-02-01')
    and calendar_note_occurs((select x from calendar_notes x where id = fn2), date '2027-01-22'));
  -- add: refusals --------------------------------------------------------------------------------------------------------
  r := calendar_note_add(gen_random_uuid(), 'delivery', null, null, 'x', 'once', null, date '2026-12-08', null, 'Nobody', false, sun);
  perform pg_temp.ck('name not on the staff list refused', r->'body'->>'error' = 'Pick your name first.', r::text);
  r := calendar_note_add(gen_random_uuid(), 'delivery', null, null, 'x', 'once', null, date '2026-12-08', null, 'Josh', false, sun);
  perform pg_temp.ck('Josh without the owner key refused', r->'body'->>'error' = 'Pick your name first.', r::text);
  r := calendar_note_add(null, 'delivery', null, null, 'x', 'once', null, date '2026-12-08', null, 'Local A', false, sun);
  perform pg_temp.ck('missing op_id refused', r->'body'->>'error' = 'Missing op_id.', r::text);
  r := calendar_note_add(gen_random_uuid(), 'use_soon', null, null, 'x', 'once', null, date '2026-12-08', null, 'Local A', false, sun);
  perform pg_temp.ck('unknown kind refused', r->>'http' = '400' and r->'body'->>'code' = bad, r::text);
  r := calendar_note_add(gen_random_uuid(), 'delivery', 'Kitchen', null, 'x', 'once', null, date '2026-12-08', null, 'Local A', false, sun);
  perform pg_temp.ck('unknown department refused', r->'body'->>'error' = 'Unknown department.', r::text);
  r := calendar_note_add(gen_random_uuid(), 'delivery', null, 'Acme', 'x', 'once', null, date '2026-12-08', null, 'Local A', false, sun);
  perform pg_temp.ck('supplier not in the list refused', r->'body'->>'error' = 'Pick the supplier from the list.', r::text);
  r := calendar_note_add(gen_random_uuid(), 'delivery', null, ' ', 'Blank supplier is none', 'once', null, date '2026-12-08', null, 'Local A', false, sun);
  perform pg_temp.ck('blank supplier stored as none', r->>'http' = '200' and r->'body'->'note'->'supplier' = 'null'::jsonb, r::text);
  r := calendar_note_add(gen_random_uuid(), 'delivery', null, null, ' ' || chr(8203), 'once', null, date '2026-12-08', null, 'Local A', false, sun);
  perform pg_temp.ck('blank text refused', r->'body'->>'error' = 'Type the note first.', r::text);
  r := calendar_note_add(gen_random_uuid(), 'delivery', null, null, repeat('a', 281), 'once', null, date '2026-12-08', null, 'Local A', false, sun);
  perform pg_temp.ck('281 characters refused', r->'body'->>'error' like '%280%', r::text);
  r := calendar_note_add(gen_random_uuid(), 'delivery', null, null, 'x', 'daily', null, date '2026-12-08', null, 'Local A', false, sun);
  perform pg_temp.ck('unknown repeat refused', r->>'http' = '400', r::text);
  r := calendar_note_add(gen_random_uuid(), 'delivery', null, null, 'x', 'once', null, date '2026-12-05', null, 'Local A', false, sun);
  perform pg_temp.ck('yesterday refused', r->'body'->>'error' like 'That date has passed%', r::text);
  r := calendar_note_add(gen_random_uuid(), 'delivery', null, null, 'Today ok', 'once', null, date '2026-12-06', null, 'Local A', false, sun);
  perform pg_temp.ck('today allowed', r->>'http' = '200', r::text);
  r := calendar_note_add(gen_random_uuid(), 'delivery', null, null, 'x', 'once', null, date '2027-12-08', null, 'Local A', false, sun);
  perform pg_temp.ck('more than a year ahead refused', r->'body'->>'error' = 'Pick a date within a year.', r::text);
  r := calendar_note_add(gen_random_uuid(), 'delivery', null, null, 'x', 'once', array[2]::smallint[], date '2026-12-08', null, 'Local A', false, sun);
  perform pg_temp.ck('one-day note with weekdays refused', r->>'http' = '400', r::text);
  r := calendar_note_add(gen_random_uuid(), 'delivery', null, null, 'x', 'once', null, date '2026-12-08', date '2026-12-09', 'Local A', false, sun);
  perform pg_temp.ck('one-day note with an end date refused', r->>'http' = '400', r::text);
  r := calendar_note_add(gen_random_uuid(), 'delivery', null, null, 'x', 'weekly', null, date '2026-12-08', null, 'Local A', false, sun);
  perform pg_temp.ck('weekly without weekdays refused', r->'body'->>'error' = 'Pick the day or days of the week.', r::text);
  r := calendar_note_add(gen_random_uuid(), 'delivery', null, null, 'x', 'weekly', array[8]::smallint[], date '2026-12-08', null, 'Local A', false, sun);
  perform pg_temp.ck('weekday 8 refused', r->'body'->>'error' = 'Pick the day or days of the week.', r::text);
  r := calendar_note_add(gen_random_uuid(), 'delivery', null, null, 'x', 'weekly', array[2]::smallint[], date '2026-12-08', date '2026-12-07', 'Local A', false, sun);
  perform pg_temp.ck('end before start refused', r->'body'->>'error' = 'The end date is before the start date.', r::text);
  r := calendar_note_add(gen_random_uuid(), 'delivery', null, null, 'x', 'weekly', array[2]::smallint[], date '2026-12-08', date '2029-01-01', 'Local A', false, sun);
  perform pg_temp.ck('end more than 2 years ahead refused', r->>'http' = '400', r::text);
  r := calendar_note_add(gen_random_uuid(), 'delivery', null, null, 'x', 'weekly', array[2]::smallint[], date '2026-12-09', date '2026-12-13', 'Local A', false, sun);
  perform pg_temp.ck('no Tuesday between Wed 9 and Sun 13 refused', r->'body'->>'error' like 'None of those weekdays%', r::text);
  r := calendar_note_add(gen_random_uuid(), 'delivery', null, null, 'x', 'fortnightly', array[1]::smallint[], date '2026-12-09', date '2026-12-20', 'Local A', false, sun);
  perform pg_temp.ck('fortnightly Mon from Wed 9 to Sun 20 has no day (Mon 14 is the off week)', r->'body'->>'error' like 'None of those weekdays%', r::text);
  -- range --------------------------------------------------------------------------------------------------------------
  r := calendar_range(date '2026-11-30', date '2027-01-10', sun);
  perform pg_temp.ck('range of 42 days ok', r->>'http' = '200' and r->'body'->>'today' = '2026-12-06', left(r::text, 300));
  r := calendar_range(date '2026-11-30', date '2027-01-11', sun);
  perform pg_temp.ck('range of 43 days refused', r->>'http' = '400', r::text);
  r := calendar_range(date '2026-10-26', date '2026-11-05', sun);
  perform pg_temp.ck('more than 40 days back refused', r->>'http' = '400', r::text);
  r := calendar_range(date '2026-10-27', date '2026-11-05', sun);
  perform pg_temp.ck('exactly 40 days back ok', r->>'http' = '200', left(r::text, 200));
  r := calendar_range(date '2028-01-02', date '2028-01-11', sun);
  perform pg_temp.ck('more than 400 days ahead refused', r->>'http' = '400', r::text);
  r := calendar_range(date '2028-01-01', date '2028-01-10', sun);
  perform pg_temp.ck('exactly 400 days ahead ok', r->>'http' = '200', left(r::text, 200));
  r := calendar_range(date '2026-12-10', date '2026-12-09', sun);
  perform pg_temp.ck('to before from refused', r->>'http' = '400', r::text);
  r := calendar_range(date '2026-12-06', date '2026-12-31', sun) -> 'body';
  perform pg_temp.ck('weekly Tue shows on 8, 15, 22, 29', (select array_agg(e->>'day' order by e->>'day') from jsonb_array_elements(r->'notes') e
    where (e->>'id')::bigint = wk) = array['2026-12-08','2026-12-15','2026-12-22','2026-12-29'], r::text);
  perform pg_temp.ck('one-day note shows once', (select count(*) from jsonb_array_elements(r->'notes') e where (e->>'id')::bigint = once_id) = 1);
  perform pg_temp.ck('Tuesday deliveries list the PFD schedule', r->'deliveries'->'Tue' ? 'CAL Pfd', r->>'deliveries');
  select array_agg(x order by x) into days from jsonb_array_elements_text(r->'deliveries'->'Thu') x;
  perform pg_temp.ck('a supplier with two schedules on one day is listed once', (select count(*) from unnest(days) x where x like 'CAL Bio%') = 1, days::text);
  perform pg_temp.ck('a supplier with one schedule on a day keeps its label', r->'deliveries'->'Mon' ? 'CAL Bio (fruit)', r->>'deliveries');
  perform pg_temp.ck('a schedule with no delivery days is left out', position('CAL None' in r->>'deliveries') = 0);
  perform pg_temp.ck('supplier list for the add form', r->'suppliers' ? 'CAL Pfd' and r->'suppliers' ? 'CAL Bio', r->>'suppliers');
  -- use-by dates on the calendar, and the 3-day window on Today -----------------------------------------------------------
  r := shift_note_add(gen_random_uuid(), 'use_soon', 'Cafe', '', date '2026-12-20', ric, null, 2, null, 'Local A', false, sun);
  u1 := (r->'body'->'note'->>'id')::bigint;
  r := shift_note_add(gen_random_uuid(), 'use_soon', null, 'Berries', date '2026-12-09', null, 'Berries', null, null, 'Local A', false, sun);
  u2 := (r->'body'->'note'->>'id')::bigint;
  perform shift_note_add(gen_random_uuid(), 'heads_up', null, 'Courier Monday', null, null, null, null, null, 'Local A', false, sun);
  r := calendar_range(date '2026-12-06', date '2026-12-31', sun) -> 'body';
  perform pg_temp.ck('use-by notes on the calendar by date', (select array_agg((e->>'id')::bigint order by e->>'use_by') from jsonb_array_elements(r->'use_by') e) = array[u2, u1]
    and (select e->>'item' from jsonb_array_elements(r->'use_by') e where (e->>'id')::bigint = u1) = 'CAL Ricotta 1kg', r->>'use_by');
  r := shift_notes_list(sun);
  perform pg_temp.ck('Today: use-by in 3 days shows', exists (select 1 from jsonb_array_elements(r->'open') e where (e->>'id')::bigint = u2), r::text);
  perform pg_temp.ck('Today: use-by in 14 days hidden', not exists (select 1 from jsonb_array_elements(r->'open') e where (e->>'id')::bigint = u1), r::text);
  perform pg_temp.ck('Today: heads-up unaffected', exists (select 1 from jsonb_array_elements(r->'open') e where e->>'body' = 'Courier Monday'), r::text);
  r := shift_notes_list('2026-12-17 00:30+11');
  perform pg_temp.ck('Today: shows 3 days before (17th for the 20th, just after Melbourne midnight)', exists (select 1 from jsonb_array_elements(r->'open') e where (e->>'id')::bigint = u1), r::text);
  r := shift_notes_list('2026-12-16 23:59+11');
  perform pg_temp.ck('Today: not yet on the 16th', not exists (select 1 from jsonb_array_elements(r->'open') e where (e->>'id')::bigint = u1), r::text);
  perform shift_note_done(u1, 'Local B', false, sun);
  r := shift_notes_list(sun);
  perform pg_temp.ck('Today: a far use-by ticked Done early still shows in Done today', exists (select 1 from jsonb_array_elements(r->'done_today') e where (e->>'id')::bigint = u1), r::text);
  r := calendar_range(date '2026-12-06', date '2026-12-31', sun) -> 'body';
  perform pg_temp.ck('calendar shows the done use-by as done', (select e->>'state' from jsonb_array_elements(r->'use_by') e where (e->>'id')::bigint = u1) = 'done_today', r->>'use_by');
  -- mark ----------------------------------------------------------------------------------------------------------------
  r := calendar_note_mark(wk, date '2026-12-08', 'done', 'Local A', false, sun);
  perform pg_temp.ck('Done on a future day refused', r->'body'->>'error' = 'Tick it Done on the day.', r::text);
  r := calendar_note_mark(wk, date '2026-12-09', 'skipped', 'Local A', false, sun);
  perform pg_temp.ck('a day the note is not on refused', r->>'http' = '400', r::text);
  r := calendar_note_mark(wk, date '2026-12-15', 'skipped', 'Local A', false, sun);
  perform pg_temp.ck('skip next-but-one Tuesday', r->>'http' = '200' and r->'body'->'note'->>'state' = 'skipped' and r->'body'->'note'->>'marked_by' = 'Local A', r::text);
  r := calendar_note_mark(wk, date '2026-12-15', 'done', 'Local B', false, sun);
  perform pg_temp.ck('a marked day answers already_marked with the first mark', (r->'body'->>'already_marked')::boolean and r->'body'->'note'->>'state' = 'skipped', r::text);
  r := calendar_note_mark(once_id, date '2026-12-08', 'skipped', 'Local A', false, sun);
  perform pg_temp.ck('one-day note cannot be skipped', r->'body'->>'error' like 'A one-day note can''t be skipped%', r::text);
  r := calendar_note_mark(once_id, date '2026-12-08', 'done', 'Nobody', false, sun);
  perform pg_temp.ck('Done needs a staff name', r->'body'->>'error' = 'Pick your name first.', r::text);
  r := calendar_note_mark(once_id, date '2026-12-08', 'done', 'Local B', false, '2026-12-08 07:00+11');
  perform pg_temp.ck('Done on the day', r->>'http' = '200' and r->'body'->'note'->>'state' = 'done', r::text);
  r := calendar_note_mark(999999, date '2026-12-08', 'done', 'Local B', false, sun);
  perform pg_temp.ck('unknown note 404', r->>'http' = '404', r::text);
  r := calendar_note_mark(wk, date '2026-12-08', 'nope', 'Local B', false, sun);
  perform pg_temp.ck('unknown action refused', r->>'http' = '400', r::text);
  r := calendar_note_mark(wk, date '2026-12-08', 'done', 'Local B', false, '2026-12-14 12:00+11');
  perform pg_temp.ck('Done up to 7 days late ok', r->>'http' = '200', r::text);
  r := calendar_note_mark(wk, date '2026-12-22', 'done', 'Local B', false, '2026-12-30 12:00+11');
  perform pg_temp.ck('Done 8 days late refused', r->>'http' = '400', r::text);
  r := calendar_note_mark(wk, date '2026-12-08', 'skipped', 'Local B', false, '2026-12-14 12:00+11');
  perform pg_temp.ck('re-mark of a done day answers already_marked', (r->'body'->>'already_marked')::boolean and r->'body'->'note'->>'state' = 'done', r::text);
  r := calendar_range(date '2026-12-06', date '2026-12-31', '2026-12-23 09:00+11') -> 'body';
  perform pg_temp.ck('a past day left open is missed; done and skipped kept',
    (select jsonb_object_agg(e->>'day', e->>'state') from jsonb_array_elements(r->'notes') e where (e->>'id')::bigint = wk)
      = '{"2026-12-08":"done","2026-12-15":"skipped","2026-12-22":"missed","2026-12-29":"open"}'::jsonb, r->>'notes');
  -- stop ------------------------------------------------------------------------------------------------------------------
  r := calendar_note_stop(wk, 'Local A', false, sun);
  perform pg_temp.ck('someone else cannot stop it', r->>'http' = '403' and r->'body'->>'error' = 'Only Local B or Josh can stop this note.', r::text);
  r := calendar_note_stop(wk, 'Nobody', false, sun);
  perform pg_temp.ck('stop needs a staff name', r->'body'->>'error' = 'Pick your name first.', r::text);
  r := calendar_note_stop(fn, 'Local A', false, sun);
  perform pg_temp.ck('the adder can stop their own', r->>'http' = '200' and r->'body'->>'stopped_by' = 'Local A', r::text);
  r := calendar_note_stop(fn, 'Local A', false, sun);
  perform pg_temp.ck('stop again: already_stopped', (r->'body'->>'already_stopped')::boolean, r::text);
  r := calendar_note_stop(wk, 'Josh', true, '2026-12-15 08:00+11');
  perform pg_temp.ck('Josh (owner key) can stop anyone''s', r->>'http' = '200', r::text);
  r := calendar_range(date '2026-12-06', date '2026-12-31', '2026-12-15 08:00+11') -> 'body';
  perform pg_temp.ck('stopped: earlier days and the marked stop day stay, later days go',
    (select array_agg(e->>'day' order by e->>'day') from jsonb_array_elements(r->'notes') e where (e->>'id')::bigint = wk) = array['2026-12-08','2026-12-15']
    and (select bool_and((e->>'stopped')::boolean) from jsonb_array_elements(r->'notes') e where (e->>'id')::bigint = wk), r->>'notes');
  perform pg_temp.ck('stopped before its first day: never shows', not exists (select 1 from jsonb_array_elements(r->'notes') e where (e->>'id')::bigint = fn));
  r := calendar_note_mark(wk, date '2026-12-22', 'skipped', 'Local B', false, '2026-12-15 08:00+11');
  perform pg_temp.ck('a stopped note cannot be marked', r->>'http' = '409' and r->'body'->>'code' = 'stopped', r::text);
  -- table checks on direct writes -------------------------------------------------------------------------------------
  begin insert into calendar_notes (kind, body, repeat, weekdays, start_on, created_by, op_id, op_body)
        values ('delivery', 'x', 'once', array[1]::smallint[], current_date, 'Local A', gen_random_uuid(), '{}'); ok := false;
  exception when check_violation then ok := true; end;
  perform pg_temp.ck('table: one-day note with weekdays refused', ok);
  begin insert into calendar_notes (kind, body, repeat, weekdays, start_on, created_by, op_id, op_body)
        values ('delivery', 'x', 'weekly', null, current_date, 'Local A', gen_random_uuid(), '{}'); ok := false;
  exception when check_violation then ok := true; end;
  perform pg_temp.ck('table: weekly with no weekdays refused', ok);
  begin insert into calendar_note_days (note_id, day, action, by) values (once_id, date '2026-12-08', 'skipped', 'Local A'); ok := false;
  exception when unique_violation then ok := true; end;
  perform pg_temp.ck('table: one mark per note and day', ok);
end $t$;

do $fin$
declare v text;
begin
  select jsonb_build_object('passed', count(*) filter (where pass), 'failed', count(*) filter (where not pass),
           'failures', coalesce(jsonb_agg(name || coalesce(': ' || detail, '')) filter (where not pass), '[]'::jsonb))::text into v from cal_results;
  raise exception 'CAL-RESULTS %', v;
end $fin$;
