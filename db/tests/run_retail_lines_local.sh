#!/usr/bin/env bash
# retail_lines_03 tests on an ISOLATED local PostgreSQL (never production).
# Usage: PGHOST=localhost PGPORT=54330 PGUSER=postgres db/tests/run_retail_lines_local.sh <base_template_db>
# The base template must have been built by db/tests/local/retail_schema_build.sh (it carries the marker table
# public._rl_isolated_base). The runner refuses unless PGHOST and the server address are local and the marker is present.
# Every database it makes is named <run-id>_<name> (run-id = time, pid, random) and only those are dropped, on exit too,
# so simultaneous runs against the same template do not interfere.
# Each scenario runs on a fresh copy, against both the live definition (02, "baseline": shows the bug) and 03.
set -u
BASE=${1:-}
[ -n "$BASE" ] || { echo "usage: $0 <base_template_db>"; exit 2; }
case "${PGHOST:-}" in localhost|127.0.0.1|::1|/*) ;; *) echo "refused: set PGHOST to localhost, 127.0.0.1, ::1 or a socket directory (got '${PGHOST:-}')"; exit 2;; esac
HERE=$(cd "$(dirname "$0")" && pwd); ROOT=$(cd "$HERE/../.." && pwd)
chk=$(psql -X -At -q -d "$BASE" -c "select coalesce(host(inet_server_addr()), 'socket') || ' ' ||
        (to_regclass('public._rl_isolated_base') is not null
         and exists (select 1 from public._rl_isolated_base where purpose = 'retail-lines isolated test base'))::text" 2>&1) \
  || { echo "refused: cannot read template $BASE: $chk"; exit 2; }
case "$chk" in "socket true"|"127.0.0.1 true"|"::1 true") ;; *) echo "refused: $BASE is not a verified local isolated test base ($chk)"; exit 2;; esac
RUN="rlt_$(date +%Y%m%d%H%M%S)_$$_$RANDOM"; CREATED=""
OUT=$(mktemp -d); PASS=0; FAIL=0
cleanup() { for d in $CREATED; do dropdb --if-exists "$d" >/dev/null 2>&1; done; rm -rf "$OUT"; }
trap cleanup EXIT; trap 'exit 130' INT TERM
q() { local d=$1; shift; psql -X -At -q -v ON_ERROR_STOP=1 -d "$d" "$@"; }
ck() { if [ "$2" = "t" ]; then PASS=$((PASS+1)); echo "ok    $1"; else FAIL=$((FAIL+1)); echo "FAIL  $1 | ${3:-}"; fi; }
# mine NAME: true if this run created it
mine() { case " $CREATED " in *" $1 "*) return 0;; esac; return 1; }
# fresh VAR TEMPLATE: VAR := new database <run>_<var><n> copied from TEMPLATE; drops VAR's previous database only if this run made it
N=0
fresh() {
  local var=$1 tmpl=$2 old new i
  old=$(eval "echo \${$var:-}"); N=$((N+1)); new="${RUN}_${var}${N}"
  if [ -n "$old" ] && mine "$old"; then dropdb --if-exists "$old" >/dev/null 2>&1; CREATED=$(echo " $CREATED " | sed "s/ $old / /"); fi
  for i in 1 2 3 4 5 6 7 8 9 10; do   # a template is briefly busy while another run copies it
    createdb -T "$tmpl" "$new" 2>"$OUT/createdb.err" && break
    grep -q "being accessed by other users" "$OUT/createdb.err" || { cat "$OUT/createdb.err"; exit 2; }
    sleep 0.5
  done
  [ -z "$(q "$new" -c 'select 1' 2>/dev/null)" ] && { echo "could not create $new"; exit 2; }
  CREATED="$CREATED $new"; eval "$var=$new"
}

# templates for this run: V2 = production as of 29 Nov (02 applied), V3 = + 03; both with committed fixtures and the delay hook
fresh V2 "$BASE"; q $V2 -f "$HERE/retail_lines_03_fixture.sql" >/dev/null
fresh V3 "$BASE"; q $V3 -1 -f "$ROOT/db/migrations/20261129_retail_lines_03_group_lock.sql" >/dev/null
q $V3 -f "$HERE/retail_lines_03_fixture.sql" >/dev/null

L1=$(q $V2 -c "select l1 from rl3_lines"); L2=$(q $V2 -c "select l2 from rl3_lines")
L3=$(q $V2 -c "select l3 from rl3_lines"); ITEM=$(q $V2 -c "select item from rl3_lines")
[ "$L1" = "$(q $V3 -c 'select l1 from rl3_lines')" ] || { echo "fixture ids differ between templates"; exit 2; }
NEW='{"units": 8, "no_barcode": true, "note": "RL3 test: no barcode"}'
EXI="{\"stock_item_id\": $ITEM, \"units\": 8}"
WHO='Tess Tester'

call() {
  local sql="select jsonb_build_object('http', (r->>'http')::int, 'code', coalesce(r->'body'->>'code', r->'body'->>'status'),
     'replayed', coalesce((r->'body'->>'replayed')::boolean, false), 'receipt', r->'body'->>'receipt_id',
     'ms', round(extract(epoch from clock_timestamp() - statement_timestamp()) * 1000))
     from (select delivery_retail_answer($2, '$3', '$4'::jsonb, '$5'::uuid, '$WHO') r) x"
  psql -X -At -q -d "$1" -c "set rl.delay = '${6:-0}'" -c "$sql" 2>&1 | tr '\n' ' '
}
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
  fresh rl_s $(eval echo \$V${v#v0}); o1=$(uuid); o2=$(uuid)
  r1=$(call $rl_s $L1 new "$NEW" $o1); r2=$(call $rl_s $L2 new "$NEW" $o2); st=$(state $rl_s)
  if [ $v = v02 ]; then
    ck "02 baseline: second sibling 'new' is accepted (the bug: two receipts)" $([ "$(jf "$r2" http)" = 200 ] && [ "${st%%/*}" = 2 ] && echo t) "$r2 state $st"
  else
    ck "03: first new 200, second sibling new 409 sibling_in_setup" $([ "$(jf "$r1" http)" = 200 ] && [ "$(jf "$r2" code)" = sibling_in_setup ] && [ "$(jf "$r2" http)" = 409 ] && echo t) "$r1 | $r2"
    ck "03: one receipt, one answer, nothing booked" $([ "$st" = "1/1/0/0/0" ] && echo t) "$st"
    r3=$(call $rl_s $L2 new "$NEW" $o2)
    ck "03: retry of the refused op_id is refused again (refusals are not stored)" $([ "$(jf "$r3" code)" = sibling_in_setup ] && [ "$(state $rl_s)" = "1/1/0/0/0" ] && echo t) "$r3"
    r4=$(call $rl_s $L1 new "$NEW" $o1)
    ck "03: retry of the accepted op_id replays the same receipt" $([ "$(jf "$r4" replayed)" = True ] && [ "$(jf "$r4" receipt)" = "$(jf "$r1" receipt)" ] && [ "$(state $rl_s)" = "1/1/0/0/0" ] && echo t) "$r4"
    r5=$(call $rl_s $L2 existing "$EXI" $(uuid))
    ck "03: existing on the sibling still refused while the new set-up is open (02 behaviour kept)" $([ "$(jf "$r5" code)" = sibling_in_setup ] && [ "$(state $rl_s)" = "1/1/0/0/0" ] && echo t) "$r5"
    o6=$(uuid); q $rl_s -c "update delivery_receipts set status = 'cancelled' where source_id = 'retail-line:$L1'"
    r6=$(call $rl_s $L2 new "$NEW" $o6); r6e=$(call $rl_s $L2 existing "$EXI" $(uuid))
    ck "03: sibling receipt cancelled by hand while its line is still waiting: both actions still 409 (02's rule, unchanged)" $([ "$(jf "$r6" code)" = sibling_in_setup ] && [ "$(jf "$r6e" code)" = sibling_in_setup ] && echo t) "$r6 | $r6e"
    r7=$(call $rl_s $L3 new '{"units": 6, "no_barcode": true, "note": "RL3 test"}' $(uuid))
    ck "03: unrelated line is not blocked" $([ "$(jf "$r7" http)" = 200 ] && echo t) "$r7"
  fi
done

echo "== 1b. a finished set-up (sibling booked) or an old resolved line does not block (both actions)"
fresh rl_s $V3
r1=$(call $rl_s $L1 new "$NEW" $(uuid))
q $rl_s -c "update ingest_unmatched set resolved_at = now() where id = $L1"   # what new_stock_wire does when set-up finishes
r2=$(call $rl_s $L2 new "$NEW" $(uuid))
ck "03: new on L2 accepted once L1's set-up has booked L1" $([ "$(jf "$r1" http)" = 200 ] && [ "$(jf "$r2" http)" = 200 ] && echo t) "$r1 | $r2"
fresh rl_s $V3
r1=$(call $rl_s $L1 new "$NEW" $(uuid)); q $rl_s -c "update ingest_unmatched set resolved_at = now() where id = $L1"
r2=$(call $rl_s $L2 existing "$EXI" $(uuid)); st=$(state $rl_s)
ck "03: existing on L2 accepted once L1's set-up has booked L1, books L2 only (8)" $([ "$(jf "$r2" code)" = done ] && [ "$st" = "1/2/8/1/2" ] && echo t) "$r2 | $st"
fresh rl_s $V3
q $rl_s -c "update ingest_unmatched set resolved_at = now() - interval '90 days' where id = $L1"   # old line, booked long ago, no retail answer
r2=$(call $rl_s $L2 new "$NEW" $(uuid)); r3=$(call $rl_s $L2 existing "$EXI" $(uuid))
ck "03: an old resolved line with the same description never blocks a new" $([ "$(jf "$r2" http)" = 200 ] && echo t) "$r2"
fresh rl_s $V3
q $rl_s -c "update ingest_unmatched set resolved_at = now() - interval '90 days' where id = $L1"
r3=$(call $rl_s $L2 existing "$EXI" $(uuid))
ck "03: ... nor an existing" $([ "$(jf "$r3" code)" = done ] && echo t) "$r3"
fresh rl_s $V3
r1=$(call $rl_s $L1 new "$NEW" $(uuid)); r2=$(call $rl_s $L2 existing '{"stock_item_id": '$ITEM', "units": 3}' $(uuid))
ck "03: both actions check the sibling at the same point (after soft checks, as 02): existing with an unconfirmed soft check gets needs_confirm first" $([ "$(jf "$r2" code)" = needs_confirm ] && echo t) "$r2"
r3=$(call $rl_s $L2 new '{"units": 3, "no_barcode": true, "note": "RL3 test"}' $(uuid))
ck "03: ... and so does new" $([ "$(jf "$r3" code)" = needs_confirm ] && echo t) "$r3"

echo "== 2. overlapping new/new on sibling lines"
for v in v02 v03; do
  fresh rl_s $(eval echo \$V${v#v0}); oa=$(uuid); ob=$(uuid)
  overlap $rl_s $L1 new "$NEW" $oa $L2 new "$NEW" $ob; st=$(state $rl_s)
  if [ $v = v02 ]; then
    ck "02 baseline: both overlapping news accepted (two receipts)" $([ "$(jf "$A" http)" = 200 ] && [ "$(jf "$B" http)" = 200 ] && [ "${st%%/*}" = 2 ] && echo t) "A $A | B $B | $st"
  else
    ck "03: B waited for A (lock wait observed, B took > 1 s)" $([ "$W" != none ] && [ "$(jf "$B" ms)" -gt 1000 ] 2>/dev/null && echo t) "wait $W | B $B"
    ck "03: A 200, B 409 sibling_in_setup" $([ "$(jf "$A" http)" = 200 ] && [ "$(jf "$B" code)" = sibling_in_setup ] && echo t) "A $A | B $B"
    ck "03: exactly one receipt" $([ "$st" = "1/1/0/0/0" ] && echo t) "$st"
    rb=$(call $rl_s $L2 new "$NEW" $ob); ra=$(call $rl_s $L1 new "$NEW" $oa)
    ck "03: retries: B refused again, A replays, still one receipt" $([ "$(jf "$rb" code)" = sibling_in_setup ] && [ "$(jf "$ra" replayed)" = True ] && [ "$(state $rl_s)" = "1/1/0/0/0" ] && echo t) "$rb | $ra"
  fi
done

echo "== 3. overlapping existing/existing on sibling lines"
for v in v02 v03; do
  fresh rl_s $(eval echo \$V${v#v0}); oa=$(uuid); ob=$(uuid)
  overlap $rl_s $L1 existing "$EXI" $oa $L2 existing "$EXI" $ob; st=$(state $rl_s)
  if [ $v = v02 ]; then
    ck "02 baseline: one of the two is aborted as a deadlock" $({ [ "$(jf "$A" http)" = DEADLOCK ] || [ "$(jf "$B" http)" = DEADLOCK ]; } && echo t) "A $A | B $B | $st"
  else
    ck "03: no deadlock; A 200 done, B 409 already_answered (A booked both siblings)" $([ "$(jf "$A" code)" = done ] && [ "$(jf "$B" code)" = already_answered ] && echo t) "A $A | B $B"
    ck "03: B waited for A" $([ "$W" != none ] && [ "$(jf "$B" ms)" -gt 1000 ] 2>/dev/null && echo t) "wait $W | B $B"
    ck "03: booked once: 2x8 + 1x8 = 24 in 2 ledger rows, both siblings resolved, 0 receipts" $([ "$st" = "0/1/24/2/2" ] && echo t) "$st"
    ra=$(call $rl_s $L1 existing "$EXI" $oa); rb=$(call $rl_s $L2 existing "$EXI" $ob)
    ck "03: retries: A replays, B already_answered, nothing booked twice" $([ "$(jf "$ra" replayed)" = True ] && [ "$(jf "$rb" code)" = already_answered ] && [ "$(state $rl_s)" = "0/1/24/2/2" ] && echo t) "$ra | $rb"
  fi
done

echo "== 4. overlapping mixed requests"
for v in v02 v03; do
  fresh rl_s $(eval echo \$V${v#v0})
  overlap $rl_s $L1 new "$NEW" $(uuid) $L2 existing "$EXI" $(uuid); st=$(state $rl_s)
  if [ $v = v03 ]; then
    ck "03: new (A) then existing (B): B 409 sibling_in_setup, nothing booked, one receipt" $([ "$(jf "$A" http)" = 200 ] && [ "$(jf "$B" code)" = sibling_in_setup ] && [ "$st" = "1/1/0/0/0" ] && echo t) "A $A | B $B | $st"
  else
    echo "info  02 baseline new/existing: A $(jf "$A" code) B $(jf "$B" code) state $st"
  fi
  fresh rl_s $(eval echo \$V${v#v0})
  overlap $rl_s $L1 existing "$EXI" $(uuid) $L2 new "$NEW" $(uuid); st=$(state $rl_s)
  if [ $v = v03 ]; then
    ck "03: existing (A) then new (B): A books both siblings, B 409 already_answered, no receipt" $([ "$(jf "$A" code)" = done ] && [ "$(jf "$B" code)" = already_answered ] && [ "$st" = "0/1/24/2/2" ] && echo t) "A $A | B $B | $st"
  else
    echo "info  02 baseline existing/new: A $(jf "$A" code) B $(jf "$B" code) state $st"
  fi
done

echo "== 5. different groups do not wait for each other"
fresh rl_s $V3
overlap $rl_s $L1 new "$NEW" $(uuid) $L3 new '{"units": 6, "no_barcode": true, "note": "RL3 test"}' $(uuid)
ck "03: unrelated line answered while A holds its group (B < 1 s, both 200)" $([ "$(jf "$B" ms)" -lt 1000 ] 2>/dev/null && [ "$(jf "$A" http)" = 200 ] && [ "$(jf "$B" http)" = 200 ] && echo t) "A $A | B $B"

echo "== 5b. line edited while an answer waits for its group -> line_changed"
fresh rl_s $V3
G=$(q $rl_s -c "select canonical_supplier(supplier) || '|' || description from ingest_unmatched where id = $L2")
psql -X -At -q -d $rl_s -c "begin; select pg_advisory_xact_lock(hashtextextended('delivery-retail-group|' || \$g\$$G\$g\$, 0)); select pg_sleep(1); update ingest_unmatched set description = description || ' (edited)' where id = $L2; commit;" >/dev/null 2>&1 & pa=$!
sleep 0.3; B=$(call $rl_s $L2 existing "$EXI" $(uuid)); wait $pa
ck "03: answer re-reads the line after the group lock: 409 line_changed, nothing booked" $([ "$(jf "$B" code)" = line_changed ] && [ "$(jf "$B" http)" = 409 ] && [ "$(state $rl_s)" = "0/0/0/0/0" ] && echo t) "$B | $(state $rl_s)"

echo "== 6. set-up mode and privileges"
ck "03: new_stock_mode untouched (dry_run)" $(q $V3 -c "select value = 'dry_run' from app_config where key = 'new_stock_mode'") 
ck "03: anon cannot execute delivery_retail_answer" $(q $V3 -c "select not has_function_privilege('anon', 'public.delivery_retail_answer(bigint,text,jsonb,uuid,text)', 'execute') and has_function_privilege('service_role', 'public.delivery_retail_answer(bigint,text,jsonb,uuid,text)', 'execute')")

echo "== 7. migration guards and rollbacks (exact full-definition checks)"
# fp DB SIG: md5(pg_get_functiondef) under search_path = pg_catalog, as the migration and rollbacks compute it
fp() { q "$1" -c "set search_path = pg_catalog" -c "select md5(pg_get_functiondef('$2'::regprocedure))"; }
ANS='public.delivery_retail_answer(bigint,text,jsonb,uuid,text)'; APPLY='public.new_stock_apply(bigint,boolean)'
M3="$ROOT/db/migrations/20261129_retail_lines_03_group_lock.sql"; R3="$ROOT/db/rollback/20261129_retail_lines_03_group_lock_rollback.sql"
R2="$ROOT/db/rollback/20261129_retail_lines_02_review_fixes_rollback.sql"
FP02A=7a5f02ea64f888685372fc9704f67756; FP02N=6a72ec20e0da4cffba48a831c5167bd6; FP03A=e023e6eaa6d5573b8968e4b98ee51128
fresh rl_r "$BASE"
ck "base = production: answer and new_stock_apply fingerprints equal the values read from production" $([ "$(fp $rl_r $ANS)" = $FP02A ] && [ "$(fp $rl_r $APPLY)" = $FP02N ] && echo t) "$(fp $rl_r $ANS) $(fp $rl_r $APPLY)"
e=$(q $rl_r -1 -f "$R2" 2>&1 >/dev/null; true); ck "02 rollback works on the 02 state" $([ -z "$e" ] && q $rl_r -c "select pg_get_functiondef('$ANS'::regprocedure) not like '%sibling_in_setup%'") "$e"
fresh rl_r "$BASE"; q $rl_r -1 -f "$M3" >/dev/null
ck "03 deployed fingerprint is the constant in its rollback" $([ "$(fp $rl_r $ANS)" = $FP03A ] && echo t) "$(fp $rl_r $ANS)"
ck "fingerprint is the same under the default search_path" $([ "$(q $rl_r -c "select md5(pg_get_functiondef('$ANS'::regprocedure))")" = $FP03A ] && echo t)
e=$(q $rl_r -1 -f "$M3" 2>&1 >/dev/null); ck "03 refuses a second run (live is already 03, not 02)" $(echo "$e" | grep -q "not the retail_lines_02 definition" && echo t) "$e"
e=$(q $rl_r -1 -f "$R2" 2>&1 >/dev/null); ck "02 rollback refuses while 03 is applied" $(echo "$e" | grep -q "retail_lines_03 is applied" && echo t) "$e"
e=$(q $rl_r -1 -f "$R3" 2>&1 >/dev/null; true); ck "03 rollback restores exactly 02" $([ -z "$e" ] && [ "$(fp $rl_r $ANS)" = $FP02A ] && echo t) "$e $(fp $rl_r $ANS)"
e=$(q $rl_r -1 -f "$R2" 2>&1 >/dev/null; true); ck "then the 02 rollback works" $([ -z "$e" ] && echo t) "$e"
# drift: body edit, STRICT, volatility
fresh rl_r "$BASE"; q $rl_r -1 -f "$M3" >/dev/null
q $rl_r -c "do \$\$ declare d text := pg_get_functiondef('$ANS'::regprocedure); begin execute replace(d, 'v_group text;', 'v_group text; -- later edit'); end \$\$"
e=$(q $rl_r -1 -f "$R3" 2>&1 >/dev/null); ck "drift: 03 rollback refuses after a later body edit" $(echo "$e" | grep -q "not the definition 03 deployed" && echo t) "$e"
ck "drift: refused rollback changed nothing" $(q $rl_r -c "select pg_get_functiondef('$ANS'::regprocedure) like '%later edit%'")
fresh rl_r "$BASE"; q $rl_r -1 -f "$M3" >/dev/null
q $rl_r -c "alter function $ANS strict"
e=$(q $rl_r -1 -f "$R3" 2>&1 >/dev/null); ck "drift: 03 rollback refuses after ALTER FUNCTION ... STRICT" $(echo "$e" | grep -q "not the definition 03 deployed" && echo t) "$e"
ck "drift: ... and the function is still STRICT (nothing restored)" $(q $rl_r -c "select proisstrict from pg_proc where oid = '$ANS'::regprocedure")
fresh rl_r "$BASE"
q $rl_r -c "alter function $ANS strict"
e=$(q $rl_r -1 -f "$M3" 2>&1 >/dev/null); ck "drift: 03 refuses to replace a STRICT-altered 02 function" $(echo "$e" | grep -q "not the retail_lines_02 definition" && echo t) "$e"
e=$(q $rl_r -1 -f "$R2" 2>&1 >/dev/null); ck "drift: 02 rollback refuses after ALTER FUNCTION ... STRICT" $(echo "$e" | grep -q "delivery_retail_answer is not the definition 02 deployed" && echo t) "$e"
fresh rl_r "$BASE"
q $rl_r -c "alter function $APPLY stable"
e=$(q $rl_r -1 -f "$R2" 2>&1 >/dev/null); ck "drift: 02 rollback refuses after ALTER FUNCTION new_stock_apply STABLE" $(echo "$e" | grep -q "new_stock_apply is not the definition 02 deployed" && echo t) "$e"
fresh rl_r "$BASE"
q $rl_r -c "do \$\$ declare d text := pg_get_functiondef('$APPLY'::regprocedure); begin execute replace(d, 'begin', 'begin -- later edit'); end \$\$"
e=$(q $rl_r -1 -f "$R2" 2>&1 >/dev/null); ck "drift: 02 rollback refuses after a later body edit to new_stock_apply" $(echo "$e" | grep -q "new_stock_apply is not the definition 02 deployed" && echo t) "$e"
e=$(q $rl_r -1 -f "$M3" 2>&1 >/dev/null; true); ck "03 still applies when only new_stock_apply drifted (it replaces only delivery_retail_answer)" $([ -z "$e" ] && echo t) "$e"
fresh rl_r "$BASE"
q $rl_r -c "do \$\$ declare d text := pg_get_functiondef('$ANS'::regprocedure); begin execute replace(d, 'declare', 'declare -- later edit'); end \$\$"
e=$(q $rl_r -1 -f "$R2" 2>&1 >/dev/null); ck "drift: 02 rollback refuses after a later body edit to delivery_retail_answer" $(echo "$e" | grep -q "delivery_retail_answer is not the definition 02 deployed" && echo t) "$e"
e=$(q $rl_r -1 -f "$M3" 2>&1 >/dev/null); ck "drift: 03 refuses to replace an edited delivery_retail_answer" $(echo "$e" | grep -q "not the retail_lines_02 definition" && echo t) "$e"
# rehearsal in ONE connection (the temp helper must not collide between scripts): apply 03 -> rollback 03 -> rollback 02
END="select (to_regprocedure('pg_temp.rl_fp(text)') is null)::text || ' ' || (pg_get_functiondef('$ANS'::regprocedure) not like '%sibling_in_setup%')::text
            || ' ' || ((select count(*) from regexp_matches(pg_get_functiondef('$APPLY'::regprocedure), \$r\$v_upc ~ '\^\[1-8\]\[0-9\]\{13\}\\\$'\$r\$, 'g')) = 2)::text"
fresh rl_r "$BASE"
e=$(psql -X -q -At -v ON_ERROR_STOP=1 -d $rl_r -c "begin" -f "$M3" -c "commit" -c "begin" -f "$R3" -c "commit" -c "begin" -f "$R2" -c "commit" -c "$END" 2>&1 | grep -v '^restored\|^$' | tail -1)
ck "one connection, three transactions: 03 apply -> 03 rollback -> 02 rollback ends at the pre-02 functions, helper gone" $([ "$e" = "true true true" ] && echo t) "$e"
fresh rl_r "$BASE"
e=$(psql -X -q -At -1 -v ON_ERROR_STOP=1 -d $rl_r -f "$M3" -f "$R3" -f "$R2" -c "$END" 2>&1 | grep -v '^restored\|^$' | tail -1)
ck "one connection, one transaction: same sequence" $([ "$e" = "true true true" ] && echo t) "$e"
fresh rl_r "$BASE"
e=$(psql -X -q -At -v ON_ERROR_STOP=1 -d $rl_r -c "begin" -f "$M3" -c "commit" -c "begin" -f "$R3" -c "commit" -c "begin" -f "$M3" -c "commit" \
      -c "begin" -f "$R3" -c "commit" -c "$END" 2>&1 | grep -v '^restored\|^$' | tail -1)
ck "one connection: 03 apply -> rollback -> re-apply -> rollback works, one backup row kept, ends at 02" $([ "$(fp $rl_r $ANS)" = $FP02A ] && [ "$(q $rl_r -c "select count(*) from function_backup where label = 'pre-retail-lines-03-2026-11-29'")" = 1 ] && echo t) "$e | $(fp $rl_r $ANS)"
ck "03: only one row-lock statement left (no second per-sibling lock)" $([ "$(grep -c 'for update' "$M3")" = 1 ] && echo t)

echo "== 8. regression: the 82-check retail suite with 03 applied (rolled back)"
fresh rl_r "$BASE"; q $rl_r -1 -f "$M3" >/dev/null
res=$(cat "$HERE/retail_lines_pre.sql" "$HERE/retail_lines_rollback_test.sql" | psql -X -q -1 -d $rl_r 2>&1 | grep -o 'RL-RESULTS.*')
ck "82-check suite on 03: $(echo "$res" | grep -o '"failed": [0-9]*, "passed": [0-9]*')" $(echo "$res" | grep -q '"failed": 0' && echo t) "$res"

echo "== $PASS passed, $FAIL failed"
[ $FAIL -eq 0 ]
