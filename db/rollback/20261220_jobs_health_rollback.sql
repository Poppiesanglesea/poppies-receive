-- Rollback for 20261220_jobs_health.sql. Rows already deleted by purge_old_logs() do not come back
-- (they were log rows older than 90 days).
select cron.unschedule('capture-call-failures') where exists (select 1 from cron.job where jobname = 'capture-call-failures');
select cron.unschedule('purge-old-logs') where exists (select 1 from cron.job where jobname = 'purge-old-logs');
drop function if exists public.jobs_health();
drop function if exists public.bg_failures_capture();
drop function if exists public.purge_old_logs();
drop table if exists public.background_call_failures;
