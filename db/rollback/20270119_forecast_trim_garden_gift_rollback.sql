-- Rollback of 20270119_forecast_trim_garden_gift: puts back snapshot_forecast from its backup, so Garden and Gift Store
-- item forecasts are saved again from the next 6:45 am run. Deleted snapshot rows are not restored (database backup only).
do $do$
declare d text; cur text;
begin
  cur := pg_get_functiondef('public.snapshot_forecast()'::regprocedure);
  if position('forecast-trim' in cur) = 0 then raise notice 'not applied; nothing to do'; return; end if;
  select definition into d from function_backup where label = 'pre-forecast-trim-2026-12-21';
  if d is null then raise exception 'backup pre-forecast-trim-2026-12-21 missing; not rolled back'; end if;
  execute d;
end $do$;
