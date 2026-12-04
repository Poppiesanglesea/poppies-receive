-- Tests for migrations/20261205_shift_claims_bread.sql. Appended after the migration in ONE transaction; always raises
-- SCB-RESULTS at the end, so everything rolls back. Synthetic rows only (supplier "Bakery Test", products "Loaf A" etc.).
create temp table scb_results (n serial, name text, pass boolean, detail text);
create or replace function pg_temp.ck(p_name text, p_pass boolean, p_detail text default null) returns void language sql as
  $$ insert into scb_results (name, pass, detail) values (p_name, coalesce(p_pass, false), p_detail) $$;

-- fixtures ------------------------------------------------------------------------------------------------------------
insert into invoice_lines (source_id, line_no, supplier, invoice_number, invoice_date, kind, department, description, unit, qty, unit_price_ex_gst)
values ('CL1', 1, 'Fresh Test', 'F1', '2026-12-05', 'invoice', 'Grocer', 'Apples 10kg', 'box', 4, 30),
       ('CL1', 2, 'Fresh Test', 'F1', '2026-12-05', 'invoice', 'Grocer', 'Pears 5kg', 'box', 3, 20),
       ('CL1', 3, 'Fresh Test', 'F1', '2026-12-05', 'invoice', 'Grocer', 'Nothing', 'box', 0, 20);
create temp table scb_ledger_before as select count(*) n from stock_ledger;
create temp table scb_lines_before as select md5(string_agg(l::text, ',' order by id)) h from invoice_lines l;

do $t$
declare r jsonb; r2 jsonb; cid bigint; pilot timestamptz := '2026-12-06 10:00+11'; late timestamptz := '2026-12-19 08:00+11';
        early timestamptz := '2026-12-04 23:00+11'; op1 uuid := '00000000-0000-4000-8000-000000000001';
begin
  -- pilot window
  perform pg_temp.ck('pilot open 5 Dec 00:30 Melbourne', (claim_pilot('2026-12-05 00:30+11')->>'open')::boolean);
  perform pg_temp.ck('pilot closed 4 Dec 23:00 Melbourne', not (claim_pilot(early)->>'open')::boolean);
  perform pg_temp.ck('pilot open 18 Dec 23:59 Melbourne', (claim_pilot('2026-12-18 23:59+11')->>'open')::boolean);
  perform pg_temp.ck('pilot closed 19 Dec', not (claim_pilot(late)->>'open')::boolean);

  -- report: validation
  r := claim_report(gen_random_uuid(), 'CL1', 1, 'short', 2, 2, null, 'Nobody', false, pilot);
  perform pg_temp.ck('unknown name refused', r->>'http' = '400' and r->'body'->>'error' = 'Pick your name first.', r::text);
  r := claim_report(gen_random_uuid(), 'CL1', 1, 'short', 2, 2, null, 'Josh', false, pilot);
  perform pg_temp.ck('Josh name refused without the owner key', r->>'http' = '400', r::text);
  r := claim_report(gen_random_uuid(), 'CL1', 1, 'short', 2, 2, null, 'Local A', false, early);
  perform pg_temp.ck('report before pilot refused', r->>'http' = '409' and r->'body'->>'code' = 'pilot_closed', r::text);
  r := claim_report(gen_random_uuid(), 'CL1', 1, 'short', 2, 2, null, 'Local A', false, late);
  perform pg_temp.ck('report after pilot refused', r->>'http' = '409' and r->'body'->>'code' = 'pilot_closed', r::text);
  r := claim_report(gen_random_uuid(), 'CL1', 9, 'short', 2, 2, null, 'Local A', false, pilot);
  perform pg_temp.ck('unknown line 404', r->>'http' = '404', r::text);
  r := claim_report(gen_random_uuid(), 'CL1', 3, 'short', 0, 1, null, 'Local A', false, pilot);
  perform pg_temp.ck('zero-qty line refused', r->>'http' = '400', r::text);
  r := claim_report(gen_random_uuid(), 'CL1', 1, 'lost', 2, 2, null, 'Local A', false, pilot);
  perform pg_temp.ck('unknown kind refused', r->>'http' = '400', r::text);
  r := claim_report(gen_random_uuid(), 'CL1', 1, 'short', 4, 1, null, 'Local A', false, pilot);
  perform pg_temp.ck('short with all arrived refused', r->>'http' = '400' and r->'body'->>'error' like 'Short means fewer than 4%', r::text);
  r := claim_report(gen_random_uuid(), 'CL1', 1, 'short', 5, 1, null, 'Local A', false, pilot);
  perform pg_temp.ck('received above invoiced refused', r->>'http' = '400', r::text);
  r := claim_report(gen_random_uuid(), 'CL1', 1, 'short', 3, 2, null, 'Local A', false, pilot);
  perform pg_temp.ck('short affected above missing refused', r->>'http' = '400' and r->'body'->>'error' = 'Missing can be 1 to 1.', r::text);
  r := claim_report(gen_random_uuid(), 'CL1', 2, 'damaged', 2, 3, null, 'Local A', false, pilot);
  perform pg_temp.ck('damaged above arrived refused', r->>'http' = '400', r::text);
  perform pg_temp.ck('refusals stored nothing', (select count(*) from supplier_claims) = 0 and (select count(*) from supplier_claim_ops) = 0);

  -- report: success, staff reply has no cost
  r := claim_report(op1, 'CL1', 1, 'short', 3, 1, '  one box missing  ', 'Local A', false, pilot);
  cid := (r->'body'->'claim'->>'id')::bigint;
  perform pg_temp.ck('short claim saved', r->>'http' = '200' and r->'body'->'claim'->>'status' = 'reported'
    and (r->'body'->'claim'->>'invoiced_qty')::numeric = 4 and r->'body'->'claim'->>'report_note' = 'one box missing'
    and r->'body'->'claim'->>'description' = 'Apples 10kg' and r->'body'->'claim'->>'invoice_number' = 'F1', r::text);
  perform pg_temp.ck('staff claim reply has no cost', not (r->'body'->'claim' ? 'unit_price_ex_gst') and not (r->'body'->'claim' ? 'affected_value_ex_gst'));
  perform pg_temp.ck('owner claim json has the value', (claim_json(cid, true)->>'affected_value_ex_gst')::numeric = 30, claim_json(cid, true)::text);
  -- idempotency
  r2 := claim_report(op1, 'CL1', 1, 'short', 3, 1, 'one box missing', 'Local A', false, pilot);
  perform pg_temp.ck('same op replays', r2->>'http' = '200' and (r2->'body'->>'replayed')::boolean and (r2->'body'->'claim'->>'id')::bigint = cid
    and (select count(*) from supplier_claims) = 1, r2::text);
  r2 := claim_report(op1, 'CL1', 1, 'short', 2, 2, null, 'Local A', false, pilot);
  perform pg_temp.ck('same op other details: op_conflict', r2->>'http' = '409' and r2->'body'->>'code' = 'op_conflict', r2::text);
  r2 := claim_report(op1, 'CL1', 1, 'short', 3, 1, 'one box missing', 'Local A', false, late);
  perform pg_temp.ck('replay still answers after the pilot', r2->>'http' = '200' and (r2->'body'->>'replayed')::boolean, r2::text);
  r2 := claim_report(gen_random_uuid(), 'CL1', 1, 'short', 3, 1, null, 'Local B', false, pilot);
  perform pg_temp.ck('second open short claim on the line refused', r2->>'http' = '409' and r2->'body'->>'code' = 'already_reported'
    and (r2->'body'->'claim'->>'id')::bigint = cid, r2::text);
  r2 := claim_report(gen_random_uuid(), 'CL1', 1, 'damaged', 3, 1, null, 'Josh', true, pilot);
  perform pg_temp.ck('owner reports damaged on the same line', r2->>'http' = '200' and r2->'body'->'claim'->>'reported_by' = 'Josh'
    and r2->'body'->'claim' ? 'affected_value_ex_gst', r2::text);

  -- updates: roles, evidence, transitions
  r := claim_update(gen_random_uuid(), cid, 'replacement_due', null, 'Local A', false, pilot);
  perform pg_temp.ck('staff cannot change status', r->>'http' = '403', r::text);
  r := claim_update(gen_random_uuid(), cid, 'closed', 'credit 123', 'Local A', false, pilot);
  perform pg_temp.ck('staff cannot close', r->>'http' = '403', r::text);
  r := claim_update(gen_random_uuid(), cid, 'note', '   ', 'Local A', false, pilot);
  perform pg_temp.ck('blank note refused', r->>'http' = '400', r::text);
  r := claim_update('00000000-0000-4000-8000-000000000002', cid, 'note', 'photo on Josh''s phone', 'Local B', false, late);
  perform pg_temp.ck('staff evidence note after the pilot', r->>'http' = '200' and jsonb_array_length(r->'body'->'claim'->'events') = 2, r::text);
  r := claim_update('00000000-0000-4000-8000-000000000002', cid, 'note', 'photo on Josh''s phone', 'Local B', false, late);
  perform pg_temp.ck('note replays, not added twice', (r->'body'->>'replayed')::boolean and (select count(*) from supplier_claim_events where claim_id = cid) = 2, r::text);
  r := claim_update(gen_random_uuid(), cid, 'closed', '', 'Josh', true, late);
  perform pg_temp.ck('close without evidence refused', r->>'http' = '400' and r->'body'->>'error' like 'Add the evidence first%', r::text);
  r := claim_update(gen_random_uuid(), cid, 'replacement_due', null, 'Josh', true, late);
  perform pg_temp.ck('Josh marks replacement due', r->>'http' = '200' and r->'body'->'claim'->>'status' = 'replacement_due', r::text);
  r := claim_update(gen_random_uuid(), cid, 'replacement_due', null, 'Josh', true, late);
  perform pg_temp.ck('same status again: unchanged', r->>'http' = '200' and (r->'body'->>'unchanged')::boolean, r::text);
  r := claim_update(gen_random_uuid(), cid, 'credit_received', 'credit note CN-9', 'Josh', true, late);
  perform pg_temp.ck('Josh marks credit received', r->>'http' = '200' and r->'body'->'claim'->>'status' = 'credit_received', r::text);
  r := claim_update(gen_random_uuid(), cid, 'replacement_due', null, 'Josh', true, late);
  perform pg_temp.ck('no step back from credit received', r->>'http' = '409' and r->'body'->>'code' = 'bad_step', r::text);
  r := claim_update(gen_random_uuid(), cid, 'closed', 'credit note CN-9 matched', 'Josh', true, late);
  perform pg_temp.ck('close with evidence', r->>'http' = '200' and r->'body'->'claim'->>'status' = 'closed'
    and r->'body'->'claim'->>'closed_evidence' = 'credit note CN-9 matched' and r->'body'->'claim'->>'closed_by' = 'Josh', r::text);
  r := claim_update(gen_random_uuid(), cid, 'note', 'late note', 'Local A', false, late);
  perform pg_temp.ck('closed claim takes no more notes', r->>'http' = '409' and r->'body'->>'code' = 'already_closed', r::text);
  r := claim_update(gen_random_uuid(), 99999, 'note', 'x', 'Local A', false, late);
  perform pg_temp.ck('unknown claim 404', r->>'http' = '404', r::text);
  begin
    update supplier_claims set status = 'closed', closed_at = now(), closed_evidence = ' ' where id = (select max(id) from supplier_claims);
    perform pg_temp.ck('table refuses a close without evidence', false);
  exception when check_violation then perform pg_temp.ck('table refuses a close without evidence', true);
  end;
  -- after close, a new short claim on the same line is allowed
  r := claim_report(gen_random_uuid(), 'CL1', 1, 'short', 3, 1, null, 'Local A', false, pilot);
  perform pg_temp.ck('new claim allowed once the old one is closed', r->>'http' = '200', r::text);

  -- list: open claims stay listed after the pilot; staff list has no costs
  r := claim_list(false, late);
  perform pg_temp.ck('list after pilot: pilot closed, claims still listed', not (r->'pilot'->>'open')::boolean
    and jsonb_array_length(r->'claims') = 3, r::text);
  perform pg_temp.ck('open claims listed before closed', r->'claims'->0->>'status' <> 'closed' and r->'claims'->2->>'status' = 'closed');
  perform pg_temp.ck('staff list carries no cost field', not exists (select 1 from jsonb_array_elements(r->'claims') c where c ? 'unit_price_ex_gst' or c ? 'affected_value_ex_gst'));
  perform pg_temp.ck('closed claims older than 14 days drop off the list', jsonb_array_length(claim_list(false, late + interval '20 days')->'claims') = 2);
  perform pg_temp.ck('open claims never drop off', jsonb_array_length(claim_list(false, timestamptz '2027-06-01')->'claims') = 2);
end $t$;

-- no ledger, stock or invoice posting
do $c$ begin perform pg_temp.ck('no stock_ledger rows written', (select count(*) from stock_ledger) = (select n from scb_ledger_before)); end $c$;
do $c$ begin perform pg_temp.ck('invoice lines unchanged', (select md5(string_agg(l::text, ',' order by id)) from invoice_lines l) = (select h from scb_lines_before)); end $c$;

-- This shift ----------------------------------------------------------------------------------------------------------
insert into delivery_tasks (source_id, kind, status, supplier, invoice_date, info, done_by, done_at, answer) values
  ('S1', 'count', 'open', 'Fresh Test', '2026-12-05', '{"description":"Kale bunch"}', null, null, null),
  ('S1', 'count', 'done', 'Fresh Test', '2026-12-05', '{"description":"Leeks"}', 'Local A', '2026-12-06 09:00+11', '{"count":12}'),
  ('S1', 'count', 'escalated', 'Fresh Test', '2026-12-05', '{"description":"New thing"}', 'Local B', '2026-12-06 09:30+11', '{"count":3,"setup":"automatic"}'),
  ('S1', 'count', 'done', 'Fresh Test', '2026-12-04', '{"description":"Yesterday count"}', 'Local A', '2026-12-05 16:00+11', '{"count":2}'),
  ('S1', 'tag', 'open', 'Fresh Test', '2026-12-05', '{"name":"Apples"}', null, null, null),
  ('S1', 'tag', 'done', 'Fresh Test', '2026-12-05', '{"name":"Pears"}', 'Local A', '2026-12-06 08:00+11', null);
insert into delivery_receipts (id, source_id, supplier, department, status, setup_status, origin, submitted_at) values
  ('11111111-1111-4111-8111-111111111111', 'p1', 'Gift Test', 'Gift Store', 'submitted', 'ready', 'photo', '2026-12-05 15:00+11'),
  ('22222222-2222-4222-8222-222222222222', 'p2', 'Gift Test', 'Gift Store', 'submitted', 'ready', 'photo', '2026-12-06 08:00+11'),
  ('33333333-3333-4333-8333-333333333333', 'p3', 'Gift Test', 'Gift Store', 'submitted', 'ready', 'photo', '2026-12-03 08:00+11'),
  ('44444444-4444-4444-8444-444444444444', 'p4', 'Gift Test', 'Gift Store', 'submitted', 'pending', 'photo', '2026-12-06 08:00+11');
insert into delivery_receipts (source_id, supplier, department, status, setup_status, origin, submitted_at)
  select 'count-job:' || id, 'Fresh Test', 'Grocer', 'submitted', 'ready', 'invoice_line', '2026-12-06 09:31+11' from delivery_tasks where info->>'description' = 'New thing';
insert into awaiting_fixture values ('22222222-2222-4222-8222-222222222222', 1);
insert into stock_items (name, count_unit, department) values ('Milk Test', 'each', 'Cafe'), ('Oats Test', 'each', 'Grocer');
insert into order_requests (stock_item_id, supplier, requested_by, requested_at, status, op_id, op_body) values
  ((select id from stock_items where name = 'Milk Test'), 'Dairy Test', 'Local A', '2026-12-05 10:00+11', 'on_order', gen_random_uuid(), '{}'),
  ((select id from stock_items where name = 'Oats Test'), 'Dry Test', 'Local B', '2026-12-06 08:00+11', 'open', gen_random_uuid(), '{}');
insert into stock_ledger (stock_item_id, qty_base, movement_type, created_at)
  select id, 5, 'delivery', '2026-12-06 09:00+11' from stock_items where name = 'Oats Test';

do $t$
declare h jsonb := shift_handover('2026-12-06 11:00+11');
begin
  perform pg_temp.ck('shift: today is the Melbourne date', h->>'today' = '2026-12-06', h->>'today');
  perform pg_temp.ck('shift: open count listed', jsonb_array_length(h->'counts_open') = 1 and h->'counts_open'->0->>'description' = 'Kale bunch', (h->'counts_open')::text);
  perform pg_temp.ck('shift: counts saved today only (2), with who and setup', jsonb_array_length(h->'counts_done') = 2
    and h->'counts_done'->0->>'by' = 'Local A' and h->'counts_done'->1->>'setup' = 'automatic', (h->'counts_done')::text);
  perform pg_temp.ck('shift: open tags', jsonb_array_length(h->'tags_open') = 1 and h->'tags_open'->0->>'name' = 'Apples');
  perform pg_temp.ck('shift: tags done today', (h->>'tags_done_today')::int = 1);
  perform pg_temp.ck('shift: labels ready since yesterday, no awaiting price, no pending', jsonb_array_length(h->'labels_ready') = 2
    and h->'labels_ready'->0->>'receipt_id' = '11111111-1111-4111-8111-111111111111'
    and h->'labels_ready'->1->>'description' = 'New thing' and h->'labels_ready'->1->>'kind' = 'count', (h->'labels_ready')::text);
  perform pg_temp.ck('shift: running low on order', jsonb_array_length(h->'low_on_order') = 1 and h->'low_on_order'->0->>'name' = 'Milk Test', (h->'low_on_order')::text);
  perform pg_temp.ck('shift: auto-received request is arrived today, not open', jsonb_array_length(h->'low_open') = 0
    and jsonb_array_length(h->'low_arrived_today') = 1 and h->'low_arrived_today'->0->>'name' = 'Oats Test', h::text);
  perform pg_temp.ck('shift: open claims listed without costs', jsonb_array_length(h->'claims_open') = 2
    and not exists (select 1 from jsonb_array_elements(h->'claims_open') c where c ? 'affected_value_ex_gst'), (h->'claims_open')::text);
  perform pg_temp.ck('shift: next day starts empty for done lists', jsonb_array_length(shift_handover('2026-12-07 07:00+11')->'counts_done') = 0
    and (shift_handover('2026-12-07 07:00+11')->>'tags_done_today')::int = 0);
end $t$;

-- Bread helper --------------------------------------------------------------------------------------------------------
-- Fridays 6, 13, 20, 27 Nov and 4 Dec (2026); a Monday; a future Friday 11 Dec; fee and non-bread lines; spacing variants.
insert into invoice_lines (source_id, line_no, supplier, invoice_number, invoice_date, kind, department, description, qty)
select 'B' || x.d, x.n, 'Bakery Test', 'I' || x.d, x.d::date, 'invoice', 'Cafe', x.descr, x.q
  from (values ('2026-11-06', 1, 'Loaf A 800', 4), ('2026-11-06', 2, 'Delivery', 1), ('2026-11-06', 3, 'Muffin 4 pack 290g', 2),
               ('2026-11-13', 1, 'Loaf A 800', 5), ('2026-11-13', 2, 'GF BAKE - SEED LOAF', 2), ('2026-11-13', 3, 'Gingerbread Friends 100g', 3),
               ('2026-11-20', 1, 'Loaf A 800', 4), ('2026-11-20', 2, 'GF BAKE  SEED LOAF', 2), ('2026-11-20', 3, 'Muffin 4 pack Retail 290g', 1),
               ('2026-11-27', 1, 'Loaf A 800', 6), ('2026-11-27', 2, 'Delivery fee', 1),
               ('2026-12-04', 1, 'Loaf A 800', 4), ('2026-12-04', 2, 'GF BAKE - SEED LOAF', 3),
               ('2026-11-30', 1, 'Loaf A 800', 1),
               ('2026-12-11', 1, 'Loaf A 800', 40)) as x(d, n, descr, q);
insert into supplier_schedules (supplier_key, supplier_label, delivery_days, standing_order, standing_order_note)
values ('bakery test', 'Bakery Test', array['Fri'], true, 'Standing order for Friday');

do $t$
declare b jsonb := bread_order_helper('Bakery Test', 5, '2026-12-05', 8); p jsonb;
begin
  perform pg_temp.ck('bread: next Friday after Sat 5 Dec is 11 Dec', b->>'delivery_date' = '2026-12-11', b->>'delivery_date');
  perform pg_temp.ck('bread: helper on a Friday targets the next Friday', bread_order_helper('Bakery Test', 5, '2026-12-04', 8)->>'delivery_date' = '2026-12-11');
  perform pg_temp.ck('bread: future invoice ignored and counted', (b->>'future_ignored')::int = 1
    and not exists (select 1 from jsonb_array_elements(b->'deliveries') d where d->>'date' > '2026-12-05'), b::text);
  perform pg_temp.ck('bread: five Friday deliveries, all on invoice date (proxy disclosed)', jsonb_array_length(b->'deliveries') = 5
    and (b->>'proxy')::int = 5 and (b->>'verified')::int = 0 and b->'deliveries'->0->>'basis' = 'invoice_date', (b->'deliveries')::text);
  perform pg_temp.ck('bread: weekday counts for the selector', (b->'weekdays'->>'5')::int = 5 and (b->'weekdays'->>'1')::int = 1, (b->'weekdays')::text);
  perform pg_temp.ck('bread: fee and non-bread excluded and listed', exists (select 1 from jsonb_array_elements(b->'excluded') e where e->>'description' = 'Delivery' and e->>'reason' = 'delivery or fee')
    and exists (select 1 from jsonb_array_elements(b->'excluded') e where e->>'description' = 'Delivery fee')
    and exists (select 1 from jsonb_array_elements(b->'excluded') e where e->>'reason' = 'not bread')
    and not exists (select 1 from jsonb_array_elements(b->'products') x where x->>'name' ilike '%delivery%' or x->>'name' ilike '%ginger%'), b::text);
  select x into p from jsonb_array_elements(b->'products') x where x->>'name' = 'Loaf A 800';
  perform pg_temp.ck('bread: Loaf A median 4, range 4-6, on 5 of 5', (p->>'suggested')::int = 4 and (p->>'min')::numeric = 4
    and (p->>'max')::numeric = 6 and (p->>'present')::int = 5 and (p->>'deliveries')::int = 5, p::text);
  perform pg_temp.ck('bread: Monday invoice not mixed into Friday', not exists (select 1 from jsonb_array_elements(p->'by_day') d where d->>'date' = '2026-11-30'));
  select x into p from jsonb_array_elements(b->'products') x where x->>'key' = 'gf bake seed loaf';
  perform pg_temp.ck('bread: spacing/dash variants merged, flagged', p is not null and (p->>'present')::int = 3
    and jsonb_array_length(p->'variants') = 2 and p->'flags' ? 'name_variants' and (p->>'suggested')::int = 2, p::text);
  perform pg_temp.ck('bread: pack sizes kept apart', (select count(*) from jsonb_array_elements(b->'products') x where x->>'name' like 'Muffin 4 pack%') = 2);
  select x into p from jsonb_array_elements(b->'products') x where x->>'name' = 'Muffin 4 pack 290g';
  perform pg_temp.ck('bread: once in five is occasional, suggested 0', p->'flags' ? 'occasional' and (p->>'suggested')::int = 0, p::text);
  perform pg_temp.ck('bread: schedule shown', b->'schedule'->>'standing_order' = 'true' and b->'schedule'->'delivery_days'->>0 = 'Fri');
  perform pg_temp.ck('bread: no holiday near 11 Dec', jsonb_array_length(b->'holidays') = 0);
  b := bread_order_helper('Bakery Test', 5, '2026-12-19', 8);
  perform pg_temp.ck('bread: 25 Dec delivery flags Christmas and Boxing Day', b->>'delivery_date' = '2026-12-25'
    and exists (select 1 from jsonb_array_elements(b->'holidays') h where h->>'name' = 'Christmas Day')
    and exists (select 1 from jsonb_array_elements(b->'holidays') h where h->>'name' = 'Boxing Day'), (b->'holidays')::text);
  perform pg_temp.ck('bread: 1 Jan 2027 delivery flags New Year across the year end',
    exists (select 1 from jsonb_array_elements(bread_order_helper('Bakery Test', 5, '2026-12-28', 8)->'holidays') h where h->>'name' = 'New Year''s Day'));
  b := bread_order_helper('Bakery Test', 1, '2026-12-05', 8);
  perform pg_temp.ck('bread: Monday has one delivery and is marked few', jsonb_array_length(b->'deliveries') = 1
    and (b->'products'->0->'flags') ? 'few_deliveries', b::text);
  b := bread_order_helper('Bakery Test', 3, '2026-12-05', 8);
  perform pg_temp.ck('bread: a weekday with no history returns nothing invented', jsonb_array_length(b->'products') = 0 and jsonb_array_length(b->'deliveries') = 0, b::text);
end $t$;

-- a linked docket photo makes that delivery "verified" and moves it to its photo date
insert into delivery_receipts (source_id, supplier, department, status, origin, pdf_source_id, created_at)
values ('ph1', 'Bakery Test', 'Cafe', 'submitted', 'photo', 'B2026-11-30', '2026-11-27 07:10+11');
do $c$ declare b jsonb := bread_order_helper('Bakery Test', 5, '2026-12-05', 8); begin
  perform pg_temp.ck('bread: photo date verifies and moves the Monday invoice to Friday 27 Nov',
    (b->>'verified')::int = 1 and jsonb_array_length(b->'deliveries') = 6
    and exists (select 1 from jsonb_array_elements(b->'deliveries') d where d->>'basis' = 'verified' and d->>'date' = '2026-11-27' and d->>'invoice_date' = '2026-11-30'),
    (b->'deliveries')::text);
end $c$;

-- regression (Codex review, 4 Dec): a future-dated invoice stays out even when an earlier docket photo dates it
insert into invoice_lines (source_id, line_no, supplier, invoice_number, invoice_date, kind, department, description, qty)
values ('F2026-12-11', 1, 'Bakery Future', 'IF1', '2026-12-11', 'invoice', 'Cafe', 'Loaf F 800', 9);
insert into delivery_receipts (source_id, supplier, department, status, origin, pdf_source_id, created_at)
values ('phF', 'Bakery Future', 'Cafe', 'submitted', 'photo', 'F2026-12-11', '2026-12-04 07:10+11');
do $f$ declare b jsonb := bread_order_helper('Bakery Future', 5, '2026-12-04', 8); begin
  perform pg_temp.ck('bread: future invoice with an earlier docket photo is ignored and counted',
    jsonb_array_length(b->'deliveries') = 0 and jsonb_array_length(b->'products') = 0
    and (b->>'future_ignored')::int = 1 and b->'weekdays' = '{}'::jsonb, b::text);
end $f$;

do $t$
declare j jsonb;
begin
  select jsonb_build_object('passed', count(*) filter (where pass), 'failed', count(*) filter (where not pass),
         'failures', coalesce(jsonb_agg(name || coalesce(': ' || left(detail, 300), '')) filter (where not pass), '[]'::jsonb)) into j from scb_results;
  raise exception 'SCB-RESULTS %', j;
end $t$;
