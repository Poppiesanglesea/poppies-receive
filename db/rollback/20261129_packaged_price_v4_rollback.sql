-- Roll back 20261129_packaged_price_v4.sql: restore packaged_price_for_invoice from function_backup.
-- packaged_price_candidates_v2 and packaged_printed_pack are left in place (nothing calls them after this).
do $$ declare d text;
begin
  select definition into d from function_backup where label = 'pre-packaged-v4-2026-11-29' and fn_name = 'packaged_price_for_invoice'
   order by id desc limit 1;
  if d is null then raise exception 'no pre-packaged-v4 backup found; nothing restored'; end if;
  execute d;
  execute 'revoke all on function packaged_price_for_invoice(text, boolean) from public, anon, authenticated';
end $$;
