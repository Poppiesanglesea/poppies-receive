#!/usr/bin/env bash
# Local test for 20270118 (labour), 20270119 (forecast trim), 20270120 (owner attention v2) + rollbacks.
# Needs a running PostgreSQL 16+ (PGHOST/PGPORT/PGUSER); makes and drops database data_review_test.
set -euo pipefail
cd "$(dirname "$0")/../.."
dropdb --if-exists data_review_test; createdb data_review_test
psql -q -v ON_ERROR_STOP=1 -d data_review_test -f db/tests/data_review_local.sql
# 20270120 must refuse a second run (owner_attention is no longer the 20270108 body)
if psql -q -v ON_ERROR_STOP=1 -d data_review_test -f db/migrations/20270120_owner_attention_costs_cafe.sql >/dev/null 2>&1 \
   && psql -q -v ON_ERROR_STOP=1 -d data_review_test -f db/migrations/20270120_owner_attention_costs_cafe.sql >/dev/null 2>&1; then
  echo "FAIL: 20270120 ran twice"; exit 1; fi
echo "re-run guard: ok"
dropdb data_review_test
