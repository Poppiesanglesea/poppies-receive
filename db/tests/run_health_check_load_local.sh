#!/usr/bin/env bash
# Local check of 20270122_health_check_load and 20270123_leftover_grants. DISPOSABLE PostgreSQL 16+ only.
#   PGHOST=/tmp PGPORT=54329 PGUSER=postgres db/tests/run_health_check_load_local.sh
set -euo pipefail
: "${PGHOST:=/tmp}" "${PGPORT:=54329}" "${PGUSER:=postgres}"; export PGHOST PGPORT PGUSER
D="$(cd "$(dirname "$0")/.." && pwd)"
dropdb --if-exists hcl_test; createdb hcl_test
q() { psql -X -q -At -v ON_ERROR_STOP=1 -d hcl_test "$@"; }
q -f "$D/tests/health_check_load_local.sql" >/dev/null
# MAINTAIN only exists from PostgreSQL 17 (live is 17); drop the word on 16
g() { if [ "$(q -c "select current_setting('server_version_num')::int >= 170000")" = t ]; then cat "$1"; else sed 's/, maintain//' "$1"; fi | q -f - ; }
held() { q -c "select count(*) from pg_class c where relnamespace='public'::regnamespace and relkind in ('r','v') and (has_table_privilege('anon',oid,'truncate') or has_table_privilege('authenticated',oid,'trigger'))"; }
q -c "alter default privileges for role postgres in schema public grant truncate, trigger, references on tables to anon, authenticated"
[ "$(held)" -gt 5 ] || { echo "FAIL: set-up has no leftover grants"; exit 1; }
g "$D/migrations/20270123_leftover_grants.sql"; q -c "create table brand_new (a int)"
[ "$(held)" = 0 ] && echo "pass: leftover grants gone, new tables clean" || { echo "FAIL: grants left"; exit 1; }
[ "$(q -c "select has_function_privilege('anon','owner_push_ask_josh()','execute')")" = f ] && echo "pass: trigger functions shut" || { echo FAIL; exit 1; }
g "$D/rollback/20270123_leftover_grants_rollback.sql"; [ "$(held)" -gt 5 ] && echo "pass: grants rollback"
dropdb hcl_test
