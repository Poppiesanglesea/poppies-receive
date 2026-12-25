#!/usr/bin/env bash
# Local check of 20270124_health_check_plan + rollback. DISPOSABLE PostgreSQL 16+ only, synthetic rows.
#   PGHOST=/tmp PGPORT=54329 PGUSER=postgres db/tests/run_health_check_plan_local.sh
# The full health view needs the live schema, so its md5 guard is stubbed out and only its order sheet part is run here.
set -euo pipefail
: "${PGHOST:=/tmp}" "${PGPORT:=54329}" "${PGUSER:=postgres}"; export PGHOST PGPORT PGUSER
D="$(cd "$(dirname "$0")/.." && pwd)"
dropdb --if-exists hcp_test; createdb hcp_test
q() { psql -X -q -At -v ON_ERROR_STOP=1 -d hcp_test "$@"; }
is() { [ "$2" = "$3" ] && echo "pass: $1" || { echo "FAIL: $1: got '$2', wanted '$3'"; exit 1; }; }
for r in anon authenticated; do q -c "do \$\$ begin create role $r; exception when duplicate_object then null; end \$\$"; done
q -f "$D/tests/local/xero_bill_match_live_20261223.sql"
q <<'S'
create schema cron; create table cron.job (jobid serial primary key, jobname text, command text);
insert into cron.job (jobname, command) values ('pipeline-health-capture', 'x');
create function cron.alter_job(job_id bigint, schedule text default null, command text default null) returns void language sql as $f$ update cron.job j set command = coalesce($3, j.command) where jobid = $1 $f$;
create table order_sheet_snapshot (order_hold_reason text); create table order_sheet_snapshot_meta (built_at timestamptz);
create view v_supplier_order_sheet as select 'live'::text as order_hold_reason, 1 / 0 as boom;
create view v_pipeline_health_live as
WITH sheet AS MATERIALIZED (
  SELECT 0::bigint AS held, count(*) AS need_count, now() AS as_at FROM v_supplier_order_sheet
), weather AS MATERIALIZED (SELECT 1 AS n)
SELECT 5 AS sort, 'Order sheet held lines'::text AS check_name,
       sheet.held::text || ' lines held (' || sheet.need_count::text || ' need a count) — order sheet as at ' || to_char(sheet.as_at AT TIME ZONE 'Australia/Melbourne', 'HH24:MI') AS detail,
       CASE WHEN sheet.need_count > 20 THEN 'warn'::text ELSE 'ok'::text END AS status, sheet.need_count::numeric AS metric
  FROM sheet, weather;
S
M="$(mktemp)"; H="$(q -c "select md5(pg_get_viewdef('v_pipeline_health_live'::regclass, true))")"
sed "s/f0f8380cb0a402e3a88fa478517dae42/$H/" "$D/migrations/20270124_health_check_plan.sql" > "$M"
q -c "create table old_all (seed numeric, like v_xero_bill_match)"
for s in 0.1 0.2 0.3; do q -v seed=$s -f "$D/tests/xero_bill_match_seed.sql" >/dev/null; q -c "insert into old_all select $s, * from v_xero_bill_match"; done
if q -f "$D/migrations/20270124_health_check_plan.sql" 2>/dev/null; then echo "FAIL: applied over an unknown view"; exit 1; else echo "pass: refuses a changed health view"; fi
q -f "$M"
q -c "create table new_all (like old_all)"
for s in 0.1 0.2 0.3; do q -v seed=$s -f "$D/tests/xero_bill_match_seed.sql" >/dev/null; q -c "insert into new_all select $s, * from v_xero_bill_match"; done
is "same bill matches, old and new" "$(q -c "select count(*) from ((table old_all except all table new_all) union all (table new_all except all table old_all)) z")" 0
is "every kind of match covered" "$(q -c "select min(c) > 20 and count(*) = 3 from (select count(*) c from new_all group by matched_on) z")" t
h() { q -c "select status || '|' || detail from v_pipeline_health_live"; }
case "$(h)" in "warn|"*"never built") echo "pass: no snapshot is a warning";; *) echo "FAIL: $(h)"; exit 1;; esac
q -c "insert into order_sheet_snapshot values ('negative stock'), ('no pack'), (null); insert into order_sheet_snapshot_meta values (now() - interval '2 days')"
case "$(h)" in "warn|2 lines held (1 need a count)"*"(old)") echo "pass: an old snapshot is a warning with its date";; *) echo "FAIL: $(h)"; exit 1;; esac
q -c "update order_sheet_snapshot_meta set built_at = now()"
is "a fresh snapshot is ok" "$(h)" "$(q -c "select 'ok|2 lines held (1 need a count) — order sheet as at ' || to_char(now() at time zone 'Australia/Melbourne', 'HH24:MI')")"
is "60 second cut-off" "$(q -c "select command like '%60s%' from cron.job")" t
is "public keys shut out" "$(q -c "select has_table_privilege('anon', 'v_xero_bill_match', 'select')")" f
# rollback: only its Xero half can run here (the full view needs the live schema)
sed -n '/^create or replace view public.v_xero_bill_match/,/VOIDED.*;$/p' "$D/rollback/20270124_health_check_plan_rollback.sql" | q -f -
is "rollback brings the old matching back" "$(q -c "select pg_get_viewdef('v_xero_bill_match'::regclass) like '%LATERAL%'")" t
rm -f "$M"; dropdb hcp_test
