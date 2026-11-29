-- Rollback for db/migrations/20261129_retail_lines_02_review_fixes.sql. Run as ONE transaction. Touches no data.
-- Restores delivery_retail_answer and new_stock_apply from function_backup label 'pre-retail-lines-02-2026-11-29'
-- (the retail_lines_01 rev 2 versions without the review fixes).
-- Hardened 29 Nov 2026 (Codex review): refuses unless EACH live definition is exactly what 02 deployed: md5 of the full
-- pg_get_functiondef under search_path = pg_catalog (read from production after 02 was applied; also covers STRICT,
-- volatility, SECURITY DEFINER, SET, COST, PARALLEL), so no later edit, including retail_lines_03, is silently
-- overwritten. Previously it only looked for marker text.
-- Order: roll back retail_lines_03 first; roll this back BEFORE 20261128_retail_lines_01_rollback.sql.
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
declare fa text := pg_temp.rl_fp('public.delivery_retail_answer(bigint,text,jsonb,uuid,text)');
        fn text := pg_temp.rl_fp('public.new_stock_apply(bigint,boolean)');
begin
  if fa = 'e023e6eaa6d5573b8968e4b98ee51128' then
    raise exception 'retail_lines_02 rollback refused: retail_lines_03 is applied; run its rollback first';
  end if;
  if fa is distinct from '7a5f02ea64f888685372fc9704f67756' then
    raise exception 'retail_lines_02 rollback refused: delivery_retail_answer is not the definition 02 deployed (fingerprint %); restore by hand', coalesce(fa, 'missing');
  end if;
  if fn is distinct from '6a72ec20e0da4cffba48a831c5167bd6' then
    raise exception 'retail_lines_02 rollback refused: new_stock_apply is not the definition 02 deployed (fingerprint %); restore by hand', coalesce(fn, 'missing');
  end if;
  if (select count(*) from public.function_backup where label = 'pre-retail-lines-02-2026-11-29') <> 2 then
    raise exception 'retail_lines_02 rollback refused: backup label pre-retail-lines-02-2026-11-29 is missing or incomplete';
  end if;
end $guard$;

select public.fn_backup_restore('delivery_retail_answer', 'pre-retail-lines-02-2026-11-29');
select public.fn_backup_restore('new_stock_apply', 'pre-retail-lines-02-2026-11-29');

do $check$ begin
  if pg_get_functiondef('public.delivery_retail_answer(bigint,text,jsonb,uuid,text)'::regprocedure) like '%sibling_in_setup%'
     or (select count(*) from regexp_matches(pg_get_functiondef('public.new_stock_apply(bigint,boolean)'::regprocedure),
           $r$v_upc ~ '\^\[1-8\]\[0-9\]\{13\}\$'$r$, 'g')) <> 2 then
    raise exception 'retail_lines_02 rollback aborted: the restored definitions are not the retail_lines_01 rev 2 versions';
  end if;
end $check$;
revoke all on function public.delivery_retail_answer(bigint, text, jsonb, uuid, text) from public, anon, authenticated;
grant execute on function public.delivery_retail_answer(bigint, text, jsonb, uuid, text) to service_role;
drop function if exists pg_temp.rl_fp(text);
