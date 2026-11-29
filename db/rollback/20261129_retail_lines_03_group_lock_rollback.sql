-- Rollback for db/migrations/20261129_retail_lines_03_group_lock.sql. Run as ONE transaction. Touches no data.
-- Restores delivery_retail_answer from function_backup label 'pre-retail-lines-03-2026-11-29' (the retail_lines_02 version).
-- Refuses unless the live definition is EXACTLY what 03 deployed: md5 of the full pg_get_functiondef (body, arguments,
-- result, language, STRICT, volatility, SECURITY DEFINER, SET, COST, PARALLEL) under search_path = pg_catalog, so a later
-- edit, including ALTER FUNCTION ... STRICT / STABLE, is never silently overwritten. Then checks the result is exactly 02.
-- Privileges are not part of the definition; the grants are reset below to the app rule (service_role only).
-- Order: run this BEFORE db/rollback/20261129_retail_lines_02_review_fixes_rollback.sql.
-- temp helper: create or replace + dropped at the end, so several of these scripts can run in one connection
create or replace function pg_temp.rl_fp(p_sig text) returns text language plpgsql as $f$
declare sp text := current_setting('search_path'); p regprocedure := to_regprocedure(p_sig); r text;
begin
  if p is null then return null; end if;
  perform set_config('search_path', 'pg_catalog', true);
  r := md5(pg_get_functiondef(p));
  perform set_config('search_path', sp, true);
  return r;
end $f$;

do $guard$
declare fp text := pg_temp.rl_fp('public.delivery_retail_answer(bigint,text,jsonb,uuid,text)');
begin
  if fp is distinct from 'e023e6eaa6d5573b8968e4b98ee51128' then
    raise exception 'retail_lines_03 rollback refused: delivery_retail_answer is not the definition 03 deployed (fingerprint %); restore by hand', coalesce(fp, 'missing');
  end if;
  if (select count(*) from public.function_backup where label = 'pre-retail-lines-03-2026-11-29' and fn_name = 'delivery_retail_answer') <> 1 then
    raise exception 'retail_lines_03 rollback refused: backup pre-retail-lines-03-2026-11-29 is missing or duplicated';
  end if;
end $guard$;

select public.fn_backup_restore('delivery_retail_answer', 'pre-retail-lines-03-2026-11-29');

do $check$
declare fp text := pg_temp.rl_fp('public.delivery_retail_answer(bigint,text,jsonb,uuid,text)');
begin
  if fp <> '7a5f02ea64f888685372fc9704f67756' then
    raise exception 'retail_lines_03 rollback aborted: the restored definition is not exactly retail_lines_02 (fingerprint %)', fp;
  end if;
end $check$;
revoke all on function public.delivery_retail_answer(bigint, text, jsonb, uuid, text) from public, anon, authenticated;
grant execute on function public.delivery_retail_answer(bigint, text, jsonb, uuid, text) to service_role;
drop function if exists pg_temp.rl_fp(text);
