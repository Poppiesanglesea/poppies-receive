-- Rollback for db/migrations/20261129_retail_lines_02_review_fixes.sql. Run as ONE transaction. Touches no data.
-- Restores delivery_retail_answer and new_stock_apply from function_backup label 'pre-retail-lines-02-2026-11-29'
-- (the retail_lines_01 rev 2 versions without the review fixes).
-- Hardened 29 Nov 2026 (Codex review): refuses unless EACH live definition is exactly what 02 deployed — fingerprint of
-- body, result type, security definer flag and settings, read from production after 02 was applied — so no later edit
-- (including retail_lines_03) is silently overwritten. Previously it only looked for marker text.
-- Order: roll back retail_lines_03 first; roll this back BEFORE 20261128_retail_lines_01_rollback.sql.
do $guard$
declare fa text; fn text;
begin
  select md5(p.prosrc || '|' || pg_get_function_result(p.oid) || '|' || p.prosecdef::text || '|' || coalesce(array_to_string(p.proconfig, ','), ''))
    into fa from pg_proc p where p.oid = to_regprocedure('public.delivery_retail_answer(bigint,text,jsonb,uuid,text)');
  select md5(p.prosrc || '|' || pg_get_function_result(p.oid) || '|' || p.prosecdef::text || '|' || coalesce(array_to_string(p.proconfig, ','), ''))
    into fn from pg_proc p where p.oid = to_regprocedure('public.new_stock_apply(bigint,boolean)');
  if fa = 'd651baf3eb264c0b256c6a5513fd3bab' then
    raise exception 'retail_lines_02 rollback refused: retail_lines_03 is applied; run its rollback first';
  end if;
  if fa is distinct from '92eb660deac7a00693d344d19c3a32d6' then
    raise exception 'retail_lines_02 rollback refused: delivery_retail_answer is not the definition 02 deployed (fingerprint %); restore by hand', coalesce(fa, 'missing');
  end if;
  if fn is distinct from '807f839bb07efb77af69290c5b465058' then
    raise exception 'retail_lines_02 rollback refused: new_stock_apply is not the definition 02 deployed (fingerprint %); restore by hand', coalesce(fn, 'missing');
  end if;
  if (select count(*) from public.function_backup where label = 'pre-retail-lines-02-2026-11-29') <> 2 then
    raise exception 'retail_lines_02 rollback refused: backup label pre-retail-lines-02-2026-11-29 is missing or incomplete';
  end if;
end $guard$;

select fn_backup_restore('delivery_retail_answer', 'pre-retail-lines-02-2026-11-29');
select fn_backup_restore('new_stock_apply', 'pre-retail-lines-02-2026-11-29');

do $check$ begin
  if pg_get_functiondef('public.delivery_retail_answer(bigint,text,jsonb,uuid,text)'::regprocedure) like '%sibling_in_setup%'
     or (select count(*) from regexp_matches(pg_get_functiondef('public.new_stock_apply(bigint,boolean)'::regprocedure),
           $r$v_upc ~ '\^\[1-8\]\[0-9\]\{13\}\$'$r$, 'g')) <> 2 then
    raise exception 'retail_lines_02 rollback aborted: the restored definitions are not the retail_lines_01 rev 2 versions';
  end if;
end $check$;
revoke all on function public.delivery_retail_answer(bigint, text, jsonb, uuid, text) from public, anon, authenticated;
grant execute on function public.delivery_retail_answer(bigint, text, jsonb, uuid, text) to service_role;
