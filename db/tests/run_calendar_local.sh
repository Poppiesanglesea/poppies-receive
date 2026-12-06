#!/usr/bin/env bash
# Local validation of 20261213_calendar_notes (6 Dec 2026). DISPOSABLE PostgreSQL 16+ only.
#   PGHOST=/tmp PGPORT=54329 PGUSER=postgres db/tests/run_calendar_local.sh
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
C=migrations/20261209_shift_notes_use_soon_optional_text.sql
M=migrations/20261213_calendar_notes.sql
R=rollback/20261213_calendar_notes_rollback.sql
LIVE_LIST_MD5=0acc3034c2c28ad08af4fe5a1a7cc5aa   # live shift_notes_list (20261207), checked 6 Dec 2026
md5list() { q "$1" "select md5(prosrc) from pg_proc where proname = 'shift_notes_list'"; }

D=poppies_cal
fresh $D || { echo "base did not build"; exit 1; }
out=$(cat $A $B $C $M tests/calendar_test.sql | $P -1 -d $D 2>&1)
res=$(grep -o 'CAL-RESULTS .*' <<<"$out" | head -1)
if [ -z "$res" ]; then bad "test did not reach CAL-RESULTS"; echo "$out" | tail -20; else echo "$res" | sed 's/", "/"\n  "/g'; grep -q '"failed": 0' <<<"$res" || fail=1; fi
[ "$(q $D "select to_regclass('shift_notes') is null and to_regclass('calendar_notes') is null")" = t ] && ok "test left nothing behind" || bad "test residue"

$P -1 -d $D -f $A >/dev/null || bad "20261207"
$P -1 -d $D -f $M >/dev/null 2>&1 && bad "applied without 20261208" || ok "refused without 20261208"
$P -1 -d $D -f $B >/dev/null || bad "20261208"
$P -1 -d $D -f $C >/dev/null || bad "20261209"
[ "$(md5list $D)" = $LIVE_LIST_MD5 ] && ok "shift_notes_list before = live md5" || bad "list md5 before $(md5list $D)"
r=$(q $D "select shift_note_add(gen_random_uuid(), 'heads_up', null, 'Before', null, null, null, null, null, 'Local A', false, now())->>'http'")
[ "$r" = 200 ] && ok "a note stored before apply" || bad "pre note $r"
$P -1 -d $D -f $M >/dev/null && ok "applies over existing notes" || bad "migration did not apply"
[ "$(q $D "select count(*) from pg_proc p where (p.proname like 'calendar%' or p.proname = 'shift_notes_list') and (has_function_privilege('anon', p.oid, 'execute') or has_function_privilege('authenticated', p.oid, 'execute') or has_function_privilege('public', p.oid, 'execute'))")" = 0 ] && ok "anon/authenticated/public cannot execute" || bad "functions exposed"
[ "$(q $D "select count(*) from pg_proc p where p.proname like 'calendar%' and has_function_privilege('service_role', p.oid, 'execute')")" = 8 ] && ok "service_role executes all 8 calendar functions" || bad "service_role execute"
[ "$(q $D "select has_table_privilege('anon', 'calendar_notes', 'select') or has_table_privilege('authenticated', 'calendar_note_days', 'select')")" = f ] && ok "anon/authenticated cannot read the tables" || bad "tables readable"
[ "$(q $D "select has_table_privilege('service_role', 'calendar_notes', 'delete') or has_table_privilege('service_role', 'calendar_note_days', 'delete')")" = f ] && ok "service_role cannot delete" || bad "service_role delete"
[ "$(q $D "select relrowsecurity from pg_class where relname in ('calendar_notes','calendar_note_days')" | sort -u)" = t ] && ok "RLS on" || bad "RLS off"
$P -1 -d $D -f $M >/dev/null 2>&1 && bad "re-run not refused" || ok "re-run refused"
r=$(q $D "select calendar_note_add(gen_random_uuid(), 'delivery', null, null, 'Rolls', 'weekly', array[2]::smallint[], current_date, null, 'Local A', false, now())->>'http'")
[ "$r" = 200 ] && ok "note added" || bad "add $r"
$P -1 -d $D -f $R >/dev/null || bad "rollback failed"
[ "$(md5list $D)" = $LIVE_LIST_MD5 ] && ok "rollback restored shift_notes_list byte for byte" || bad "rollback md5 $(md5list $D)"
[ "$(q $D "select has_function_privilege('anon', 'shift_notes_list(timestamptz)', 'execute')")" = f ] && ok "restored list still service_role only" || bad "restored list exposed"
[ "$(q $D "select count(*) from calendar_notes_archived")" = 1 ] && ok "rollback archived the note" || bad "note lost"
[ "$(q $D "select count(*) from pg_proc where proname like 'calendar%'")" = 0 ] && ok "rollback dropped the calendar functions" || bad "functions left"
$P -1 -d $D -f $R >/dev/null 2>&1 && bad "rollback re-run not refused" || ok "rollback re-run refused"
$P -1 -d $D -f $M >/dev/null 2>&1 && bad "applied over an archived copy" || ok "re-apply refused while an archive exists"
$P -d $D -c "drop table calendar_note_days_archived; drop table calendar_notes_archived" >/dev/null
$P -1 -d $D -f $M >/dev/null && ok "re-applies after rollback" || bad "re-apply failed"
$P -1 -d $D -f $R >/dev/null && [ "$(q $D "select to_regclass('calendar_notes_archived') is null and to_regclass('calendar_notes') is null")" = t ] && ok "empty rollback drops the tables" || bad "empty rollback"

[ $fail = 0 ] && echo "ALL OK" || echo "SOME FAILED"
exit $fail
