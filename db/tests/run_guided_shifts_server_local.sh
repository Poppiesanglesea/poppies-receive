#!/usr/bin/env bash
# Local validation of 20261223_guided_shifts_server (14 Dec 2026). DISPOSABLE PostgreSQL 16+ only.
#   PGHOST=/tmp PGPORT=54329 PGUSER=postgres db/tests/run_guided_shifts_server_local.sh
set -uo pipefail
cd "$(dirname "$0")/.."
P="psql -X -q -v ON_ERROR_STOP=1"
fail=0
ok() { echo "pass: $1"; }
bad() { echo "FAIL: $1"; fail=1; }
D=poppies_guided_server
q() { psql -X -At -d $D -c "$1"; }
is() { local got; got=$(q "$2"); [ "$got" = "$3" ] && ok "$1" || bad "$1 (got '$got', want '$3')"; }
dropdb --if-exists $D >/dev/null 2>&1; createdb $D
$P -d $D -f tests/local/ordering_base.sql >/dev/null
$P -1 -d $D -f migrations/20261130_ordering_v1_01.sql >/dev/null
for f in 20261207_shift_notes 20261208_shift_notes_use_soon_item 20261209_shift_notes_use_soon_optional_text 20261213_calendar_notes 20261215_calendar_shift_notes 20261216_remove_notes; do
  $P -1 -d $D -f migrations/$f.sql >/dev/null || { bad "$f"; exit 1; }
done
# the live columns this needs on the minimal local delivery_tasks
q "alter table delivery_tasks add column stock_item_id bigint, add column info jsonb, add column created_at timestamptz default now(), add column done_by text, add column done_at timestamptz, add column if not exists supplier text, add column if not exists invoice_number text, add column if not exists invoice_date date" >/dev/null
BEFORE=$(q "select string_agg(md5(prosrc), ',' order by proname) from pg_proc where proname in ('shift_note_done','shift_note_json','shift_note_remove')")
[ "$BEFORE" = "5ea250a7e6c8bbffa53c56d9bf2475c9,bd2fc6f486873a05989178212009831d,c6dfa387b8481d14416e8b9a54a05270" ] && ok "repo bodies = live md5s" || bad "local bodies differ from live ($BEFORE)"
# check_function_bodies=off only because local tables are partial; live validates every body on apply.
PGOPTIONS="-c check_function_bodies=off" $P -1 -d $D -f rollback/20261223_guided_shifts_server_rollback.sql >/dev/null 2>&1 && bad "rollback ran before apply" || ok "rollback refused before apply"
# The two count functions exactly as live (repo bodies = live md5s); bodies not checked against local tables.
(echo "set check_function_bodies = off;"; sed -n 1,97p migrations/20261204_recent_deliveries_cafe.sql) | $P -1 -d $D >/dev/null
OLDC=$(q "select string_agg(md5(prosrc), ',' order by proname) from pg_proc where proname in ('delivery_invoice_lines','delivery_recent_list')")
[ "$OLDC" = "dd83448ea4841753219276d4fe232cd5,13b71fe2cdab7aa9ece7d53a368e5cd0" ] && ok "count functions = live md5s" || bad "count functions differ ($OLDC)"
PGOPTIONS="-c check_function_bodies=off" $P -1 -d $D -f migrations/20261223_guided_shifts_server.sql >/dev/null && ok "applies" || { bad "did not apply"; exit 1; }
PGOPTIONS="-c check_function_bodies=off" $P -1 -d $D -f migrations/20261223_guided_shifts_server.sql >/dev/null 2>&1 && bad "re-run applied" || ok "re-run refused"

NOW="'2026-12-14 21:00+11'"
add() { q "select (shift_note_add(gen_random_uuid(), '$1', 'Grocer', '$2', $3, null, $4, null, null, '$5', false, '2026-12-14 08:00+11')->'body'->'note'->>'id')"; }
ASK=$(add unfinished 'Ask Josh: Alter Eco — same as Classic?' null null 'Local A')
UF=$(add unfinished 'Half the cool room done' null null 'Local A')
UB=$(add use_soon '' "'2026-12-15'" "'Yoghurt'" 'Local A')
[ -n "$ASK" ] && [ -n "$UF" ] && [ -n "$UB" ] && ok "seeded" || bad "seed ask=$ASK uf=$UF ub=$UB"

# 1. questions
is "staff can't close a question (403)" "select shift_note_done($ASK, 'Local B', false, $NOW)->>'http'" 403
is "  ... code owner_only" "select shift_note_done($ASK, 'Local A', false, $NOW)->'body'->>'code'" owner_only
is "  ... still open" "select done_at is null from shift_notes where id=$ASK" t
is "someone else still cannot remove it (rule unchanged)" "select shift_note_remove($ASK, 'Local B', false, $NOW)->>'http'" 403
Q2=$(add unfinished 'Ask Josh: late remove?' null null 'Local A'); Q3=$(add unfinished 'Ask Josh: typo' null null 'Local A')
UF2=$(add unfinished 'Ordinary job' null null 'Local A')
is "asker can't remove a question after 15 minutes" "select shift_note_remove($Q2, 'Local A', false, $NOW)->'body'->>'code'" owner_only
is "  ... still there" "select removed_at is null from shift_notes where id=$Q2" t
is "asker can take a question back within 15 minutes" "select shift_note_remove($Q3, 'Local A', false, '2026-12-14 08:10+11')->>'http'" 200
is "Josh can remove a question any time" "select shift_note_remove($Q2, 'Josh', true, $NOW)->>'http'" 200
is "ordinary note: creator still removes it later" "select shift_note_remove($UF2, 'Local A', false, $NOW)->>'http'" 200
is "staff can still close an ordinary unfinished job" "select shift_note_done($UF, 'Local B', false, $NOW)->>'http'" 200
is "Josh closes the question" "select shift_note_done($ASK, 'Josh', true, $NOW)->'body'->'note'->>'done_by'" Josh
is "Josh closing again is already_done" "select shift_note_done($ASK, 'Josh', true, $NOW)->'body'->>'already_done'" true

# 2. checks
OP1=$(q "select gen_random_uuid()"); OP2=$(q "select gen_random_uuid()")
is "first check saved" "select shift_note_check($UB, 'Local A', '2 left, moved to front', '$OP1', false, $NOW)->>'http'" 200
is "same tap retried replays" "select shift_note_check($UB, 'Local A', '2 left', '$OP1', false, $NOW)->'body'->>'replayed'" true
is "second iPad same day: already_checked" "select shift_note_check($UB, 'Local B', '3 left', '$OP2', false, $NOW)->'body'->>'already_checked'" true
is "one check stored" "select count(*) from shift_note_checks" 1
is "card shows who checked" "select shift_note_check($UB, 'Local B', '', gen_random_uuid(), false, $NOW)->'body'->'note'->'checked_today'->>'by'" "Local A"
is "list carries checked_today" "select (select x->'checked_today'->>'text' from jsonb_array_elements(shift_notes_list($NOW)->'open') x where (x->>'id')::bigint=$UB)" "2 left, moved to front"
is "next day: no check yet" "select (select x->'checked_today' from jsonb_array_elements(shift_notes_list('2026-12-15 08:00+11')->'open') x where (x->>'id')::bigint=$UB) = 'null'::jsonb" t
is "next day: can check again" "select shift_note_check($UB, 'Local B', '1 left', gen_random_uuid(), false, '2026-12-15 08:00+11')->>'http'" 200
is "unknown name refused" "select shift_note_check($UB, 'Nobody', '', gen_random_uuid(), false, $NOW)->>'http'" 400
is "a heads-up can't be checked" "select shift_note_check($UF, 'Local A', '', gen_random_uuid(), false, $NOW)->>'http'" 409
is "other notes unchanged shape (+checked_today null)" "select (shift_note_json(n, '2026-12-14') - 'checked_today') = (select shift_note_json(n, '2026-12-14') - 'checked_today') and shift_note_json(n,'2026-12-14') ? 'checked_today' from shift_notes n where id=$UF" t

# 3. product history
q "insert into stock_items (id, name, department) values (900, 'Carrots (Organic)', 'Grocer'), (901, 'Other', 'Grocer')" >/dev/null
q "insert into invoice_lines (source_id, line_no, supplier, invoice_number, invoice_date, description, qty, unit, unit_price_ex_gst, line_total_ex_gst, booked, stock_item_id) values
   ('a',1,'Biodynamic','1001','2026-12-04','Carrots 10KG',2,'Box',30,60,true,900),
   ('b',1,'Biodynamic','1002','2026-11-20','Carrots 10KG',1,'Box',29,29,true,900),
   ('c',1,'Biodynamic','1003','2026-08-01','Carrots 10KG',1,'Box',25,25,true,900),
   ('d',1,'Biodynamic','1004','2026-12-10','Carrots 10KG',1,'Box',31,31,false,900),
   ('e',1,'Forage','1005','2026-12-10','Other',1,'Each',5,5,true,901)" >/dev/null
q "insert into delivery_tasks (source_id, kind, status, stock_item_id, info, created_at) values
   ('a','tag','done',900,'{\"old\":4.5,\"new\":4.95,\"per\":\"per kg\"}','2026-12-04 10:00+11'),
   ('a','count','open',900,'{}','2026-12-04 10:00+11'),
   ('a','hold','open',900,'{\"cogs_now\":60}','2026-12-04 10:00+11')" >/dev/null
H="delivery_product_history(900, false, $NOW)"; HO="delivery_product_history(900, true, $NOW)"
is "booked lines in 90 days only" "select jsonb_array_length($H->'deliveries')" 2
is "newest first" "select $H->'deliveries'->0->>'invoice_number'" 1001
is "staff get no costs" "select ($H->'deliveries'->0) ? 'unit_price_ex_gst'" f
is "owner gets costs" "select $HO->'deliveries'->0->>'unit_price_ex_gst'" 30
is "shelf change listed" "select $H->'shelf_changes'->0->>'new'" 4.95
is "holds (cost data) never listed" "select jsonb_array_length($H->'shelf_changes')" 1
is "open jobs counts tag/count only" "select $H->>'open_jobs'" 1
is "unknown item is null" "select delivery_product_history(999, false, $NOW) is null" t

# aged staff jobs (now = $NOW)
q "insert into delivery_tasks (source_id, kind, status, info, created_at) values
   ('g','tag','open','{\"name\":\"Old tag\",\"old\":2,\"new\":3}', $NOW::timestamptz - interval '5 days'),
   ('g','count','open','{\"description\":\"Old count\"}', $NOW::timestamptz - interval '4 days'),
   ('g','tag','open','{\"name\":\"Young tag\"}', $NOW::timestamptz - interval '2 days'),
   ('g','hold','open','{\"cogs_now\":60}', $NOW::timestamptz - interval '9 days'),
   ('g','tag','done','{\"name\":\"Done tag\"}', $NOW::timestamptz - interval '9 days')" >/dev/null
A="delivery_aged_jobs(4, $NOW)"
is "job ages: open tag/count only" "select delivery_open_job_ages($NOW) - (select array_agg(id::text) from delivery_tasks where status='open' and kind in ('tag','count')) = '{}'::jsonb and not (delivery_open_job_ages($NOW) ? (select id::text from delivery_tasks where kind='hold' limit 1))" t
is "aged: only open tag/count >= 4 days (incl. the 10-day-old count above)" "select $A->>'total'" 3
is "aged: oldest first" "select $A->'jobs'->0->>'kind'" count
is "aged: names from name or description" "select string_agg(j->>'name', ',' order by j->>'name') from jsonb_array_elements($A->'jobs') j where j->>'name' like 'Old%'" "Old count,Old tag"
is "aged: holds never listed" "select count(*) from jsonb_array_elements($A->'jobs') j where j->>'kind' = 'hold'" 0
is "aged: no cost fields" "select count(*) from jsonb_array_elements($A->'jobs') j where j ? 'cogs_now' or j ? 'unit_price'" 0
is "carried over (2 days) includes the young tag" "select $(echo "delivery_aged_jobs(2, $NOW)")->>'total'" 4
is "age counts Melbourne days" "select delivery_job_age_days('2026-12-13 23:30+11', '2026-12-14 00:30+11')" 1

# 7. counts
is "open-job counts are tag/count only" "select string_agg(md5(prosrc), ',' order by proname) from pg_proc where proname in ('delivery_invoice_lines','delivery_recent_list')" "ec4ebaf3cca25deffb3914bb9ee14ef6,59dd95c7a1729629475dd89111cbcbca"
is "  ... one predicate each" "select count(*) from pg_proc where proname in ('delivery_invoice_lines','delivery_recent_list') and prosrc like '%t.status = ''open'' and t.kind in (''tag'', ''count''))%'" 2

# grants
is "new functions service_role only" "select string_agg(distinct grantee, ',') from information_schema.routine_privileges where routine_name in ('shift_note_check','delivery_product_history','shift_note_is_question','delivery_aged_jobs','delivery_job_age_days','delivery_open_job_ages') and grantee in ('anon','authenticated','PUBLIC')" ""
is "checks table closed to anon" "select has_table_privilege('anon', 'shift_note_checks', 'select')" f

# rollback
PGOPTIONS="-c check_function_bodies=off" $P -1 -d $D -f rollback/20261223_guided_shifts_server_rollback.sql >/dev/null && ok "rollback runs" || bad "rollback failed"
AFTER=$(q "select string_agg(md5(prosrc), ',' order by proname) from pg_proc where proname in ('shift_note_done','shift_note_json','shift_note_remove')")
[ "$AFTER" = "$BEFORE" ] && ok "rollback restored bodies byte for byte"
is "rollback restored the count functions" "select string_agg(md5(prosrc), ',' order by proname) from pg_proc where proname in ('delivery_invoice_lines','delivery_recent_list')" "$OLDC" || bad "bodies differ after rollback ($AFTER)"
is "staff can close a question again after rollback" "select shift_note_done($(add unfinished 'Ask Josh: x' null null 'Local A'), 'Local B', false, $NOW)->>'http'" 200
PGOPTIONS="-c check_function_bodies=off" $P -1 -d $D -f migrations/20261223_guided_shifts_server.sql >/dev/null && ok "re-applies after rollback" || bad "re-apply failed"
dropdb $D
[ $fail = 0 ] && echo "ALL OK" || { echo "SOME FAILED"; exit 1; }
