#!/usr/bin/env bash
# Local validation of 20261215_calendar_shift_notes (6 Dec 2026). DISPOSABLE PostgreSQL 16+ only.
#   PGHOST=/tmp PGPORT=54329 PGUSER=postgres db/tests/run_calendar_shift_local.sh
set -uo pipefail
cd "$(dirname "$0")/.."
P="psql -X -q -v ON_ERROR_STOP=1"
fail=0
ok() { echo "pass: $1"; }
bad() { echo "FAIL: $1"; fail=1; }
q() { psql -X -At -d "$1" -c "$2"; }
D=poppies_cal_shift
dropdb --if-exists $D >/dev/null 2>&1; createdb $D
$P -d $D -f tests/local/ordering_base.sql >/dev/null
$P -1 -d $D -f migrations/20261130_ordering_v1_01.sql >/dev/null
$P -d $D -c "create schema storage; create table storage.buckets (id text primary key, name text not null, public boolean default false,
  file_size_limit bigint, allowed_mime_types text[]);" >/dev/null
for f in 20261207_shift_notes 20261208_shift_notes_use_soon_item 20261209_shift_notes_use_soon_optional_text 20261213_calendar_notes; do
  $P -1 -d $D -f migrations/$f.sql >/dev/null || { bad "$f"; exit 1; }
done
md5() { q $D "select md5(prosrc) from pg_proc where proname = 'calendar_range'"; }
[ "$(md5)" = 88b0ffa286798b89eb86185a8fc7c9b6 ] && ok "calendar_range before = live md5" || bad "before md5 $(md5)"
$P -1 -d $D -f rollback/20261215_calendar_shift_notes_rollback.sql >/dev/null 2>&1 && bad "rollback ran before apply" || ok "rollback refused before apply"
add() { q $D "select shift_note_add(gen_random_uuid(), '$1', 'Cafe', '$2', $3, null, $4, null, null, 'Local A', false, '$5')->>'http'"; }
[ "$(add heads_up 'Coffee machine dripping' null null '2026-12-06 10:00+11')" = 200 ] || bad "add heads_up"
[ "$(add unfinished 'Half the cool room cleaned' null null '2026-12-06 23:30+11')" = 200 ] || bad "add unfinished late"
[ "$(add heads_up 'Next day early' null null '2026-12-07 00:30+11')" = 200 ] || bad "add heads_up next day"
[ "$(add use_soon '' "'2026-12-09'" "'Ricotta'" '2026-12-06 10:00+11')" = 200 ] || bad "add use_soon"
$P -1 -d $D -f migrations/20261215_calendar_shift_notes.sql >/dev/null && ok "applies" || bad "did not apply"
$P -1 -d $D -f migrations/20261215_calendar_shift_notes.sql >/dev/null 2>&1 && bad "re-run applied" || ok "re-run refused"
R="calendar_range('2026-12-01', '2026-12-10', '2026-12-08 09:00+11')"
[ "$(q $D "select $R->>'http'")" = 200 ] && ok "range answers 200" || bad "range http"
[ "$(q $D "select string_agg((e->>'kind') || ':' || (e->>'day'), ',' order by e->>'created_at') from jsonb_array_elements(($R)->'body'->'shift') e")" = "heads_up:2026-12-06,unfinished:2026-12-06,heads_up:2026-12-07" ] \
  && ok "shift notes on the Melbourne day added (11:30 pm stays on the 6th, 12:30 am is the 7th); no use_soon" || bad "shift list $(q $D "select ($R)->'body'->'shift'")"
[ "$(q $D "select jsonb_array_length(calendar_range('2026-12-07', '2026-12-07', '2026-12-08 09:00+11')->'body'->'shift')")" = 1 ] && ok "one-day range" || bad "one-day range"
[ "$(q $D "select (($R)->'body') ?& array['use_by','notes','deliveries','suppliers','shift']")" = t ] && ok "other keys unchanged" || bad "keys"
[ "$(q $D "select count(*) from pg_proc p where p.proname = 'calendar_range' and (has_function_privilege('anon', p.oid, 'execute') or has_function_privilege('authenticated', p.oid, 'execute'))")" = 0 ] \
  && [ "$(q $D "select has_function_privilege('service_role', 'calendar_range(date,date,timestamptz)', 'execute')")" = t ] && ok "service_role only" || bad "privileges"
$P -1 -d $D -f rollback/20261215_calendar_shift_notes_rollback.sql >/dev/null && ok "rollback ran" || bad "rollback failed"
[ "$(md5)" = 88b0ffa286798b89eb86185a8fc7c9b6 ] && ok "rollback restored calendar_range byte for byte" || bad "after rollback md5 $(md5)"
[ "$(q $D "select has_function_privilege('anon', 'calendar_range(date,date,timestamptz)', 'execute')")" = f ] && ok "restored still service_role only" || bad "restored exposed"
$P -1 -d $D -f migrations/20261215_calendar_shift_notes.sql >/dev/null && ok "re-applies after rollback" || bad "re-apply"
dropdb $D
[ $fail = 0 ] && echo "ALL OK" || { echo "SOME FAILED"; exit 1; }
