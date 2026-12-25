#!/usr/bin/env bash
# 20270126_owner_home on a DISPOSABLE PostgreSQL 16+: applies, behaves, rolls back, applies again.
#   PGHOST=/tmp PGPORT=54329 PGUSER=postgres db/tests/run_owner_home_local.sh       (poppies-kitchen beside this repo, or KITCHEN_REPO=…)
set -euo pipefail
cd "$(dirname "$0")/.."
D=poppies_owner_home
tests/owner_home_db.sh $D
OWNER_DB=$D node --no-warnings --experimental-strip-types --test tests/owner_home_test.mjs
export PGOPTIONS="-c client_min_messages=warning"
q() { psql -X -q -At -v ON_ERROR_STOP=1 -d $D "$@"; }
q -f rollback/20270126_owner_home_rollback.sql
[ "$(q -c "select count(*) from pg_proc where proname like 'owner\_home\_%'")" = 0 ] && [ "$(q -c "select count(*) from pg_class where relname like 'owner_home_ops_archived_%' and relkind='r'")" = 1 ] && echo "pass: rolled back, log kept"
q -1 -f migrations/20270126_owner_home.sql && echo "pass: applies again"
export PGOPTIONS=; dropdb $D; tests/owner_home_db.sh $D; psql -X -q -v ON_ERROR_STOP=1 -d $D -f tests/local/owner_home_seed.sql >/dev/null
(cd .. && OWNER_DB=$D ONLY="real SQL" node --no-warnings --experimental-strip-types scripts/smoke-owner.mjs)
export PGOPTIONS="-c client_min_messages=warning"
dropdb $D; tests/owner_home_db.sh $D bare; psql -X -q -d $D -c 'drop table kitchen.passes'
! q -1 -f migrations/20270126_owner_home.sql 2>/dev/null && echo "pass: refused without the kitchen tables"
