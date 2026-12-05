-- Tests for migrations/20261207_shift_notes.sql. Appended after the migration in ONE transaction; always raises
-- SN-RESULTS at the end, so everything rolls back. Synthetic rows only. Staff names come from the overlay ('Local A', 'Local B').
-- Melbourne is UTC+11 in December (AEDT), so 13:00Z is Melbourne midnight: the boundary cases sit either side of it.
create temp table sn_results (n serial, name text, pass boolean, detail text);
create or replace function pg_temp.ck(p_name text, p_pass boolean, p_detail text default null) returns void language sql as
  $$ insert into sn_results (name, pass, detail) values (p_name, coalesce(p_pass, false), p_detail) $$;
create or replace function pg_temp.ids(j jsonb) returns bigint[] language sql as
  $$ select coalesce(array_agg((e->>'id')::bigint order by o), '{}') from jsonb_array_elements(j) with ordinality t(e, o) $$;

insert into stock_items (name, department) values ('Milk Test 2L', 'Cafe');
create temp table sn_ledger_before as select count(*) n from stock_ledger;

do $t$
declare
  sat constant timestamptz := '2026-12-05 14:40+11';     -- Sat 5 Dec 2:40pm Melbourne (03:40Z)
  r jsonb; l jsonb; h jsonb; op uuid; a bigint; b bigint; c bigint; d bigint; e bigint; f bigint; g bigint; k bigint; milk bigint;
  add_ok constant text := '200';
begin
  select id into milk from stock_items where name = 'Milk Test 2L';

  -- validation ------------------------------------------------------------------------------------------------------
  r := shift_note_add(gen_random_uuid(), 'heads_up', null, 'x', null, null, null, null, null, 'Nobody', false, sat);
  perform pg_temp.ck('unknown name refused', r->>'http' = '400' and r->'body'->>'error' = 'Pick your name first.', r::text);
  r := shift_note_add(gen_random_uuid(), 'heads_up', null, 'x', null, null, null, null, null, 'Josh', false, sat);
  perform pg_temp.ck('Josh refused without the owner key', r->>'http' = '400', r::text);
  r := shift_note_add(gen_random_uuid(), 'other', null, 'x', null, null, null, null, null, 'Local A', false, sat);
  perform pg_temp.ck('unknown kind refused', r->>'http' = '400' and r->'body'->>'error' like 'Pick Use soon%', r::text);
  r := shift_note_add(gen_random_uuid(), 'heads_up', null, '   ', null, null, null, null, null, 'Local A', false, sat);
  perform pg_temp.ck('blank text refused', r->>'http' = '400' and r->'body'->>'error' = 'Type the note first.', r::text);
  r := shift_note_add(gen_random_uuid(), 'heads_up', null, repeat('a', 281), null, null, null, null, null, 'Local A', false, sat);
  perform pg_temp.ck('281 characters refused', r->>'http' = '400' and r->'body'->>'error' like '%280%', r::text);
  r := shift_note_add(gen_random_uuid(), 'heads_up', 'Kitchen', 'x', null, null, null, null, null, 'Local A', false, sat);
  perform pg_temp.ck('unknown department refused', r->>'http' = '400', r::text);
  r := shift_note_add(gen_random_uuid(), 'use_soon', null, 'Milk', null, null, null, null, null, 'Local A', false, sat);
  perform pg_temp.ck('use soon without use-by refused', r->>'http' = '400' and r->'body'->>'error' = 'Pick the use-by date.', r::text);
  r := shift_note_add(gen_random_uuid(), 'use_soon', null, 'Milk', date '2026-12-04', null, null, null, null, 'Local A', false, sat);
  perform pg_temp.ck('use-by yesterday (Melbourne) refused', r->>'http' = '400' and r->'body'->>'error' like 'The use-by date has passed%', r::text);
  r := shift_note_add(gen_random_uuid(), 'use_soon', null, 'Milk', date '2026-12-05' + 61, null, null, null, null, 'Local A', false, sat);
  perform pg_temp.ck('use-by 61 days out refused', r->>'http' = '400' and r->'body'->>'error' like '%60 days%', r::text);
  r := shift_note_add(gen_random_uuid(), 'heads_up', null, 'x', date '2026-12-06', null, null, null, null, 'Local A', false, sat);
  perform pg_temp.ck('use-by on a heads-up refused', r->>'http' = '400' and r->'body'->>'error' like 'Use-by date, item and quantity%', r::text);
  r := shift_note_add(gen_random_uuid(), 'unfinished', null, 'x', null, null, null, 2, null, 'Local A', false, sat);
  perform pg_temp.ck('quantity on an unfinished job refused', r->>'http' = '400', r::text);
  r := shift_note_add(gen_random_uuid(), 'use_soon', null, 'Milk', date '2026-12-06', null, null, 0, null, 'Local A', false, sat);
  perform pg_temp.ck('quantity 0 refused', r->>'http' = '400' and r->'body'->>'error' like 'Quantity%', r::text);
  r := shift_note_add(gen_random_uuid(), 'use_soon', null, 'Milk', date '2026-12-06', 999999, null, null, null, 'Local A', false, sat);
  perform pg_temp.ck('unknown stock item refused', r->>'http' = '400' and r->'body'->>'error' like 'That item was not found%', r::text);
  r := shift_note_add(gen_random_uuid(), 'use_soon', null, 'Milk', date '2026-12-06', milk, 'Milk', null, null, 'Local A', false, sat);
  perform pg_temp.ck('item and typed item together refused', r->>'http' = '400' and r->'body'->>'error' = 'Pick one item.', r::text);
  r := shift_note_add(gen_random_uuid(), 'heads_up', null, 'x', null, null, null, null, 'notes/00000000-0000-4000-8000-000000000000.jpg', 'Local A', false, sat);
  perform pg_temp.ck('photo of another op refused', r->>'http' = '400' and r->'body'->>'error' like 'The photo does not belong%', r::text);
  r := shift_note_add(null, 'heads_up', null, 'x', null, null, null, null, null, 'Local A', false, sat);
  perform pg_temp.ck('missing op_id refused', r->>'http' = '400', r::text);
  perform pg_temp.ck('refusals stored nothing', (select count(*) from shift_notes) = 0);

  -- adds ----------------------------------------------------------------------------------------------------------
  op := '00000000-0000-4000-8000-0000000000a1';
  r := shift_note_add(op, 'use_soon', 'Cafe', '  Open milk in the walk-in  ', date '2026-12-06', milk, null, 2, 'notes/' || op || '.jpg', 'Local A', false, sat);
  a := (r->'body'->'note'->>'id')::bigint;
  perform pg_temp.ck('use soon added with item, qty, photo', r->>'http' = add_ok and r->'body'->'note'->>'item' = 'Milk Test 2L'
    and r->'body'->'note'->>'body' = 'Open milk in the walk-in' and (r->'body'->'note'->>'qty')::numeric = 2
    and r->'body'->'note'->>'photo_path' = 'notes/' || op || '.jpg' and r->'body'->'note'->>'state' = 'open', r::text);
  r := shift_note_add(op, 'use_soon', 'Cafe', 'Open milk in the walk-in', date '2026-12-06', milk, null, 2, 'notes/' || op || '.jpg', 'Local A', false, sat + interval '1 minute');
  perform pg_temp.ck('retry with the same op_id replays the same note', r->>'http' = add_ok and (r->'body'->>'replayed')::boolean
    and (r->'body'->'note'->>'id')::bigint = a and (select count(*) from shift_notes) = 1, r::text);
  r := shift_note_add(op, 'use_soon', 'Cafe', 'Different words', date '2026-12-06', milk, null, 2, 'notes/' || op || '.jpg', 'Local A', false, sat);
  perform pg_temp.ck('same op_id with other details refused', r->>'http' = '409' and r->'body'->>'code' = 'op_conflict', r::text);

  r := shift_note_add(gen_random_uuid(), 'use_soon', null, 'Sourdough end', date '2026-12-05', null, 'Sourdough', null, null, 'Local B', false, sat);
  b := (r->'body'->'note'->>'id')::bigint;
  perform pg_temp.ck('use soon with typed item, use-by today, is urgent', r->>'http' = add_ok and r->'body'->'note'->>'item' = 'Sourdough'
    and (r->'body'->'note'->>'urgent')::boolean, r::text);
  r := shift_note_add(gen_random_uuid(), 'use_soon', 'Grocer', 'Berries', date '2026-12-05' + 60, null, null, null, null, 'Local B', false, sat);
  c := (r->'body'->'note'->>'id')::bigint;
  perform pg_temp.ck('use-by exactly 60 days out allowed, not urgent', r->>'http' = add_ok and not (r->'body'->'note'->>'urgent')::boolean, r::text);
  r := shift_note_add(gen_random_uuid(), 'unfinished', 'Garden', 'Half the pots repriced', null, null, null, null, null, 'Local A', false, sat - interval '2 hours');
  d := (r->'body'->'note'->>'id')::bigint;
  r := shift_note_add(gen_random_uuid(), 'unfinished', null, 'Bins not out', null, null, null, null, null, 'Local A', false, sat);
  e := (r->'body'->'note'->>'id')::bigint;
  r := shift_note_add(gen_random_uuid(), 'heads_up', 'Gift Store', 'Courier coming Monday', null, null, null, null, null, 'Local B', false, sat - interval '1 hour');
  f := (r->'body'->'note'->>'id')::bigint;
  r := shift_note_add(gen_random_uuid(), 'heads_up', null, 'Till 2 sticky', null, null, null, null, null, 'Josh', true, sat);
  g := (r->'body'->'note'->>'id')::bigint;
  perform pg_temp.ck('Josh can add with the owner key', r->>'http' = add_ok and r->'body'->'note'->>'created_by' = 'Josh', r::text);
  r := shift_note_add(gen_random_uuid(), 'heads_up', null, 'Old heads-up', null, null, null, null, null, 'Local B', false, sat - interval '1 day');
  k := (r->'body'->'note'->>'id')::bigint;

  -- pin -----------------------------------------------------------------------------------------------------------
  r := shift_note_pin(a, true, 'Local A', false, sat);
  perform pg_temp.ck('only heads-ups can be pinned', r->>'http' = '400', r::text);
  r := shift_note_pin(k, true, 'Nobody', false, sat);
  perform pg_temp.ck('pin needs a name', r->>'http' = '400', r::text);
  r := shift_note_pin(k, true, 'Local A', false, sat);
  perform pg_temp.ck('pin a heads-up', r->>'http' = add_ok and (r->'body'->'note'->>'pinned')::boolean and r->'body'->'note'->>'hide_from' is null, r::text);
  r := shift_note_pin(k, true, 'Local B', false, sat);
  perform pg_temp.ck('pin again is unchanged', r->>'http' = add_ok and (r->'body'->>'unchanged')::boolean, r::text);
  r := shift_note_pin(99999, true, 'Local A', false, sat);
  perform pg_temp.ck('pin unknown note 404', r->>'http' = '404', r::text);

  -- order on Today --------------------------------------------------------------------------------------------------
  l := shift_notes_list(sat);
  perform pg_temp.ck('Today order: use soon by use-by, unfinished oldest first, heads-ups pinned then newest',
    pg_temp.ids(l->'open') = array[b, a, c, d, e, k, g, f], (pg_temp.ids(l->'open'))::text);
  perform pg_temp.ck('list says today in Melbourne', l->>'today' = '2026-12-05', l->>'today');
  perform pg_temp.ck('only use-by today is red', (select bool_and(((x->>'urgent')::boolean) = ((x->>'id')::bigint = b)) from jsonb_array_elements(l->'open') x));

  -- done ------------------------------------------------------------------------------------------------------------
  r := shift_note_done(e, 'Nobody', false, sat);
  perform pg_temp.ck('done needs a name', r->>'http' = '400', r::text);
  r := shift_note_done(e, 'Local B', false, '2026-12-05 23:59+11');
  perform pg_temp.ck('tick done', r->>'http' = add_ok and r->'body'->'note'->>'done_by' = 'Local B' and r->'body'->'note'->>'state' = 'done_today', r::text);
  r := shift_note_done(e, 'Local A', false, '2026-12-05 23:59:30+11');
  perform pg_temp.ck('second done answers already_done with the first name', r->>'http' = add_ok and (r->'body'->>'already_done')::boolean
    and r->'body'->'note'->>'done_by' = 'Local B', r::text);
  r := shift_note_done(99999, 'Local A', false, sat);
  perform pg_temp.ck('done unknown note 404', r->>'http' = '404', r::text);
  r := shift_note_pin(e, true, 'Local A', false, sat);
  perform pg_temp.ck('pin refused on a non-heads-up even when done', r->>'http' = '400', r::text);
  l := shift_notes_list('2026-12-05 23:59:59+11');
  perform pg_temp.ck('done note folds into Done today', not (e = any(pg_temp.ids(l->'open'))) and pg_temp.ids(l->'done_today') = array[e]);
  l := shift_notes_list('2026-12-06 00:00+11');   -- 13:00Z on 5 Dec UTC: Melbourne is already Sunday
  perform pg_temp.ck('Melbourne midnight: done note gone from Today (UTC date still 5 Dec)', jsonb_array_length(l->'done_today') = 0
    and not (e = any(pg_temp.ids(l->'open'))), l::text);

  -- clearing rules at Melbourne date boundaries ----------------------------------------------------------------------
  l := shift_notes_list('2026-12-05 23:59+11');
  perform pg_temp.ck('use soon with use-by today shows until 23:59 Melbourne', b = any(pg_temp.ids(l->'open')));
  l := shift_notes_list('2026-12-06 00:00+11');
  perform pg_temp.ck('use soon hidden from the day after its use-by (Melbourne midnight)', not (b = any(pg_temp.ids(l->'open')))
    and a = any(pg_temp.ids(l->'open')));
  perform pg_temp.ck('use-by 6 Dec is red on 6 Dec', (select (x->>'urgent')::boolean from jsonb_array_elements(l->'open') x where (x->>'id')::bigint = a));
  l := shift_notes_list('2026-12-07 00:00+11');
  perform pg_temp.ck('use soon with use-by 6 Dec hidden on 7 Dec', not (a = any(pg_temp.ids(l->'open'))));
  -- heads-up f added Sat 5 Dec: shows Sat, Sun, Mon; hidden from Tue 8 Dec (Melbourne)
  l := shift_notes_list('2026-12-07 23:59+11');
  perform pg_temp.ck('heads-up still shows 2 days later (Mon 23:59)', f = any(pg_temp.ids(l->'open')) and g = any(pg_temp.ids(l->'open')));
  l := shift_notes_list('2026-12-08 00:00+11');
  perform pg_temp.ck('heads-up hidden from the 3rd day (Tue 00:00 Melbourne)', not (f = any(pg_temp.ids(l->'open'))) and not (g = any(pg_temp.ids(l->'open'))));
  perform pg_temp.ck('pinned heads-up added Fri still shows on Tue', k = any(pg_temp.ids(l->'open')));
  perform pg_temp.ck('unfinished job shows until done', d = any(pg_temp.ids(shift_notes_list('2027-01-20 10:00+11')->'open')));
  l := shift_notes_list('2026-12-20 10:00+11');
  perform pg_temp.ck('pinned heads-up still shows 15 days on', k = any(pg_temp.ids(l->'open')));
end $t$;

-- a heads-up added just after Melbourne midnight Sunday (still Saturday in UTC) counts from Sunday
do $t2$
declare r jsonb; x bigint;
begin
  r := shift_note_add(gen_random_uuid(), 'heads_up', null, 'Early Sunday', null, null, null, null, null, 'Local A', false, '2026-12-06 00:30+11');
  x := (r->'body'->'note'->>'id')::bigint;
  perform pg_temp.ck('heads-up added 00:30 Sun (Sat in UTC) shows on Tue', x = any(pg_temp.ids(shift_notes_list('2026-12-08 23:59+11')->'open')));
  perform pg_temp.ck('... and is hidden on Wed', not (x = any(pg_temp.ids(shift_notes_list('2026-12-09 00:00+11')->'open'))));
  -- use-by limit counts from the Melbourne date, not UTC: at 00:30 Sun 6 Dec Melbourne a use-by of 5 Dec is past
  r := shift_note_add(gen_random_uuid(), 'use_soon', null, 'x', date '2026-12-05', null, null, null, null, 'Local A', false, '2026-12-06 00:30+11');
  perform pg_temp.ck('use-by check uses the Melbourne date', r->>'http' = '400', r::text);
  r := shift_note_add(gen_random_uuid(), 'use_soon', null, 'x', date '2026-12-06' + 60, null, null, null, null, 'Local A', false, '2026-12-06 00:30+11');
  perform pg_temp.ck('60 days counted from the Melbourne date', r->>'http' = '200', r::text);
end $t2$;

-- unpin: an old heads-up expires at once
do $t3$
declare k bigint; r jsonb;
begin
  select id into k from shift_notes where body = 'Old heads-up';
  r := shift_note_pin(k, false, 'Local A', false, '2026-12-20 10:00+11');
  perform pg_temp.ck('unpin', r->>'http' = '200' and not (r->'body'->'note'->>'pinned')::boolean and r->'body'->'note'->>'state' = 'expired', r::text);
  perform pg_temp.ck('unpinned old heads-up leaves Today', not (k = any(pg_temp.ids(shift_notes_list('2026-12-20 10:00+11')->'open'))));
  r := shift_note_done(k, 'Local A', false, '2026-12-20 10:01+11');
  perform pg_temp.ck('an expired note can still be ticked done', r->>'http' = '200', r::text);
  r := shift_note_pin(k, true, 'Local A', false, '2026-12-20 10:02+11');
  perform pg_temp.ck('a done note cannot be pinned', r->>'http' = '409' and r->'body'->>'code' = 'already_done', r::text);
end $t3$;

-- history (owner) -------------------------------------------------------------------------------------------------
do $t4$
declare h jsonb; ids bigint[]; v_a bigint; v_b bigint; v_d bigint; v_e bigint; v_f bigint; v_k bigint;
begin
  select id into v_a from shift_notes where body = 'Open milk in the walk-in';
  select id into v_b from shift_notes where body = 'Sourdough end';
  select id into v_d from shift_notes where body = 'Half the pots repriced';
  select id into v_e from shift_notes where body = 'Bins not out';
  select id into v_f from shift_notes where body = 'Courier coming Monday';
  select id into v_k from shift_notes where body = 'Old heads-up';
  h := shift_notes_history('2026-12-20 10:30+11');
  ids := pg_temp.ids(h->'notes');
  perform pg_temp.ck('history: done and expired notes', v_e = any(ids) and v_a = any(ids) and v_b = any(ids) and v_f = any(ids) and v_k = any(ids), ids::text);
  perform pg_temp.ck('history: open notes left out', not (v_d = any(ids)));
  perform pg_temp.ck('history: today''s done note first', ids[1] = v_k, ids::text);
  perform pg_temp.ck('history states', (select bool_and(x->>'state' in ('done', 'done_today', 'expired')) from jsonb_array_elements(h->'notes') x));
  perform pg_temp.ck('history window is 30 days', h->>'from' = '2026-11-20', h::text);
  -- "Sourdough end" last showed Sat 5 Dec: listed up to 4 Jan (30 days on), gone on 5 Jan
  ids := pg_temp.ids(shift_notes_history('2027-01-04 10:00+11')->'notes');
  perform pg_temp.ck('history: 30th day still listed', v_b = any(ids), ids::text);
  ids := pg_temp.ids(shift_notes_history('2027-01-05 10:00+11')->'notes');
  perform pg_temp.ck('history: 31st day dropped', not (v_b = any(ids)), ids::text);
  perform pg_temp.ck('history: unfinished never expires', not (v_d = any(pg_temp.ids(shift_notes_history('2027-06-01 10:00+11')->'notes'))));
end $t4$;

-- nothing else touched; table rules hold even for direct writes ----------------------------------------------------
do $t5$
declare ok boolean;
begin
  perform pg_temp.ck('stock ledger unchanged', (select count(*) from stock_ledger) = (select n from sn_ledger_before));
  begin
    insert into shift_notes (kind, body, created_by, op_id, op_body) values ('use_soon', 'x', 'Local A', gen_random_uuid(), '{}');
    ok := false;
  exception when check_violation then ok := true; end;
  perform pg_temp.ck('table check: use soon needs a use-by', ok);
  begin
    insert into shift_notes (kind, body, created_by, op_id, op_body, pinned) values ('unfinished', 'x', 'Local A', gen_random_uuid(), '{}', true);
    ok := false;
  exception when check_violation then ok := true; end;
  perform pg_temp.ck('table check: only heads-ups pinned', ok);
  begin
    insert into shift_notes (kind, body, created_by, op_id, op_body) values ('heads_up', repeat('b', 281), 'Local A', gen_random_uuid(), '{}');
    ok := false;
  exception when check_violation then ok := true; end;
  perform pg_temp.ck('table check: 280 characters', ok);
end $t5$;

do $fin$
declare v text;
begin
  select jsonb_build_object('passed', count(*) filter (where pass), 'failed', count(*) filter (where not pass),
           'failures', coalesce(jsonb_agg(name || coalesce(': ' || detail, '')) filter (where not pass), '[]'::jsonb))::text into v from sn_results;
  raise exception 'SN-RESULTS %', v;
end $fin$;
