#!/usr/bin/env bash
# Local validation of shift_claims_bread (5 Dec 2026). Needs a DISPOSABLE PostgreSQL 16+; never point this at production.
#   PGHOST=/tmp PGPORT=54329 PGUSER=postgres db/tests/run_shift_claims_bread_local.sh
# 1. migration + tests/shift_claims_bread_test.sql in one transaction (always raises SCB-RESULTS, so it rolls back)
# 2. re-run refused; rollback drops empty tables; rollback archives tables holding claims; re-apply after rollback
# 3. two sessions racing claim_report with the same op_id: one claim, both get the same answer
set -uo pipefail
cd "$(dirname "$0")/.."
P="psql -X -q -v ON_ERROR_STOP=1"
fail=0
ok() { echo "pass: $1"; }
bad() { echo "FAIL: $1"; fail=1; }
q() { psql -X -At -d "$1" -c "$2"; }
fresh() { dropdb --if-exists "$1" >/dev/null; createdb "$1"; $P -d "$1" -f tests/local/ordering_base.sql >/dev/null
  $P -1 -d "$1" -f migrations/20261130_ordering_v1_01.sql >/dev/null && $P -d "$1" -f tests/local/shift_claims_bread_overlay.sql >/dev/null; }
M=migrations/20261205_shift_claims_bread.sql
R=rollback/20261205_shift_claims_bread_rollback.sql

D=poppies_scb
fresh $D || { echo "base did not build"; exit 1; }
out=$(cat $M tests/shift_claims_bread_test.sql | $P -1 -d $D 2>&1)
res=$(grep -o 'SCB-RESULTS .*' <<<"$out" | head -1)
if [ -z "$res" ]; then bad "test did not reach SCB-RESULTS"; echo "$out" | tail -20; else echo "$res" | sed 's/", "/"\n  "/g'; grep -q '"failed": 0' <<<"$res" || fail=1; fi
[ "$(q $D "select to_regclass('supplier_claims') is null")" = t ] && ok "test left nothing behind" || bad "test residue"

$P -1 -d $D -f $M >/dev/null || bad "migration did not apply"
[ "$(q $D "select count(*) from pg_proc p where p.proname in ('claim_report','claim_update','claim_list','claim_json','claim_pilot','claim_reply','shift_handover','bread_order_helper') and (has_function_privilege('anon', p.oid, 'execute') or has_function_privilege('authenticated', p.oid, 'execute'))")" = 0 ] && ok "anon/authenticated cannot execute" || bad "functions exposed"
[ "$(q $D "select has_table_privilege('anon','supplier_claims','select') or has_table_privilege('authenticated','supplier_claim_ops','select')")" = f ] && ok "anon cannot read claim tables" || bad "tables exposed"
$P -1 -d $D -f $M >/dev/null 2>&1 && bad "re-run was not refused" || ok "re-run refused"
$P -1 -d $D -f $R >/dev/null || bad "clean rollback failed"
[ "$(q $D "select to_regclass('supplier_claims') is null and to_regclass('supplier_claims_archived') is null and not exists (select 1 from pg_proc where proname in ('claim_report','shift_handover','bread_order_helper'))")" = t ] && ok "rollback dropped empty tables and functions" || bad "rollback left objects"
$P -1 -d $D -f $M >/dev/null && ok "re-applies after rollback" || bad "re-apply failed"
q $D "insert into invoice_lines (source_id, line_no, supplier, invoice_date, kind, description, qty) values ('RB1', 1, 'Sup', current_date, 'invoice', 'Thing', 4)" >/dev/null
r=$(q $D "select claim_report('00000000-0000-4000-8000-0000000000aa', 'RB1', 1, 'short', 2, 2, null, 'Local A', false, timestamptz '2026-12-06 10:00+11')->>'http'")
[ "$r" = 200 ] && ok "claim reported before rollback" || bad "claim report $r"
$P -1 -d $D -f $R >/dev/null || bad "rollback with a claim failed"
[ "$(q $D "select (select count(*) from supplier_claims_archived) = 1 and (select count(*) from supplier_claim_events_archived) = 1 and to_regclass('supplier_claims') is null")" = t ] && ok "rollback archived the claim and its evidence" || bad "claim not archived"

C=poppies_scb_conc
fresh $C && $P -1 -d $C -f $M >/dev/null || bad "concurrency db"
q $C "insert into invoice_lines (source_id, line_no, supplier, invoice_date, kind, description, qty) values ('CC1', 1, 'Sup', current_date, 'invoice', 'Thing', 6)" >/dev/null
call="select claim_report('00000000-0000-4000-8000-0000000000cc', 'CC1', 1, 'damaged', 6, 2, 'squashed', 'Local B', false, timestamptz '2026-12-07 09:00+11')->'body'->'claim'->>'id'"
a=$(psql -X -At -d $C -c "begin; select pg_sleep(0.3); $call; select pg_sleep(0.6); commit;" | sed -n 2p) &
sleep 0.1; b=$(psql -X -At -d $C -c "$call"); wait
[ "$(q $C "select count(*) from supplier_claims")" = 1 ] && ok "racing same op_id: one claim" || bad "racing same op_id made $(q $C "select count(*) from supplier_claims") claims"
[ -n "$b" ] && [ "$b" = "$(q $C "select id from supplier_claims")" ] && ok "racing retry got the same claim" || bad "racing retry answer '$b'"
call2="select claim_report(gen_random_uuid(), 'CC1', 1, 'damaged', 6, 1, null, 'Local A', false, timestamptz '2026-12-07 09:00+11')->>'http'"
[ "$(q $C "$call2")" = 409 ] && ok "second op for the same line and kind: already reported" || bad "duplicate claim allowed"

[ $fail = 0 ] && echo "ALL OK" || echo "SOME FAILED"
exit $fail
