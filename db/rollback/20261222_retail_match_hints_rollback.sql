-- Rollback of 20261222_retail_match_hints (14 Dec 2026): puts back delivery_retail_candidates_bulk,
-- delivery_retail_line_json and delivery_retail_lines_list from function_backup ('pre-retail-match-hints-2026-12-14'),
-- then drops the two new helpers. The page copes with the new keys missing (no range options, no sibling pack).
do $do$
declare r record; n int := 0;
begin
  for r in select definition from function_backup where label = 'pre-retail-match-hints-2026-12-14'
            and fn_name in ('delivery_retail_candidates_bulk', 'delivery_retail_line_json', 'delivery_retail_lines_list') loop
    execute r.definition; n := n + 1;
  end loop;
  if n <> 3 then raise exception 'retail_match_hints rollback refused: expected 3 backups, found %', n; end if;
end $do$;
drop function if exists public.delivery_retail_sibling_pack(bigint);
drop function if exists public.delivery_retail_range_name(bigint);
