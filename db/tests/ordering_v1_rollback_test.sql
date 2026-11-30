-- ordering_v1_01 integration test — ROLLED BACK. 30 Nov 2026.
-- Run as ONE query: cat db/migrations/20261130_ordering_v1_01.sql db/tests/ordering_v1_rollback_test.sql | <one execute_sql call>
-- The last statement always raises 'OV-RESULTS {...}', so the migration, fixtures and every write roll back together.
-- Fixtures are synthetic (ZZT names, no business data). Inside the transaction:
--   * app_config.delivery_staff_names is set to two test names;
--   * one timing run of order_due_today against the real v_supplier_order_sheet (a synthetic schedule row pointing at
--     the sheet supplier with the most lines), then v_supplier_order_sheet is replaced by a stub over a test table
--     with the same columns, so line merging is checked against known rows.
-- After running, check nothing is left: db/tests/ordering_v1_residue_check.sql

create temp table ov_t (n serial, name text, ok boolean, detail text) on commit drop;
create function pg_temp.ck(p_name text, p_ok boolean, p_detail text default null) returns void language sql
  as $$ insert into ov_t (name, ok, detail) values (p_name, coalesce(p_ok, false), p_detail) $$;

update app_config set value = 'ZZT Fern, ZZT Rach' where key = 'delivery_staff_names';

-- ---------- timing on the real order sheet (before the stub)
do $P$
declare t0 timestamptz; ms numeric; v_sup text; n int;
begin
  select o.supplier into v_sup from v_supplier_order_sheet o where o.supplier is not null
   group by o.supplier order by count(*) filter (where o.needs_order or o.order_hold_reason <> 'above reorder point') desc limit 1;
  perform pg_temp.ck('snapshot filled on apply, built just now', (select built_at = now() and lines = (select count(*) from order_sheet_snapshot) from order_sheet_snapshot_meta),
                     (select row_to_json(m)::text from order_sheet_snapshot_meta m));
  perform pg_temp.ck('cron job scheduled every 20 minutes with its own timeout', exists (select 1 from cron.job where jobname = 'order-sheet-snapshot'
                     and schedule = '*/20 * * * *' and command like '%statement_timeout%order_sheet_refresh()%'));
  perform pg_temp.ck('snapshot excludes "above reorder point"', not exists (select 1 from order_sheet_snapshot where order_hold_reason = 'above reorder point'));
  if v_sup is null then
    perform pg_temp.ck('real sheet: skipped (no order sheet rows here, e.g. a local copy)', true);
  else
    insert into supplier_schedules (supplier_key, supplier_label, order_days, cutoff_local)
    values ('zzt timing', v_sup, array['Mon','Tue','Wed','Thu','Fri','Sat','Sun'], '13:00');
    t0 := clock_timestamp();
    select count(*) into n from order_due_today(date '2026-12-07', timestamptz '2026-12-07 10:00+11');
    ms := extract(epoch from clock_timestamp() - t0) * 1000;
    perform pg_temp.ck('real sheet: due today (from the snapshot) runs under 1 s', ms < 1000, round(ms)::text || ' ms');
    perform pg_temp.ck('real sheet: the timing supplier is listed with lines and the snapshot time',
      exists (select 1 from order_due_today(date '2026-12-07', timestamptz '2026-12-07 10:00+11') x
               where x.supplier = order_supplier_name(v_sup) and jsonb_array_length(x.lines) > 0 and x.sheet_built_at is not null));
    perform pg_temp.ck('real sheet: snapshot = live view (same lines)', (select count(*) from order_sheet_snapshot)
      = (select count(*) from v_supplier_order_sheet o where o.supplier is not null and (o.needs_order or (o.order_hold_reason is not null and o.order_hold_reason <> 'above reorder point'))));
    delete from supplier_schedules where supplier_key = 'zzt timing';
  end if;
  t0 := clock_timestamp();
  perform order_schedule_list();
  ms := extract(epoch from clock_timestamp() - t0) * 1000;
  perform pg_temp.ck('real data: schedule list runs under 3 s', ms < 3000, round(ms)::text || ' ms');
  perform pg_temp.ck('real data: schedule list has every regular supplier',
    (select count(*) from jsonb_array_elements(order_schedule_list()) x where not (x->>'orphan')::boolean)
      = (select count(*) from suppliers where not ad_hoc));
end $P$;

-- ---------- stub the order sheet
create table public.zzt_order_sheet_stub as select * from public.v_supplier_order_sheet where false;
create or replace view public.v_supplier_order_sheet as select * from public.zzt_order_sheet_stub;

do $T$
declare
  sa text := 'ZZT Supplier A'; sb text := 'ZZT Supplier B'; sc text := 'ZZT Supplier C'; sd text := 'ZZT Supplier D';
  i1 bigint; i2 bigint; i3 bigint; i4 bigint; i5 bigint; i6 bigint; i7 bigint; i8 bigint;
  op1 uuid := gen_random_uuid(); op2 uuid := gen_random_uuid(); op3 uuid := gen_random_uuid(); op4 uuid := gen_random_uuid();
  op5 uuid := gen_random_uuid(); op6 uuid := gen_random_uuid(); op7 uuid := gen_random_uuid(); op8 uuid := gen_random_uuid();
  r jsonb; r2 jsonb; req1 bigint; req4 bigint; reqf bigint; req5 bigint; req6 bigint; x record; v jsonb; v_lines jsonb;
begin
  insert into suppliers (name, kind, ad_hoc, aliases, prices_include_gst) values
    (sa, 'stock', false, array['zzt alias a'], false), (sb, 'stock', false, '{}', false),
    (sc, 'stock', false, '{}', false), (sd, 'stock', false, '{}', false), ('ZZT Adhoc', 'stock', true, '{}', false);
  insert into stock_items (name, department, count_unit, is_active, archived) values ('ZZT Oat milk', 'Cafe', 'each', true, false) returning id into i1;
  insert into stock_items (name, department, count_unit, is_active, archived) values ('ZZT Honey jar', 'Grocer', 'each', true, false) returning id into i2;
  insert into stock_items (name, department, count_unit, is_active, archived) values ('ZZT Plenty item', 'Grocer', 'each', true, false) returning id into i3;
  insert into stock_items (name, department, count_unit, is_active, archived) values ('ZZT Granola', 'Grocer', 'each', true, false) returning id into i4;
  insert into stock_items (name, department, count_unit, is_active, archived) values ('ZZT Candle', 'Gift Store', 'each', true, false) returning id into i5;
  insert into stock_items (name, department, count_unit, is_active, archived) values ('ZZT Old thing', 'Grocer', 'each', true, true) returning id into i6;
  insert into stock_items (name, department, count_unit, is_active, archived) values ('ZZT Pot plant', 'Garden', 'each', true, false) returning id into i7;
  insert into stock_items (name, department, count_unit, is_active, archived) values ('ZZT Seeds', 'Garden', 'each', true, false) returning id into i8;
  insert into supplier_product_map (supplier, match_text, stock_item_id, pack_grams, effective_from) values
    ('ZZT Supplier B', 'zzt oat old', i1, 1, date '2026-01-01'),
    ('zzt alias a', 'zzt oat', i1, 1, date '2026-06-01'),   -- newest row wins; alias resolves to Supplier A
    (sa, 'zzt honey', i2, 1, null), (sa, 'zzt granola', i4, 1, null), (sa, 'zzt candle', i5, 1, null),
    (sc, 'zzt pot', i7, 1, null);
  -- no supplier_product_map row for i8 (Seeds): supplier unknown unless overridden

  -- ---------- helpers
  perform pg_temp.ck('weekday Mon', order_weekday(date '2026-12-07') = 'Mon');
  perform pg_temp.ck('weekday Sun', order_weekday(date '2026-12-13') = 'Sun');
  perform pg_temp.ck('staff ok trims', order_staff_ok(' ZZT Rach '));
  perform pg_temp.ck('staff unknown / blank refused', not order_staff_ok('Nobody') and not order_staff_ok('') and not order_staff_ok(null));
  perform pg_temp.ck('supplier name via alias', order_supplier_name('ZZT ALIAS A') = sa);
  perform pg_temp.ck('supplier name strips leading The', order_supplier_name('The ZZT Supplier B') = sb);
  perform pg_temp.ck('item supplier = newest product map row', order_item_supplier(i1) = sa, order_item_supplier(i1));

  -- ---------- search
  v := order_item_search('zzt honey');
  perform pg_temp.ck('search by words', jsonb_array_length(v) = 1 and (v->0->>'stock_item_id')::bigint = i2 and v->0->>'supplier' = sa, v::text);
  v := order_item_search('jar zzt');
  perform pg_temp.ck('search words in any order', (v->0->>'stock_item_id')::bigint = i2);
  perform pg_temp.ck('search excludes archived', not exists (select 1 from jsonb_array_elements(order_item_search('zzt old')) e where (e->>'stock_item_id')::bigint = i6));
  perform pg_temp.ck('search under 2 characters is empty', order_item_search('z') = '[]'::jsonb);
  perform pg_temp.ck('search with % is not a wildcard', order_item_search('%%') = '[]'::jsonb);
  insert into square_variation_identity (variation_id, item_name, variation_name, upc, live, is_archived) values ('ZZTVAR00000000000000001', 'ZZT Honey jar', 'Regular', '0009300000000123', true, false);
  insert into square_sync_map (stock_item_id, square_variation_id) values (i2, 'ZZTVAR00000000000000001');
  v := order_item_search('9300000000123');
  perform pg_temp.ck('search by barcode (leading zeros ignored)', (v->0->>'stock_item_id')::bigint = i2, v::text);

  -- ---------- add: validation
  r := order_request_add(jsonb_build_object('stock_item_id', i1), op1, 'Nobody');
  perform pg_temp.ck('add: unknown name 400', (r->>'http')::int = 400 and r->'body'->>'error' = 'Pick your name first.');
  r := order_request_add('{}'::jsonb, op1, 'ZZT Fern');
  perform pg_temp.ck('add: nothing picked 400', (r->>'http')::int = 400);
  r := order_request_add(jsonb_build_object('stock_item_id', i1, 'free_text', 'milk'), op1, 'ZZT Fern');
  perform pg_temp.ck('add: both item and text 400', (r->>'http')::int = 400);
  r := order_request_add(jsonb_build_object('stock_item_id', 1.5), op1, 'ZZT Fern');
  perform pg_temp.ck('add: fractional id 400', (r->>'http')::int = 400);
  r := order_request_add(jsonb_build_object('stock_item_id', i6), op1, 'ZZT Fern');
  perform pg_temp.ck('add: archived item 404', (r->>'http')::int = 404);
  r := order_request_add(jsonb_build_object('free_text', 'x', 'department', 'Kitchen'), op1, 'ZZT Fern');
  perform pg_temp.ck('add: bad department 400', (r->>'http')::int = 400);
  r := order_request_add(jsonb_build_object('free_text', 'x', 'supplier', 'Nobody Pty'), op1, 'ZZT Fern');
  perform pg_temp.ck('add: unknown supplier override 400', (r->>'http')::int = 400);
  r := order_request_add(jsonb_build_object('free_text', repeat('x', 121)), op1, 'ZZT Fern');
  perform pg_temp.ck('add: long text 400', (r->>'http')::int = 400);
  perform pg_temp.ck('add: nothing written by refusals', not exists (select 1 from order_requests));

  -- ---------- add: happy path, supplier resolution, idempotency, already listed
  r := order_request_add(jsonb_build_object('stock_item_id', i1, 'qty_hint', '2 left', 'note', 'back shelf'), op1, 'ZZT Fern');
  req1 := (r->'body'->'request'->>'id')::bigint;
  perform pg_temp.ck('add: 200 with request', (r->>'http')::int = 200 and (r->'body'->>'ok')::boolean, r::text);
  perform pg_temp.ck('add: supplier from product map', r->'body'->'request'->>'supplier' = sa and r->'body'->'request'->>'supplier_source' = 'product_map');
  perform pg_temp.ck('add: department from stock item', r->'body'->'request'->>'department' = 'Cafe');
  perform pg_temp.ck('add: status open, by and hint kept', r->'body'->'request'->>'status' = 'open' and r->'body'->'request'->>'requested_by' = 'ZZT Fern' and r->'body'->'request'->>'qty_hint' = '2 left');
  r2 := order_request_add(jsonb_build_object('stock_item_id', i1, 'qty_hint', '2 left', 'note', 'back shelf'), op1, 'ZZT Fern');
  perform pg_temp.ck('add: same op replays, no second row', (r2->'body'->>'replayed')::boolean and (r2->'body'->'request'->>'id')::bigint = req1
                     and (select count(*) from order_requests) = 1);
  r2 := order_request_add(jsonb_build_object('stock_item_id', i1, 'qty_hint', '5 left'), op1, 'ZZT Fern');
  perform pg_temp.ck('add: same op different body 409 op_conflict', (r2->>'http')::int = 409 and r2->'body'->>'code' = 'op_conflict');
  r2 := order_request_add(jsonb_build_object('stock_item_id', i1), op2, 'ZZT Rach');
  perform pg_temp.ck('add: already on the list (new op)', (r2->>'http')::int = 200 and (r2->'body'->>'already_listed')::boolean
                     and (r2->'body'->'request'->>'id')::bigint = req1 and (select count(*) from order_requests) = 1);
  v := order_item_search('zzt oat');
  perform pg_temp.ck('search shows the open request', (v->0->'open_request'->>'id')::bigint = req1);

  r := order_request_add(jsonb_build_object('free_text', '  Paper   bags ', 'department', 'Grocer', 'supplier', 'zzt alias a'), op3, 'ZZT Rach');
  reqf := (r->'body'->'request'->>'id')::bigint;
  perform pg_temp.ck('add: free text normalised, supplier override', r->'body'->'request'->>'name' = 'Paper bags'
                     and r->'body'->'request'->>'supplier' = sa and r->'body'->'request'->>'supplier_source' = 'staff', r::text);
  r2 := order_request_add(jsonb_build_object('free_text', 'paper bags'), op4, 'ZZT Fern');
  perform pg_temp.ck('add: same free text (any case) already listed', (r2->'body'->>'already_listed')::boolean and (r2->'body'->'request'->>'id')::bigint = reqf);
  r := order_request_add(jsonb_build_object('stock_item_id', i8), op5, 'ZZT Fern');
  perform pg_temp.ck('add: no product map -> supplier unknown (null), still saved', (r->>'http')::int = 200 and r->'body'->'request'->>'supplier' is null
                     and r->'body'->'request'->>'supplier_source' = 'none');
  r := order_request_add(jsonb_build_object('stock_item_id', i4), op6, 'ZZT Fern'); req4 := (r->'body'->'request'->>'id')::bigint;
  r := order_request_add(jsonb_build_object('stock_item_id', i5), op7, 'ZZT Rach'); req5 := (r->'body'->'request'->>'id')::bigint;
  r := order_request_add(jsonb_build_object('stock_item_id', i7), op8, 'ZZT Rach'); req6 := (r->'body'->'request'->>'id')::bigint;

  -- ---------- list
  v := order_request_list_open();
  perform pg_temp.ck('list open has 6', jsonb_array_length(v) = 6, v::text);
  perform pg_temp.ck('list open by supplier', jsonb_array_length(order_request_list_open(sa)) = 4 and jsonb_array_length(order_request_list_open('zzt alias a')) = 4);

  -- ---------- auto-close (view-time): delivery booked after requested_at closes; one booked before does not
  update order_requests set requested_at = now() - interval '2 hours' where id in (req1, req4, req5);
  insert into stock_ledger (stock_item_id, qty_base, movement_type, occurred_at, created_at, source) values
    (i1, 6, 'delivery', now() - interval '1 hour', now() - interval '1 hour', 'zzt'),     -- after: closes req1
    (i4, 6, 'delivery', now() - interval '3 hours', now() - interval '3 hours', 'zzt'),   -- before: stays open
    (i5, -1, 'delivery', now() - interval '1 hour', now() - interval '1 hour', 'zzt'),    -- not a positive delivery
    (i5, 2, 'sale', now() - interval '1 hour', now() - interval '1 hour', 'zzt');         -- not a delivery
  select * into x from v_order_requests where id = req1;
  perform pg_temp.ck('auto-close: delivery after request -> received', x.effective_status = 'received' and x.effective_closed_by = 'delivery'
                     and x.status = 'open', row_to_json(x)::text);
  perform pg_temp.ck('auto-close: delivery before request -> still open', (select effective_status from v_order_requests where id = req4) = 'open');
  perform pg_temp.ck('auto-close: negative or non-delivery movement -> still open', (select effective_status from v_order_requests where id = req5) = 'open');
  perform pg_temp.ck('auto-close: free text never auto-closes', (select effective_status from v_order_requests where id = reqf) = 'open');
  perform pg_temp.ck('auto-close: received drops off the open list', not exists (select 1 from jsonb_array_elements(order_request_list_open()) e where (e->>'id')::bigint = req1));
  r := order_request_add(jsonb_build_object('stock_item_id', i1), gen_random_uuid(), 'ZZT Fern');
  perform pg_temp.ck('auto-close: after receipt the item can be requested again', (r->>'http')::int = 200 and not coalesce((r->'body'->>'already_listed')::boolean, false)
                     and (r->'body'->'request'->>'id')::bigint <> req1);
  perform pg_temp.ck('auto-close: ingest_invoice_line untouched', strpos(pg_get_functiondef('public.ingest_invoice_line(text,text,numeric,date,numeric,text,text,text,text)'::regprocedure), 'order_request') = 0);

  -- ---------- set status (owner)
  r := order_request_set_status(req4, 'on_order', op1, 'Josh');
  perform pg_temp.ck('status: on_order', (r->>'http')::int = 200 and r->'body'->'request'->>'status' = 'on_order', r::text);
  r2 := order_request_set_status(req4, 'on_order', op1, 'Josh');
  perform pg_temp.ck('status: same op replays', (r2->'body'->>'replayed')::boolean and (select count(*) from order_request_ops where op_id = op1) = 1);
  r2 := order_request_set_status(req4, 'cancelled', op1, 'Josh');
  perform pg_temp.ck('status: same op other status 409', (r2->>'http')::int = 409 and r2->'body'->>'code' = 'op_conflict');
  perform pg_temp.ck('status: on_order still listed open', exists (select 1 from jsonb_array_elements(order_request_list_open()) e where (e->>'id')::bigint = req4));
  r := order_request_set_status(req4, 'open', op2, 'Josh');
  perform pg_temp.ck('status: on_order back to open (undo)', r->'body'->'request'->>'status' = 'open');
  r := order_request_set_status(req5, 'cancelled', op3, 'Josh');
  perform pg_temp.ck('status: cancelled sets closed_at/by', r->'body'->'request'->>'status' = 'cancelled' and r->'body'->'request'->>'closed_by' = 'Josh'
                     and (select closed_at is not null from order_requests where id = req5));
  r := order_request_set_status(req5, 'open', op4, 'Josh');
  perform pg_temp.ck('status: closed request cannot reopen (409)', (r->>'http')::int = 409 and r->'body'->>'code' = 'already_closed');
  r := order_request_set_status(req1, 'on_order', op5, 'Josh');
  perform pg_temp.ck('status: delivery-received request is closed (409)', (r->>'http')::int = 409 and r->'body'->'request'->>'status' = 'received');
  r := order_request_set_status(req1, 'received', op6, 'Josh');
  perform pg_temp.ck('status: setting the current status is a no-op 200', (r->>'http')::int = 200 and (r->'body'->>'unchanged')::boolean);
  perform pg_temp.ck('status: unknown status 400', (order_request_set_status(req4, 'lost', gen_random_uuid(), 'Josh')->>'http')::int = 400);
  perform pg_temp.ck('status: unknown id 404', (order_request_set_status(-1, 'open', gen_random_uuid(), 'Josh')->>'http')::int = 404);

  -- ---------- review 30 Nov: an "already on the list" answer is stored per op_id and replays after the request closes
  declare opa uuid := gen_random_uuid(); opb uuid := gen_random_uuid(); rx bigint; rb jsonb;
  begin
    r := order_request_add(jsonb_build_object('stock_item_id', i3), opa, 'ZZT Fern'); rx := (r->'body'->'request'->>'id')::bigint;
    rb := order_request_add(jsonb_build_object('stock_item_id', i3, 'qty_hint', 'none'), opb, 'ZZT Rach');
    perform pg_temp.ck('listed op: first answer already_listed', (rb->'body'->>'already_listed')::boolean and (rb->'body'->'request'->>'id')::bigint = rx);
    perform order_request_set_status(rx, 'cancelled', gen_random_uuid(), 'Josh');
    r := order_request_add(jsonb_build_object('stock_item_id', i3, 'qty_hint', 'none'), opb, 'ZZT Rach');   -- lost reply, same retry
    perform pg_temp.ck('listed op: retry after closure replays (same request, no new row)', (r->>'http')::int = 200 and (r->'body'->>'replayed')::boolean
                       and (r->'body'->>'already_listed')::boolean and (r->'body'->'request'->>'id')::bigint = rx
                       and r->'body'->'request'->>'status' = 'cancelled'
                       and (select count(*) from order_requests where stock_item_id = i3) = 1, r::text);
    r := order_request_add(jsonb_build_object('stock_item_id', i3, 'qty_hint', '3 left'), opb, 'ZZT Rach');
    perform pg_temp.ck('listed op: reuse with other details is op_conflict', (r->>'http')::int = 409 and r->'body'->>'code' = 'op_conflict');
    r := order_request_add(jsonb_build_object('stock_item_id', i3), opa, 'ZZT Rach');
    perform pg_temp.ck('new-request op: reuse by another name is op_conflict', (r->>'http')::int = 409);
    perform pg_temp.ck('listed op stored once', (select count(*) from order_request_add_ops where op_id = opb) = 1);
  end;

  -- ---------- schedules (editor)
  insert into supplier_schedules (supplier_key, supplier_label, min_order_value, notes) values ('zzt a', 'ZZT Supplier A', 100, 'zzt note');
  r := order_schedule_upsert('zzt alias a', jsonb_build_object('order_days', jsonb_build_array('Wed', 'Mon', 'Mon'), 'cutoff_local', '13:00',
         'order_channel', 'ordermentum', 'order_target', 'Ordermentum app', 'standing_order', false, 'departments', jsonb_build_array('Grocer')));
  perform pg_temp.ck('upsert: existing row updated, days sorted and unique', (r->>'http')::int = 200
                     and (select order_days = array['Mon','Wed'] and cutoff_local = '13:00' and order_channel = 'ordermentum' from supplier_schedules where supplier_key = 'zzt a'), r::text);
  perform pg_temp.ck('upsert: existing columns untouched', (select min_order_value = 100 and notes = 'zzt note' and supplier_label = 'ZZT Supplier A' from supplier_schedules where supplier_key = 'zzt a'));
  perform pg_temp.ck('upsert: missing list shrinks', (r->'body'->'schedule'->'missing') = '["delivery_days", "schedule_confirmed_on"]'::jsonb, (r->'body'->'schedule'->'missing')::text);
  r := order_schedule_upsert(sa, jsonb_build_object('order_target', null));
  perform pg_temp.ck('upsert: only given keys change; null clears', (select order_target is null and order_days = array['Mon','Wed'] from supplier_schedules where supplier_key = 'zzt a'));
  r := order_schedule_upsert(sb, jsonb_build_object('order_days', jsonb_build_array('Mon'), 'cutoff_local', '09:00', 'order_channel', 'email', 'order_target', 'orders inbox'));
  perform pg_temp.ck('upsert: new row for supplier without a schedule', (r->>'http')::int = 200
                     and exists (select 1 from supplier_schedules where supplier_key = sb and supplier_label = sb and order_days = array['Mon']));
  r := order_schedule_upsert(sc, jsonb_build_object('order_days', jsonb_build_array('Tue'), 'cutoff_local', '16:00', 'standing_order', true, 'standing_order_note', 'weekly box'));
  r := order_schedule_upsert(sd, jsonb_build_object('order_days', jsonb_build_array('Mon')));
  perform pg_temp.ck('upsert: bad weekday 400', (order_schedule_upsert(sa, jsonb_build_object('order_days', jsonb_build_array('Monday')))->>'http')::int = 400);
  perform pg_temp.ck('upsert: bad cutoff 400', (order_schedule_upsert(sa, jsonb_build_object('cutoff_local', '25:00'))->>'http')::int = 400
                     and (order_schedule_upsert(sa, jsonb_build_object('cutoff_local', '1pm'))->>'http')::int = 400);
  perform pg_temp.ck('upsert: bad channel 400', (order_schedule_upsert(sa, jsonb_build_object('order_channel', 'fax'))->>'http')::int = 400);
  perform pg_temp.ck('upsert: unknown field 400', (order_schedule_upsert(sa, jsonb_build_object('min_order_value', 1))->>'http')::int = 400);
  perform pg_temp.ck('upsert: days not an array 400', (order_schedule_upsert(sa, jsonb_build_object('order_days', 'Mon'))->>'http')::int = 400);
  perform pg_temp.ck('upsert: standing order not boolean 400', (order_schedule_upsert(sa, jsonb_build_object('standing_order', 'yes'))->>'http')::int = 400);
  perform pg_temp.ck('upsert: ad hoc supplier 404', (order_schedule_upsert('ZZT Adhoc', jsonb_build_object('order_days', jsonb_build_array('Mon')))->>'http')::int = 404);
  perform pg_temp.ck('upsert: refusals changed nothing', (select order_days = array['Mon','Wed'] and cutoff_local = '13:00' and order_channel = 'ordermentum' from supplier_schedules where supplier_key = 'zzt a'));
  perform pg_temp.ck('upsert: same body again is a no-op 200', (order_schedule_upsert(sd, jsonb_build_object('order_days', jsonb_build_array('Mon')))->>'http')::int = 200
                     and (select count(*) from supplier_schedules where supplier_key = sd) = 1);
  v := order_schedule_list();
  perform pg_temp.ck('schedule list: ad hoc supplier left out', not exists (select 1 from jsonb_array_elements(v) e where e->>'supplier' = 'ZZT Adhoc'));
  perform pg_temp.ck('schedule list: A listed via alias with key', exists (select 1 from jsonb_array_elements(v) e where e->>'supplier' = sa and e->>'schedule_key' = 'zzt a' and e->>'cutoff_local' = '13:00'));
  begin
    update supplier_schedules set order_days = array['Funday'] where supplier_key = 'zzt a';
    perform pg_temp.ck('table check: bad day refused', false);
  exception when check_violation then perform pg_temp.ck('table check: bad day refused', true);
  end;

  -- ---------- order sheet stub rows (same columns as the real view)
  insert into zzt_order_sheet_stub (stock_item_id, name, supplier, count_unit, on_hand, needs_order, order_packs, pack_label, pack_size,
                                    line_value, order_hold_reason, planning_basis, last_delivery) values
    (i2, 'ZZT Honey jar', sa, 'each', 1, true, 2, '2 x 6', 6, 20, null, 'stock', date '2026-11-20'),
    (i3, 'ZZT Plenty item', sa, 'each', 40, false, 0, null, 6, 0, 'above reorder point', 'stock', null),
    (i4, 'ZZT Granola', 'zzt alias a', 'each', null, false, null, null, 6, null, 'Limited delivery history — choose quantity manually', 'purchase_history', date '2026-10-01'),
    (i1, 'ZZT Oat milk', sa, 'each', 3, true, 1, '1 x 12', 12, null, null, 'stock', null),
    (i7, 'ZZT Pot plant', sc, 'each', 0, true, 1, '1 x 1', 1, 5, null, 'stock', null);

  perform order_sheet_refresh();
  perform pg_temp.ck('refresh copies the stub (4 of 5 rows: above reorder point left out)', (select count(*) from order_sheet_snapshot) = 4);

  -- ---------- due today: Monday 7 Dec 2026, 10:50 in Melbourne (AEDT, +11)
  create temp table ov_due on commit drop as select * from order_due_today(date '2026-12-07', timestamptz '2026-12-07 10:50+11');
  perform pg_temp.ck('due: Monday lists A, B, D (not C, Tue only)', (select array_agg(supplier order by supplier) from ov_due) = array[sa, sb, sd],
                     (select array_agg(supplier) from ov_due)::text);
  perform pg_temp.ck('due: sorted by cut-off, none last', (select array_agg(supplier) from ov_due) = array[sb, sa, sd]);
  select * into x from ov_due where supplier = sa;
  perform pg_temp.ck('due: A cut-off 13:00 Melbourne = 02:00 UTC', x.cutoff_at = timestamptz '2026-12-07 02:00:00Z', x.cutoff_at::text);
  perform pg_temp.ck('due: A closes in 130 minutes (2h 10m)', x.minutes_to_cutoff = 130 and not x.cutoff_passed, x.minutes_to_cutoff::text);
  perform pg_temp.ck('due: A channel, target, minimum, weekday', x.order_channel = 'ordermentum' and x.order_target is null and x.min_order_value = 100 and x.weekday = 'Mon');
  perform pg_temp.ck('due: B 09:00 already passed', (select cutoff_passed and minutes_to_cutoff = -110 from ov_due where supplier = sb));
  perform pg_temp.ck('due: D has no cut-off', (select cutoff_at is null and minutes_to_cutoff is null and not cutoff_passed from ov_due where supplier = sd));
  v_lines := x.lines;
  perform pg_temp.ck('due: A lines = honey (suggested), oat (both), granola (both, held), paper bags (staff)', jsonb_array_length(v_lines) = 4, v_lines::text);
  perform pg_temp.ck('due: above reorder point left out', not exists (select 1 from jsonb_array_elements(v_lines) l where (l->>'stock_item_id')::bigint = i3));
  perform pg_temp.ck('due: honey is suggested with packs and value', exists (select 1 from jsonb_array_elements(v_lines) l where (l->>'stock_item_id')::bigint = i2
                     and l->>'source' = 'suggested' and (l->>'order_packs')::numeric = 2 and l->>'pack_label' = '2 x 6' and (l->>'line_value')::numeric = 20));
  perform pg_temp.ck('due: granola held line keeps its reason, flagged check_count, merged with the staff request', exists (select 1 from jsonb_array_elements(v_lines) l
                     where (l->>'stock_item_id')::bigint = i4 and l->>'source' = 'both' and l->>'hold_reason' like 'Limited delivery history%'
                       and (l->>'check_count')::boolean and jsonb_array_length(l->'requests') = 1 and l->'requests'->0->>'requested_by' = 'ZZT Fern'));
  perform pg_temp.ck('due: purchase-history line hides on-hand (it cannot see it)', exists (select 1 from jsonb_array_elements(v_lines) l where (l->>'stock_item_id')::bigint = i4 and l->'on_hand' = 'null'::jsonb));
  perform pg_temp.ck('due: oat milk re-requested after delivery is merged (both)', exists (select 1 from jsonb_array_elements(v_lines) l where (l->>'stock_item_id')::bigint = i1 and l->>'source' = 'both'));
  perform pg_temp.ck('due: free text request is a staff line with who and when', exists (select 1 from jsonb_array_elements(v_lines) l where l->>'source' = 'staff'
                     and l->>'name' = 'Paper bags' and l->'requests'->0->>'requested_by' = 'ZZT Rach' and l->'requests'->0->>'requested_at' is not null));
  perform pg_temp.ck('due: cancelled request not shown', not exists (select 1 from jsonb_array_elements(v_lines) l, jsonb_array_elements(l->'requests') q where (q->>'id')::bigint = req5));
  perform pg_temp.ck('due: basket estimate = known needed lines only', x.basket_estimate = 20 and x.basket_lines = 1, x.basket_estimate::text);
  perform pg_temp.ck('due: staff lines after sheet lines', (v_lines->3->>'source') = 'staff');

  perform pg_temp.ck('due: Tuesday lists C with standing order and its staff request', (select standing_order and standing_order_note = 'weekly box'
                     and exists (select 1 from jsonb_array_elements(d.lines) l where (l->>'stock_item_id')::bigint = i7 and l->>'source' = 'both')
                     from order_due_today(date '2026-12-08', timestamptz '2026-12-08 08:00+11') d where d.supplier = sc));
  perform pg_temp.ck('due: default date is the Melbourne date (Sun 14:00 UTC = Mon 01:00 AEDT)',
                     (select bool_and(weekday = 'Mon') and count(*) = 3 from order_due_today(null, timestamptz '2026-12-06 14:00Z')));
  perform pg_temp.ck('due: winter (AEST, +10) cut-off 13:00 = 03:00 UTC',
                     (select cutoff_at = timestamptz '2026-06-01 03:00:00Z' from order_due_today(date '2026-06-01', timestamptz '2026-06-01 09:00+10') where supplier = sa));
  -- daylight saving change days are Sundays: give A a Sunday order day for these two checks, then put it back
  update supplier_schedules set order_days = array['Mon','Wed','Sun'] where supplier_key = 'zzt a';
  perform pg_temp.ck('due: DST starts (Sun 4 Oct 2026, AEDT +11): exactly one row, 13:00 local = 02:00 UTC',
                     (select count(*) = 1 and bool_and(cutoff_at = timestamptz '2026-10-04 02:00:00Z'
                             and (cutoff_at at time zone 'Australia/Melbourne')::time = '13:00')
                        from order_due_today(date '2026-10-04', timestamptz '2026-10-04 09:00+11') where supplier = sa),
                     (select string_agg(cutoff_at::text, ',') from order_due_today(date '2026-10-04', timestamptz '2026-10-04 09:00+11') where supplier = sa));
  perform pg_temp.ck('due: DST ends (Sun 5 Apr 2026, AEST +10): exactly one row, 13:00 local = 03:00 UTC',
                     (select count(*) = 1 and bool_and(cutoff_at = timestamptz '2026-04-05 03:00:00Z'
                             and (cutoff_at at time zone 'Australia/Melbourne')::time = '13:00')
                        from order_due_today(date '2026-04-05', timestamptz '2026-04-05 09:00+10') where supplier = sa),
                     (select string_agg(cutoff_at::text, ',') from order_due_today(date '2026-04-05', timestamptz '2026-04-05 09:00+10') where supplier = sa));
  update supplier_schedules set order_days = array['Mon','Wed'] where supplier_key = 'zzt a';
  perform pg_temp.ck('due: a day nobody orders is empty', not exists (select 1 from order_due_today(date '2026-12-13', timestamptz '2026-12-13 09:00+11') where supplier like 'ZZT%'));

  -- ---------- privileges
  perform pg_temp.ck('selfcheck ok', (delivery_app_selfcheck()->>'ok')::boolean, delivery_app_selfcheck()::text);
  perform pg_temp.ck('selfcheck now covers order_ functions', position($x$p.proname like 'order\_%'$x$ in pg_get_functiondef('public.delivery_app_selfcheck()'::regprocedure)) > 0);
  perform pg_temp.ck('no anon/authenticated on order functions', not exists (select 1 from pg_proc p where p.pronamespace = 'public'::regnamespace and p.proname like 'order\_%'
                     and (has_function_privilege('anon', p.oid, 'execute') or has_function_privilege('authenticated', p.oid, 'execute'))));
  perform pg_temp.ck('service_role executes order functions', not exists (select 1 from pg_proc p where p.pronamespace = 'public'::regnamespace and p.proname like 'order\_%'
                     and not has_function_privilege('service_role', p.oid, 'execute')));
  perform pg_temp.ck('no anon/authenticated on new tables and view', not has_table_privilege('anon', 'order_requests', 'select') and not has_table_privilege('authenticated', 'order_requests', 'select')
                     and not has_table_privilege('anon', 'order_request_ops', 'select') and not has_table_privilege('anon', 'v_order_requests', 'select'));
  perform pg_temp.ck('RLS on new tables', (select bool_and(relrowsecurity) from pg_class where oid in ('order_requests'::regclass, 'order_request_ops'::regclass)));
  perform pg_temp.ck('backup row written once', (select count(*) from function_backup where label = 'pre-ordering-v1-2026-11-30') = 1);
  perform pg_temp.ck('post-migration selfcheck recorded exactly', (select definition from function_backup where label = 'post-ordering-v1-2026-11-30')
                     = pg_get_functiondef('public.delivery_app_selfcheck()'::regprocedure));
  perform pg_temp.ck('no anon on order_request_add_ops', not has_table_privilege('anon', 'order_request_add_ops', 'select'));
end $T$;

do $$ begin
  raise exception 'OV-RESULTS %', (select jsonb_build_object('passed', count(*) filter (where ok), 'failed', count(*) filter (where not ok),
    'failures', coalesce(jsonb_agg(jsonb_build_object('n', n, 'name', name, 'detail', left(detail, 600)) order by n) filter (where not ok), '[]')) from ov_t);
end $$;
