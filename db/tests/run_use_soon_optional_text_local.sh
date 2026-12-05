#!/usr/bin/env bash
# Local validation of 20261209_shift_notes_use_soon_optional_text (5 Dec 2026). DISPOSABLE PostgreSQL 16+ only.
#   PGHOST=/tmp PGPORT=54329 PGUSER=postgres db/tests/run_use_soon_optional_text_local.sh
set -uo pipefail
cd "$(dirname "$0")/.."
P="psql -X -q -v ON_ERROR_STOP=1"
fail=0
ok() { echo "pass: $1"; }
bad() { echo "FAIL: $1"; fail=1; }
q() { psql -X -At -d "$1" -c "$2"; }
fresh() { dropdb --if-exists "$1" >/dev/null 2>&1; createdb "$1"; $P -d "$1" -f tests/local/ordering_base.sql >/dev/null
  $P -1 -d "$1" -f migrations/20261130_ordering_v1_01.sql >/dev/null
  $P -d "$1" -c "create schema storage; create table storage.buckets (id text primary key, name text not null, public boolean default false,
    file_size_limit bigint, allowed_mime_types text[]);" >/dev/null; }
A=migrations/20261207_shift_notes.sql
B=migrations/20261208_shift_notes_use_soon_item.sql
M=migrations/20261209_shift_notes_use_soon_optional_text.sql
R=rollback/20261209_shift_notes_use_soon_optional_text_rollback.sql
LIVE_MD5=77d0657aab7d666ba9c901f22ba80c3b   # live shift_note_add after 20261208 (checked 5 Dec 2026)
OLD_CK='CHECK (((body = btrim(body)) AND ((length(body) >= 1) AND (length(body) <= 280))))'
md5add() { q "$1" "select md5(prosrc) from pg_proc where proname = 'shift_note_add'"; }
ck() { q "$1" "select pg_get_constraintdef(oid) from pg_constraint where conname = 'shift_notes_body_check'"; }

D=poppies_uot
fresh $D || { echo "base did not build"; exit 1; }
out=$(cat $A $B $M tests/use_soon_optional_text_test.sql | $P -1 -d $D 2>&1)
res=$(grep -o 'UOT-RESULTS .*' <<<"$out" | head -1)
if [ -z "$res" ]; then bad "test did not reach UOT-RESULTS"; echo "$out" | tail -20; else echo "$res" | sed 's/", "/"\n  "/g'; grep -q '"failed": 0' <<<"$res" || fail=1; fi
[ "$(q $D "select to_regclass('shift_notes') is null")" = t ] && ok "test left nothing behind" || bad "test residue"

$P -1 -d $D -f $A >/dev/null || bad "20261207"
$P -1 -d $D -f $M >/dev/null 2>&1 && bad "applied without 20261208" || ok "refused without 20261208"
$P -1 -d $D -f $B >/dev/null || bad "20261208"
[ "$(md5add $D)" = $LIVE_MD5 ] && ok "20261208 shift_note_add matches the live md5" || bad "20261208 md5 $(md5add $D)"
[ "$(ck $D)" = "$OLD_CK" ] && ok "body check before = live" || bad "body check before: $(ck $D)"
r=$(q $D "select shift_note_add(gen_random_uuid(), 'heads_up', null, 'Before', null, null, null, null, null, 'Local A', false, now())->>'http'")
[ "$r" = 200 ] && ok "a note stored before apply" || bad "pre note $r"
$P -1 -d $D -f $M >/dev/null && ok "applies over existing notes" || bad "migration did not apply"
[ "$(q $D "select count(*) from pg_proc p where p.proname = 'shift_note_add' and (has_function_privilege('anon', p.oid, 'execute') or has_function_privilege('authenticated', p.oid, 'execute'))")" = 0 ] && ok "anon/authenticated cannot execute" || bad "exposed"
[ "$(q $D "select has_function_privilege('service_role', p.oid, 'execute') and p.prosecdef from pg_proc p where p.proname = 'shift_note_add'")" = t ] && ok "service_role execute, SECURITY DEFINER" || bad "privileges"
$P -1 -d $D -f $M >/dev/null 2>&1 && bad "re-run not refused" || ok "re-run refused"
r=$(q $D "select shift_note_add(gen_random_uuid(), 'use_soon', null, '', current_date, null, 'Basil', null, null, 'Local A', false, now())->>'http'")
[ "$r" = 200 ] && ok "empty-text use soon saved" || bad "empty-text add $r"
$P -1 -d $D -f $R >/dev/null 2>&1 && bad "rollback ran with an empty-text note" || ok "rollback refused while a note has no text"
$P -d $D -c "update shift_notes set body = 'Basil' where body = ''" >/dev/null
$P -1 -d $D -f $R >/dev/null || bad "rollback failed"
[ "$(md5add $D)" = $LIVE_MD5 ] && ok "rollback restored shift_note_add byte for byte" || bad "rollback md5 $(md5add $D)"
[ "$(ck $D)" = "$OLD_CK" ] && ok "rollback restored the body check" || bad "rollback check: $(ck $D)"
[ "$(q $D "select count(*) from shift_notes")" = 2 ] && ok "rollback kept notes" || bad "notes lost"
$P -1 -d $D -f $R >/dev/null 2>&1 && bad "rollback re-run not refused" || ok "rollback re-run refused"
$P -1 -d $D -f $M >/dev/null && ok "re-applies after rollback" || bad "re-apply failed"

[ $fail = 0 ] && echo "ALL OK" || echo "SOME FAILED"
exit $fail
