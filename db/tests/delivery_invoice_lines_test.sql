-- Test for migrations/20261130_delivery_invoice_lines.sql (30 Nov 2026). Synthetic fixtures; one transaction, rolled back.
-- Local: psql -v ON_ERROR_STOP=1 -1 -d <scratch db built from tests/local/ordering_base.sql> -f this file
-- (db/tests/run_delivery_lines_local.sh does that). Ends with a raise 'DL-RESULTS {...}' so nothing is kept.
\ir ../migrations/20261130_delivery_invoice_lines.sql
create temp table dl_t (n serial, name text, ok boolean, detail text) on commit drop;
create function pg_temp.ck(p_name text, p_ok boolean, p_detail text default null) returns void language sql
  as $$ insert into dl_t (name, ok, detail) values (p_name, coalesce(p_ok, false), p_detail) $$;
do $T$
declare i1 bigint; v jsonb; s jsonb;
begin
  insert into stock_items (name, department, count_unit) values ('DLT Honey', 'Grocer', 'each') returning id into i1;
  insert into invoice_lines (source_id, line_no, supplier, invoice_number, invoice_date, department, description, unit, qty,
                             unit_price_ex_gst, line_total_ex_gst, booked, stock_item_id) values
    ('DLT-1', 1, 'DLT Supplier', '100', date '2026-11-30', 'Grocer', 'Honey 500g', 'each', 6, 5.00, 30.00, true, i1),
    ('DLT-1', 2, 'DLT Supplier', '100', date '2026-11-30', 'Grocer', 'Oats 1kg', 'each', 2, 4.00, 8.00, false, null),
    ('DLT-1', 3, 'DLT Supplier', '100', date '2026-11-30', 'Garden', 'Pot', 'each', 1, 2.50, 2.50, false, null),
    ('DLT-1', 4, 'DLT Supplier', '100', date '2026-11-30', 'Cafe', 'Milk', 'L', 10, 1.20, 12.00, true, null),
    ('DLT-2', 1, 'DLT Supplier', '101', date '2026-11-30', 'Cafe', 'Milk', 'L', 10, 1.20, 12.00, true, null);
  insert into ingest_unmatched (supplier, description, source_tag, resolved_at) values
    ('DLT Supplier', 'Oats 1kg [UNRESOLVED UNIT: bag]', 'invoice:DLT-1', null),
    ('DLT Supplier', 'Pot', 'invoice:DLT-1', now()),          -- resolved: not waiting
    ('DLT Supplier', 'Oats 1kg', 'invoice:DLT-1', null);      -- a second unresolved row for the same line: no duplicate line
  insert into delivery_tasks (source_id, kind, status) values ('DLT-1', 'tag', 'open'), ('DLT-1', 'count', 'open'), ('DLT-1', 'tag', 'done');

  s := delivery_invoice_lines('DLT-1', false);
  v := delivery_invoice_lines('DLT-1', true);
  perform pg_temp.ck('header', s->>'supplier' = 'DLT Supplier' and s->>'invoice_number' = '100' and s->>'invoice_date' = '2026-11-30', s::text);
  perform pg_temp.ck('retail lines only, in line order (Cafe left out)', jsonb_array_length(s->'lines') = 3
                     and (select array_agg(x->>'description' order by o) from jsonb_array_elements(s->'lines') with ordinality e(x, o)) = array['Honey 500g', 'Oats 1kg', 'Pot']);
  perform pg_temp.ck('booked line names its product', s->'lines'->0->>'status' = 'booked' and s->'lines'->0->>'stock_name' = 'DLT Honey'
                     and (s->'lines'->0->>'stock_item_id')::bigint = i1);
  perform pg_temp.ck('waiting line (unresolved unit suffix ignored)', s->'lines'->1->>'status' = 'waiting' and s->'lines'->1->'stock_name' = 'null'::jsonb);
  perform pg_temp.ck('resolved unmatched is not waiting', s->'lines'->2->>'status' = 'not_booked');
  perform pg_temp.ck('open jobs counted once each (no join duplication)', (s->>'open_jobs')::int = 2);
  perform pg_temp.ck('qty and unit', (s->'lines'->0->>'qty')::numeric = 6 and s->'lines'->0->>'unit' = 'each');
  perform pg_temp.ck('staff: no cost keys anywhere', not (s ? 'total_ex')
                     and not exists (select 1 from jsonb_array_elements(s->'lines') x where x ? 'unit_price_ex_gst' or x ? 'line_total_ex_gst'), s::text);
  perform pg_temp.ck('staff default is no costs', not (delivery_invoice_lines('DLT-1') ? 'total_ex'));
  perform pg_temp.ck('owner: line costs and retail total', (v->'lines'->0->>'unit_price_ex_gst')::numeric = 5
                     and (v->'lines'->0->>'line_total_ex_gst')::numeric = 30 and (v->>'total_ex')::numeric = 40.50, v::text);
  perform pg_temp.ck('café-only invoice -> null', delivery_invoice_lines('DLT-2', true) is null);
  perform pg_temp.ck('unknown invoice -> null', delivery_invoice_lines('nope', true) is null);
  perform pg_temp.ck('selfcheck ok (covers delivery_ functions)', (delivery_app_selfcheck()->>'ok')::boolean, delivery_app_selfcheck()::text);
  perform pg_temp.ck('anon/authenticated cannot execute', not has_function_privilege('anon', 'delivery_invoice_lines(text,boolean)', 'execute')
                     and not has_function_privilege('authenticated', 'delivery_invoice_lines(text,boolean)', 'execute'));
  perform pg_temp.ck('service_role can execute', has_function_privilege('service_role', 'delivery_invoice_lines(text,boolean)', 'execute'));
  perform pg_temp.ck('read-only (STABLE)', (select provolatile = 's' from pg_proc where oid = 'delivery_invoice_lines(text,boolean)'::regprocedure));
end $T$;
\ir ../rollback/20261130_delivery_invoice_lines_rollback.sql
select pg_temp.ck('rollback drops the function', to_regprocedure('public.delivery_invoice_lines(text,boolean)') is null);
do $$ begin
  raise exception 'DL-RESULTS %', (select jsonb_build_object('passed', count(*) filter (where ok), 'failed', count(*) filter (where not ok),
    'failures', coalesce(jsonb_agg(jsonb_build_object('n', n, 'name', name, 'detail', left(detail, 400)) order by n) filter (where not ok), '[]')) from dl_t);
end $$;
