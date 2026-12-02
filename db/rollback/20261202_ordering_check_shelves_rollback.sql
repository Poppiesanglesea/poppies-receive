-- Rollback for 20261202_ordering_check_shelves.sql: restores order_due_today from function_backup
-- (label 'pre-check-shelves-2026-12-02') and drops supplier_schedules.check_shelves (its values are lost).
do $r$
declare d text;
begin
  select definition into d from function_backup where label = 'pre-check-shelves-2026-12-02' and fn_name = 'order_due_today' order by id desc limit 1;
  if d is null then raise exception 'rollback refused: backup pre-check-shelves-2026-12-02 missing'; end if;
  drop function public.order_due_today(date, timestamptz);
  execute d;
  revoke all on function public.order_due_today(date, timestamptz) from public, anon, authenticated;
  grant execute on function public.order_due_today(date, timestamptz) to service_role;
  alter table public.supplier_schedules drop column check_shelves;
end $r$;
