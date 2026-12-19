#!/usr/bin/env bash
# Local check of 20270116_owner_push (Josh's iPhone alerts). DISPOSABLE PostgreSQL 16+ only (stubs cron, net, vault).
#   PGHOST=/tmp PGPORT=54329 PGUSER=postgres db/tests/run_owner_push_local.sh
set -u
: "${PGHOST:=/tmp}" "${PGPORT:=54329}" "${PGUSER:=postgres}"; export PGHOST PGPORT PGUSER
R="$(cd "$(dirname "$0")/.." && pwd)"
dropdb --if-exists pt >/dev/null; createdb pt
q() { psql -X -q -At -d pt -v ON_ERROR_STOP=1 -c "$1"; }
fail=0; is() { local g; g=$(q "$2" 2>&1); [ "$g" = "$3" ] && echo "pass: $1" || { echo "FAIL: $1 (got '$g' want '$3')"; fail=1; }; }
psql -X -q -d pt -v ON_ERROR_STOP=1 -f $R/tests/local/owner_push_stubs.sql >/dev/null
psql -X -q -d pt -v ON_ERROR_STOP=1 -f $R/migrations/20270116_owner_push.sql >/dev/null && echo "pass: applies" || { echo FAIL apply; exit 1; }
psql -X -q -d pt -v ON_ERROR_STOP=1 -f $R/migrations/20270116_owner_push.sql >/dev/null && echo "pass: re-run is harmless" || echo "FAIL: re-run"
psql -X -q -d pt -v ON_ERROR_STOP=1 -f $R/migrations/20270117_owner_push_grants.sql >/dev/null && echo "pass: grants fix applies" || { echo "FAIL grants"; fail=1; }
is "service role can use the queue" "select has_table_privilege('service_role','public.owner_push_outbox','select')::text||has_table_privilege('service_role','public.owner_push_subscriptions','insert')::text" "truetrue"
is "set kinds: ordered, deduped" "select array_to_string(owner_push_set_kinds(array['health','new_product','health']),',')" "new_product,health"
is "set kinds: saved" "select value from app_config where key='owner_push_kinds'" "new_product,health"
is "set kinds: unknown refused" "select coalesce((select 'ran' from (select owner_push_set_kinds(array['x'])) z), 'ran')" "ERROR:  unknown alert kind
CONTEXT:  PL/pgSQL function public.owner_push_set_kinds(text[]) line 5 at RAISE"
q "select owner_push_set_kinds(array['new_product','ask_josh','health'])" >/dev/null
is "anon can't set kinds" "select has_function_privilege('anon','public.owner_push_set_kinds(text[])','execute')" "f"
is "two jobs" "select string_agg(jobname||' '||schedule, '; ' order by jobname) from cron.job" "owner-push-health 15 19,20 * * *; owner-push-send * * * * *"
is "switch on" "select value from app_config where key='owner_push'" "on"
is "anon can't read" "select has_table_privilege('anon','public.owner_push_outbox','select')" "f"
is "anon can't enqueue" "select has_function_privilege('anon','public.owner_push_enqueue(text,text,text,text,text)','execute')" "f"
# new product
R1=$(q "insert into delivery_receipts (supplier) values ('Alfresco') returning id")
q "insert into new_stock_lines (receipt_id, line_no, input, status) values ('$R1', 1, '{\"description\":\"Frog Rust Small\"}', 'pending')" >/dev/null
is "pending line: no alert" "select count(*) from owner_push_outbox" "0"
q "update new_stock_lines set status='needs_josh' where line_no=1" >/dev/null
is "needs_josh: one alert" "select kind||'|'||title||'|'||body from owner_push_outbox" "new_product|New product waiting on your price|Alfresco: Frog Rust Small. Staff can't sell it until you answer."
q "insert into new_stock_lines (receipt_id, line_no, input, status) values ('$R1', 2, '{\"description\":\"Owl Rust Large\"}', 'needs_josh')" >/dev/null
is "2nd line same delivery: same alert, updated" "select count(*)||'|'||max(title)||'|'||max(body) from owner_push_outbox" "1|New products waiting on your price|Alfresco: Frog Rust Small and 1 more. Staff can't sell it until you answer."
q "update new_stock_lines set input = input || '{\"x\":1}', status='needs_josh' where line_no=2" >/dev/null
is "re-saving needs_josh: no new alert" "select count(*) from owner_push_outbox" "1"
R2=$(q "insert into delivery_receipts (supplier, is_fixture) values ('Test', true) returning id")
q "insert into new_stock_lines (receipt_id, line_no, input, status) values ('$R2', 1, '{}', 'needs_josh')" >/dev/null
is "fixture delivery: no alert" "select count(*) from owner_push_outbox" "1"
# ask josh
q "insert into shift_notes (kind, body, created_by) values ('unfinished','Ask Josh: Frog Rust Small — is it \$24.95?','Greta'), ('unfinished','Ask Josh: mine','Josh'), ('heads_up','Ask Josh: not a question kind','Deb'), ('unfinished','Fix the shelf','Deb')" >/dev/null
is "ask josh: only staff questions" "select string_agg(title||'|'||body, ';') from owner_push_outbox where kind='ask_josh'" "Question from Greta|Frog Rust Small — is it \$24.95?"
# alert can't block staff work
q "alter table owner_push_outbox add constraint boom check (length(body) < 3) not valid" >/dev/null
q "insert into shift_notes (kind, body, created_by) values ('unfinished','Ask Josh: long question here','Deb')" >/dev/null 2>&1 && echo "pass: note still saves when queueing fails" || { echo "FAIL: note blocked"; fail=1; }
q "update new_stock_lines set status='pending' where line_no=1; update new_stock_lines set status='needs_josh' where line_no=1" >/dev/null 2>&1 && echo "pass: set-up still saves when queueing fails" || { echo "FAIL: setup blocked"; fail=1; }
q "alter table owner_push_outbox drop constraint boom" >/dev/null
# per-alert choice
q "update app_config set value='new_product,health' where key='owner_push_kinds'" >/dev/null
q "insert into shift_notes (kind, body, created_by) values ('unfinished','Ask Josh: kinds off?','Deb')" >/dev/null
is "Ask Josh turned off: not queued" "select count(*) from owner_push_outbox where body='kinds off?'" "0"
q "update app_config set value='new_product,ask_josh,health' where key='owner_push_kinds'" >/dev/null
is "kinds default" "select value from app_config where key='owner_push_kinds'" "new_product,ask_josh,health"
# switch off
q "update app_config set value='off' where key='owner_push'" >/dev/null
q "insert into shift_notes (kind, body, created_by) values ('unfinished','Ask Josh: off?','Deb')" >/dev/null
is "off: nothing queued" "select count(*) from owner_push_outbox where body='off?'" "0"
is "off: test still allowed" "select (owner_push_enqueue('test','t1','T','B') is not null)::text" "true"
is "off: sender never calls out" "select coalesce(owner_push_send_request()::text,'null')" "null"
q "update app_config set value='on' where key='owner_push'" >/dev/null
# sender
q "update owner_push_outbox set created_at = now() - interval '1 minute'" >/dev/null
K=$(q "select decrypted_secret from vault.decrypted_secrets where name='owner_push_send_key'")
is "send key made once, 48 hex" "select count(*)||'|'||(select decrypted_secret ~ '^[0-9a-f]{48}$' from vault.decrypted_secrets where name='owner_push_send_key') from vault.secrets where name='owner_push_send_key'" "1|true"
q "select owner_push_send_request()" >/dev/null
is "calls owner-push/send with the key" "select url||'|'||(headers->>'x-poppies-push-key') from net.calls" "https://xcolpextsojdtbfscvse.supabase.co/functions/v1/owner-push/send|$K"
is "key check" "select owner_push_send_key_ok('$K')::text||owner_push_send_key_ok('x')::text||owner_push_send_key_ok(null)::text" "truefalsefalse"
is "anon can't check key or read VAPID" "select has_function_privilege('anon','public.owner_push_send_key_ok(text)','execute')::text||has_function_privilege('anon','public.owner_push_vapid(jsonb)','execute')::text" "falsefalse"
is "no VAPID yet" "select coalesce(owner_push_vapid()::text,'null')" "null"
is "first pair stored" "select owner_push_vapid('{\"public\":\"P1\",\"private\":\"S1\"}')->>'public'" "P1"
is "second pair ignored (only one ever)" "select owner_push_vapid('{\"public\":\"P2\",\"private\":\"S2\"}')->>'public'" "P1"
q "update owner_push_outbox set sent_at = now()" >/dev/null; q "delete from net.calls" >/dev/null
q "select owner_push_send_request()" >/dev/null
is "nothing waiting: no call" "select count(*) from net.calls" "0"
q "insert into shift_notes (kind, body, created_by) values ('unfinished','Ask Josh: just now','Deb')" >/dev/null
q "select owner_push_send_request()" >/dev/null
is "waits 20 s so a delivery's lines group" "select count(*) from net.calls" "0"
q "update owner_push_outbox set created_at = now() - interval '31 days' where body='just now'" >/dev/null
q "select owner_push_send_request()" >/dev/null
is "old messages cleared after 30 days" "select count(*) from owner_push_outbox where body='just now'" "0"
# health (function checks Melbourne hour = 6; test the body by faking hour via a wrapper of now() is awkward; check text path)
is "health at 7:15 am (wrong UTC run): nothing" "select coalesce(owner_push_health('2026-12-20 07:15+11')::text,'null')" "null"
q "select owner_push_health('2026-12-20 06:15+11')" >/dev/null
is "health: no run logged -> says so" "select title from owner_push_outbox where event_key='health:2026-12-20'" "Morning app check didn't run"
q "insert into pipeline_health_log (captured_at, check_name, status) values ('2026-12-21 06:05+11','Xero sync','alert'),('2026-12-21 06:05+11','Invoice reader queue','alert'),('2026-12-21 06:05+11','Delivery jobs','warn'),('2026-12-22 06:05+11','Xero sync','ok')" >/dev/null
q "select owner_push_health('2026-12-21 06:15+11')" >/dev/null
is "health: alerts listed" "select title||'|'||body from owner_push_outbox where event_key='health:2026-12-21'" "App check found 2 problems|Invoice reader queue, Xero sync. Ask Claude to look."
is "health: all ok/warn -> nothing" "select coalesce(owner_push_health('2026-12-22 06:15+11')::text,'null')" "null"
psql -X -q -d pt -v ON_ERROR_STOP=1 -f $R/rollback/20270116_owner_push_rollback.sql >/dev/null && echo "pass: rollback" || { echo "FAIL rollback"; fail=1; }
is "rollback clean" "select (select count(*) from cron.job)||'|'||(select count(*) from pg_trigger where tgname like 'owner_push%')||'|'||(select count(*) from pg_proc where proname like 'owner_push%')||'|'||coalesce(to_regclass('public.owner_push_outbox')::text,'-')||'|'||(select count(*) from vault.secrets)||'|'||(select count(*) from app_config)" "0|0|0|-|0|0"
exit $fail
