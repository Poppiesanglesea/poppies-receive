-- Rollback for 20261221_unchanged_prices.sql: restore delivery_tasks_list from its backup, drop the new function.
do $do$
declare d text;
begin
  select definition into d from function_backup
   where label = 'pre-unchanged-prices-2026-12-14' and fn_name = 'delivery_tasks_list'
   order by id desc limit 1;
  if d is null then raise exception 'rollback refused: no backup of delivery_tasks_list'; end if;
  execute d;
end $do$;
drop function if exists public.delivery_unchanged_lines(text);
