-- Rollback of 20270118_labour_live_deputy: puts back sync_deputy_labour from its backup.
-- Rows already copied into labour_daily stay (they are the same Deputy numbers the weekly load writes).
do $do$
declare d text; cur text;
begin
  cur := pg_get_functiondef('public.sync_deputy_labour(date,date)'::regprocedure);
  if position('labour-live-deputy' in cur) = 0 then raise notice 'not applied; nothing to do'; return; end if;
  select definition into d from function_backup where label = 'pre-labour-live-deputy-2026-12-21';
  if d is null then raise exception 'backup pre-labour-live-deputy-2026-12-21 missing; not rolled back'; end if;
  execute d;
end $do$;
