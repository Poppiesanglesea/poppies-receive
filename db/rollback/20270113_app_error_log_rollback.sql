-- Rollback for 20270113_app_error_log (18 Dec 2026, Claude).
-- Order (whole release): redeploy delivery-app v52 and the previous page first, then run this.
-- Restores v_pipeline_health (checks 1-21 only) and owner_attention() from function_backup label
-- pre-app-error-log-2026-12-18, then drops log_app_error, the helpers and app_error_log (its rows go with it), and the
-- app_error_alerts setting. If the backup rows are missing, restore by hand from the files saved before the build:
--   db/rollback/20270113_app_error_log_view_before.sql, db/rollback/20270113_app_error_log_owner_attention_before.sql
begin;
do $$
declare v_view text; v_oa text;
begin
  select definition into v_view from public.function_backup
   where label = 'pre-app-error-log-2026-12-18' and fn_name = 'v_pipeline_health' order by id desc limit 1;
  select definition into v_oa from public.function_backup
   where label = 'pre-app-error-log-2026-12-18' and fn_name = 'owner_attention' order by id desc limit 1;
  if v_view is null or v_oa is null then
    raise exception 'rollback refused: backup pre-app-error-log-2026-12-18 missing; restore from the _before.sql files';
  end if;
  if v_view like '%Staff app errors%' then raise exception 'rollback refused: the saved view already has check 22'; end if;
  execute 'create or replace view public.v_pipeline_health as ' || v_view;
  execute v_oa;
end $$;
drop function if exists public.log_app_error(text, text, integer, text, text, integer);
drop function if exists public.app_error_label(text, text);
drop function if exists public.app_error_clean(text);
drop table if exists public.app_error_log;
delete from public.app_config where key = 'app_error_alerts';
commit;
