-- Rollback for db/migrations/20261129_retail_lines_02_review_fixes.sql. Run as ONE transaction.
-- Restores delivery_retail_answer and new_stock_apply from function_backup label 'pre-retail-lines-02-2026-11-29'
-- (the retail_lines_01 rev 2 versions without the review fixes). No data is touched.
-- Refuses unless both live definitions still carry this migration's changes, so a later change is never silently dropped.
-- Order: roll this back BEFORE 20261128_retail_lines_01_rollback.sql (that rollback drops delivery_retail_answer).
do $$ begin
  if to_regprocedure('public.delivery_retail_answer(bigint,text,jsonb,uuid,text)') is null
     or pg_get_functiondef('public.delivery_retail_answer(bigint,text,jsonb,uuid,text)'::regprocedure) not like '%sibling_in_setup%' then
    raise exception 'retail_lines_02 rollback refused: delivery_retail_answer is not the retail_lines_02 version; restore by hand';
  end if;
  if pg_get_functiondef('public.new_stock_apply(bigint,boolean)'::regprocedure) not like $a$%v_upc ~ '^[1-9][0-9]{13}$'%$a$
     or pg_get_functiondef('public.new_stock_apply(bigint,boolean)'::regprocedure) not like '%staff_new_but_known%' then
    raise exception 'retail_lines_02 rollback refused: new_stock_apply changed after this migration; restore by hand';
  end if;
  if (select count(*) from public.function_backup where label = 'pre-retail-lines-02-2026-11-29') <> 2 then
    raise exception 'retail_lines_02 rollback refused: backup label pre-retail-lines-02-2026-11-29 is missing or incomplete';
  end if;
end $$;

select fn_backup_restore('delivery_retail_answer', 'pre-retail-lines-02-2026-11-29');
select fn_backup_restore('new_stock_apply', 'pre-retail-lines-02-2026-11-29');
revoke all on function public.delivery_retail_answer(bigint, text, jsonb, uuid, text) from public, anon, authenticated;
grant execute on function public.delivery_retail_answer(bigint, text, jsonb, uuid, text) to service_role;
