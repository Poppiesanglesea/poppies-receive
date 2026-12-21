\set ON_ERROR_STOP 1
-- Local check of 20270122_health_check_load + rollback, and 20270123_leftover_grants. Synthetic rows, EMPTY database:
--   db/tests/run_health_check_load_local.sh
do $$ begin create role anon; exception when duplicate_object then null; end $$;
do $$ begin create role authenticated; exception when duplicate_object then null; end $$;
do $$ begin create role service_role; exception when duplicate_object then null; end $$;
create schema extensions; create schema cron;
create table cron.job (jobid serial primary key, jobname text unique, schedule text, command text);
insert into cron.job (jobname, schedule, command) values ('order-sheet-snapshot', '*/20 0-10,18-23 * * *', 'x');
create function cron.schedule(n text, s text, c text) returns bigint language sql as $f$ insert into cron.job (jobname, schedule, command) values (n, s, c) returning jobid $f$;
create function cron.unschedule(n text) returns boolean language sql as $f$ delete from cron.job where jobname = n returning true $f$;
create function cron.alter_job(job_id bigint, schedule text) returns void language sql as $f$ update cron.job set schedule = $2 where jobid = $1 $f$;
create table function_backup (label text, fn_name text, signature text, definition text);
create table pipeline_health_log (id bigserial primary key, captured_at timestamptz default now(), check_name text, status text, metric numeric, detail text);
create table engine_runs (id bigserial, ran_at timestamptz, notes text);
create table xero_sync_state (entity text, last_ok_at timestamptz, last_status text);
create table xero_oauth (updated_at timestamptz);
create table invoice_ingest_queue (status text, updated_at timestamptz);
create table delivery_tasks (id bigserial, status text, kind text, created_at timestamptz, unmatched_id bigint, source_id text);
create table ingest_unmatched (id bigint, resolved_at timestamptz);
create function delivery_is_test(s text) returns boolean language sql immutable as $f$ select coalesce(s like 'test%', false) $f$;
create function owner_push_ask_josh() returns trigger language plpgsql as $f$ begin return new; end $f$;
create function owner_push_new_product() returns trigger language plpgsql as $f$ begin return new; end $f$;
create function sweep_unmatched_mappable(b boolean) returns jsonb language sql as $f$ select '{}'::jsonb $f$;
create function bread_writeoff(i int, b boolean) returns jsonb language sql as $f$ select '{}'::jsonb $f$;
create function produce_retail_age_out(b boolean) returns jsonb language sql as $f$ select '{}'::jsonb $f$;
create function sync_guard(b boolean) returns jsonb language sql as $f$ select '{}'::jsonb $f$;
create function price_rules_scan(b boolean) returns jsonb language sql as $f$ select '{}'::jsonb $f$;
create function snapshot_menu_margin() returns int language sql as $f$ select 5 $f$;
-- the heavy view: counts how often it is really read
create sequence heavy_reads;
create view v_pipeline_health as
  select g.sort, case g.sort when 19 then 'Xero sync' when 20 then 'Invoice reader queue' when 21 then 'Delivery jobs (staff app)' else 'Check ' || g.sort end as check_name,
         'heavy detail ' || g.sort as detail, case when g.sort in (3, 19, 20, 21) then 'warn' else 'ok' end as status, g.sort::numeric as metric
    from (select generate_series(1, 21) as sort, nextval('heavy_reads') as r) g order by 1;
\ir ../../db/tests/local/health_check_trend_view.sql
\ir ../../db/tests/local/nightly_close_live_20261222.sql
create table before_def as select pg_get_functiondef('nightly_close()'::regprocedure) nc, pg_get_viewdef('v_pipeline_health'::regclass) h, pg_get_viewdef('v_pipeline_health_trend'::regclass) t;
insert into pipeline_health_log (captured_at, check_name, status, metric, detail) select now() - interval '6 days', check_name, status, 1, detail from v_pipeline_health;
insert into pipeline_health_log (captured_at, check_name, status, metric, detail) select now() - interval '2 hours', check_name, status, metric, 'saved ' || sort from v_pipeline_health;
insert into xero_sync_state values ('bills', now() - interval '1 hour', 'ok'); insert into xero_oauth values (now());
grant truncate, trigger, references on all tables in schema public to anon, authenticated;

\ir ../migrations/20270122_health_check_load.sql
select setval('heavy_reads', 1000);
do $$ declare n int; begin
  perform * from v_pipeline_health; perform * from v_pipeline_health_trend;
  assert (select last_value from heavy_reads) = 1000, 'the light views must not read the heavy one';
  select count(*) into n from v_pipeline_health; assert n = 21, 'all 21 checks: ' || n;
  assert (select array_agg(sort) from v_pipeline_health) = (select array_agg(g) from generate_series(1, 21) g), 'same numbers and order';
  assert (select detail from v_pipeline_health where sort = 3) = 'saved 3', 'saved result used';
  assert (select status from v_pipeline_health where check_name = 'Xero sync') = 'ok', 'Xero sync is live, not the saved warn';
  assert (select status from v_pipeline_health where check_name = 'Invoice reader queue') = 'ok', 'queue live';
  insert into invoice_ingest_queue values ('received', now() - interval '3 hours'), ('error', now() - interval '1 day'), ('booked', now());
  assert (select detail from v_pipeline_health where sort = 20) = '2 stuck: 1 waiting >2h, 0 held >3 days, 1 errors', (select detail from v_pipeline_health where sort = 20);
  insert into delivery_tasks (status, kind, created_at, source_id) values ('open','tag',now()-interval '2 days','a'),('open','hold',now()-interval '2 days','a'),('escalated','count',now()-interval '2 days','a'),('open','tag',now()-interval '2 days','test-1'),('open','tag',now(),'a');
  assert (select detail from v_pipeline_health where sort = 21) = '3 delivery job(s) over a day old: 1 for staff (tags/counts), 1 price decision(s) for Josh, 1 new product(s) to set up', 'jobs live';
  assert (select count(*) from v_pipeline_health_trend) = 21, 'trend works';
  assert (select reloptions::text from pg_class where relname = 'v_pipeline_health_trend') = '{security_invoker=true}', 'trend option kept';
  raise notice 'pass: light view, live checks, trend';
end $$;
do $$ begin
  perform nightly_close();
  assert (select last_value from heavy_reads) = 1000, 'nightly_close no longer reads the heavy view';
  assert (select notes from engine_runs) like '%| health checks=separate job', (select notes from engine_runs);
  assert pipeline_health_capture() = 21, 'capture saves 21';
  assert (select last_value from heavy_reads) > 1000, 'capture reads it';
  assert (select count(*) from v_pipeline_health) = 21 and (select detail from v_pipeline_health where sort = 3) = 'heavy detail 3', 'newest run shown';
  assert (select schedule from cron.job where jobname = 'order-sheet-snapshot') = '8,28,48 0-10,18-23 * * *' and (select count(*) from cron.job) = 2, 'jobs';
  assert not has_table_privilege('anon', 'v_pipeline_health', 'select') and not has_function_privilege('anon', 'pipeline_health_capture()', 'execute'), 'anon shut out';
  update pipeline_health_log set captured_at = captured_at - interval '31 hours';
  assert (select status from v_pipeline_health where check_name = 'Health check itself') = 'alert', 'old results raise an alert';
  raise notice 'pass: nightly close, capture, jobs, stale alert';
end $$;
delete from pipeline_health_log;
do $$ begin
  assert (select detail from v_pipeline_health where sort = 0) = 'No saved health check', 'empty log is an alert, not all clear';
  raise notice 'pass: no saved run is an alert';
end $$;
\ir ../rollback/20270122_health_check_load_rollback.sql
do $$ begin
  assert (select nc from before_def) = pg_get_functiondef('nightly_close()'::regprocedure), 'nightly_close byte for byte';
  assert (select h from before_def) = pg_get_viewdef('v_pipeline_health'::regclass) and (select t from before_def) = pg_get_viewdef('v_pipeline_health_trend'::regclass), 'views back';
  assert to_regprocedure('pipeline_health_capture()') is null and (select count(*) from cron.job) = 1 and (select schedule from cron.job) = '*/20 0-10,18-23 * * *', 'jobs back';
  raise notice 'pass: rollback';
end $$;
