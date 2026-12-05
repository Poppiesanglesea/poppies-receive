-- Tests for migrations/20261208_shift_notes_use_soon_item.sql. Run as: 20261207 migration + use_soon_item_seed.sql +
-- 20261208 migration + this file, in ONE transaction; always raises USI-RESULTS at the end, so everything rolls back.
-- Synthetic rows only. Staff names 'Local A', 'Local B' come from the local base.
create temp table usi_results (n serial, name text, pass boolean, detail text);
create or replace function pg_temp.ck(p_name text, p_pass boolean, p_detail text default null) returns void language sql as
  $$ insert into usi_results (name, pass, detail) values (p_name, coalesce(p_pass, false), p_detail) $$;

do $t$
declare
  sat constant timestamptz := '2026-12-05 15:00+11';
  r jsonb; ok boolean; n0 bigint; milk bigint; jam bigint; tea bigint; cream bigint; legacy bigint; op uuid;
  nbsp constant text := chr(160); zw constant text := chr(8203); bom constant text := chr(65279); ideo constant text := chr(12288);
begin
  select id into milk from stock_items where name = 'USI Milk 2L';
  select id into jam from stock_items where name = 'USI Archived Jam';
  select id into tea from stock_items where name = 'USI Inactive Tea';
  select id into cream from stock_items where name = 'USI Soon Archived Cream';
  select id into legacy from shift_notes where op_id = '00000000-0000-4000-8000-00000000011a';

  -- blank test ------------------------------------------------------------------------------------------------------
  perform pg_temp.ck('blank: null, empty, spaces, tab/newline', shift_note_blank(null) and shift_note_blank('') and shift_note_blank('   ') and shift_note_blank(E'\t\n\r '));
  perform pg_temp.ck('blank: no-break, zero-width, BOM, ideographic space', shift_note_blank(nbsp) and shift_note_blank(zw || ' ' || nbsp)
    and shift_note_blank(bom) and shift_note_blank(ideo || zw));
  perform pg_temp.ck('blank: real words are not blank', not shift_note_blank('a') and not shift_note_blank(nbsp || 'Jam' || zw) and not shift_note_blank('½'));

  n0 := (select count(*) from shift_notes);
  -- Use soon needs an item ------------------------------------------------------------------------------------------
  r := shift_note_add(gen_random_uuid(), 'use_soon', null, 'Open milk', date '2026-12-06', null, null, null, null, 'Local A', false, sat);
  perform pg_temp.ck('use soon with no item refused (item_required)', r->>'http' = '400' and r->'body'->>'code' = 'item_required'
    and r->'body'->>'error' like 'Pick the item%Not listed?%', r::text);
  r := shift_note_add(gen_random_uuid(), 'use_soon', null, 'Open milk', date '2026-12-06', null, '    ', 2, null, 'Local A', false, sat);
  perform pg_temp.ck('use soon with spaces as the item refused', r->'body'->>'code' = 'item_required', r::text);
  r := shift_note_add(gen_random_uuid(), 'use_soon', null, 'Open milk', date '2026-12-06', null, nbsp || zw || E'\t', null, null, 'Local A', false, sat);
  perform pg_temp.ck('use soon with invisible characters as the item refused', r->'body'->>'code' = 'item_required', r::text);
  r := shift_note_add(gen_random_uuid(), 'use_soon', null, 'Open milk', date '2026-12-06', null, '', null, null, 'Local A', false, sat);
  perform pg_temp.ck('use soon with empty typed item refused', r->'body'->>'code' = 'item_required', r::text);
  r := shift_note_add(gen_random_uuid(), 'use_soon', null, 'Jam', date '2026-12-06', jam, null, null, null, 'Local A', false, sat);
  perform pg_temp.ck('archived stock item refused (item_stale)', r->>'http' = '400' and r->'body'->>'code' = 'item_stale', r::text);
  r := shift_note_add(gen_random_uuid(), 'use_soon', null, 'Tea', date '2026-12-06', tea, null, null, null, 'Local A', false, sat);
  perform pg_temp.ck('inactive stock item refused (item_stale)', r->'body'->>'code' = 'item_stale', r::text);
  r := shift_note_add(gen_random_uuid(), 'use_soon', null, 'Gone', date '2026-12-06', 999999999, null, null, null, 'Local A', false, sat);
  perform pg_temp.ck('missing stock item refused (item_stale)', r->'body'->>'code' = 'item_stale', r::text);
  r := shift_note_add(gen_random_uuid(), 'use_soon', null, 'Milk', date '2026-12-06', milk, 'Milk', null, null, 'Local A', false, sat);
  perform pg_temp.ck('item and typed words together still refused', r->'body'->>'error' = 'Pick one item.', r::text);
  r := shift_note_add(gen_random_uuid(), 'use_soon', null, 'Milk', null, milk, null, null, null, 'Local A', false, sat);
  perform pg_temp.ck('use-by still checked first', r->'body'->>'error' = 'Pick the use-by date.', r::text);
  r := shift_note_add(gen_random_uuid(), 'heads_up', null, nbsp || zw || ' ', null, null, null, null, null, 'Local A', false, sat);
  perform pg_temp.ck('note text of invisible characters refused', r->>'http' = '400' and r->'body'->>'error' = 'Type the note first.', r::text);
  perform pg_temp.ck('refusals stored nothing', (select count(*) from shift_notes) = n0);

  r := shift_note_add('00000000-0000-4000-8000-0000000002a1', 'use_soon', 'Cafe', 'Open milk in the walk-in', date '2026-12-06', milk, null, 2, null, 'Local A', false, sat);
  perform pg_temp.ck('use soon with a picked active item saved', r->>'http' = '200' and r->'body'->'note'->>'item' = 'USI Milk 2L', r::text);
  r := shift_note_add('00000000-0000-4000-8000-0000000002a2', 'use_soon', null, 'Sourdough end', date '2026-12-05', null, '  Sourdough  ', null, null, 'Local B', false, sat);
  perform pg_temp.ck('use soon with Not listed words saved (trimmed)', r->>'http' = '200' and r->'body'->'note'->>'item' = 'Sourdough'
    and (select item_text from shift_notes where op_id = '00000000-0000-4000-8000-0000000002a2') = 'Sourdough', r::text);
  r := shift_note_add('00000000-0000-4000-8000-0000000002a3', 'use_soon', null, 'Cream', date '2026-12-07', cream, null, null, null, 'Local B', false, sat);
  perform pg_temp.ck('item that is archived later: saved while active', r->>'http' = '200', r::text);
  update stock_items set archived = true where id = cream;

  -- other kinds unchanged -------------------------------------------------------------------------------------------
  r := shift_note_add(gen_random_uuid(), 'heads_up', null, 'Courier Monday', null, null, null, null, null, 'Local A', false, sat);
  perform pg_temp.ck('heads-up with no item still saved', r->>'http' = '200', r::text);
  r := shift_note_add(gen_random_uuid(), 'unfinished', 'Garden', 'Back row of pots', null, null, null, null, null, 'Local B', false, sat);
  perform pg_temp.ck('unfinished job with no item still saved', r->>'http' = '200', r::text);
  r := shift_note_add(gen_random_uuid(), 'heads_up', null, 'x', null, null, 'Milk', null, null, 'Local A', false, sat);
  perform pg_temp.ck('heads-up with an item still refused', r->'body'->>'error' like 'Use-by date, item and quantity%', r::text);
  r := shift_note_add(gen_random_uuid(), 'heads_up', null, 'x', null, null, nbsp, null, null, 'Local A', false, sat);
  perform pg_temp.ck('heads-up with blank typed item is treated as no item', r->>'http' = '200', r::text);

  -- retries -----------------------------------------------------------------------------------------------------------
  r := shift_note_add('00000000-0000-4000-8000-00000000011a', 'use_soon', null, 'Legacy: open ricotta', date '2026-12-06',
    null, null, null, 'notes/00000000-0000-4000-8000-00000000011a.jpg', 'Local A', false, sat);
  perform pg_temp.ck('retry of a legacy no-item note replays it', r->>'http' = '200' and (r->'body'->>'replayed')::boolean
    and (r->'body'->'note'->>'id')::bigint = legacy, r::text);
  r := shift_note_add('00000000-0000-4000-8000-00000000011a', 'use_soon', null, 'Legacy: open ricotta', date '2026-12-06',
    null, 'Ricotta', null, 'notes/00000000-0000-4000-8000-00000000011a.jpg', 'Local A', false, sat);
  perform pg_temp.ck('legacy op_id with other details: op_conflict', r->>'http' = '409' and r->'body'->>'code' = 'op_conflict', r::text);
  r := shift_note_add('00000000-0000-4000-8000-0000000002a3', 'use_soon', null, 'Cream', date '2026-12-07', cream, null, null, null, 'Local B', false, sat + interval '2 minutes');
  perform pg_temp.ck('retry after the item was archived replays', r->>'http' = '200' and (r->'body'->>'replayed')::boolean, r::text);
  r := shift_note_add('00000000-0000-4000-8000-0000000002a2', 'use_soon', null, 'Sourdough end', date '2026-12-05', null, 'Sourdough', null, null, 'Local B', false, sat);
  perform pg_temp.ck('retry of a Not listed note replays', (r->'body'->>'replayed')::boolean, r::text);
  r := shift_note_add('00000000-0000-4000-8000-0000000002a2', 'use_soon', null, 'Sourdough end', date '2026-12-05', null, 'Rye', null, null, 'Local B', false, sat);
  perform pg_temp.ck('same op_id with another item: op_conflict', r->'body'->>'code' = 'op_conflict', r::text);
  perform pg_temp.ck('retries added nothing', (select count(*) from shift_notes where op_id in ('00000000-0000-4000-8000-00000000011a',
    '00000000-0000-4000-8000-0000000002a2', '00000000-0000-4000-8000-0000000002a3')) = 3);

  -- legacy reads and actions ------------------------------------------------------------------------------------------
  r := shift_notes_list(sat);
  perform pg_temp.ck('legacy no-item note still listed', exists (select 1 from jsonb_array_elements(r->'open') e where (e->>'id')::bigint = legacy and e->>'item' is null), r::text);
  perform pg_temp.ck('archived item keeps its name on Today', exists (select 1 from jsonb_array_elements(r->'open') e where e->>'item' = 'USI Soon Archived Cream'));
  r := shift_note_done(legacy, 'Local B', false, sat);
  perform pg_temp.ck('legacy no-item note can be ticked Done', r->>'http' = '200' and r->'body'->'note'->>'done_by' = 'Local B', r::text);
  r := shift_note_done(legacy, 'Local A', false, sat);
  perform pg_temp.ck('second Done still already_done', (r->'body'->>'already_done')::boolean, r::text);
  r := shift_notes_history('2026-12-08 10:00+11');
  perform pg_temp.ck('legacy note in history', exists (select 1 from jsonb_array_elements(r->'notes') e where (e->>'id')::bigint = legacy));
  r := shift_note_pin((select id from shift_notes where op_id = '00000000-0000-4000-8000-00000000011b'), true, 'Local A', false, sat);
  perform pg_temp.ck('legacy heads-up can be pinned', r->>'http' = '200' and (r->'body'->'note'->>'pinned')::boolean, r::text);
end $t$;

-- database guard on direct writes ------------------------------------------------------------------------------------
do $t2$
declare ok boolean; legacy bigint;
begin
  select id into legacy from shift_notes where op_id = '00000000-0000-4000-8000-00000000011a';
  begin
    insert into shift_notes (kind, body, use_by, created_by, op_id, op_body) values ('use_soon', 'x', current_date, 'Local A', gen_random_uuid(), '{}');
    ok := false;
  exception when check_violation then ok := true; end;
  perform pg_temp.ck('trigger: direct insert of a no-item use soon refused', ok);
  begin
    insert into shift_notes (kind, body, use_by, item_text, created_by, op_id, op_body) values ('use_soon', 'x', current_date, chr(160), 'Local A', gen_random_uuid(), '{}');
    ok := false;
  exception when check_violation then ok := true; end;
  perform pg_temp.ck('trigger: direct insert with a blank typed item refused', ok);
  begin
    insert into shift_notes (kind, body, use_by, item_text, created_by, op_id, op_body) values ('use_soon', 'x', current_date, 'Basil', 'Local A', gen_random_uuid(), '{}');
    ok := true;
  exception when others then ok := false; end;
  perform pg_temp.ck('trigger: direct insert with typed item allowed', ok);
  begin
    update shift_notes set item_text = null, stock_item_id = null where op_id = '00000000-0000-4000-8000-0000000002a1';
    ok := false;
  exception when check_violation then ok := true; end;
  perform pg_temp.ck('trigger: clearing the item of a use soon refused', ok);
  begin
    update shift_notes set done_at = null, done_by = null where id = legacy;
    update shift_notes set done_by = 'Local A', done_at = now() where id = legacy;
    ok := true;
  exception when others then ok := false; end;
  perform pg_temp.ck('trigger: legacy no-item row can still be updated (Done)', ok);
  perform pg_temp.ck('trigger: heads-up insert unaffected', (select count(*) from shift_notes where kind = 'heads_up') >= 2);
end $t2$;

do $fin$
declare v text;
begin
  select jsonb_build_object('passed', count(*) filter (where pass), 'failed', count(*) filter (where not pass),
           'failures', coalesce(jsonb_agg(name || coalesce(': ' || detail, '')) filter (where not pass), '[]'::jsonb))::text into v from usi_results;
  raise exception 'USI-RESULTS %', v;
end $fin$;
