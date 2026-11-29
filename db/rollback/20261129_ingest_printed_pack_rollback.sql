-- Roll back 20261129_ingest_printed_pack.sql: restore ingest_invoice_line from function_backup.
do $$ declare d text;
begin
  select definition into d from function_backup where label = 'pre-ingest-printed-pack-2026-11-29' order by id desc limit 1;
  if d is null then raise exception 'no pre-ingest-printed-pack backup found; nothing restored'; end if;
  execute d;
end $$;
