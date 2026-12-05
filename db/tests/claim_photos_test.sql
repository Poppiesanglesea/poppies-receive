-- Tests for migrations/20261212_claim_photos.sql. Appended after 20261205 + 20261212 in ONE transaction; always raises
-- CP-RESULTS at the end, so everything rolls back. Synthetic rows only (supplier "Fresh Test").
create temp table cp_results (n serial, name text, pass boolean, detail text);
create or replace function pg_temp.ck(p_name text, p_pass boolean, p_detail text default null) returns void language sql as
  $$ insert into cp_results (name, pass, detail) values (p_name, coalesce(p_pass, false), p_detail) $$;
insert into invoice_lines (source_id, line_no, supplier, invoice_number, invoice_date, kind, department, description, unit, qty, unit_price_ex_gst)
values ('CP1', 1, 'Fresh Test', 'F1', '2026-12-05', 'invoice', 'Grocer', 'Eggs 15doz', 'box', 4, 30),
       ('CP1', 2, 'Fresh Test', 'F1', '2026-12-05', 'invoice', 'Grocer', 'Milk 2L', 'crate', 3, 20),
       ('CP1', 3, 'Fresh Test', 'F1', '2026-12-05', 'invoice', 'Grocer', 'Bread', 'tray', 2, 10);
do $t$
declare r jsonb; r2 jsonb; cid bigint; pilot timestamptz := '2026-12-06 10:00+11';
        op1 uuid := '00000000-0000-4000-8000-0000000000a1'; op2 uuid := '00000000-0000-4000-8000-0000000000a2';
        op3 uuid := '00000000-0000-4000-8000-0000000000a3';
begin
  -- photo path must belong to this report's op_id
  r := claim_report(op1, 'CP1', 1, 'damaged', 4, 2, null, 'Local A', false, pilot, 'claims/' || op2::text || '.jpg');
  perform pg_temp.ck('photo of another op refused', r->>'http' = '400' and r->'body'->>'error' = 'The photo does not belong to this report.', r::text);
  r := claim_report(op1, 'CP1', 1, 'damaged', 4, 2, null, 'Local A', false, pilot, 'notes/' || op1::text || '.jpg');
  perform pg_temp.ck('photo outside claims/ refused', r->>'http' = '400', r::text);
  perform pg_temp.ck('refusals stored nothing', (select count(*) from supplier_claims) = 0 and (select count(*) from supplier_claim_ops) = 0);
  -- damaged with photo
  r := claim_report(op1, 'CP1', 1, 'damaged', 4, 2, 'cracked', 'Local A', false, pilot, 'claims/' || op1::text || '.jpg');
  cid := (r->'body'->'claim'->>'id')::bigint;
  perform pg_temp.ck('damaged with photo saved', r->>'http' = '200' and r->'body'->'claim'->>'photo_path' = 'claims/' || op1::text || '.jpg', r::text);
  perform pg_temp.ck('photo stored on the claim', (select photo_path from supplier_claims where id = cid) = 'claims/' || op1::text || '.jpg');
  perform pg_temp.ck('claim_list carries photo_path', (select bool_or(c->>'photo_path' is not null) from jsonb_array_elements(claim_list(true, pilot)->'claims') c));
  -- replay: same op + same photo replays; same op without the photo is a conflict
  r2 := claim_report(op1, 'CP1', 1, 'damaged', 4, 2, 'cracked', 'Local A', false, pilot, 'claims/' || op1::text || '.jpg');
  perform pg_temp.ck('same op with photo replays', r2->>'http' = '200' and (r2->'body'->>'replayed')::boolean and (r2->'body'->'claim'->>'id')::bigint = cid, r2::text);
  r2 := claim_report(op1, 'CP1', 1, 'damaged', 4, 2, 'cracked', 'Local A', false, pilot);
  perform pg_temp.ck('same op without the photo conflicts', r2->>'http' = '409' and r2->'body'->>'code' = 'op_conflict', r2::text);
  -- short with no photo (old Edge call shape: named args, no p_photo_path)
  r := claim_report(p_op_id => op2, p_source_id => 'CP1', p_line_no => 2, p_kind => 'short', p_qty_received => 2, p_qty_affected => 1,
                    p_note => null, p_by => 'Local A', p_owner => false, p_now => pilot);
  perform pg_temp.ck('report without photo (old call shape) saved', r->>'http' = '200' and r->'body'->'claim'->>'photo_path' is null, r::text);
  perform pg_temp.ck('no-photo op body unchanged from 20261205', (select op_body from supplier_claim_ops where op_id = op2)
    = jsonb_build_object('action', 'report', 'source_id', 'CP1', 'line_no', 2, 'kind', 'short', 'qty_received', 2, 'qty_affected', 1, 'note', null, 'by', 'Local A'));
  -- short with photo is allowed too
  r := claim_report(op3, 'CP1', 3, 'short', 1, 1, null, 'Local A', false, pilot, 'claims/' || op3::text || '.jpg');
  perform pg_temp.ck('short with photo saved', r->>'http' = '200' and r->'body'->'claim'->>'photo_path' is not null, r::text);
  -- already reported: the new photo is not attached to the existing claim
  r := claim_report(gen_random_uuid(), 'CP1', 1, 'damaged', 4, 1, null, 'Local A', false, pilot, null);
  perform pg_temp.ck('second report of same line+kind still 409', r->>'http' = '409' and r->'body'->>'code' = 'already_reported', r::text);
  -- column check
  begin
    update supplier_claims set photo_path = 'claims/x.jpg' where id = cid;
    perform pg_temp.ck('bad photo_path rejected by check', false);
  exception when check_violation then perform pg_temp.ck('bad photo_path rejected by check', true);
  end;
end $t$;
do $r$ declare j jsonb; begin
  select jsonb_build_object('passed', count(*) filter (where pass), 'failed', count(*) filter (where not pass),
    'failures', coalesce(jsonb_agg(name || ': ' || coalesce(detail, '')) filter (where not pass), '[]'::jsonb)) into j from cp_results;
  raise exception 'CP-RESULTS %', j;
end $r$;
