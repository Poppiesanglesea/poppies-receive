#!/usr/bin/env bash
# Concurrency check for order_request_add (30 Nov 2026, Codex hardening pass). DISPOSABLE database only.
#   db/tests/ordering_v1_concurrency.sh <db>     (migration already applied; uses PGHOST/PGPORT/PGUSER)
# Two real sessions race: session 1 adds inside a transaction and holds it for 2 s; session 2 sends its call meanwhile
# and must wait on the item lock, then answer from what session 1 committed.
set -uo pipefail
D=$1; fail=0
q() { psql -X -q -At -d "$D" -c "$1"; }
ok() { echo "pass: $1"; }
bad() { echo "FAIL: $1"; fail=1; }
item() { q "insert into stock_items (name, department, count_unit) values ('Conc $1', 'Grocer', 'each') returning id"; }
add() { echo "select order_request_add(jsonb_build_object('stock_item_id', $1${4:-}), '$2'::uuid, '$3')"; }
race() {  # race <first call> <second call>  -> prints the second call's reply
  psql -X -q -d "$D" -c "begin; $1; select pg_sleep(2); commit;" >/dev/null &
  sleep 0.5
  psql -X -At -d "$D" -c "$2"
  wait
}

# A. the same op_id sent twice at once (a retry racing the original): one request, the retry replays it
I=$(item A); OP=$(q "select gen_random_uuid()")
R=$(race "$(add "$I" "$OP" 'Local A')" "$(add "$I" "$OP" 'Local A')")
[ "$(q "select count(*) from order_requests where stock_item_id = $I")" = 1 ] && ok "A: one request" || bad "A: rows $(q "select count(*) from order_requests where stock_item_id = $I")"
grep -q '"replayed": true' <<<"$R" && ! grep -q '"already_listed": true' <<<"$R" && ok "A: retry replays the new request" || bad "A: reply $R"
[ "$(q "select count(*) from order_request_add_ops where op_id = '$OP'")" = 0 ] && ok "A: op not also stored as already-listed" || bad "A: op stored twice"

# B. two staff, two op_ids, same item at once: one request, the second is "already on the list" and stored
I=$(item B); O1=$(q "select gen_random_uuid()"); O2=$(q "select gen_random_uuid()")
R=$(race "$(add "$I" "$O1" 'Local A')" "$(add "$I" "$O2" 'Local B')")
[ "$(q "select count(*) from order_requests where stock_item_id = $I")" = 1 ] && ok "B: one request" || bad "B: duplicate requests"
grep -q '"already_listed": true' <<<"$R" && ok "B: second is already on the list" || bad "B: reply $R"
[ "$(q "select count(*) from order_request_add_ops where op_id = '$O2'")" = 1 ] && ok "B: already-listed answer stored" || bad "B: not stored"

# C. the same "already on the list" op_id twice at once: stored once, the retry replays it
I=$(item C); q "select order_request_add(jsonb_build_object('stock_item_id', $I), gen_random_uuid(), 'Local A')" >/dev/null
OB=$(q "select gen_random_uuid()")
R=$(race "$(add "$I" "$OB" 'Local B')" "$(add "$I" "$OB" 'Local B')")
[ "$(q "select count(*) from order_request_add_ops where op_id = '$OB'")" = 1 ] && ok "C: stored once" || bad "C: stored $(q "select count(*) from order_request_add_ops where op_id = '$OB'") times"
grep -q '"replayed": true' <<<"$R" && grep -q '"already_listed": true' <<<"$R" && ok "C: retry replays already-listed" || bad "C: reply $R"
[ "$(q "select count(*) from order_requests where stock_item_id = $I")" = 1 ] && ok "C: still one request" || bad "C: duplicate"

# D. the same op_id with different details at once: the second is op_conflict, nothing extra written
I=$(item D); OD=$(q "select gen_random_uuid()")
R=$(race "$(add "$I" "$OD" 'Local A')" "$(add "$I" "$OD" 'Local A' ", 'qty_hint', 'none'")")
grep -q '"op_conflict"' <<<"$R" && ok "D: conflicting reuse is op_conflict" || bad "D: reply $R"
[ "$(q "select count(*) from order_requests where stock_item_id = $I")" = 1 ] && ok "D: one request" || bad "D: duplicate"
# E. same op_id, different items, new request vs "already on the list" (Codex, 30 Nov): one success, one op_conflict,
#    the op recorded once, and the first call's retry still replays
IA=$(item E1); q "select order_request_add(jsonb_build_object('stock_item_id', $IA), gen_random_uuid(), 'Local A')" >/dev/null
IB=$(item E2); OX=$(q "select gen_random_uuid()")
R=$(race "$(add "$IB" "$OX" 'Local A')" "$(add "$IA" "$OX" 'Local A')")
grep -q '"op_conflict"' <<<"$R" && ok "E: second call is op_conflict" || bad "E: reply $R"
[ "$(q "select (select count(*) from order_requests where op_id = '$OX') + (select count(*) from order_request_add_ops where op_id = '$OX')")" = 1 ] && ok "E: op recorded once" || bad "E: op recorded twice"
R=$(q "$(add "$IB" "$OX" 'Local A')")
grep -q '"replayed": true' <<<"$R" && ok "E: first call's retry replays" || bad "E: retry $R"

# F. the reverse: "already on the list" first, then a new item with the same op_id
IA=$(item F1); q "select order_request_add(jsonb_build_object('stock_item_id', $IA), gen_random_uuid(), 'Local A')" >/dev/null
IB=$(item F2); OY=$(q "select gen_random_uuid()")
R=$(race "$(add "$IA" "$OY" 'Local B')" "$(add "$IB" "$OY" 'Local B')")
grep -q '"op_conflict"' <<<"$R" && ok "F: second call is op_conflict" || bad "F: reply $R"
[ "$(q "select count(*) from order_requests where stock_item_id = $IB")" = 0 ] && ok "F: no request made for the second item" || bad "F: request made"
R=$(q "$(add "$IA" "$OY" 'Local B')")
grep -q '"replayed": true' <<<"$R" && grep -q '"already_listed": true' <<<"$R" && ok "F: first call's retry replays already-listed" || bad "F: retry $R"
# G. the same status change sent twice at once: no SQL error, the retry replays, one op row (Codex, 30 Nov)
st() { echo "select order_request_set_status($1, '$2', '$3'::uuid, 'Josh')"; }
I=$(item G); RQ=$(q "select (order_request_add(jsonb_build_object('stock_item_id', $I), gen_random_uuid(), 'Local A')->'body'->'request'->>'id')")
OS=$(q "select gen_random_uuid()")
R=$(race "$(st "$RQ" on_order "$OS")" "$(st "$RQ" on_order "$OS")" 2>&1)
grep -q '"replayed": true' <<<"$R" && ! grep -q 'ERROR:' <<<"$R" && ok "G: identical retry replays, no SQL error" || bad "G: reply $R"
[ "$(q "select count(*) from order_request_ops where op_id = '$OS'")" = 1 ] && ok "G: one op row" || bad "G: op rows"

# H. the same status op_id reused for another request at once: op_conflict, no SQL error, the other request untouched
I2=$(item H); RQ2=$(q "select (order_request_add(jsonb_build_object('stock_item_id', $I2), gen_random_uuid(), 'Local A')->'body'->'request'->>'id')")
OH=$(q "select gen_random_uuid()")
R=$(race "$(st "$RQ" cancelled "$OH")" "$(st "$RQ2" cancelled "$OH")" 2>&1)
grep -q '"op_conflict"' <<<"$R" && ! grep -q 'ERROR:' <<<"$R" && ok "H: conflicting reuse is op_conflict, no SQL error" || bad "H: reply $R"
[ "$(q "select status from order_requests where id = $RQ2")" = open ] && ok "H: other request unchanged" || bad "H: other request changed"
exit $fail
