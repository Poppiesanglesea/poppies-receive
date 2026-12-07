#!/usr/bin/env bash
# Local validation of 20261216_remove_notes (7 Dec 2026). DISPOSABLE PostgreSQL 16+ only.
#   PGHOST=/tmp PGPORT=54329 PGUSER=postgres db/tests/run_remove_notes_local.sh
set -uo pipefail
cd "$(dirname "$0")/.."
P="psql -X -q -v ON_ERROR_STOP=1"
fail=0
ok() { echo "pass: $1"; }
bad() { echo "FAIL: $1"; fail=1; }
D=poppies_remove_notes
q() { psql -X -At -d $D -c "$1"; }
is() { local got; got=$(q "$2"); [ "$got" = "$3" ] && ok "$1" || bad "$1 (got '$got', want '$3')"; }
dropdb --if-exists $D >/dev/null 2>&1; createdb $D
$P -d $D -f tests/local/ordering_base.sql >/dev/null
$P -1 -d $D -f migrations/20261130_ordering_v1_01.sql >/dev/null
for f in 20261207_shift_notes 20261208_shift_notes_use_soon_item 20261209_shift_notes_use_soon_optional_text 20261213_calendar_notes 20261215_calendar_shift_notes; do
  $P -1 -d $D -f migrations/$f.sql >/dev/null || { bad "$f"; exit 1; }
done
$P -1 -d $D -f rollback/20261216_remove_notes_rollback.sql >/dev/null 2>&1 && bad "rollback ran before apply" || ok "rollback refused before apply"
$P -1 -d $D -f migrations/20261216_remove_notes.sql >/dev/null && ok "applies" || { bad "did not apply"; exit 1; }
$P -1 -d $D -f migrations/20261216_remove_notes.sql >/dev/null 2>&1 && bad "re-run applied" || ok "re-run refused"

NOW="'2026-12-08 09:00+11'"
add() { q "select (shift_note_add(gen_random_uuid(), '$1', 'Cafe', '$2', $3, null, $4, null, null, '$5', false, '$6')->'body'->'note'->>'id')"; }
UB=$(add use_soon '' "'2026-12-09'" "'Ricotta'" 'Local A' '2026-12-08 08:00+11')
HU=$(add heads_up 'Coffee machine dripping' null null 'Local A' '2026-12-08 08:10+11')
UF=$(add unfinished 'Half the cool room' null null 'Local B' '2026-12-07 15:00+11')
calc() { q "select calendar_note_add(gen_random_uuid(), '$1', null, null, '$2', '$3', $4, '$5', null, 'Local A', false, '2026-12-01 09:00+11')->'body'->'note'->>'id'"; }
C1=$(calc reminder 'Order candles' once null 2026-12-10)
C2=$(calc delivery 'Bread every Mon' weekly "'{1}'::smallint[]" 2026-12-01)
[ -n "$UB" ] && [ -n "$HU" ] && [ -n "$UF" ] && [ -n "$C1" ] && [ -n "$C2" ] && ok "seeded" || bad "seed ub=$UB hu=$HU uf=$UF c1=$C1 c2=$C2"
# Monday 7 Dec ticked done (a past day) — removing still takes it off that day
is "past day ticked" "select calendar_note_mark($C2, '2026-12-07', 'done', 'Local B', false, $NOW)->>'http'" 200

L="shift_notes_list($NOW)"; R="calendar_range('2026-12-01', '2026-12-14', $NOW)->'body'"
is "list has 3 before" "select jsonb_array_length($L->'open')" 3
is "calendar has 3 cal days before (once + 2 Mondays)" "select jsonb_array_length($R->'notes')" 3

# who can remove
is "other staff refused 403" "select shift_note_remove($UB, 'Local B', false, $NOW)->>'http'" 403
is "refusal names the adder" "select shift_note_remove($UB, 'Local B', false, $NOW)->'body'->>'error'" "Only Local A or Josh can remove this."
is "unknown name refused" "select shift_note_remove($UB, 'Nobody', false, $NOW)->>'http'" 400
is "Josh without owner key refused" "select shift_note_remove($UB, 'Josh', false, $NOW)->>'http'" 400
is "adder removes" "select shift_note_remove($UB, 'Local A', false, $NOW)->'body'->>'removed_by'" "Local A"
is "again: already_removed" "select shift_note_remove($UB, 'Local A', false, $NOW)->'body'->>'already_removed'" true
is "Josh (owner) removes another's" "select shift_note_remove($UF, 'Josh', true, $NOW)->>'http'" 200
is "missing note 404" "select shift_note_remove(999999, 'Local A', false, $NOW)->>'http'" 404
is "cal other staff refused" "select calendar_note_remove($C1, 'Local B', false, $NOW)->>'http'" 403
is "cal adder removes" "select calendar_note_remove($C1, 'Local A', false, $NOW)->>'http'" 200
is "cal Josh removes weekly" "select calendar_note_remove($C2, 'Josh', true, $NOW)->>'http'" 200
is "cal again: already_removed" "select calendar_note_remove($C2, 'Local A', false, $NOW)->'body'->>'already_removed'" true

# gone everywhere
is "Today list: only the heads-up left" "select string_agg(e->>'kind', ',') from jsonb_array_elements($L->'open') e" heads_up
is "calendar: no use-by" "select jsonb_array_length($R->'use_by')" 0
is "calendar: no delivery/reminder, past ticked day included" "select jsonb_array_length($R->'notes')" 0
is "calendar: shift has only the heads-up" "select string_agg(e->>'kind', ',') from jsonb_array_elements($R->'shift') e" heads_up
is "history shows both removed, state removed" "select string_agg((e->>'state') || ':' || (e->>'removed_by'), ',' order by e->>'id') from jsonb_array_elements(shift_notes_history($NOW)->'notes') e" "removed:Local A,removed:Josh"
is "history still has a done note too" "select shift_note_done($HU, 'Local B', false, $NOW)->>'http'; select jsonb_array_length(shift_notes_history($NOW)->'notes')" "200
3"

# actions on removed notes refused
is "done on removed 409" "select shift_note_done($UB, 'Local B', false, $NOW)->'body'->>'code'" removed
is "pin on removed 409" "select shift_note_pin($UF, true, 'Local B', false, $NOW)->'body'->>'code'" removed
is "mark on removed 409" "select calendar_note_mark($C2, '2026-12-08', 'skipped', 'Local B', false, $NOW)->'body'->>'code'" removed
is "stop on removed 409" "select calendar_note_stop($C2, 'Local A', false, $NOW)->'body'->>'code'" removed
is "nothing deleted" "select (select count(*) from shift_notes) || ',' || (select count(*) from calendar_notes) || ',' || (select count(*) from calendar_note_days)" "3,2,1"
is "service_role only" "select count(*) from pg_proc p where p.proname in ('shift_note_remove','calendar_note_remove','calendar_range','shift_note_json') and (has_function_privilege('anon', p.oid, 'execute') or has_function_privilege('authenticated', p.oid, 'execute') or not has_function_privilege('service_role', p.oid, 'execute'))" 0

# rollback
$P -1 -d $D -f rollback/20261216_remove_notes_rollback.sql >/dev/null 2>&1 && bad "rollback ran with removed notes" || ok "rollback refused while notes are removed"
q "update shift_notes set removed_by = null, removed_at = null; update calendar_notes set removed_by = null, removed_at = null" >/dev/null
$P -1 -d $D -f rollback/20261216_remove_notes_rollback.sql >/dev/null && ok "rollback ran" || bad "rollback failed"
is "rollback restored bodies byte for byte" "select string_agg(proname || '=' || md5(prosrc), ',' order by proname) from pg_proc where proname in ('shift_note_json','shift_notes_list','shift_note_done','shift_note_pin','shift_notes_history','calendar_range','calendar_note_on','calendar_note_mark','calendar_note_stop')" \
  "calendar_note_mark=5e85c49beac8d834b0582cb56def710b,calendar_note_on=d58a35ab55067292e82076f1bd8eb156,calendar_note_stop=ace519fc1da42ef28f5774e73cc91481,calendar_range=8ee3ff1255f9a59e69c268ecddc618bd,shift_note_done=c3ee29c475cfbda399ab76d28e42d70c,shift_note_json=1217dc4d608a44e4945f12305a7cb557,shift_note_pin=1f5e60245cecdd82bf6359de1db366e5,shift_notes_history=a06fc0d4cabde72f2ba439f6ef195e32,shift_notes_list=0e3cdb8c6eda14e149f293fb4a7f4116"
is "restored still service_role only" "select has_function_privilege('anon', 'calendar_range(date,date,timestamptz)', 'execute')" f
$P -1 -d $D -f migrations/20261216_remove_notes.sql >/dev/null && ok "re-applies after rollback" || bad "re-apply"
dropdb $D
[ $fail = 0 ] && echo "ALL OK" || { echo "SOME FAILED"; exit 1; }
