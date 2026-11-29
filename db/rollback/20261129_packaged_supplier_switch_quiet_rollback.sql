-- Roll back 20261129_packaged_supplier_switch_quiet.sql: restore both functions from function_backup.
do $$ declare r record; n int := 0;
begin
  for r in select distinct on (fn_name) definition from function_backup where label = 'pre-supplier-switch-quiet-2026-11-29' order by fn_name, id desc loop
    execute r.definition; n := n + 1;
  end loop;
  if n <> 2 then raise exception 'expected 2 backups, found %', n; end if;
end $$;
