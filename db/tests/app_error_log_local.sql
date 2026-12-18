\set ON_ERROR_STOP 1
-- Local check of 20270113_app_error_log (throwaway PG 16, synthetic rows only). Run on an EMPTY database:
--   createdb ael && psql -X -q -d ael -f db/tests/app_error_log_local.sql
--   then: psql -X -q -d ael -f db/migrations/20270113_app_error_log.sql   (must fail: 'already applied')
-- Uses the real owner_attention() from 20270108 and a stand-in v_pipeline_health with the live view's outer shape
-- (a core block, UNION ALL extra checks, ORDER BY 1).
do $$ begin create role anon; exception when duplicate_object then null; end $$;
do $$ begin create role authenticated; exception when duplicate_object then null; end $$;
do $$ begin create role service_role; exception when duplicate_object then null; end $$;
create table public.app_config (key text primary key, value text not null, note text, updated_at timestamptz default now());
create table public.function_backup (id bigserial primary key, label text, fn_name text, signature text, definition text, captured_at timestamptz);
create table public.stock_items (id bigint primary key, name text);
create table public.supplier_claims (id bigserial, supplier text, description text, kind text, status text, reported_at timestamptz);
create table public.delivery_tasks (id bigserial, supplier text, kind text, status text, info jsonb, created_at timestamptz);
create table public.retail_price_proposal (id bigserial, status text, detected_at timestamptz);
create table public.square_poll_log (id bigserial, ran_at timestamptz, status text, partial boolean default false, dry_run boolean default false);
create table public.square_orders (square_order_id text primary key, state text, created_at timestamptz);
create table public.square_order_lines (square_order_id text, line_uid text, total_cents bigint);
create table public.stock_ledger (id bigserial, stock_item_id bigint, qty_base numeric, movement_type text, occurred_at timestamptz);
create table public.health_src (sort int, check_name text, detail text, status text, metric numeric);
insert into public.health_src select g, 'Check ' || g, 'detail ' || g, case when g = 20 then 'warn' else 'ok' end, g from generate_series(1, 19) g;
create view public.v_pipeline_health as
 select core.sort, core.check_name, core.detail, core.status, core.metric
   from (select sort, check_name, detail, status, metric from public.health_src order by sort) core
 union all select 20, 'Invoice reader queue', 'nothing stuck', 'ok', 0::numeric
 union all select 21, 'Delivery jobs (staff app)', 'none', 'ok', 0::numeric
 order by 1;
create table public.stub_aged (j jsonb);
insert into public.stub_aged values ('{"days":4,"jobs":[],"total":0}');
create function public.delivery_aged_jobs(p_days int, p_now timestamptz) returns jsonb language sql stable as $f$ select j from public.stub_aged $f$;
create schema cron;
create table cron.job (jobid int primary key, jobname text, active boolean default true);
create table cron.job_run_details (jobid int, status text, start_time timestamptz);
insert into public.square_poll_log (ran_at, status) values (now() - interval '5 minutes', 'ok');
\ir ../migrations/20270108_owner_attention.sql
-- a stand-in engine_health with the live alert rule for pipeline rows
create function public.engine_health() returns jsonb language plpgsql stable as $f$
declare v_pipeline jsonb; v_reasons text[] := '{}';
begin
  select coalesce(jsonb_agg(jsonb_build_object('check', check_name, 'status', status, 'detail', detail) order by sort), '[]') into v_pipeline
    from v_pipeline_health where status <> 'ok';
  if exists (select 1 from jsonb_array_elements(v_pipeline) p where p->>'status' in ('alert','fail')) then
    v_reasons := array_append(v_reasons, (select string_agg(p->>'check' || ': ' || (p->>'detail'), '; ') from jsonb_array_elements(v_pipeline) p where p->>'status' in ('alert','fail')));
  end if;
  return jsonb_build_object('alert', cardinality(v_reasons) > 0, 'reasons', to_jsonb(v_reasons));
end $f$;
create table public.pre_rows as select * from public.v_pipeline_health;
create table public.pre_oa as select pg_get_functiondef('public.owner_attention(timestamptz)'::regprocedure) d;
create table public.pre_view as select pg_get_viewdef('public.v_pipeline_health'::regclass, true) d;

\ir ../migrations/20270113_app_error_log.sql

\echo == shape
do $$ begin
  assert (select count(*) from public.v_pipeline_health) = (select count(*) from public.pre_rows) + 1, 'one new row';
  assert not exists (select * from public.v_pipeline_health where sort <> 22 except all select * from public.pre_rows)
     and not exists (select * from public.pre_rows except all select * from public.v_pipeline_health where sort <> 22), 'checks 1-21 identical';
  assert (select status || '|' || detail || '|' || metric from public.v_pipeline_health where sort = 22) = 'ok|No staff app errors in 24h|0', 'empty check 22';
  assert (select value from public.app_config where key = 'app_error_alerts') = 'off', 'alerts start off';
  assert (select count(*) from public.function_backup where label = 'pre-app-error-log-2026-12-18') = 2, 'backups saved';
  assert pg_get_functiondef('public.owner_attention(timestamptz)'::regprocedure)
       = replace((select d from public.pre_oa), $o$'Weather job failures (since last success)')$o$, $o$'Weather job failures (since last success)', 'Staff app errors')$o$), 'owner_attention changed in one place only';
  raise notice 'pass: shape, checks 1-21 identical, backups, owner_attention one change';
end $$;

\echo == one row per error per hour; count adds up
do $$ begin
  assert public.log_app_error('server', '/receipts/:id/submit', 500, 'PGRST301: boom', 'v53') = 'logged';
  assert public.log_app_error('server', '/receipts/:id/submit', 500, 'PGRST301: boom', 'v53') = 'logged';
  assert (select count(*) from public.app_error_log) = 1 and (select count from public.app_error_log) = 2, 'same error again adds to count';
  assert public.log_app_error('server', '/receipts/:id/submit', 503, 'PGRST301: boom', 'v53') = 'logged';
  assert (select count(*) from public.app_error_log) = 2, 'different status is a different row';
  assert public.log_app_error('bogus', '/x', 500, 'x', 'v53') = 'ignored' and (select count(*) from public.app_error_log) = 2, 'unknown source ignored';
  raise notice 'pass: upsert per fingerprint and hour';
end $$;

\echo == cleaning (database side)
do $$ declare m text; begin
  perform public.log_app_error('server', '/notes', 500, 'duplicate key value violates unique constraint "shift_notes_pkey" Key (created_by)=(Fern Smith) ring 0412 345 678 at https://x.example/p?key=abc123 token tok_TEST0000aaaa1111bbbb2222 mail fern@example.com said ''Hello there'' "Fern Smith"', 'v53');
  select message into m from public.app_error_log where route = '/notes';
  assert m not like '%Fern%' and m not like '%0412%' and m not like '%abc123%' and m not like '%example%' and m not like '%tok_TEST%' and m not like '%Hello%', m;
  assert m like '%"shift_notes_pkey"%', 'identifiers kept: ' || m;
  assert length(public.app_error_clean(repeat('x ', 400))) <= 300, 'max 300';
  assert public.app_error_clean($m$TypeError: can't read 'qty' of null, name 'Fern Smith'$m$) = $m$TypeError: can't read 'qty' of null, name '…'$m$, public.app_error_clean($m$TypeError: can't read 'qty' of null, name 'Fern Smith'$m$);
  assert public.app_error_clean('invalid input syntax for type integer: "12abc"') = 'invalid input syntax for type integer: "…"';
  raise notice 'pass: key, phone, query string, email, values removed: %', m;
end $$;

\echo == 90-day keep
do $$ begin
  insert into public.app_error_log (hour_at, first_at, last_at, source, route, status, message, fingerprint)
  values (now() - interval '91 days', now() - interval '91 days', now() - interval '91 days', 'server', '/old', 500, 'old', 'old');
  perform public.log_app_error('server', '/today', 500, 'x', 'v53');
  assert not exists (select 1 from public.app_error_log where fingerprint = 'old'), 'rows over 90 days removed';
  raise notice 'pass: old rows removed as it goes';
end $$;

\echo == page/network cap: 50 new fingerprints an hour
do $$ declare i int; r text; begin
  for i in 1..55 loop r := public.log_app_error(case when i % 2 = 0 then 'page' else 'network' end, '/today', null, 'err ' || repeat('z', i), 'page'); end loop;
  assert (select count(*) from public.app_error_log where source in ('page', 'network')) = 50, 'capped at 50';
  assert public.log_app_error('page', '/today', null, 'err ' || repeat('z', 2), 'page') = 'logged', 'a known fingerprint still counts';
  assert public.log_app_error('page', '/today', null, 'brand new', 'page') = 'capped';
  assert public.log_app_error('server', '/today', 500, 'server after cap', 'v53') = 'logged', 'server not capped';
  delete from public.app_error_log;
  raise notice 'pass: cap';
end $$;

\echo == health check 22 rules (network left out; alert capped while off)
do $$ declare r record; begin
  perform public.log_app_error('network', '/today', null, 'Load failed', 'page', 50);
  perform public.log_app_error('server', '/today', 500, 'a', 'v53'); perform public.log_app_error('server', '/notes', 500, 'b', 'v53');
  select * into r from public.v_pipeline_health where sort = 22;
  assert r.status = 'ok' and r.metric = 2, 'two errors ok (network ignored): ' || row_to_json(r)::text;
  perform public.log_app_error('server', '/calendar', 500, 'c', 'v53');
  select * into r from public.v_pipeline_health where sort = 22;
  assert r.status = 'warn' and r.detail like '3 error(s) in 24h, worst: %', row_to_json(r)::text;
  perform public.log_app_error('server', '/receipts/:id/submit', 500, 'd', 'v53', 5);
  select * into r from public.v_pipeline_health where sort = 22;
  assert r.status = 'warn' and r.detail = '8 error(s) in 24h, worst: sending a delivery (5) (alerts off until Josh switches them on)', row_to_json(r)::text;
  assert (public.engine_health()->>'alert')::boolean = false, 'no watchdog alert while off';
  assert exists (select 1 from jsonb_array_elements(public.owner_attention()->'automations'->'items') i where i->>'what' = 'Staff app errors'), 'shows on Josh tab';
  update public.app_config set value = 'on' where key = 'app_error_alerts';
  select * into r from public.v_pipeline_health where sort = 22;
  assert r.status = 'alert' and r.detail = '8 error(s) in 24h, worst: sending a delivery (5)', row_to_json(r)::text;
  assert (public.engine_health()->'reasons'->>0) like '%Staff app errors: 8 error(s) in 24h%', 'reaches engine_health reasons';
  update public.app_config set value = 'off' where key = 'app_error_alerts';
  delete from public.app_error_log;
  perform public.log_app_error('server', '/x' || g, 500, 'e', 'v53') from generate_series(1, 15) g;
  update public.app_config set value = 'on' where key = 'app_error_alerts';
  assert (select status from public.v_pipeline_health where sort = 22) = 'alert', '15 in all is alert';
  update public.app_config set value = 'off' where key = 'app_error_alerts';
  delete from public.app_error_log;
  raise notice 'pass: ok / warn / alert, capped at warn while off, engine_health and owner_attention';
end $$;

\echo == privileges
do $$ begin
  assert not has_table_privilege('anon', 'public.app_error_log', 'select') and not has_table_privilege('authenticated', 'public.app_error_log', 'insert');
  assert not has_function_privilege('anon', 'public.log_app_error(text,text,integer,text,text,integer)', 'execute');
  assert not has_function_privilege('authenticated', 'public.log_app_error(text,text,integer,text,text,integer)', 'execute');
  assert has_function_privilege('service_role', 'public.log_app_error(text,text,integer,text,text,integer)', 'execute');
  assert (select relrowsecurity from pg_class where oid = 'public.app_error_log'::regclass);
  raise notice 'pass: anon/authenticated locked out, service_role may log';
end $$;
set role anon;
do $$ begin
  begin perform 1 from public.app_error_log; raise exception 'anon read the table'; exception when insufficient_privilege then null; end;
  begin perform public.log_app_error('server', '/x', 500, 'x', 'x'); raise exception 'anon ran the function'; exception when insufficient_privilege then null; end;
  raise notice 'pass: anon refused at run time';
end $$;
reset role;

\echo == rollback restores, re-apply works (re-run refusal: see the header of this file)
\ir ../rollback/20270113_app_error_log_rollback.sql
do $$ begin
  assert to_regclass('public.app_error_log') is null and to_regprocedure('public.log_app_error(text,text,integer,text,text,integer)') is null;
  assert pg_get_viewdef('public.v_pipeline_health'::regclass, true) = (select d from public.pre_view), 'view restored exactly';
  assert pg_get_functiondef('public.owner_attention(timestamptz)'::regprocedure) = (select d from public.pre_oa), 'owner_attention restored exactly';
  assert not exists (select 1 from public.app_config where key = 'app_error_alerts');
  raise notice 'pass: rollback restores view and owner_attention byte for byte';
end $$;
delete from public.function_backup;
\ir ../migrations/20270113_app_error_log.sql
do $$ begin assert (select count(*) from public.v_pipeline_health where sort = 22) = 1; raise notice 'pass: re-applies after rollback'; end $$;
