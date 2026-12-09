-- Rollback of 20261218_pack_prefill (9 Dec 2026): puts back delivery_retail_line_json from function_backup
-- ('pre-pack-prefill-2026-12-09') and drops delivery_retail_catalogue_pack. The page copes with the key missing.
do $do$
declare d text;
begin
  select definition into d from function_backup where label = 'pre-pack-prefill-2026-12-09' limit 1;
  if d is null then raise exception 'pack_prefill rollback refused: no backup found'; end if;
  execute d;
end $do$;
drop function if exists public.delivery_retail_catalogue_pack(bigint);
