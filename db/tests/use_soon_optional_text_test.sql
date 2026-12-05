-- Tests for migrations/20261209_shift_notes_use_soon_optional_text.sql. Run as: 20261207 + 20261208 + 20261209 + this
-- file in ONE transaction; always raises UOT-RESULTS at the end, so everything rolls back. Synthetic rows only.
create temp table uot_results (n serial, name text, pass boolean, detail text);
create or replace function pg_temp.ck(p_name text, p_pass boolean, p_detail text default null) returns void language sql as
  $$ insert into uot_results (name, pass, detail) values (p_name, coalesce(p_pass, false), p_detail) $$;
insert into stock_items (name, department) values ('UOT Ricotta 1kg', 'Cafe');

do $t$
declare
  sat constant timestamptz := '2026-12-05 15:00+11';
  r jsonb; n0 bigint; ric bigint; a bigint; ok boolean;
  nbsp constant text := chr(160); zw constant text := chr(8203);
begin
  select id into ric from stock_items where name = 'UOT Ricotta 1kg';
  n0 := (select count(*) from shift_notes);
  -- Use soon: text optional ----------------------------------------------------------------------------------------
  r := shift_note_add('00000000-0000-4000-8000-0000000004a1', 'use_soon', 'Cafe', '', date '2026-12-06', ric, null, 1, null, 'Local A', false, sat);
  a := (r->'body'->'note'->>'id')::bigint;
  perform pg_temp.ck('use soon with item + use-by and empty text saved', r->>'http' = '200' and r->'body'->'note'->>'body' = ''
    and r->'body'->'note'->>'item' = 'UOT Ricotta 1kg', r::text);
  r := shift_note_add(gen_random_uuid(), 'use_soon', null, null, date '2026-12-06', null, 'Sourdough', null, null, 'Local A', false, sat);
  perform pg_temp.ck('use soon with Not listed item and null text saved', r->>'http' = '200' and r->'body'->'note'->>'body' = '', r::text);
  r := shift_note_add(gen_random_uuid(), 'use_soon', null, '   ' || nbsp || zw, date '2026-12-06', ric, null, null, null, 'Local A', false, sat);
  perform pg_temp.ck('use soon with blank/invisible text stored as empty', r->>'http' = '200' and r->'body'->'note'->>'body' = '', r::text);
  r := shift_note_add(gen_random_uuid(), 'use_soon', null, '  Top shelf  ', date '2026-12-06', ric, null, null, null, 'Local A', false, sat);
  perform pg_temp.ck('use soon with text still trimmed and kept', r->'body'->'note'->>'body' = 'Top shelf', r::text);
  r := shift_note_add(gen_random_uuid(), 'use_soon', null, '', date '2026-12-06', null, null, null, null, 'Local A', false, sat);
  perform pg_temp.ck('use soon with empty text and no item: item_required', r->'body'->>'code' = 'item_required', r::text);
  r := shift_note_add(gen_random_uuid(), 'use_soon', null, '', null, ric, null, null, null, 'Local A', false, sat);
  perform pg_temp.ck('use soon with empty text and no use-by: refused', r->'body'->>'error' = 'Pick the use-by date.', r::text);
  r := shift_note_add(gen_random_uuid(), 'use_soon', null, repeat('a', 281), date '2026-12-06', ric, null, null, null, 'Local A', false, sat);
  perform pg_temp.ck('use soon text over 280 still refused', r->>'http' = '400' and r->'body'->>'error' like '%280%', r::text);
  -- other kinds: text still required --------------------------------------------------------------------------------
  r := shift_note_add(gen_random_uuid(), 'heads_up', null, '', null, null, null, null, null, 'Local A', false, sat);
  perform pg_temp.ck('heads-up with empty text refused', r->>'http' = '400' and r->'body'->>'error' = 'Type the note first.', r::text);
  r := shift_note_add(gen_random_uuid(), 'unfinished', null, nbsp || zw, null, null, null, null, null, 'Local A', false, sat);
  perform pg_temp.ck('unfinished with invisible text refused', r->'body'->>'error' = 'Type the note first.', r::text);
  r := shift_note_add(gen_random_uuid(), 'heads_up', null, null, null, null, null, null, null, 'Local A', false, sat);
  perform pg_temp.ck('heads-up with null text refused', r->'body'->>'error' = 'Type the note first.', r::text);
  r := shift_note_add(gen_random_uuid(), 'heads_up', null, 'Courier Monday', null, null, null, null, null, 'Local A', false, sat);
  perform pg_temp.ck('heads-up with text saved', r->>'http' = '200', r::text);
  perform pg_temp.ck('saved exactly 5', (select count(*) from shift_notes) = n0 + 5);
  -- retries -----------------------------------------------------------------------------------------------------------
  r := shift_note_add('00000000-0000-4000-8000-0000000004a1', 'use_soon', 'Cafe', '', date '2026-12-06', ric, null, 1, null, 'Local A', false, sat);
  perform pg_temp.ck('retry of an empty-text note replays', (r->'body'->>'replayed')::boolean and (r->'body'->'note'->>'id')::bigint = a, r::text);
  r := shift_note_add('00000000-0000-4000-8000-0000000004a1', 'use_soon', 'Cafe', '  ', date '2026-12-06', ric, null, 1, null, 'Local A', false, sat);
  perform pg_temp.ck('retry with spaces instead of empty also replays', (r->'body'->>'replayed')::boolean, r::text);
  r := shift_note_add('00000000-0000-4000-8000-0000000004a1', 'use_soon', 'Cafe', 'Now with words', date '2026-12-06', ric, null, 1, null, 'Local A', false, sat);
  perform pg_temp.ck('same op_id with text added: op_conflict', r->'body'->>'code' = 'op_conflict', r::text);
  -- reads and actions -------------------------------------------------------------------------------------------------
  r := shift_notes_list(sat);
  perform pg_temp.ck('empty-text note listed with item and use-by', exists (select 1 from jsonb_array_elements(r->'open') e
    where (e->>'id')::bigint = a and e->>'body' = '' and e->>'item' = 'UOT Ricotta 1kg' and e->>'use_by' = '2026-12-06'), r::text);
  r := shift_note_done(a, 'Local B', false, sat);
  perform pg_temp.ck('empty-text note can be ticked Done', r->>'http' = '200' and r->'body'->'note'->>'done_by' = 'Local B', r::text);
  perform pg_temp.ck('empty-text note in history', exists (select 1 from jsonb_array_elements(shift_notes_history('2026-12-08 10:00+11')->'notes') e where (e->>'id')::bigint = a));
  -- table check on direct writes ------------------------------------------------------------------------------------
  begin insert into shift_notes (kind, body, created_by, op_id, op_body) values ('heads_up', '', 'Local A', gen_random_uuid(), '{}'); ok := false;
  exception when check_violation then ok := true; end;
  perform pg_temp.ck('table: heads-up with empty text refused', ok);
  begin insert into shift_notes (kind, body, use_by, item_text, created_by, op_id, op_body) values ('use_soon', '', current_date, 'Basil', 'Local A', gen_random_uuid(), '{}'); ok := true;
  exception when others then ok := false; end;
  perform pg_temp.ck('table: use soon with empty text and an item allowed', ok);
  begin insert into shift_notes (kind, body, use_by, created_by, op_id, op_body) values ('use_soon', '', current_date, 'Local A', gen_random_uuid(), '{}'); ok := false;
  exception when check_violation then ok := true; end;
  perform pg_temp.ck('table: use soon with empty text and no item still refused (trigger)', ok);
  begin insert into shift_notes (kind, body, use_by, item_text, created_by, op_id, op_body) values ('use_soon', ' x', current_date, 'Basil', 'Local A', gen_random_uuid(), '{}'); ok := false;
  exception when check_violation then ok := true; end;
  perform pg_temp.ck('table: untrimmed text still refused', ok);
  begin update shift_notes set body = '' where kind = 'heads_up' and body = 'Courier Monday'; ok := false;
  exception when check_violation then ok := true; end;
  perform pg_temp.ck('table: emptying a heads-up refused', ok);
end $t$;

do $fin$
declare v text;
begin
  select jsonb_build_object('passed', count(*) filter (where pass), 'failed', count(*) filter (where not pass),
           'failures', coalesce(jsonb_agg(name || coalesce(': ' || detail, '')) filter (where not pass), '[]'::jsonb))::text into v from uot_results;
  raise exception 'UOT-RESULTS %', v;
end $fin$;
