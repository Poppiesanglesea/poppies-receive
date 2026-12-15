#!/usr/bin/env bash
# Local validation of 20261231_label_square_price (15 Dec 2026). DISPOSABLE PostgreSQL 16+ only, synthetic data.
#   PGHOST=/tmp PGPORT=54329 PGUSER=postgres db/tests/run_label_square_price_local.sh
set -uo pipefail
cd "$(dirname "$0")/.."
P="psql -X -q -v ON_ERROR_STOP=1"
fail=0
ok() { echo "pass: $1"; }
bad() { echo "FAIL: $1"; fail=1; }
D=poppies_label_square
q() { psql -X -At -d $D -c "$1"; }
is() { local got; got=$(q "$2"); [ "$got" = "$3" ] && ok "$1" || bad "$1 (got '$got', want '$3')"; }
for r in anon authenticated service_role; do psql -X -q -d postgres -c "do \$\$ begin create role $r; exception when duplicate_object then null; end \$\$" >/dev/null; done
dropdb --if-exists $D >/dev/null 2>&1; createdb $D
$P -d $D -f tests/local/label_square_price_base.sql >/dev/null
$P -1 -d $D -f migrations/20261220_shift_label_checks.sql >/dev/null || { bad "20261220"; exit 1; }
is "board = live 20261220 md5" "select md5(prosrc) from pg_proc where proname='shift_label_board'" 4f6282e6776a4e6c2e18d9f19da60aa1
is "set = reviewed md5" "select md5(prosrc) from pg_proc where proname='shift_label_set'" 09e2eeb9e5f73c04d1084655a31e4d05
$P -1 -d $D -f rollback/20261231_label_square_price_rollback.sql >/dev/null 2>&1 && bad "rollback ran before apply" || ok "rollback refused before apply"

# Synthetic catalogue and receipts
A=aaaaaaaa-0000-0000-0000-000000000001; B=aaaaaaaa-0000-0000-0000-000000000002; C=aaaaaaaa-0000-0000-0000-000000000003; E=aaaaaaaa-0000-0000-0000-000000000004
q "insert into stock_items values (1,'Cos Lettuce','each'),(2,'Kale','kg'),(3,'Mug','each'),(4,'Mug dup','each')" >/dev/null
q "insert into square_variation_identity (variation_id,item_name,variation_name,price,live,is_archived,synced_at) values
  ('V_OK','Cos Lettuce','Baby (Organic)',4.5,true,false,now()), ('V_KG','Kale','Regular',12.9,true,false,now()),
  ('V_VAR','Mixed Herbs','',null,true,false,now()), ('V_ZERO','Free Sample','Each',0,true,false,now()),
  ('V_ARCH','Old Jam','Large',8,true,true,now()), ('V_DEAD','Gone Tea','Tin',9,false,false,now()),
  ('V_DUP','Mug <b>','Blue',15,true,false,now()),
  ('V_STALE','Old Sync Honey','Jar',11,true,false,now() - interval '49 hours'), ('V_NOSYNC','Never Synced','Box',7,true,false,null)" >/dev/null
q "insert into square_sync_map values (1,'V_OK','Cos Lettuce',true,true),(2,'V_KG','Kale',true,true),(3,'V_DUP','Mug',true,true),(4,'V_DUP','Mug',true,true)" >/dev/null
q "insert into new_stock_lines (receipt_id,line_no,status,square_variation_id) values
  ('$A',1,'square_created','V_OK'), ('$A',2,'square_created','V_KG'), ('$A',3,'skipped','V_ARCH'), ('$A',4,'square_created','V_OK'),
  ('$B',1,'needs_josh',null), ('$B',2,'square_created','V_MISSING'), ('$B',3,'square_created','V_VAR'), ('$B',4,'square_created','V_ZERO'),
  ('$B',5,'square_created','V_ARCH'), ('$B',6,'square_created','V_DEAD'), ('$B',7,'square_created','V_DUP'), ('$B',8,'needs_josh',null),
  ('$B',9,'square_created','V_STALE'), ('$B',10,'square_created','V_NOSYNC')" >/dev/null
q "insert into test_handover values (jsonb_build_object('labels_ready', jsonb_build_array(
   jsonb_build_object('receipt_id','$A','kind','count','description','Lettuce'),
   jsonb_build_object('receipt_id','$B','kind','photo','supplier','Gift Test'),
   jsonb_build_object('receipt_id','$C','kind','count','description','No lines')), 'other', 1))" >/dev/null
q "select shift_label_set('$C', true, 0)" >/dev/null   # C printed before the change: revision 1
BEFORE_SET=$(q "select shift_label_set('$C', false, 0)->>'ok'")   # stale revision refused

# Apply
OLD_BOARD=$(q "select shift_label_board()::text")
$P -1 -d $D -f migrations/20261231_label_square_price.sql >/dev/null && ok "applies" || { bad "did not apply"; exit 1; }
$P -1 -d $D -f migrations/20261231_label_square_price.sql >/dev/null 2>&1 && bad "re-run applied" || ok "re-run refused"
is "set has the new md5" "select md5(prosrc) from pg_proc where proname='shift_label_set'" efb4fbea55f3257ef695590846b90dc0
is "board and set backed up" "select count(*) from function_backup where label='pre-label-square-price-2026-12-15' and fn_name in ('shift_label_board','shift_label_set')" 2
is "grants: service_role only" "select string_agg(distinct grantee,',') from information_schema.routine_privileges where routine_name in ('shift_label_square','shift_label_board','shift_label_set') and grantee in ('anon','authenticated','public','service_role')" service_role
is "stale revision still refused before and after" "select '$BEFORE_SET' || '/' || (shift_label_set('$C', false, 0)->>'ok')" false/false

R="shift_label_board()"
is "A: ok entries, skipped left out, same variation once" "select jsonb_agg(e->>'state') from jsonb_array_elements((select x->'square' from jsonb_array_elements($R->'labels_ready') x where x->>'receipt_id'='$A')) e" '["ok", "ok"]'
is "A: price and unit" "select (x->'square'->0)::text from jsonb_array_elements($R->'labels_ready') x where x->>'receipt_id'='$A'" '{"per": "each", "item": "Cos Lettuce", "price": 4.5, "state": "ok", "variation": "Baby (Organic)"}'
is "A: Regular variation hidden, per kg" "select (x->'square'->1)::text from jsonb_array_elements($R->'labels_ready') x where x->>'receipt_id'='$A'" '{"per": "per kg", "item": "Kale", "price": 12.9, "state": "ok", "variation": null}'
is "B: every problem state, in line order" "select jsonb_agg(e->>'state') from jsonb_array_elements((select x->'square' from jsonb_array_elements($R->'labels_ready') x where x->>'receipt_id'='$B')) e" '["not_linked", "not_found", "no_price", "no_price", "archived", "inactive", "ok", "not_linked", "stale", "stale"]'
is "B: no price ever sent unless ok" "select count(*) from jsonb_array_elements((select x->'square' from jsonb_array_elements($R->'labels_ready') x where x->>'receipt_id'='$B')) e where e->>'state'<>'ok' and (e ? 'price' or e ? 'per')" 0
is "B: stale entry keeps its name, no price" "select (e - 'state')::text from jsonb_array_elements((select x->'square' from jsonb_array_elements($R->'labels_ready') x where x->>'receipt_id'='$B')) e where e->>'item'='Old Sync Honey'" '{"item": "Old Sync Honey", "variation": "Jar"}'
q "insert into stock_items values (5,'Parsnip','kg'),(6,'Unmapped','each')" >/dev/null
q "insert into square_variation_identity (variation_id,item_name,variation_name,price,live,is_archived,synced_at) values ('V_PAR','Parsnip','',13.5,true,false,now())" >/dev/null
q "insert into square_sync_map values (5,'V_PAR','Parsnip',false,false)" >/dev/null
q "insert into new_stock_lines (receipt_id,line_no,status,square_variation_id,stock_item_id) values ('$E',1,'known',null,5),('$E',2,'known',null,6)" >/dev/null
is "line linked via its stock item uses that Square link; unmapped stock item stays not_linked" "select shift_label_square('$E')::text" '[{"per": "per kg", "item": "Parsnip", "price": 13.5, "state": "ok", "variation": null}, {"state": "not_linked"}]'
q "delete from new_stock_lines where receipt_id='$E'" >/dev/null
is "B: two stock items on one variation -> no unit" "select e::text from jsonb_array_elements((select x->'square' from jsonb_array_elements($R->'labels_ready') x where x->>'receipt_id'='$B')) e where e->>'state'='ok'" '{"per": null, "item": "Mug <b>", "price": 15, "state": "ok", "variation": "Blue"}'
is "C: no lines -> empty list, printed list, revision kept" "select (x->'square')::text || ' r' || (x->>'revision') from jsonb_array_elements($R->'labels_printed') x where x->>'receipt_id'='$C'" '[] r1'
is "other handover keys unchanged" "select ($R->>'other')" 1
is "board without square = old board" "select (select jsonb_agg(x - 'square' - 'printed_at') from jsonb_array_elements($R->'labels_ready') x) = ('$OLD_BOARD'::jsonb->'labels_ready')" t

# Mark printed needs a resolved receipt; Undo never blocked
is "B unresolved: Mark printed refused" "select shift_label_set('$B', true, 0)::text" '{"ok": false, "reason": "check_required"}'
is "B stays to print, revision 0" "select x->>'revision' from jsonb_array_elements($R->'labels_ready') x where x->>'receipt_id'='$B'" 0
q "update square_variation_identity set synced_at = now() - interval '3 days' where variation_id='V_OK'" >/dev/null
is "A with a stale sync: Mark printed refused" "select shift_label_set('$A', true, 0)->>'reason'" check_required
q "update square_variation_identity set synced_at = now() - interval '47 hours' where variation_id='V_OK'" >/dev/null
is "C (no lines, printed earlier): Undo still allowed" "select shift_label_set('$C', false, 1)->>'ok'" true
is "C back on the list cannot be re-marked printed" "select shift_label_set('$C', true, 2)->>'reason'" check_required
is "mark A printed (rev 0)" "select shift_label_set('$A', true, 0)->>'ok'" true
is "A printed_at set when printed" "select (x->>'printed_at') is not null from jsonb_array_elements($R->'labels_printed') x where x->>'receipt_id'='$A'" t
is "to-print rows have no printed_at" "select count(*) from jsonb_array_elements($R->'labels_ready') x where x->>'printed_at' is not null" 0
is "A moves to printed with square kept" "select jsonb_array_length(x->'square') from jsonb_array_elements($R->'labels_printed') x where x->>'receipt_id'='$A'" 2
is "stale Undo refused" "select shift_label_set('$A', false, 0)->>'ok'" false
is "Undo with current revision" "select shift_label_set('$A', false, 1)->>'ok'" true
is "unknown receipt refused" "select shift_label_set('$E', true, 0)->>'ok'" false

# 150 cap; problems first so a late exception is never cut off, and Mark printed is refused for it
q "insert into new_stock_lines (receipt_id,line_no,status,square_variation_id) select '$C', g, 'needs_josh', null from generate_series(1,160) g" >/dev/null
is "at most 150 entries" "select jsonb_array_length(shift_label_square('$C'))" 150
q "delete from new_stock_lines where receipt_id='$A'" >/dev/null
q "insert into new_stock_lines (receipt_id,line_no,status,square_variation_id) select '$A'::uuid, g, 'square_created', 'V_OK' from generate_series(1,50) g union all select '$A'::uuid, 51, 'square_created', 'V_ARCH'" >/dev/null
is "exception at line 51 kept" "select count(*) filter (where e->>'state'='archived') from jsonb_array_elements(shift_label_square('$A')) e" 1
is "exception at line 51: Mark printed refused" "select shift_label_set('$A', true, 2)->>'reason'" check_required
q "delete from new_stock_lines where receipt_id='$A'" >/dev/null
q "insert into new_stock_lines (receipt_id,line_no,status,square_variation_id) select '$A'::uuid, g, 'square_created', 'V_OK' from generate_series(1,149) g union all select '$A'::uuid, 150, 'needs_josh', null union all select '$A'::uuid, g, 'square_created', 'V_OK' from generate_series(151,170) g" >/dev/null
is "exception at line 150 of 170 kept" "select count(*) filter (where e->>'state'='not_linked') from jsonb_array_elements(shift_label_square('$A')) e" 1
is "exception at line 150: Mark printed refused" "select shift_label_set('$A', true, 2)->>'reason'" check_required
q "delete from new_stock_lines where receipt_id='$A' and line_no=150" >/dev/null
is "same receipt once resolved: Mark printed allowed" "select shift_label_set('$A', true, 2)->>'ok'" true

# Guards
q "create or replace function public.shift_label_board() returns jsonb language sql stable as \$\$ select '{}'::jsonb \$\$" >/dev/null
q "drop function shift_label_square(uuid)" >/dev/null
$P -1 -d $D -f migrations/20261231_label_square_price.sql >/dev/null 2>&1 && bad "applied over a different board" || ok "refuses a different board"

# Rollback (fresh database)
dropdb $D; createdb $D
$P -d $D -f tests/local/label_square_price_base.sql >/dev/null; $P -1 -d $D -f migrations/20261220_shift_label_checks.sql >/dev/null
$P -1 -d $D -f migrations/20261231_label_square_price.sql >/dev/null
$P -1 -d $D -f rollback/20261231_label_square_price_rollback.sql >/dev/null && ok "rollback applies" || bad "rollback failed"
is "rollback: board back to 20261220 md5" "select md5(prosrc) from pg_proc where proname='shift_label_board'" 4f6282e6776a4e6c2e18d9f19da60aa1
is "rollback: helper dropped" "select to_regprocedure('public.shift_label_square(uuid)') is null" t
is "rollback: set back to 20261220 md5" "select md5(prosrc) from pg_proc where proname='shift_label_set'" 09e2eeb9e5f73c04d1084655a31e4d05
$P -1 -d $D -f rollback/20261231_label_square_price_rollback.sql >/dev/null 2>&1 && bad "rollback re-ran" || ok "rollback re-run refused"
$P -1 -d $D -f migrations/20261231_label_square_price.sql >/dev/null && ok "re-apply after rollback" || bad "re-apply failed"

dropdb $D
[ $fail = 0 ] && echo "ALL PASS" || { echo "FAILURES"; exit 1; }
