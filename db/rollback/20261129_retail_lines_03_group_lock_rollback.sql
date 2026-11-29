-- Rollback for db/migrations/20261129_retail_lines_03_group_lock.sql. Run as ONE transaction. Touches no data.
-- Restores delivery_retail_answer from function_backup label 'pre-retail-lines-03-2026-11-29' (the retail_lines_02 version).
-- Refuses unless the live definition is EXACTLY what 03 deployed (fingerprint of body, result type, security definer flag
-- and settings), so a later edit is never silently overwritten; then checks the restored definition is exactly 02's.
-- Order: run this BEFORE db/rollback/20261129_retail_lines_02_review_fixes_rollback.sql.
do $guard$
declare fp text;
begin
  select md5(p.prosrc || '|' || pg_get_function_result(p.oid) || '|' || p.prosecdef::text || '|' || coalesce(array_to_string(p.proconfig, ','), ''))
    into fp from pg_proc p where p.oid = to_regprocedure('public.delivery_retail_answer(bigint,text,jsonb,uuid,text)');
  if fp is distinct from 'd651baf3eb264c0b256c6a5513fd3bab' then
    raise exception 'retail_lines_03 rollback refused: delivery_retail_answer is not the definition 03 deployed (fingerprint %); restore by hand', coalesce(fp, 'missing');
  end if;
  if (select count(*) from public.function_backup where label = 'pre-retail-lines-03-2026-11-29' and fn_name = 'delivery_retail_answer') <> 1 then
    raise exception 'retail_lines_03 rollback refused: backup pre-retail-lines-03-2026-11-29 is missing or duplicated';
  end if;
end $guard$;

select fn_backup_restore('delivery_retail_answer', 'pre-retail-lines-03-2026-11-29');

do $check$
declare fp text;
begin
  select md5(p.prosrc || '|' || pg_get_function_result(p.oid) || '|' || p.prosecdef::text || '|' || coalesce(array_to_string(p.proconfig, ','), ''))
    into fp from pg_proc p where p.oid = 'public.delivery_retail_answer(bigint,text,jsonb,uuid,text)'::regprocedure;
  if fp <> '92eb660deac7a00693d344d19c3a32d6' then
    raise exception 'retail_lines_03 rollback aborted: the restored definition is not exactly retail_lines_02 (fingerprint %)', fp;
  end if;
end $check$;
revoke all on function public.delivery_retail_answer(bigint, text, jsonb, uuid, text) from public, anon, authenticated;
grant execute on function public.delivery_retail_answer(bigint, text, jsonb, uuid, text) to service_role;
