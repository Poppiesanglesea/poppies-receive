-- Restores delivery_count_answer from backup pre-count-one-off-2026-12-04, then drops the two helpers.
do $rb$ declare d text; begin
  select definition into d from function_backup where label = 'pre-count-one-off-2026-12-04' and fn_name = 'delivery_count_answer';
  if d is null then raise exception 'backup not found'; end if;
  execute d;
end $rb$;
drop function if exists public.delivery_book_one_off(bigint, bigint, numeric);
drop function if exists public.delivery_is_one_off_line(text);
