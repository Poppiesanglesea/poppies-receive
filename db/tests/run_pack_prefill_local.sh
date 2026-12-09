#!/usr/bin/env bash
# Local validation of 20261218_pack_prefill (9 Dec 2026). DISPOSABLE PostgreSQL 16+ only.
#   PGHOST=/tmp PGPORT=54329 PGUSER=postgres db/tests/run_pack_prefill_local.sh
set -uo pipefail
cd "$(dirname "$0")/.."
P="psql -X -q -v ON_ERROR_STOP=1"
fail=0
ok() { echo "pass: $1"; }
bad() { echo "FAIL: $1"; fail=1; }
D=poppies_pack_prefill
q() { psql -X -At -d $D -c "$1"; }
is() { local got; got=$(q "$2"); [ "$got" = "$3" ] && ok "$1" || bad "$1 (got '$got', want '$3')"; }
dropdb --if-exists $D >/dev/null 2>&1; createdb $D
$P -d $D -f tests/local/pack_prefill_base.sql >/dev/null
$P -d $D -f tests/local/retail_line_json_live_20261209.sql >/dev/null
is "live body md5 as written against" "select md5(prosrc) from pg_proc where proname = 'delivery_retail_line_json'" 7405291acd262bc852fb2821d71947cf
$P -1 -d $D -f rollback/20261218_pack_prefill_rollback.sql >/dev/null 2>&1 && bad "rollback ran before apply" || ok "rollback refused before apply"
$P -1 -d $D -f migrations/20261218_pack_prefill.sql >/dev/null && ok "applies" || { bad "did not apply"; exit 1; }
$P -1 -d $D -f migrations/20261218_pack_prefill.sql >/dev/null 2>&1 && bad "re-run applied" || ok "re-run refused"

q "insert into ingest_unmatched values
 (1, 'Bio Living', 'Puree Pouch 120g', 21.71, 1, 'Case', null, 'LH060', 'Grocer'),
 (2, 'Bio Living', 'No code line', 9, 1, 'Case', null, '  ', 'Grocer'),
 (3, 'Other Co', 'Same code, other supplier', 9, 1, null, null, 'LH060', 'Grocer'),
 (4, 'Bio Living', 'Conflicting catalogue', 9, 1, null, null, 'X1', 'Grocer'),
 (5, 'Bio Living', 'Carton of one', 9, 1, null, null, 'X2', 'Grocer'),
 (6, 'Bio Living', 'Answered line', 21.71, 1, 'Case', null, 'lh060', 'Grocer'),
 (7, 'Bio Living', 'Booked line', 21.71, 1, 'Case', now(), 'LH060', 'Grocer')" >/dev/null
q "insert into delivery_retail_answers (unmatched_id, action) values (6, 'josh')" >/dev/null
q "insert into supplier_catalogue_items (supplier_name, sku, units_per_carton, unit_cost_ex_gst, carton_cost_ex_gst, captured_at) values
 (' bio living', 'lh060', 6, 3.50, 21.00, '2026-08-01'), ('Bio Living', 'LH060', 6, 3.62, 21.72, '2026-09-27'),
 ('Bio Living', 'X1', 6, 1, 6, now()), ('Bio Living', 'X1', 12, 1, 12, now()), ('Bio Living', 'X2', 1, 9, 9, now())" >/dev/null
J() { echo "select delivery_retail_line_json($1)->'catalogue_pack'"; }
is "SKU match, newest costs" "$(J 1)" '{"unit_cost_ex": 3.62, "carton_cost_ex": 21.72, "units_per_carton": 6}'
is "no SKU: null" "$(J 2)" 'null'
is "other supplier: null" "$(J 3)" 'null'
is "catalogue rows disagree: null" "$(J 4)" 'null'
is "carton of one ignored" "$(J 5)" 'null'
is "answered line: no lookup" "$(J 6)" 'null'
is "booked line: no lookup" "$(J 7)" 'null'
is "other keys unchanged" "select delivery_retail_line_json(1) - 'catalogue_pack' - 'candidates' = jsonb_build_object('unmatched_id',1,'department','Grocer','needs_promotion',false,'description','Puree Pouch 120g','qty',1,'unit','Case','invoice_unit_cost_ex',21.7100,'printed_pack',null,'carton_code','LH060','status','open','status_note',null,'answer',null)" t
is "anon cannot run the new function" "select has_function_privilege('anon', 'delivery_retail_catalogue_pack(bigint)', 'execute')" f
is "service_role can" "select has_function_privilege('service_role', 'delivery_retail_catalogue_pack(bigint)', 'execute')" t
is "backup saved once" "select count(*) from function_backup where label = 'pre-pack-prefill-2026-12-09'" 1
$P -1 -d $D -f rollback/20261218_pack_prefill_rollback.sql >/dev/null && ok "rollback runs" || bad "rollback failed"
is "rollback restores body byte for byte" "select md5(prosrc) from pg_proc where proname = 'delivery_retail_line_json'" 7405291acd262bc852fb2821d71947cf
is "rollback drops the new function" "select to_regprocedure('delivery_retail_catalogue_pack(bigint)') is null" t
$P -1 -d $D -f migrations/20261218_pack_prefill.sql >/dev/null && ok "re-applies after rollback" || bad "re-apply failed"
dropdb $D
[ $fail = 0 ] && echo "ALL PASS" || { echo "SOME FAILED"; exit 1; }
