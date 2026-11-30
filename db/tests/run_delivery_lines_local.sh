#!/usr/bin/env bash
# Local validation of delivery_invoice_lines (30 Nov 2026). DISPOSABLE PostgreSQL 16+ only.
#   PGHOST=/tmp PGPORT=54329 PGUSER=postgres db/tests/run_delivery_lines_local.sh
set -uo pipefail
cd "$(dirname "$0")/.."
D=poppies_delivery_lines
dropdb --if-exists $D >/dev/null 2>&1; createdb $D
psql -X -q -v ON_ERROR_STOP=1 -d $D -f tests/local/ordering_base.sql >/dev/null
out=$(psql -X -q -v ON_ERROR_STOP=1 -1 -d $D -f tests/delivery_invoice_lines_test.sql 2>&1)
res=$(grep -o 'DL-RESULTS .*' <<<"$out" | head -1)
[ -n "$res" ] || { echo "test did not reach DL-RESULTS"; echo "$out" | tail -15; exit 1; }
echo "$res"
[ "$(psql -X -At -d $D -c "select to_regprocedure('delivery_invoice_lines(text,boolean)') is null")" = t ] && echo "pass: nothing left behind" || { echo "FAIL: residue"; exit 1; }
grep -q '"failed": 0' <<<"$res"
