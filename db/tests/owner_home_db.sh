#!/usr/bin/env bash
# Builds a database called $1 with everything 20270126_owner_home needs, then applies it. DISPOSABLE PostgreSQL 16+ only.
# The kitchen tables come from the private poppies-kitchen repo, so it has to be beside this one (or set KITCHEN_REPO).
set -euo pipefail
cd "$(dirname "$0")/.."
D=$1; K=${KITCHEN_REPO:-../../poppies-kitchen}; export PGOPTIONS="-c check_function_bodies=off -c client_min_messages=warning"
dropdb --if-exists "$D"; createdb "$D"
run() { for f in "$@"; do psql -X -q -1 -v ON_ERROR_STOP=1 -d "$D" -f "$f" >/dev/null || { echo "stopped at $f" >&2; exit 1; }; done; }
psql -X -q -v ON_ERROR_STOP=1 -d "$D" -f tests/local/ordering_base.sql >/dev/null
M=migrations
run $M/20261130_ordering_v1_01.sql $M/20261202_ordering_multi_schedule.sql $M/20261207_shift_notes.sql $M/20261208_shift_notes_use_soon_item.sql $M/20261209_shift_notes_use_soon_optional_text.sql \
  $M/20261213_calendar_notes.sql $M/20261215_calendar_shift_notes.sql $M/20261216_remove_notes.sql $M/20261217_customer_enquiries.sql $M/20261229_staff_wastage.sql tests/local/owner_home_base.sql
psql -X -q -d "$D" -c "create or replace function shift_note_is_question(n shift_notes) returns boolean language sql immutable as \$\$ select n.kind = 'unfinished' and coalesce(n.body, '') like 'Ask Josh: %' \$\$;
  alter table staff_waste.entries add column if not exists variation text, add column if not exists movement bigint;"
psql -X -q -d "$D" -c "drop role if exists kitchen_app" >/dev/null 2>&1 || { psql -X -q -d "$D" -c "drop owned by kitchen_app" >/dev/null 2>&1 || true; }
for f in "$K"/db/00[1-4]*.sql; do
  # the role is shared by every database on the server, so it can already be there
  if psql -X -At -d "$D" -c "select 1 from pg_roles where rolname='kitchen_app'" | grep -q 1; then sed '/^create role kitchen_app/d' "$f"; else cat "$f"; fi | psql -X -q -1 -v ON_ERROR_STOP=1 -d "$D" -f - >/dev/null || { echo "stopped at $f" >&2; exit 1; }
done
[ "${2:-}" = bare ] || run $M/20270126_owner_home.sql
