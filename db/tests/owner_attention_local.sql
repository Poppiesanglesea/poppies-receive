\set ON_ERROR_STOP 1
-- Local check of 20270108_owner_attention (throwaway PG 16, synthetic rows only). Run on an EMPTY database:
--   createdb oa && psql -X -q -d oa -f db/tests/owner_attention_local.sql
do $$ begin create role anon; exception when duplicate_object then null; end $$;
do $$ begin create role authenticated; exception when duplicate_object then null; end $$;
do $$ begin create role service_role; exception when duplicate_object then null; end $$;
create table public.stock_items (id bigint primary key, name text);
create table public.supplier_claims (id bigserial, supplier text, description text, kind text, status text, reported_at timestamptz);
create table public.delivery_tasks (id bigserial, supplier text, kind text, status text, info jsonb, created_at timestamptz);
create table public.retail_price_proposal (id bigserial, status text, detected_at timestamptz);
create table public.square_poll_log (id bigserial, ran_at timestamptz, status text, partial boolean default false, dry_run boolean default false);
create table public.square_orders (square_order_id text primary key, state text, created_at timestamptz);
create table public.square_order_lines (square_order_id text, line_uid text, total_cents bigint);
create table public.stock_ledger (id bigserial, stock_item_id bigint, qty_base numeric, movement_type text, occurred_at timestamptz);
create table public.v_pipeline_health (check_name text, status text, detail text);
create table public.stub_aged (j jsonb);
create function public.delivery_aged_jobs(p_days int, p_now timestamptz) returns jsonb language sql stable as $f$ select j from public.stub_aged $f$;
create schema cron;
create table cron.job (jobid int primary key, jobname text, active boolean default true);
create table cron.job_run_details (jobid int, status text, start_time timestamptz);
\ir ../migrations/20270108_owner_attention.sql

\echo == empty sources read as all clear, a missing aged function reads as unavailable
insert into public.stub_aged values ('{"days":4,"jobs":[],"total":0}');
insert into public.square_poll_log (ran_at, status) values (now() - interval '5 minutes', 'ok');
do $$ declare r jsonb := public.owner_attention(); begin
  assert r->'claims'->>'state' = 'ok' and r->'pricing'->>'state' = 'ok' and r->'overdue'->>'state' = 'ok'
     and r->'automations'->>'state' = 'ok' and r->'unusual'->>'state' = 'ok', 'all ok: ' || r::text;
  raise notice 'pass: all clear';
end $$;
alter function public.delivery_aged_jobs(int, timestamptz) rename to delivery_aged_jobs_x;
do $$ declare r jsonb := public.owner_attention(); begin
  assert r->'overdue'->>'state' = 'unavailable' and r->'overdue'->>'count' is null, 'missing source is unavailable: ' || (r->'overdue')::text;
  assert r->'claims'->>'state' = 'ok', 'others unaffected';
  raise notice 'pass: failed source is unavailable, not all clear';
end $$;
alter function public.delivery_aged_jobs_x(int, timestamptz) rename to delivery_aged_jobs;

\echo == each section raises its own items
insert into public.supplier_claims (supplier, description, kind, status, reported_at) values
  ('Test Co', 'Short 2 boxes', 'short', 'open', now() - interval '3 days'), ('Test Co', 'Old', 'damaged', 'closed', now() - interval '9 days');
insert into public.delivery_tasks (supplier, kind, status, info, created_at) values
  ('Test Co', 'hold', 'open', '{"name":"Test jam"}', now() - interval '2 days'), ('Test Co', 'tag', 'open', '{"name":"Not pricing"}', now()),
  ('Test Co', 'noprice', 'closed', '{}', now());
insert into public.retail_price_proposal (status, detected_at) values ('pending', now() - interval '5 days'), ('pending', now()), ('applied', now() - interval '9 days');
update public.stub_aged set j = '{"days":4,"total":2,"jobs":[{"id":5,"kind":"tag","name":"Celery","supplier":"Veg Co","age_days":10,"source_id":"s1"},{"id":6,"kind":"count","name":"Beets","supplier":"Veg Co","age_days":5,"source_id":"s2"}]}';
insert into cron.job values (1, 'nightly_close', true), (2, 'xero_sync', true), (3, 'old_off', false);
insert into cron.job_run_details values (1, 'failed', now() - interval '2 hours'), (2, 'failed', now() - interval '5 hours'),
  (2, 'succeeded', now() - interval '1 hour'), (3, 'failed', now() - interval '1 hour');
insert into public.v_pipeline_health values ('Xero sync', 'warn', 'Xero connection lapsed'), ('Delivery jobs (staff app)', 'warn', 'dup'),
  ('Pricing engine', 'warn', 'dup'), ('Negative on-hand', 'warn', 'not an automation');
do $$ declare r jsonb := public.owner_attention(); a text; begin
  assert (r->'claims'->>'count')::int = 1 and r->'claims'->'items'->0->>'age_days' = '3', 'claims ' || (r->'claims')::text;
  assert (r->'pricing'->>'count')::int = 1 and (r->'pricing'->>'engine_pending_over_3_days')::int = 1, 'pricing ' || (r->'pricing')::text;
  assert (r->'overdue'->>'count')::int = 2 and r->'overdue'->'items'->0->>'what' = 'Celery', 'overdue';
  a := (r->'automations'->'items')::text;
  assert (r->'automations'->>'count')::int = 2 and a ~ 'nightly_close' and a ~ 'Xero sync' and a !~ 'xero_sync' and a !~ 'old_off'
     and a !~ 'Delivery jobs' and a !~ 'Pricing engine' and a !~ 'Negative', 'automations dedupe: ' || a;
  raise notice 'pass: claims, pricing, overdue, automations (latest run only, no duplicate health rows)';
end $$;
update public.square_poll_log set ran_at = now() - interval '3 hours';
do $$ begin assert (public.owner_attention()->'automations'->'items')::text ~ 'Square sales sync'; raise notice 'pass: stale Square sync flagged'; end $$;

\echo == unusual sales and stock
create function pg_temp.mel(days int, hh int) returns timestamptz language sql as $f$
  select (((now() at time zone 'Australia/Melbourne')::date - days)::timestamp + make_interval(hours => hh)) at time zone 'Australia/Melbourne' $f$;
insert into public.square_orders select 'o' || d, 'COMPLETED', pg_temp.mel(d, 11) from unnest(array[1, 8, 15, 22, 29]) d;
insert into public.square_order_lines select 'o' || d, 'a', case when d = 1 then 20000 else 100000 end from unnest(array[1, 8, 15, 22, 29]) d;
update public.square_poll_log set ran_at = now() - interval '2 days';
do $$ declare r jsonb := public.owner_attention(); begin
  assert (r->'unusual'->>'sales_checked')::boolean = false and r->'unusual'->>'state' = 'ok', 'stale sync: sales not judged';
  raise notice 'pass: sales not judged without today''s sync';
end $$;
update public.square_poll_log set ran_at = now() - interval '5 minutes';
insert into public.stock_items values (1, 'Test oats'), (2, 'Never sold');
insert into public.stock_ledger (stock_item_id, qty_base, movement_type, occurred_at)
  select 1, -2, 'sale', now() - make_interval(days => d) from generate_series(1, 28) d;
insert into public.stock_ledger (stock_item_id, qty_base, movement_type, occurred_at) values
  (1, -40, 'waste', now() - interval '3 hours'), (1, -5, 'adjustment', now() - interval '3 hours'), (2, -99, 'waste', now() - interval '1 hour');
do $$ declare r jsonb := public.owner_attention(); a text := (r->'unusual'->'items')::text; begin
  assert (r->'unusual'->>'sales_checked')::boolean and a ~ 'Square sales yesterday' and a ~ '"yesterday_cents": 20000', 'sales ' || a;
  assert a ~ 'Test oats' and a ~ 'waste of 40' and a !~ 'adjustment of 5' and a !~ 'Never sold', 'stock ' || a;
  raise notice 'pass: unusual sales and stock';
end $$;

\echo == privileges and re-run
set role anon;
\set ON_ERROR_STOP 0
select public.owner_attention();
reset role;
\ir ../migrations/20270108_owner_attention.sql
\set ON_ERROR_STOP 1
\ir ../rollback/20270108_owner_attention_rollback.sql
do $$ begin assert to_regprocedure('public.owner_attention(timestamptz)') is null; raise notice 'pass: rollback'; end $$;
