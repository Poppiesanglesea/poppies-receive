#!/usr/bin/env bash
# Local validation of 20261217_customer_enquiries (7 Dec 2026). DISPOSABLE PostgreSQL 16+ only.
#   PGHOST=/tmp PGPORT=54329 PGUSER=postgres db/tests/run_customer_enquiries_local.sh
set -uo pipefail
cd "$(dirname "$0")/.."
P="psql -X -q -v ON_ERROR_STOP=1"
fail=0
ok() { echo "pass: $1"; }
bad() { echo "FAIL: $1"; fail=1; }
D=poppies_customer_enquiries
q() { psql -X -At -d $D -c "$1"; }
is() { local got; got=$(q "$2"); [ "$got" = "$3" ] && ok "$1" || bad "$1 (got '$got', want '$3')"; }
dropdb --if-exists $D >/dev/null 2>&1; createdb $D
$P -d $D -f tests/local/ordering_base.sql >/dev/null
$P -1 -d $D -f migrations/20261130_ordering_v1_01.sql >/dev/null
for f in 20261207_shift_notes 20261208_shift_notes_use_soon_item 20261209_shift_notes_use_soon_optional_text 20261213_calendar_notes 20261215_calendar_shift_notes 20261216_remove_notes; do
  $P -1 -d $D -f migrations/$f.sql >/dev/null || { bad "$f"; exit 1; }
done
$P -1 -d $D -f rollback/20261217_customer_enquiries_rollback.sql >/dev/null 2>&1 && bad "rollback ran before apply" || ok "rollback refused before apply"
$P -1 -d $D -f migrations/20261217_customer_enquiries.sql >/dev/null && ok "applies" || { bad "did not apply"; exit 1; }
$P -1 -d $D -f migrations/20261217_customer_enquiries.sql >/dev/null 2>&1 && bad "re-run applied" || ok "re-run refused"

q "update app_config set value = 'Local A,Local B,Josh' where key = 'delivery_staff_names'" >/dev/null
q "insert into stock_items (name, department) values ('Honey 1kg (synthetic)', 'Grocer'), ('Old jam (synthetic)', 'Grocer')" >/dev/null
q "update stock_items set archived = true where name like 'Old jam%'" >/dev/null
HONEY=$(q "select id from stock_items where name like 'Honey 1kg%'"); JAM=$(q "select id from stock_items where name like 'Old jam%'")
NOW="'2026-12-08 09:00+11'"
OP1=11111111-1111-1111-1111-111111111111; OP2=22222222-2222-2222-2222-222222222222
add() { q "select customer_enquiry_add('$1', '$2'::jsonb, '$3', ${4:-false}, $NOW)$5"; }

S1="{\"kind\":\"stocked\",\"stock_item_id\":$HONEY,\"qty\":\"2\",\"customer_name\":\"Mrs Synthetic\",\"customer_phone\":\"0400 000 000\",\"note\":\"Wants the raw one\"}"
is "stocked add 200" "select customer_enquiry_add('$OP1', '$S1'::jsonb, 'Local A', false, $NOW)->>'http'" 200
is "it went on Running low" "select count(*) || ':' || max(qty_hint) || ':' || max(note) from order_requests where stock_item_id = $HONEY" "1:2:Customer order"
is "Running low has no customer name or phone" "select count(*) from order_requests where op_body::text ~ 'Synthetic|0400'" 0
is "replay same op 200 replayed" "select customer_enquiry_add('$OP1', '$S1'::jsonb, 'Local A', false, $NOW)->'body'->>'replayed'" true
is "replay did not add twice" "select (select count(*) from customer_enquiries) || ',' || (select count(*) from order_requests)" "1,1"
is "same op other details 409" "select customer_enquiry_add('$OP1', '{\"kind\":\"source\",\"item_text\":\"x\"}'::jsonb, 'Local A', false, $NOW)->'body'->>'code'" op_conflict
is "second enquiry for same item links the open request" "select customer_enquiry_add(gen_random_uuid(), '{\"kind\":\"stocked\",\"stock_item_id\":$HONEY}'::jsonb, 'Local B', false, $NOW)->'body'->>'running_low'" already_listed
is "still one Running low request" "select count(*) from order_requests" 1
is "source add, all optional fields blank" "select customer_enquiry_add('$OP2', '{\"kind\":\"source\",\"item_text\":\"  Blue  ceramic pot 40cm \"}'::jsonb, 'Local B', false, $NOW)->'body'->'enquiry'->>'item'" "Blue ceramic pot 40cm"
is "source not on Running low" "select count(*) from order_requests" 1
is "Josh on owner key can add" "select customer_enquiry_add(gen_random_uuid(), '{\"kind\":\"source\",\"item_text\":\"Gift hamper\"}'::jsonb, 'Josh', true, $NOW)->>'http'" 200
# refusals
is "unknown name" "select customer_enquiry_add(gen_random_uuid(), '{\"kind\":\"source\",\"item_text\":\"x\"}'::jsonb, 'Nobody', false, $NOW)->>'http'" 400
is "no kind" "select customer_enquiry_add(gen_random_uuid(), '{\"item_text\":\"x\"}'::jsonb, 'Local A', false, $NOW)->>'http'" 400
is "source blank text" "select customer_enquiry_add(gen_random_uuid(), '{\"kind\":\"source\",\"item_text\":\"   \"}'::jsonb, 'Local A', false, $NOW)->'body'->>'error'" "Type what the customer is after."
is "stocked without item" "select customer_enquiry_add(gen_random_uuid(), '{\"kind\":\"stocked\"}'::jsonb, 'Local A', false, $NOW)->>'http'" 400
is "archived item: item_stale" "select customer_enquiry_add(gen_random_uuid(), '{\"kind\":\"stocked\",\"stock_item_id\":$JAM}'::jsonb, 'Local A', false, $NOW)->'body'->>'code'" item_stale
is "bad phone" "select customer_enquiry_add(gen_random_uuid(), '{\"kind\":\"source\",\"item_text\":\"x\",\"customer_phone\":\"call me\"}'::jsonb, 'Local A', false, $NOW)->>'http'" 400
is "too short phone" "select customer_enquiry_add(gen_random_uuid(), '{\"kind\":\"source\",\"item_text\":\"x\",\"customer_phone\":\"123\"}'::jsonb, 'Local A', false, $NOW)->>'http'" 400
is "nothing extra saved" "select count(*) from customer_enquiries" 4

E1=$(q "select id from customer_enquiries where op_id = '$OP1'"); E2=$(q "select id from customer_enquiries where op_id = '$OP2'")
L="customer_enquiries_list($NOW)"
is "list: 4 open, none finished" "select jsonb_array_length($L->'open') || ',' || jsonb_array_length($L->'finished')" "4,0"
is "list shows phone and running low status" "select e->>'customer_phone' || '|' || (e->>'running_low') from jsonb_array_elements($L->'open') e where (e->>'id')::int = $E1" "0400 000 000|open"
# steps
is "any staff moves to on_order" "select customer_enquiry_set_status($E1, 'on_order', 'Local B', false, $NOW)->'body'->'enquiry'->>'status'" on_order
is "same step again: already" "select customer_enquiry_set_status($E1, 'on_order', 'Local B', false, $NOW)->'body'->>'already'" true
is "arrived sorts first" "select customer_enquiry_set_status($E1, 'arrived', 'Local A', false, $NOW)->>'http'; select ($L->'open'->0->>'id')" "200
$E1"
is "bad step" "select customer_enquiry_set_status($E1, 'lost', 'Local A', false, $NOW)->>'http'" 400
is "done" "select customer_enquiry_set_status($E1, 'done', 'Local A', false, $NOW)->'body'->'enquiry'->>'status_by'" "Local A"
is "cant_get" "select customer_enquiry_set_status($E2, 'cant_get', 'Local A', false, $NOW)->>'http'" 200
is "list: 2 open, 2 finished" "select jsonb_array_length($L->'open') || ',' || jsonb_array_length($L->'finished')" "2,2"
is "back to open works" "select customer_enquiry_set_status($E2, 'open', 'Local B', false, $NOW)->>'http'; select customer_enquiry_set_status($E2, 'cant_get', 'Local B', false, $NOW)->>'http'" "200
200"
# remove
E3=$(q "select id from customer_enquiries where created_by = 'Local B' and kind = 'stocked'")
is "other staff can't remove" "select customer_enquiry_remove($E3, 'Local A', false, $NOW)->'body'->>'error'" "Only Local B or Josh can remove this."
is "Josh without owner key can't" "select customer_enquiry_remove($E3, 'Josh', false, $NOW)->>'http'" 403
is "adder removes" "select customer_enquiry_remove($E3, 'Local B', false, $NOW)->'body'->>'removed_by'" "Local B"
is "again: already_removed" "select customer_enquiry_remove($E3, 'Local A', false, $NOW)->'body'->>'already_removed'" true
is "step on removed 409" "select customer_enquiry_set_status($E3, 'done', 'Local A', false, $NOW)->'body'->>'code'" removed
is "removed gone from list" "select jsonb_array_length($L->'open')" 1
is "missing 404" "select customer_enquiry_remove(999999, 'Local A', false, $NOW)->>'http'" 404
# phone clean-up
is "phone kept at 29 days" "select customer_enquiries_list('2026-12-08 09:00+11'::timestamptz + interval '29 days') is not null; select customer_phone from customer_enquiries where id = $E1" "t
0400 000 000"
is "phone cleared at 30 days" "select customer_enquiries_list('2026-12-08 09:00+11'::timestamptz + interval '30 days') is not null; select coalesce(customer_phone, 'cleared') || ',' || (phone_cleared_at is not null) from customer_enquiries where id = $E1" "t
cleared,true"
is "name and note kept" "select customer_name || '|' || note from customer_enquiries where id = $E1" "Mrs Synthetic|Wants the raw one"
is "nothing deleted" "select count(*) from customer_enquiries" 4
is "service_role only" "select count(*) from pg_proc p where p.proname like 'customer_enquir%' and (has_function_privilege('anon', p.oid, 'execute') or has_function_privilege('authenticated', p.oid, 'execute') or not has_function_privilege('service_role', p.oid, 'execute'))" 0
is "table closed to anon" "select has_table_privilege('anon', 'customer_enquiries', 'select')" f
# rollback
$P -1 -d $D -f rollback/20261217_customer_enquiries_rollback.sql >/dev/null 2>&1 && bad "rollback ran with rows" || ok "rollback refused while enquiries exist"
q "delete from customer_enquiries" >/dev/null
$P -1 -d $D -f rollback/20261217_customer_enquiries_rollback.sql >/dev/null && ok "rollback ran" || bad "rollback failed"
is "rollback left nothing" "select count(*) from pg_proc where proname like 'customer_enquir%'" 0
$P -1 -d $D -f migrations/20261217_customer_enquiries.sql >/dev/null && ok "re-applies after rollback" || bad "re-apply"
dropdb $D
[ $fail = 0 ] && echo "ALL OK" || { echo "SOME FAILED"; exit 1; }
