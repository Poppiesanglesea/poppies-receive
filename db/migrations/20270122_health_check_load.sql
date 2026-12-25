-- 20270122_health_check_load (22 Dec 2026, Claude; Josh: harden the app and Supabase). APPLIED 22 Dec 2026, ~8:52 am
-- Melbourne, on Josh's yes (live migration health_check_load, same SQL with a 5 s lock timeout added).
-- The database has crashed and restarted 6 times since 16 Dec. Five of the six line up with something running the full
-- health check (v_pipeline_health: 1,844 plan nodes, ~109 MB just to plan): the 4:32 pm and 7:51 am scheduled checks,
-- and Claude's own query on 22 Dec. nightly_close also ran it inside its own transaction (crashes 22 and 23 Nov at
-- 6:05 am), so a crash there threw away the night's pricing and write-offs too.
-- Change: the full check runs once a day, on its own, and everything else reads the saved result.
--   1. v_pipeline_health is renamed v_pipeline_health_live (the heavy one, unchanged; don't query it by hand).
--   2. New light v_pipeline_health, same columns: checks 1-18 from the newest saved run; 'Xero sync', 'Invoice reader
--      queue' and 'Delivery jobs (staff app)' still live, because they are cheap and the Josh tab uses them. If the saved
--      run is over 30 hours old it adds an 'alert' row, so old results can't pass as current.
--   3. pipeline_health_capture() saves a full run; cron job pipeline-health-capture, 19:12 UTC (6:12 am Melbourne in
--      summer), after nightly_close (6:05) and before owner_push_health (6:15). Only one can run at a time.
--   4. nightly_close no longer runs the check.
--   5. order-sheet-snapshot moves off :00/:20/:40 (where up to six jobs start together) to :08/:28/:48.
-- Trade-off: checks 1-18 are as at 6:12 am, not to the minute. engine_health, owner_attention and
-- v_pipeline_health_trend need no edit. PRs 61 and 103 add checks to v_pipeline_health: they must target
-- v_pipeline_health_live once this is in.
-- Backs up nightly_close as 'pre-health-load-2026-12-22'. Rollback: db/rollback/20270122_health_check_load_rollback.sql
begin;
do $$ begin
  if to_regclass('public.v_pipeline_health_live') is not null then raise exception '20270122 already applied'; end if;
end $$;

insert into public.function_backup (label, fn_name, signature, definition)
select 'pre-health-load-2026-12-22', p.proname, pg_get_function_identity_arguments(p.oid), pg_get_functiondef(p.oid)
  from pg_proc p where p.oid = 'public.nightly_close()'::regprocedure
   and not exists (select 1 from public.function_backup b where b.label = 'pre-health-load-2026-12-22');

-- the trend view follows a rename by itself, so keep its text and rebuild it on the light view
create temp table _trend on commit drop as
  select pg_get_viewdef('public.v_pipeline_health_trend'::regclass, true) as def;
drop view public.v_pipeline_health_trend;
alter view public.v_pipeline_health rename to v_pipeline_health_live;
comment on view public.v_pipeline_health_live is
  'HEAVY: has crashed the database. Only pipeline_health_capture() should read this. Use v_pipeline_health.';
create index if not exists pipeline_health_log_captured_idx on public.pipeline_health_log (captured_at desc);

create view public.v_pipeline_health as
with last_run as (select max(captured_at) as at from public.pipeline_health_log),
saved as (
  select row_number() over (order by l.id)::int as sort, l.check_name, l.detail, l.status, l.metric
    from public.pipeline_health_log l, last_run r
   where l.captured_at = r.at)
select s.sort, s.check_name, s.detail, s.status, s.metric from saved s
 where s.check_name not in ('Xero sync', 'Invoice reader queue', 'Delivery jobs (staff app)')
union all
select 0, 'Health check itself', case when r.at is null then 'No saved health check'
         else 'Last full health check ran ' || to_char(r.at at time zone 'Australia/Melbourne', 'Dy DD Mon HH24:MI') end,
       'alert', null::numeric
  from last_run r where r.at is null or r.at < now() - interval '30 hours'
union all
select 19, 'Xero sync',
       case when xs.n = 0 then 'Xero sync has not run yet'
         else 'Last successful 3-hourly sync ' || to_char(xs.oldest_ok at time zone 'Australia/Melbourne', 'Dy DD Mon HH24:MI')
              || coalesce(' · failing: ' || xs.bad, '') || ' · Xero connection last refreshed '
              || coalesce(to_char(xo.upd at time zone 'Australia/Melbourne', 'DD Mon'), 'never')
              || ' (lapses after ~60 days unused; re-connect with xero_connect_link())' end,
       case when xs.n = 0 or xs.bad is not null or xs.oldest_ok < now() - interval '7 hours'
              or xo.upd is null or xo.upd < now() - interval '7 days' then 'warn' else 'ok' end,
       round(extract(epoch from now() - xs.oldest_ok) / 3600.0, 1)
  from (select count(*) as n, min(s.last_ok_at) as oldest_ok,
               string_agg(s.entity || ' ' || coalesce(s.last_status, '?'), ', ') filter (where s.last_status is distinct from 'ok') as bad
          from public.xero_sync_state s) xs,
       (select max(o.updated_at) as upd from public.xero_oauth o) xo
union all
select 20, 'Invoice reader queue',
       case when q.n = 0 then 'Nothing stuck in the invoice reader queue'
         else q.n || ' stuck: ' || q.stale_received || ' waiting >2h, ' || q.old_held || ' held >3 days, ' || q.errs || ' errors' end,
       case when q.n = 0 then 'ok' else 'warn' end, q.n::numeric
  from (select a as stale_received, b as old_held, c as errs, a + b + c as n from (
          select count(*) filter (where status in ('received', 'extracted') and updated_at < now() - interval '2 hours') as a,
                 count(*) filter (where status = 'held' and updated_at < now() - interval '3 days') as b,
                 count(*) filter (where status = 'error' and updated_at > now() - interval '7 days') as c
            from public.invoice_ingest_queue) z) q
union all
select 21, 'Delivery jobs (staff app)',
       case when q.n = 0 then 'No delivery jobs over a day old'
         else q.n || ' delivery job(s) over a day old: ' || q.staff || ' for staff (tags/counts), ' || q.josh
              || ' price decision(s) for Josh, ' || q.newp || ' new product(s) to set up' end,
       case when q.n = 0 then 'ok' else 'warn' end, q.n::numeric
  from (select count(*) filter (where t.status = 'open' and t.kind in ('tag', 'count')) as staff,
               count(*) filter (where t.status = 'open' and t.kind in ('hold', 'noprice', 'boxsize')) as josh,
               count(*) filter (where t.status = 'escalated' and u.resolved_at is null) as newp,
               count(*) filter (where t.status = 'open' or t.status = 'escalated' and u.resolved_at is null) as n
          from public.delivery_tasks t left join public.ingest_unmatched u on u.id = t.unmatched_id
         where t.created_at < now() - interval '24 hours' and not public.delivery_is_test(t.source_id)) q
order by 1;

do $$ begin
  execute 'create view public.v_pipeline_health_trend with (security_invoker = true) as ' || (select def from _trend);
end $$;
revoke all on public.v_pipeline_health, public.v_pipeline_health_trend, public.v_pipeline_health_live from public, anon, authenticated;

create or replace function public.pipeline_health_capture() returns integer
language plpgsql set search_path to 'public', 'extensions', 'pg_temp' as $$
declare n int;
begin
  if not pg_try_advisory_xact_lock(hashtext('pipeline_health_capture')) then return null; end if;
  insert into pipeline_health_log (check_name, status, metric, detail)
  select check_name, status, metric, detail from v_pipeline_health_live order by sort;
  get diagnostics n = row_count;
  return n;
end $$;
revoke all on function public.pipeline_health_capture() from public, anon, authenticated;

do $do$
declare d text; o1 text; o2 text;
begin
  d := pg_get_functiondef('public.nightly_close()'::regprocedure);
  o1 := $o$  insert into pipeline_health_log (check_name, status, metric, detail)
  select check_name, status, metric, detail from v_pipeline_health;
  get diagnostics v_health = row_count;
$o$;
  o2 := '| health checks=%s';
  if (length(d) - length(replace(d, o1, ''))) / length(o1) <> 1 or (length(d) - length(replace(d, o2, ''))) / length(o2) <> 1 then
    raise exception 'nightly_close has changed since this migration was written; not applied';
  end if;
  d := replace(d, o1, $n$  v_health := null;   -- 22 Dec 2026: the health check runs on its own at 6:12 am (pipeline_health_capture)
$n$);
  d := replace(d, o2, '| health checks=separate job%s');
  execute d;
end $do$;

select cron.schedule('pipeline-health-capture', '12 19 * * *', 'set statement_timeout = ''3min''; select public.pipeline_health_capture();');
select cron.alter_job((select jobid from cron.job where jobname = 'order-sheet-snapshot'), schedule := '8,28,48 0-10,18-23 * * *');
commit;
