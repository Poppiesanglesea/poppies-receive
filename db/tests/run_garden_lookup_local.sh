#!/usr/bin/env bash
# Local validation of garden_lookup (5 Dec 2026). Needs a DISPOSABLE PostgreSQL 16+; never point this at production.
#   PGHOST=/tmp PGPORT=54329 PGUSER=postgres db/tests/run_garden_lookup_local.sh
# 1. migration + tests/garden_lookup_test.sql in one transaction (always raises GL-RESULTS, so it rolls back)
# 2. re-run refused; clean rollback drops everything incl. the empty bucket; rollback with a report/photo archives them
#    and keeps a bucket that holds files; re-apply after rollback; size-list guard refuses a missing SKU
set -uo pipefail
cd "$(dirname "$0")/.."
P="psql -X -q -v ON_ERROR_STOP=1"
fail=0
ok() { echo "pass: $1"; }
bad() { echo "FAIL: $1"; fail=1; }
q() { psql -X -At -d "$1" -c "$2"; }
fresh() { dropdb --if-exists "$1" >/dev/null; createdb "$1"; $P -d "$1" -f tests/local/garden_lookup_base.sql >/dev/null; }
M=migrations/20261207_garden_lookup.sql
R=rollback/20261207_garden_lookup_rollback.sql

D=poppies_gl
fresh $D || { echo "base did not build"; exit 1; }
out=$(cat $M tests/garden_lookup_test.sql | $P -1 -d $D 2>&1)
res=$(grep -o 'GL-RESULTS .*' <<<"$out" | head -1)
if [ -z "$res" ]; then bad "test did not reach GL-RESULTS"; echo "$out" | tail -20; else echo "$res"; grep -q '"failed": 0' <<<"$res" || fail=1; fi
[ "$(q $D "select to_regclass('garden_lookup_sizes') is null and not exists (select 1 from storage.buckets where id = 'garden-lookup')")" = t ] && ok "test left nothing behind" || bad "test residue"

$P -1 -d $D -f $M >/dev/null || bad "migration did not apply"
$P -1 -d $D -f $M >/dev/null 2>&1 && bad "re-run was not refused" || ok "re-run refused"
$P -1 -d $D -f $R >/dev/null || bad "clean rollback failed"
[ "$(q $D "select to_regclass('garden_lookup_sizes') is null and to_regclass('garden_lookup_media') is null and to_regclass('garden_lookup_unmatched') is null and to_regclass('garden_lookup_media_archived') is null and not exists (select 1 from storage.buckets where id = 'garden-lookup') and not exists (select 1 from pg_proc where proname like 'garden\_%')")" = t ] && ok "clean rollback removed tables, functions and empty bucket" || bad "clean rollback left objects"
[ "$(q $D "select count(*) from storage.buckets where id = 'delivery-photos'")" = 1 ] && ok "other buckets untouched" || bad "other bucket touched"
$P -1 -d $D -f $M >/dev/null && ok "re-applies after rollback" || bad "re-apply failed"
q $D "select garden_unmatched_add('00000000-0000-4000-8000-0000000000aa', 'unmatched/a.jpg', null, null, null, 'Fern'); select garden_media_add('I_DUCK', 'V_DUCK', 'shop', 'shop/V_DUCK/a.jpg', null, 'Fern'); insert into storage.objects (bucket_id, name) values ('garden-lookup', 'unmatched/a.jpg')" >/dev/null
$P -1 -d $D -f $R >/dev/null || bad "rollback with rows failed"
[ "$(q $D "select (select count(*) from garden_lookup_unmatched_archived) = 1 and (select count(*) from garden_lookup_media_archived) = 1 and exists (select 1 from storage.buckets where id = 'garden-lookup')")" = t ] && ok "rollback archived report and photo row, kept the bucket with files" || bad "rollback lost evidence"
$P -1 -d $D -f $R >/dev/null 2>&1 && bad "rollback re-run was not refused" || ok "rollback re-run refused"

E=poppies_gl_guard
fresh $E
q $E "update square_variation_identity set sku = 'GONE' where sku = 'PR2021-GR-XL'" >/dev/null
o=$($P -1 -d $E -f $M 2>&1) && bad "missing SKU not refused" || { grep -q 'PR2021-GR-XL (0 matches)' <<<"$o" && ok "size guard names the missing SKU" || bad "guard message: $o"; }
[ "$(q $E "select to_regclass('garden_lookup_sizes') is null and not exists (select 1 from storage.buckets where id = 'garden-lookup')")" = t ] && ok "refused apply left nothing" || bad "refused apply left residue"

[ $fail = 0 ] && echo "ALL OK" || echo "SOME FAILED"
exit $fail
