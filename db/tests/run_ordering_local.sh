#!/usr/bin/env bash
# Local validation of ordering_v1_01 (30 Nov 2026). Needs a DISPOSABLE PostgreSQL 16+; never point this at production.
#   PGHOST=/tmp PGPORT=54329 PGUSER=postgres db/tests/run_ordering_local.sh
# 1. migration + db/tests/ordering_v1_rollback_test.sql in one transaction (always raises OV-RESULTS, so it rolls back)
# 2. clean rollback: tables dropped, columns gone, delivery_app_selfcheck restored byte-for-byte
# 3. rollback refuses while supplier_schedules holds calendar values (nothing changed)
# 4. rollback with staff requests archives them; the migration re-applies afterwards
# 5. concurrency: two sessions racing order_request_add (tests/ordering_v1_concurrency.sh)
set -uo pipefail
cd "$(dirname "$0")/.."
P="psql -X -q -v ON_ERROR_STOP=1"
fail=0
ok() { echo "pass: $1"; }
bad() { echo "FAIL: $1"; fail=1; }
fresh() { dropdb --if-exists "$1" >/dev/null; createdb "$1"; $P -d "$1" -f tests/local/ordering_base.sql >/dev/null; }
q() { psql -X -At -d "$1" -c "$2"; }

D=poppies_ordering
fresh $D
out=$(cat migrations/20261130_ordering_v1_01.sql tests/ordering_v1_rollback_test.sql | $P -1 -d $D 2>&1)
res=$(grep -o 'OV-RESULTS .*' <<<"$out" | head -1)
if [ -z "$res" ]; then bad "test did not reach OV-RESULTS"; echo "$out" | tail -20; else echo "$res"; grep -q '"failed": 0' <<<"$res" || fail=1; fi
[ "$(q $D "select to_regclass('order_requests') is null")" = t ] && ok "test left nothing behind" || bad "test residue"

C=poppies_ordering_conc
fresh $C
$P -1 -d $C -f migrations/20261130_ordering_v1_01.sql >/dev/null || bad "migration did not apply (concurrency db)"
tests/ordering_v1_concurrency.sh $C || fail=1

before=$(q $D "select md5(pg_get_functiondef('delivery_app_selfcheck()'::regprocedure))")
$P -1 -d $D -f migrations/20261130_ordering_v1_01.sql >/dev/null || bad "migration did not apply"
[ "$(q $D "select (delivery_app_selfcheck()->>'ok')")" = true ] && ok "selfcheck ok after apply" || bad "selfcheck after apply: $(q $D "select delivery_app_selfcheck()")"
$P -1 -d $D -f migrations/20261130_ordering_v1_01.sql >/dev/null 2>&1 && bad "re-run was not refused" || ok "re-run refused"
$P -1 -d $D -f rollback/20261130_ordering_v1_01_rollback.sql >/dev/null || bad "clean rollback failed"
[ "$(q $D "select to_regclass('order_requests') is null and to_regclass('v_order_requests') is null and to_regclass('order_requests_archived') is null")" = t ] && ok "rollback dropped empty tables" || bad "tables left"
[ "$(q $D "select count(*) from information_schema.columns where table_name = 'supplier_schedules'")" = 13 ] && ok "rollback removed the 9 columns" || bad "columns left"
[ "$(q $D "select md5(pg_get_functiondef('delivery_app_selfcheck()'::regprocedure))")" = "$before" ] && ok "selfcheck restored byte-for-byte" || bad "selfcheck differs"
[ "$(q $D "select count(*) from pg_proc where proname like 'order\_%'")" = 0 ] && ok "no order_ functions left" || bad "functions left"
[ "$(q $D "select count(*) from cron.job where jobname = 'order-sheet-snapshot'")" = 0 ] && ok "cron job removed" || bad "cron job left"
[ "$(q $D "select to_regclass('order_sheet_snapshot') is null")" = t ] && ok "snapshot tables dropped" || bad "snapshot left"

$P -1 -d $D -f migrations/20261130_ordering_v1_01.sql >/dev/null || bad "re-apply after rollback failed"
# review 30 Nov: a later selfcheck edit that keeps the order_ check must block the rollback (nothing changed)
q $D "do \$\$ begin execute replace(pg_get_functiondef('delivery_app_selfcheck()'::regprocedure), '''checked_at''', '''checked_at_later'''); end \$\$" >/dev/null
$P -1 -d $D -f rollback/20261130_ordering_v1_01_rollback.sql >/dev/null 2>&1 && bad "rollback ran over a later selfcheck edit" || ok "rollback refused after a later selfcheck edit"
[ "$(q $D "select delivery_app_selfcheck() ? 'checked_at_later' and to_regclass('order_requests') is not null")" = t ] && ok "later selfcheck edit kept" || bad "later edit lost"
q $D "select fn_backup_restore('delivery_app_selfcheck', 'post-ordering-v1-2026-11-30')" >/dev/null
q $D "insert into supplier_schedules (supplier_key, cutoff_local) values ('local x', '13:00')" >/dev/null
$P -1 -d $D -f rollback/20261130_ordering_v1_01_rollback.sql >/dev/null 2>&1 && bad "rollback ran with calendar values" || ok "rollback refused with calendar values"
[ "$(q $D "select to_regclass('order_requests') is not null and exists (select 1 from supplier_schedules where cutoff_local is not null)")" = t ] && ok "refused rollback changed nothing" || bad "refused rollback changed data"
q $D "delete from supplier_schedules where supplier_key = 'local x'" >/dev/null

q $D "insert into stock_items (name, department, count_unit) values ('Local item', 'Grocer', 'each')" >/dev/null
q $D "select order_request_add(jsonb_build_object('stock_item_id', (select max(id) from stock_items)), gen_random_uuid(), 'Local A')" >/dev/null
$P -1 -d $D -f rollback/20261130_ordering_v1_01_rollback.sql >/dev/null || bad "rollback with requests failed"
[ "$(q $D "select count(*) from order_requests_archived")" = 1 ] && ok "requests archived" || bad "requests not archived"
[ "$(q $D "select to_regclass('order_request_add_ops_archived') is not null")" = t ] && ok "add ops archived" || bad "add ops not archived"
[ "$(q $D "select has_table_privilege('anon', 'order_requests_archived', 'select')")" = f ] && ok "archive not readable by anon" || bad "archive readable"
$P -1 -d $D -f migrations/20261130_ordering_v1_01.sql >/dev/null && ok "re-applies after an archiving rollback" || bad "re-apply after archive failed"
exit $fail
