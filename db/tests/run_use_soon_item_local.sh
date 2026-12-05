#!/usr/bin/env bash
# Local validation of 20261208_shift_notes_use_soon_item (5 Dec 2026). Needs a DISPOSABLE PostgreSQL 16+; never production.
#   PGHOST=/tmp PGPORT=54329 PGUSER=postgres db/tests/run_use_soon_item_local.sh
# 1. 20261207 + legacy seed + 20261208 + tests/use_soon_item_test.sql in one transaction (raises USI-RESULTS, rolls back)
# 2. shift_note_add md5 before = the live value; privileges; re-run refused; refused without 20261207 or with another
#    shift_note_add; rollback restores the 20261207 body byte for byte (md5) and the old rule; re-apply after rollback
# 3. two sessions racing the same op_id on a new Use soon note: one note, same answer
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
M=migrations/20261208_shift_notes_use_soon_item.sql
R=rollback/20261208_shift_notes_use_soon_item_rollback.sql
LIVE_MD5=7b535e81dfa0a02690568c6b2204d4c0
md5add() { q "$1" "select md5(prosrc) from pg_proc where proname = 'shift_note_add'"; }

D=poppies_usi
fresh $D || { echo "base did not build"; exit 1; }
out=$(cat $A tests/use_soon_item_seed.sql $M tests/use_soon_item_test.sql | $P -1 -d $D 2>&1)
res=$(grep -o 'USI-RESULTS .*' <<<"$out" | head -1)
if [ -z "$res" ]; then bad "test did not reach USI-RESULTS"; echo "$out" | tail -20; else echo "$res" | sed 's/", "/"\n  "/g'; grep -q '"failed": 0' <<<"$res" || fail=1; fi
[ "$(q $D "select to_regclass('shift_notes') is null")" = t ] && ok "test left nothing behind" || bad "test residue"

$P -1 -d $D -f $M >/dev/null 2>&1 && bad "applied without shift_notes" || ok "refused without 20261207"
$P -1 -d $D -f $A >/dev/null || bad "20261207 did not apply"
[ "$(md5add $D)" = $LIVE_MD5 ] && ok "20261207 shift_note_add matches the live md5" || bad "20261207 md5 $(md5add $D)"
$P -1 -d $D -f $M >/dev/null || bad "migration did not apply"
[ "$(q $D "select count(*) from pg_proc p where p.proname in ('shift_note_blank','shift_notes_use_soon_item_ck','shift_note_add') and (has_function_privilege('anon', p.oid, 'execute') or has_function_privilege('authenticated', p.oid, 'execute'))")" = 0 ] && ok "anon/authenticated cannot execute" || bad "functions exposed"
[ "$(q $D "select bool_and(has_function_privilege('service_role', p.oid, 'execute')) from pg_proc p where p.proname in ('shift_note_blank','shift_note_add')")" = t ] && ok "service_role can execute" || bad "service_role execute"
[ "$(q $D "select prosecdef from pg_proc where proname = 'shift_note_add'")" = t ] && ok "shift_note_add still SECURITY DEFINER" || bad "not security definer"
[ "$(q $D "select count(*) from pg_proc where proname like 'shift_note%'")" = 11 ] && ok "9 shift_note functions + shift_note_blank + trigger function" || bad "function count"
$P -1 -d $D -f $M >/dev/null 2>&1 && bad "re-run was not refused" || ok "re-run refused"
r=$(q $D "select shift_note_add('00000000-0000-4000-8000-0000000003b1', 'use_soon', null, 'Kept', current_date, null, 'Basil', null, null, 'Local A', false, now())->>'http'")
[ "$r" = 200 ] && ok "note with typed item added before rollback" || bad "add $r"
$P -1 -d $D -f $R >/dev/null || bad "rollback failed"
[ "$(md5add $D)" = $LIVE_MD5 ] && ok "rollback restored shift_note_add byte for byte" || bad "rollback md5 $(md5add $D)"
[ "$(q $D "select not exists (select 1 from pg_proc where proname in ('shift_note_blank','shift_notes_use_soon_item_ck')) and not exists (select 1 from pg_trigger where tgname = 'shift_notes_use_soon_item')")" = t ] && ok "rollback dropped trigger and helpers" || bad "rollback left objects"
[ "$(q $D "select count(*) from shift_notes")" = 1 ] && ok "rollback kept notes" || bad "rollback lost notes"
r=$(q $D "select shift_note_add(gen_random_uuid(), 'use_soon', null, 'No item', current_date, null, null, null, null, 'Local A', false, now())->>'http'")
[ "$r" = 200 ] && ok "after rollback the old rule is back (item optional)" || bad "after rollback $r"
$P -1 -d $D -f $R >/dev/null 2>&1 && bad "rollback re-run was not refused" || ok "rollback re-run refused"
$P -1 -d $D -f $M >/dev/null && ok "re-applies after rollback, with a no-item note already stored" || bad "re-apply failed"
$P -d $D -c "create or replace function public.shift_note_add(p_op_id uuid, p_kind text, p_department text, p_body text, p_use_by date,
  p_stock_item_id bigint, p_item_text text, p_qty numeric, p_photo_path text, p_by text, p_owner boolean default false,
  p_now timestamptz default now()) returns jsonb language sql as \$\$ select null::jsonb \$\$" >/dev/null
$P -1 -d $D -f $R >/dev/null 2>&1 && bad "rollback ran over a changed shift_note_add" || ok "rollback refused when shift_note_add was changed after"
X=poppies_usi_guard
fresh $X; $P -1 -d $X -f $A >/dev/null
$P -d $X -c "create or replace function public.shift_note_add(p_op_id uuid, p_kind text, p_department text, p_body text, p_use_by date,
  p_stock_item_id bigint, p_item_text text, p_qty numeric, p_photo_path text, p_by text, p_owner boolean default false,
  p_now timestamptz default now()) returns jsonb language sql as \$\$ select null::jsonb \$\$" >/dev/null
$P -1 -d $X -f $M >/dev/null 2>&1 && bad "applied over a different shift_note_add" || ok "refused over a different shift_note_add"

C=poppies_usi_conc
fresh $C && $P -1 -d $C -f $A >/dev/null && $P -1 -d $C -f $M >/dev/null || bad "concurrency db"
$P -d $C -c "insert into stock_items (name, department) values ('Race Milk', 'Cafe')" >/dev/null
call="select shift_note_add('00000000-0000-4000-8000-0000000000cc', 'use_soon', null, 'Race', current_date, (select id from stock_items where name = 'Race Milk'), null, null, null, 'Local B', false, now())->'body'->'note'->>'id'"
a=$(psql -X -At -d $C -c "begin; select pg_sleep(0.3); $call; select pg_sleep(0.6); commit;" | sed -n 2p) &
sleep 0.1; b=$(psql -X -At -d $C -c "$call"); wait
[ "$(q $C "select count(*) from shift_notes")" = 1 ] && ok "racing same op_id: one note" || bad "racing made $(q $C "select count(*) from shift_notes") notes"
[ -n "$b" ] && [ "$b" = "$(q $C "select id from shift_notes")" ] && ok "racing retry got the same note" || bad "racing retry answer '$b'"

[ $fail = 0 ] && echo "ALL OK" || echo "SOME FAILED"
exit $fail
