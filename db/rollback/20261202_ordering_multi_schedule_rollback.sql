-- Rollback for 20261202_ordering_multi_schedule.sql: restores the three ordering functions from function_backup
-- (label 'pre-multi-schedule-2026-12-02') and drops supplier_schedules.line_categories (its values are lost).
do $r$
declare b record; f text;
begin
  if (select count(*) from function_backup where label = 'pre-multi-schedule-2026-12-02') <> 3 then
    raise exception 'rollback refused: expected 3 backups labelled pre-multi-schedule-2026-12-02';
  end if;
  drop function public.order_due_today(date, timestamptz);
  for b in select distinct on (fn_name) fn_name, definition from function_backup
            where label = 'pre-multi-schedule-2026-12-02' order by fn_name, id desc loop
    execute b.definition;
  end loop;
  foreach f in array array['public.order_due_today(date,timestamptz)', 'public.order_schedule_list()', 'public.order_schedule_upsert(text,jsonb)'] loop
    execute format('revoke all on function %s from public, anon, authenticated', f);
    execute format('grant execute on function %s to service_role', f);
  end loop;
  alter table public.supplier_schedules drop column line_categories;
end $r$;
