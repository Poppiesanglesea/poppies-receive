#!/usr/bin/env bash
# Local validation of shift_notes (Part 1b, 5 Dec 2026). Needs a DISPOSABLE PostgreSQL 16+; never point this at production.
#   PGHOST=/tmp PGPORT=54329 PGUSER=postgres db/tests/run_shift_notes_local.sh
# 1. migration + tests/shift_notes_test.sql in one transaction (always raises SN-RESULTS, so it rolls back)
# 2. privileges; re-run refused; storage bucket created private; rollback drops an empty table; rollback archives a
#    table holding notes; re-apply after rollback
# 3. two sessions racing shift_note_add with the same op_id: one note, both get the same answer
set -uo pipefail
cd "$(dirname "$0")/.."
P="psql -X -q -v ON_ERROR_STOP=1"
fail=0
ok() { echo "pass: $1"; }
bad() { echo "FAIL: $1"; fail=1; }
q() { psql -X -At -d "$1" -c "$2"; }
# base = production structure for the tables these functions read (no business data) + a minimal storage.buckets stand-in
fresh() { dropdb --if-exists "$1" >/dev/null; createdb "$1"; $P -d "$1" -f tests/local/ordering_base.sql >/dev/null
  $P -1 -d "$1" -f migrations/20261130_ordering_v1_01.sql >/dev/null
  $P -d "$1" -c "create schema storage; create table storage.buckets (id text primary key, name text not null, public boolean default false,
    file_size_limit bigint, allowed_mime_types text[]);" >/dev/null; }
M=migrations/20261207_shift_notes.sql
R=rollback/20261207_shift_notes_rollback.sql

D=poppies_sn
fresh $D || { echo "base did not build"; exit 1; }
out=$(cat $M tests/shift_notes_test.sql | $P -1 -d $D 2>&1)
res=$(grep -o 'SN-RESULTS .*' <<<"$out" | head -1)
if [ -z "$res" ]; then bad "test did not reach SN-RESULTS"; echo "$out" | tail -20; else echo "$res" | sed 's/", "/"\n  "/g'; grep -q '"failed": 0' <<<"$res" || fail=1; fi
[ "$(q $D "select to_regclass('shift_notes') is null")" = t ] && ok "test left nothing behind" || bad "test residue"

$P -1 -d $D -f $M >/dev/null || bad "migration did not apply"
[ "$(q $D "select count(*) from pg_proc p where p.proname like 'shift_note%' and (has_function_privilege('anon', p.oid, 'execute') or has_function_privilege('authenticated', p.oid, 'execute'))")" = 0 ] && ok "anon/authenticated cannot execute" || bad "functions exposed"
[ "$(q $D "select count(*) from pg_proc p where p.proname like 'shift_note%' and has_function_privilege('service_role', p.oid, 'execute')")" = 9 ] && ok "service_role can execute all 9" || bad "service_role execute"
[ "$(q $D "select has_table_privilege('anon','shift_notes','select') or has_table_privilege('authenticated','shift_notes','insert')")" = f ] && ok "anon/authenticated cannot read or write shift_notes" || bad "table exposed"
[ "$(q $D "select has_table_privilege('service_role','shift_notes','select,insert,update') and not has_table_privilege('service_role','shift_notes','delete') and not has_table_privilege('service_role','shift_notes','truncate')")" = t ] && ok "service_role: select/insert/update, no delete/truncate" || bad "service_role table privileges"
[ "$(q $D "select relrowsecurity from pg_class where oid = 'public.shift_notes'::regclass")" = t ] && ok "RLS on" || bad "RLS off"
[ "$(q $D "select prosecdef from pg_proc where proname = 'shift_note_add'")" = t ] && ok "shift_note_add is SECURITY DEFINER" || bad "not security definer"
[ "$(q $D "select public = false and file_size_limit = 2097152 and allowed_mime_types = array['image/jpeg'] from storage.buckets where id = 'shift-note-photos'")" = t ] && ok "private photo bucket created" || bad "bucket"
$P -1 -d $D -f $M >/dev/null 2>&1 && bad "re-run was not refused" || ok "re-run refused"
$P -1 -d $D -f $R >/dev/null || bad "clean rollback failed"
[ "$(q $D "select to_regclass('shift_notes') is null and to_regclass('shift_notes_archived') is null and not exists (select 1 from pg_proc where proname like 'shift_note%')")" = t ] && ok "rollback dropped the empty table and functions" || bad "rollback left objects"
$P -1 -d $D -f $R >/dev/null 2>&1 && bad "rollback re-run was not refused" || ok "rollback re-run refused"
$P -1 -d $D -f $M >/dev/null && ok "re-applies after rollback (bucket already there is fine)" || bad "re-apply failed"
r=$(q $D "select shift_note_add('00000000-0000-4000-8000-0000000000aa', 'heads_up', null, 'Kept', null, null, null, null, null, 'Local A', false, now())->>'http'")
[ "$r" = 200 ] && ok "note added before rollback" || bad "note add $r"
$P -1 -d $D -f $R >/dev/null || bad "rollback with a note failed"
[ "$(q $D "select (select count(*) from shift_notes_archived) = 1 and to_regclass('shift_notes') is null")" = t ] && ok "rollback archived the note" || bad "note not archived"

# no storage schema (plain Postgres): applies without the bucket
N=poppies_sn_nostorage
dropdb --if-exists $N >/dev/null; createdb $N; $P -d $N -f tests/local/ordering_base.sql >/dev/null; $P -1 -d $N -f migrations/20261130_ordering_v1_01.sql >/dev/null
$P -1 -d $N -f $M >/dev/null && ok "applies where there is no storage schema" || bad "needs storage schema"

# missing helper: refused
X=poppies_sn_guard
dropdb --if-exists $X >/dev/null; createdb $X; $P -d $X -f tests/local/ordering_base.sql >/dev/null
$P -1 -d $X -f $M >/dev/null 2>&1 && bad "applied without order_staff_ok" || ok "refused without order_staff_ok"

C=poppies_sn_conc
fresh $C && $P -1 -d $C -f $M >/dev/null || bad "concurrency db"
call="select shift_note_add('00000000-0000-4000-8000-0000000000cc', 'unfinished', null, 'Race', null, null, null, null, null, 'Local B', false, now())->'body'->'note'->>'id'"
a=$(psql -X -At -d $C -c "begin; select pg_sleep(0.3); $call; select pg_sleep(0.6); commit;" | sed -n 2p) &
sleep 0.1; b=$(psql -X -At -d $C -c "$call"); wait
[ "$(q $C "select count(*) from shift_notes")" = 1 ] && ok "racing same op_id: one note" || bad "racing same op_id made $(q $C "select count(*) from shift_notes") notes"
[ -n "$b" ] && [ "$b" = "$(q $C "select id from shift_notes")" ] && ok "racing retry got the same note" || bad "racing retry answer '$b'"

[ $fail = 0 ] && echo "ALL OK" || echo "SOME FAILED"
exit $fail
