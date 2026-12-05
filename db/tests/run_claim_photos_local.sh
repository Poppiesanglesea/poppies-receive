#!/usr/bin/env bash
# Local validation of 20261212_claim_photos (5 Dec 2026). DISPOSABLE PostgreSQL 16+ only; never production.
#   PGHOST=/tmp PGPORT=54329 PGUSER=postgres db/tests/run_claim_photos_local.sh
set -uo pipefail
cd "$(dirname "$0")/.."
P="psql -X -q -v ON_ERROR_STOP=1"
fail=0
ok() { echo "pass: $1"; }
bad() { echo "FAIL: $1"; fail=1; }
q() { psql -X -At -d "$1" -c "$2"; }
fresh() { dropdb --if-exists "$1" >/dev/null 2>&1; createdb "$1"; $P -d "$1" -f tests/local/ordering_base.sql >/dev/null
  $P -1 -d "$1" -f migrations/20261130_ordering_v1_01.sql >/dev/null && $P -d "$1" -f tests/local/shift_claims_bread_overlay.sql >/dev/null
  $P -d "$1" -c "create schema storage; create table storage.buckets (id text primary key, name text not null, public boolean default false,
    file_size_limit bigint, allowed_mime_types text[]);" >/dev/null; }
A=migrations/20261205_shift_claims_bread.sql
M=migrations/20261212_claim_photos.sql
R=rollback/20261212_claim_photos_rollback.sql
LIVE_REPORT=c5fb224df84cb8fe846a4a9bf300474f   # live claim_report / claim_json before 20261212 (checked 5 Dec 2026)
LIVE_JSON=4113208040828b9547e1740e949a4f42
md5f() { q "$1" "select md5(prosrc) from pg_proc where proname = '$2'"; }

D=poppies_cp
fresh $D || { echo "base did not build"; exit 1; }
out=$(cat $A $M tests/claim_photos_test.sql | $P -1 -d $D 2>&1)
res=$(grep -o 'CP-RESULTS .*' <<<"$out" | head -1)
if [ -z "$res" ]; then bad "test did not reach CP-RESULTS"; echo "$out" | tail -20; else echo "$res"; grep -q '"failed": 0' <<<"$res" || fail=1; fi
[ "$(q $D "select to_regclass('supplier_claims') is null")" = t ] && ok "test left nothing behind" || bad "test residue"

$P -1 -d $D -f $M >/dev/null 2>&1 && bad "applied without 20261205" || ok "refused without 20261205"
$P -1 -d $D -f $A >/dev/null || bad "20261205"
[ "$(md5f $D claim_report)" = $LIVE_REPORT ] && [ "$(md5f $D claim_json)" = $LIVE_JSON ] && ok "before: functions match live md5" || bad "before md5"
q $D "insert into invoice_lines (source_id, line_no, supplier, invoice_date, kind, description, qty) values ('P1', 1, 'Sup', current_date, 'invoice', 'Thing', 4)" >/dev/null
r=$(q $D "select claim_report('00000000-0000-4000-8000-0000000000b1', 'P1', 1, 'short', 2, 2, null, 'Local A', false, timestamptz '2026-12-06 10:00+11')->>'http'")
[ "$r" = 200 ] && ok "a claim stored before apply" || bad "pre claim $r"
$P -1 -d $D -f $M >/dev/null && ok "applies over an existing claim" || bad "migration did not apply"
r=$(q $D "select claim_report('00000000-0000-4000-8000-0000000000b1', 'P1', 1, 'short', 2, 2, null, 'Local A', false, timestamptz '2026-12-06 10:00+11')->'body'->>'replayed'")
[ "$r" = true ] && ok "retry of a pre-apply report still replays" || bad "pre-apply replay $r"
[ "$(q $D "select count(*) from pg_proc where proname = 'claim_report'")" = 1 ] && ok "one claim_report (old signature dropped)" || bad "claim_report overloads"
[ "$(q $D "select count(*) from pg_proc p where p.proname in ('claim_report','claim_json') and (has_function_privilege('anon', p.oid, 'execute') or has_function_privilege('authenticated', p.oid, 'execute'))")" = 0 ] && ok "anon/authenticated cannot execute" || bad "exposed"
[ "$(q $D "select bool_and(has_function_privilege('service_role', p.oid, 'execute') and p.prosecdef) from pg_proc p where p.proname in ('claim_report','claim_json')")" = t ] && ok "service_role execute, SECURITY DEFINER" || bad "privileges"
[ "$(q $D "select public = false and file_size_limit = 2097152 and allowed_mime_types = array['image/jpeg'] from storage.buckets where id = 'claim-photos'")" = t ] && ok "private claim-photos bucket created" || bad "bucket"
$P -1 -d $D -f $M >/dev/null 2>&1 && bad "re-run was not refused" || ok "re-run refused"
r=$(q $D "select claim_report('00000000-0000-4000-8000-0000000000b2', 'P1', 1, 'damaged', 2, 1, null, 'Local A', false, timestamptz '2026-12-06 10:00+11', 'claims/00000000-0000-4000-8000-0000000000b2.jpg')->>'http'")
[ "$r" = 200 ] && ok "claim with photo before rollback" || bad "photo claim $r"
$P -1 -d $D -f $R >/dev/null && ok "rollback applies" || bad "rollback failed"
[ "$(md5f $D claim_report)" = $LIVE_REPORT ] && [ "$(md5f $D claim_json)" = $LIVE_JSON ] && ok "rollback restores the live bodies" || bad "rollback md5"
[ "$(q $D "select count(*) from supplier_claims where photo_path is not null")" = 1 ] && ok "rollback keeps the claim and its photo path" || bad "rollback lost data"
[ "$(q $D "select count(*) from pg_proc p where p.proname in ('claim_report','claim_json') and (has_function_privilege('anon', p.oid, 'execute') or not has_function_privilege('service_role', p.oid, 'execute'))")" = 0 ] && ok "restored functions are service_role only" || bad "restored privileges"
$P -1 -d $D -f $R >/dev/null 2>&1 && bad "rollback re-run was not refused" || ok "rollback re-run refused"
$P -1 -d $D -f $M >/dev/null && ok "re-applies after rollback" || bad "re-apply failed"

# plain Postgres with no storage schema: applies without the bucket
N=poppies_cp_nostorage
dropdb --if-exists $N >/dev/null 2>&1; createdb $N; $P -d $N -f tests/local/ordering_base.sql >/dev/null
$P -1 -d $N -f migrations/20261130_ordering_v1_01.sql >/dev/null && $P -d $N -f tests/local/shift_claims_bread_overlay.sql >/dev/null
$P -1 -d $N -f $A >/dev/null && $P -1 -d $N -f $M >/dev/null && ok "applies with no storage schema" || bad "no-storage apply"

[ $fail = 0 ] && echo "ALL OK" || { echo "SOME CHECKS FAILED"; exit 1; }
