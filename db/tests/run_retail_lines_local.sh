#!/usr/bin/env bash
# retail_lines_03 tests on an ISOLATED local PostgreSQL (never production).
# Needs a base template database that mirrors production's public schema (no business data), built with
# db/tests/local/retail_schema_build.sh. Usage: PGHOST=localhost PGPORT=54330 PGUSER=postgres db/tests/run_retail_lines_local.sh [base]
# Each scenario runs on a fresh copy, against both the live definition (02, "baseline": shows the bug) and 03.
set -u
BASE=${1:-poppies_rl_base}
HERE=$(cd "$(dirname "$0")" && pwd); ROOT=$(cd "$HERE/../.." && pwd)
OUT=$(mktemp -d); PASS=0; FAIL=0
q() { local d=$1; shift; psql -X -At -q -v ON_ERROR_STOP=1 -d "$d" "$@"; }
ck() { if [ "$2" = "t" ]; then PASS=$((PASS+1)); echo "ok    $1"; else FAIL=$((FAIL+1)); echo "FAIL  $1 | ${3:-}"; fi; }
fresh() { dropdb --if-exists "$1" >/dev/null 2>&1; createdb -T "$2" "$1"; }

# templates: v02 = production as of 29 Nov (02 applied), v03 = + 03; both with committed fixtures and the delay hook
fresh poppies_rl_v02 "$BASE"; q poppies_rl_v02 -f "$HERE/retail_lines_03_fixture.sql" >/dev/null
fresh poppies_rl_v03 "$BASE"; q poppies_rl_v03 -1 -f "$ROOT/db/migrations/20261129_retail_lines_03_group_lock.sql" >/dev/null
q poppies_rl_v03 -f "$HERE/retail_lines_03_fixture.sql" >/dev/null

L1=$(q poppies_rl_v02 -c "select l1 from rl3_lines"); L2=$(q poppies_rl_v02 -c "select l2 from rl3_lines")
L3=$(q poppies_rl_v02 -c "select l3 from rl3_lines"); ITEM=$(q poppies_rl_v02 -c "select item from rl3_lines")
[ "$L1" = "$(q poppies_rl_v03 -c 'select l1 from rl3_lines')" ] || { echo "fixture ids differ between templates"; exit 2; }
NEW='{"units": 8, "no_barcode": true, "note": "RL3 test: no barcode"}'
EXI="{\"stock_item_id\": $ITEM, \"units\": 8}"
WHO='Tess Tester'

# answer DB LINE ACTION BODY OPID [delay] -> one JSON line {http, code, ms} or {error}
call() {
  local sql="select jsonb_build_object('http', (r->>'http')::int, 'code', coalesce(r->'body'->>'code', r->'body'->>'status'),
     'replayed', coalesce((r->'body'->>'replayed')::boolean, false), 'receipt', r->'body'->>'receipt_id',
     'ms', round(extract(epoch from clock_timestamp() - statement_timestamp()) * 1000))
     from (select delivery_retail_answer($2, '$3', '$4'::jsonb, '$5'::uuid, '$WHO') r) x"
  psql -X -At -q -d "$1" -c "set rl.delay = '${6:-0}'" -c "$sql" 2>&1 | tr '\n' ' '
}
# overlap DB  A(line action body op)  B(line action body op): A holds its locks 1.5 s inside the function, B starts 0.3 s later
overlap() {
  local db=$1
  call "$db" "$2" "$3" "$4" "$5" 1.5 > "$OUT/A" & local pa=$!
  sleep 0.3
  call "$db" "$6" "$7" "$8" "$9" 0 > "$OUT/B" & local pb=$!
  sleep 0.5
  q "$db" -c "select coalesce(string_agg(wait_event_type || ':' || wait_event, ','), 'none') from pg_stat_activity
              where datname = current_database() and pid <> pg_backend_pid() and wait_event_type = 'Lock'" > "$OUT/W"
  wait $pa $pb
  A=$(cat "$OUT/A"); B=$(cat "$OUT/B"); W=$(cat "$OUT/W")
}
jf() { python3 -c "import sys,json
s=sys.argv[1].strip()
try: print(json.loads(s).get(sys.argv[2]))
except Exception: print('ERR' if 'deadlock detected' not in s else 'DEADLOCK')" "$1" "$2"; }
state() { q "$1" -c "select (select count(*) from delivery_receipts where source_id like 'retail-line:%' and status <> 'cancelled')
  || '/' || (select count(*) from delivery_retail_answers) || '/' || (select coalesce(sum(qty_base), 0)::int from stock_ledger where stock_item_id = $ITEM and movement_type = 'delivery')
  || '/' || (select count(*) from stock_ledger where stock_item_id = $ITEM) || '/' || (select count(*) from ingest_unmatched where id in ($L1, $L2) and resolved_at is not null)"; }
# state = receipts / answers / booked qty / ledger rows / resolved siblings
uuid() { uuidgen | tr 'A-Z' 'a-z'; }

echo "== 1. sequential new/new on sibling lines"
for v in v02 v03; do
  fresh rl_s poppies_rl_$v; o1=$(uuid); o2=$(uuid)
  r1=$(call rl_s $L1 new "$NEW" $o1); r2=$(call rl_s $L2 new "$NEW" $o2); st=$(state rl_s)
  if [ $v = v02 ]; then
    ck "02 baseline: second sibling 'new' is accepted (the bug: two receipts)" $([ "$(jf "$r2" http)" = 200 ] && [ "${st%%/*}" = 2 ] && echo t) "$r2 state $st"
  else
    ck "03: first new 200, second sibling new 409 sibling_in_setup" $([ "$(jf "$r1" http)" = 200 ] && [ "$(jf "$r2" code)" = sibling_in_setup ] && [ "$(jf "$r2" http)" = 409 ] && echo t) "$r1 | $r2"
    ck "03: one receipt, one answer, nothing booked" $([ "$st" = "1/1/0/0/0" ] && echo t) "$st"
    r3=$(call rl_s $L2 new "$NEW" $o2)
    ck "03: retry of the refused op_id is refused again (refusals are not stored)" $([ "$(jf "$r3" code)" = sibling_in_setup ] && [ "$(state rl_s)" = "1/1/0/0/0" ] && echo t) "$r3"
    r4=$(call rl_s $L1 new "$NEW" $o1)
    ck "03: retry of the accepted op_id replays the same receipt" $([ "$(jf "$r4" replayed)" = True ] && [ "$(jf "$r4" receipt)" = "$(jf "$r1" receipt)" ] && [ "$(state rl_s)" = "1/1/0/0/0" ] && echo t) "$r4"
    r5=$(call rl_s $L2 existing "$EXI" $(uuid))
    ck "03: existing on the sibling still refused while the new set-up is open (02 behaviour kept)" $([ "$(jf "$r5" code)" = sibling_in_setup ] && [ "$(state rl_s)" = "1/1/0/0/0" ] && echo t) "$r5"
    q rl_s -c "update delivery_receipts set status = 'cancelled' where source_id = 'retail-line:$L1'"
    r6=$(call rl_s $L2 new "$NEW" $(uuid))
    ck "03: once the sibling's receipt is cancelled, a new for this line is accepted" $([ "$(jf "$r6" http)" = 200 ] && echo t) "$r6"
    r7=$(call rl_s $L3 new '{"units": 6, "no_barcode": true, "note": "RL3 test"}' $(uuid))
    ck "03: unrelated line is not blocked" $([ "$(jf "$r7" http)" = 200 ] && echo t) "$r7"
  fi
done

echo "== 2. overlapping new/new on sibling lines"
for v in v02 v03; do
  fresh rl_s poppies_rl_$v; oa=$(uuid); ob=$(uuid)
  overlap rl_s $L1 new "$NEW" $oa $L2 new "$NEW" $ob; st=$(state rl_s)
  if [ $v = v02 ]; then
    ck "02 baseline: both overlapping news accepted (two receipts)" $([ "$(jf "$A" http)" = 200 ] && [ "$(jf "$B" http)" = 200 ] && [ "${st%%/*}" = 2 ] && echo t) "A $A | B $B | $st"
  else
    ck "03: B waited for A (lock wait observed, B took > 1 s)" $([ "$W" != none ] && [ "$(jf "$B" ms)" -gt 1000 ] 2>/dev/null && echo t) "wait $W | B $B"
    ck "03: A 200, B 409 sibling_in_setup" $([ "$(jf "$A" http)" = 200 ] && [ "$(jf "$B" code)" = sibling_in_setup ] && echo t) "A $A | B $B"
    ck "03: exactly one receipt" $([ "$st" = "1/1/0/0/0" ] && echo t) "$st"
    rb=$(call rl_s $L2 new "$NEW" $ob); ra=$(call rl_s $L1 new "$NEW" $oa)
    ck "03: retries: B refused again, A replays, still one receipt" $([ "$(jf "$rb" code)" = sibling_in_setup ] && [ "$(jf "$ra" replayed)" = True ] && [ "$(state rl_s)" = "1/1/0/0/0" ] && echo t) "$rb | $ra"
  fi
done

echo "== 3. overlapping existing/existing on sibling lines"
for v in v02 v03; do
  fresh rl_s poppies_rl_$v; oa=$(uuid); ob=$(uuid)
  overlap rl_s $L1 existing "$EXI" $oa $L2 existing "$EXI" $ob; st=$(state rl_s)
  if [ $v = v02 ]; then
    ck "02 baseline: one of the two is aborted as a deadlock" $({ [ "$(jf "$A" http)" = DEADLOCK ] || [ "$(jf "$B" http)" = DEADLOCK ]; } && echo t) "A $A | B $B | $st"
  else
    ck "03: no deadlock; A 200 done, B 409 already_answered (A booked both siblings)" $([ "$(jf "$A" code)" = done ] && [ "$(jf "$B" code)" = already_answered ] && echo t) "A $A | B $B"
    ck "03: B waited for A" $([ "$W" != none ] && [ "$(jf "$B" ms)" -gt 1000 ] 2>/dev/null && echo t) "wait $W | B $B"
    ck "03: booked once: 2x8 + 1x8 = 24 in 2 ledger rows, both siblings resolved, 0 receipts" $([ "$st" = "0/1/24/2/2" ] && echo t) "$st"
    ra=$(call rl_s $L1 existing "$EXI" $oa); rb=$(call rl_s $L2 existing "$EXI" $ob)
    ck "03: retries: A replays, B already_answered, nothing booked twice" $([ "$(jf "$ra" replayed)" = True ] && [ "$(jf "$rb" code)" = already_answered ] && [ "$(state rl_s)" = "0/1/24/2/2" ] && echo t) "$ra | $rb"
  fi
done

echo "== 4. overlapping mixed requests"
for v in v02 v03; do
  fresh rl_s poppies_rl_$v
  overlap rl_s $L1 new "$NEW" $(uuid) $L2 existing "$EXI" $(uuid); st=$(state rl_s)
  if [ $v = v03 ]; then
    ck "03: new (A) then existing (B): B 409 sibling_in_setup, nothing booked, one receipt" $([ "$(jf "$A" http)" = 200 ] && [ "$(jf "$B" code)" = sibling_in_setup ] && [ "$st" = "1/1/0/0/0" ] && echo t) "A $A | B $B | $st"
  else
    echo "info  02 baseline new/existing: A $(jf "$A" code) B $(jf "$B" code) state $st"
  fi
  fresh rl_s poppies_rl_$v
  overlap rl_s $L1 existing "$EXI" $(uuid) $L2 new "$NEW" $(uuid); st=$(state rl_s)
  if [ $v = v03 ]; then
    ck "03: existing (A) then new (B): A books both siblings, B 409 already_answered, no receipt" $([ "$(jf "$A" code)" = done ] && [ "$(jf "$B" code)" = already_answered ] && [ "$st" = "0/1/24/2/2" ] && echo t) "A $A | B $B | $st"
  else
    echo "info  02 baseline existing/new: A $(jf "$A" code) B $(jf "$B" code) state $st"
  fi
done

echo "== 5. different groups do not wait for each other"
fresh rl_s poppies_rl_v03
overlap rl_s $L1 new "$NEW" $(uuid) $L3 new '{"units": 6, "no_barcode": true, "note": "RL3 test"}' $(uuid)
ck "03: unrelated line answered while A holds its group (B < 1 s, both 200)" $([ "$(jf "$B" ms)" -lt 1000 ] 2>/dev/null && [ "$(jf "$A" http)" = 200 ] && [ "$(jf "$B" http)" = 200 ] && echo t) "A $A | B $B"

echo "== 5b. line edited while an answer waits for its group -> line_changed"
fresh rl_s poppies_rl_v03
G=$(q rl_s -c "select canonical_supplier(supplier) || '|' || description from ingest_unmatched where id = $L2")
psql -X -At -q -d rl_s -c "begin; select pg_advisory_xact_lock(hashtextextended('delivery-retail-group|' || \$g\$$G\$g\$, 0)); select pg_sleep(1); update ingest_unmatched set description = description || ' (edited)' where id = $L2; commit;" >/dev/null 2>&1 & pa=$!
sleep 0.3; B=$(call rl_s $L2 existing "$EXI" $(uuid)); wait $pa
ck "03: answer re-reads the line after the group lock: 409 line_changed, nothing booked" $([ "$(jf "$B" code)" = line_changed ] && [ "$(jf "$B" http)" = 409 ] && [ "$(state rl_s)" = "0/0/0/0/0" ] && echo t) "$B | $(state rl_s)"

echo "== 6. set-up mode and privileges"
ck "03: new_stock_mode untouched (dry_run)" $(q poppies_rl_v03 -c "select value = 'dry_run' from app_config where key = 'new_stock_mode'") 
ck "03: anon cannot execute delivery_retail_answer" $(q poppies_rl_v03 -c "select not has_function_privilege('anon', 'public.delivery_retail_answer(bigint,text,jsonb,uuid,text)', 'execute') and has_function_privilege('service_role', 'public.delivery_retail_answer(bigint,text,jsonb,uuid,text)', 'execute')")

echo "== 7. migration guards and rollbacks (exact definition checks)"
FP="select md5(p.prosrc || '|' || pg_get_function_result(p.oid) || '|' || p.prosecdef::text || '|' || coalesce(array_to_string(p.proconfig, ','), '')) from pg_proc p where p.oid = 'public.delivery_retail_answer(bigint,text,jsonb,uuid,text)'::regprocedure"
M3="$ROOT/db/migrations/20261129_retail_lines_03_group_lock.sql"; R3="$ROOT/db/rollback/20261129_retail_lines_03_group_lock_rollback.sql"
R2="$ROOT/db/rollback/20261129_retail_lines_02_review_fixes_rollback.sql"
fresh rl_r "$BASE"
e=$(q rl_r -1 -f "$R2" 2>&1 >/dev/null; true); ck "02 rollback works on the 02 state" $([ -z "$e" ] && q rl_r -c "select pg_get_functiondef('public.delivery_retail_answer(bigint,text,jsonb,uuid,text)'::regprocedure) not like '%sibling_in_setup%'" ) "$e"
fresh rl_r "$BASE"; q rl_r -1 -f "$M3" >/dev/null
ck "03 deployed fingerprint is the constant in its rollback" $(q rl_r -c "select ($FP) = 'd651baf3eb264c0b256c6a5513fd3bab'")
e=$(q rl_r -1 -f "$M3" 2>&1 >/dev/null); ck "03 refuses a second run" $(echo "$e" | grep -q "not the retail_lines_02 definition" && echo t) "$e"
e=$(q rl_r -1 -f "$R2" 2>&1 >/dev/null); ck "02 rollback refuses while 03 is applied" $(echo "$e" | grep -q "retail_lines_03 is applied" && echo t) "$e"
e=$(q rl_r -1 -f "$R3" 2>&1 >/dev/null; true); ck "03 rollback restores exactly 02" $([ -z "$e" ] && q rl_r -c "select ($FP) = '92eb660deac7a00693d344d19c3a32d6'") "$e"
e=$(q rl_r -1 -f "$R2" 2>&1 >/dev/null; true); ck "then the 02 rollback works" $([ -z "$e" ] && echo t) "$e"
fresh rl_r "$BASE"; q rl_r -1 -f "$M3" >/dev/null
q rl_r -c "do \$\$ declare d text := pg_get_functiondef('public.delivery_retail_answer(bigint,text,jsonb,uuid,text)'::regprocedure); begin execute replace(d, 'v_group text;', 'v_group text; -- later edit'); end \$\$"
e=$(q rl_r -1 -f "$R3" 2>&1 >/dev/null); ck "drift: 03 rollback refuses after a later edit to delivery_retail_answer" $(echo "$e" | grep -q "not the definition 03 deployed" && echo t) "$e"
ck "drift: refused rollback changed nothing" $(q rl_r -c "select pg_get_functiondef('public.delivery_retail_answer(bigint,text,jsonb,uuid,text)'::regprocedure) like '%later edit%'")
fresh rl_r "$BASE"
q rl_r -c "do \$\$ declare d text := pg_get_functiondef('public.new_stock_apply(bigint,boolean)'::regprocedure); begin execute replace(d, 'begin', 'begin -- later edit'); end \$\$"
e=$(q rl_r -1 -f "$R2" 2>&1 >/dev/null); ck "drift: 02 rollback refuses after a later edit to new_stock_apply" $(echo "$e" | grep -q "new_stock_apply is not the definition 02 deployed" && echo t) "$e"
e=$(q rl_r -1 -f "$M3" 2>&1 >/dev/null; true); ck "03 still applies when only new_stock_apply drifted (it replaces only delivery_retail_answer)" $([ -z "$e" ] && echo t) "$e"
fresh rl_r "$BASE"
q rl_r -c "do \$\$ declare d text := pg_get_functiondef('public.delivery_retail_answer(bigint,text,jsonb,uuid,text)'::regprocedure); begin execute replace(d, 'declare', 'declare -- later edit'); end \$\$"
e=$(q rl_r -1 -f "$R2" 2>&1 >/dev/null); ck "drift: 02 rollback refuses after a later edit to delivery_retail_answer" $(echo "$e" | grep -q "delivery_retail_answer is not the definition 02 deployed" && echo t) "$e"
e=$(q rl_r -1 -f "$M3" 2>&1 >/dev/null); ck "drift: 03 refuses to replace an edited delivery_retail_answer" $(echo "$e" | grep -q "not the retail_lines_02 definition" && echo t) "$e"

echo "== 8. regression: the 82-check retail suite with 03 applied (rolled back)"
fresh rl_r "$BASE"; q rl_r -1 -f "$M3" >/dev/null
res=$(cat "$HERE/retail_lines_pre.sql" "$HERE/retail_lines_rollback_test.sql" | psql -X -q -1 -d rl_r 2>&1 | grep -o 'RL-RESULTS.*')
ck "82-check suite on 03: $(echo "$res" | grep -o '"failed": [0-9]*, "passed": [0-9]*')" $(echo "$res" | grep -q '"failed": 0' && echo t) "$res"

for d in rl_s rl_r poppies_rl_v02 poppies_rl_v03; do dropdb --if-exists "$d" >/dev/null 2>&1; done
echo "== $PASS passed, $FAIL failed"
[ $FAIL -eq 0 ]
