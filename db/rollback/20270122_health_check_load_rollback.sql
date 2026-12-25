-- Rollback of 20270122_health_check_load: the heavy health check goes back to being run by every caller.
begin;
do $$ begin
  if to_regclass('public.v_pipeline_health_live') is null then raise exception '20270122 is not applied; nothing to roll back'; end if;
  if not exists (select 1 from public.function_backup where label = 'pre-health-load-2026-12-22') then
    raise exception 'backup pre-health-load-2026-12-22 missing; not rolled back'; end if;
end $$;
select cron.unschedule('pipeline-health-capture');
select cron.alter_job((select jobid from cron.job where jobname = 'order-sheet-snapshot'), schedule := '*/20 0-10,18-23 * * *');
create temp table _trend on commit drop as select pg_get_viewdef('public.v_pipeline_health_trend'::regclass, true) as def;
drop view public.v_pipeline_health_trend;
drop view public.v_pipeline_health;
alter view public.v_pipeline_health_live rename to v_pipeline_health;
comment on view public.v_pipeline_health is null;
do $$ declare d text; begin
  execute 'create view public.v_pipeline_health_trend with (security_invoker = true) as ' || (select def from _trend);
  select definition into d from public.function_backup where label = 'pre-health-load-2026-12-22';
  execute d;
end $$;
drop function public.pipeline_health_capture();
drop index if exists public.pipeline_health_log_captured_idx;
commit;
