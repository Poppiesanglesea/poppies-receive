#!/usr/bin/env bash
# Local validation of 20270110_half_tag_custom_price (17 Dec 2026). DISPOSABLE PostgreSQL 16+ only.
#   PGHOST=/tmp/pg PGPORT=54331 PGUSER=postgres db/tests/run_half_tag_custom_price_local.sh
set -uo pipefail
cd "$(dirname "$0")/.."
P="psql -X -q -v ON_ERROR_STOP=1"; D=poppies_halfcp; fail=0
ok() { echo "pass: $1"; } ; bad() { echo "FAIL: $1"; fail=1; }
q() { psql -X -At -d $D -c "$1"; }
fresh() { dropdb --if-exists $D >/dev/null 2>&1; createdb $D; $P -d $D -f tests/local/half_tag_custom_price_base.sql >/dev/null; }
fresh
$P -1 -d $D -f migrations/20270110_half_tag_custom_price.sql >/dev/null && ok "migration applies" || { bad "migration"; exit 1; }
$P -1 -d $D -f migrations/20270110_half_tag_custom_price.sql >/dev/null 2>&1 && bad "applied twice" || ok "second apply refused (list already changed)"
[ "$(q "select has_function_privilege('anon','delivery_tag_part_custom_price(bigint,numeric,text)','execute') or has_function_privilege('authenticated','delivery_tag_part_custom_price(bigint,numeric,text)','execute')")" = f ] && ok "anon/authenticated can't run it" || bad "exposed"
[ "$(q "select has_function_privilege('service_role','delivery_tag_part_custom_price(bigint,numeric,text)','execute')")" = t ] && ok "service_role can run it" || bad "service_role"
r() { q "select delivery_tag_part_custom_price($1, $2)::text"; }
x=$(r 51 6.00); [[ "$x" == *'more than the whole price ($5.70)'* ]] && ok "refuses more than the whole" || bad "above whole: $x"
x=$(r 51 0); [[ "$x" == *'above 0'* ]] && ok "refuses 0" || bad "zero: $x"
x=$(r 50 3.00); [[ "$x" == *'whole tag'* ]] && ok "refuses the main tag" || bad "main: $x"
x=$(r 60 3.00); [[ "$x" == *'produce only'* ]] && ok "refuses non-produce" || bad "non-produce: $x"
x=$(r 51 3.15); [[ "$x" == *'"unchanged"'* ]] && ok "same price is unchanged" || bad "unchanged: $x"
[ "$(q "select gen from price_apply_op where id=51")" = 0 ] && ok "unchanged leaves the key alone" || bad "gen moved on unchanged"
x=$(r 51 3.50); [[ "$x" == *'"custom"'* && "$x" == *'"worked_out": 3.15'* ]] && ok "sets 3.50 (worked out 3.15)" || bad "set: $x"
[ "$(q "select target_cents||' '||gen||' '||state||' '||(label->>'custom')||' '||(label->>'worked_out') from price_apply_op where id=51")" = "350 1 ready true 3.15" ] && ok "op target 350, new key gen 1, ready" || bad "op $(q "select target_cents, gen, state, label from price_apply_op where id=51")"
[ "$(q "select parts->0->>'to' from retail_price_proposal where id=474")" = 3.50 ] && ok "proposal parts updated" || bad "parts"
[ "$(q "select outcome||' '||idem_key from price_apply_audit order by id desc limit 1")" = "owner_custom_part poppies-op-51-g1" ] && ok "audit row" || bad "audit"
x=$(r 51 3.40); [ "$(q "select (label->>'worked_out')||' '||target_cents||' '||gen from price_apply_op where id=51")" = "3.15 340 2" ] && ok "second change keeps the original worked-out price" || bad "second $x"
[ "$(q "select (delivery_tasks_list()->0->>'custom')||' '||(delivery_tasks_list()->0->>'worked_out')||' '||(delivery_tasks_list()->0->>'new')")" = "true 3.15 3.40" ] && ok "list shows custom + worked out" || bad "list $(q "select delivery_tasks_list()")"
for s in applying applied ambiguous blocked conflict skipped superseded; do
  q "update price_apply_op set state='$s' where id=51" >/dev/null
  x=$(r 51 3.00); [[ "$x" == *'"ok": false'* ]] && ok "refused when the half is $s" || bad "$s allowed: $x"
done
q "update price_apply_op set state='failed' where id=51" >/dev/null
x=$(r 51 3.00); [[ "$x" == *'"custom"'* ]] && ok "allowed after a failed try" || bad "failed: $x"
q "update delivery_tasks set apply_state='applying' where id=279" >/dev/null
x=$(r 51 3.10); [[ "$x" == *'being updated'* ]] && ok "refused while the register is being updated" || bad "applying task: $x"
q "update delivery_tasks set apply_state='partial', status='done' where id=279" >/dev/null
x=$(r 51 3.10); [[ "$x" == *'already done'* ]] && ok "refused on a finished job" || bad "done: $x"
q "update delivery_tasks set status='open', proposal_id=501 where id=279" >/dev/null
x=$(r 51 3.10); [[ "$x" == *'already done'* ]] && ok "refused for a replaced price" || bad "replaced: $x"
$P -1 -d $D -f rollback/20270110_half_tag_custom_price_rollback.sql >/dev/null && ok "rollback applies" || bad "rollback"
[ "$(q "select to_regprocedure('delivery_tag_part_custom_price(bigint,numeric,text)') is null and position('custom' in pg_get_functiondef('delivery_tasks_list()'::regprocedure)) = 0")" = t ] && ok "rollback restores the list" || bad "rollback residue"
dropdb $D
[ $fail = 0 ] && echo "ALL PASS" || { echo "SOME FAILED"; exit 1; }
