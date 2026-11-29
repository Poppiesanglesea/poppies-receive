#!/usr/bin/env bash
# Builds the isolated base database for db/tests/run_retail_lines_local.sh:
#   1. READ-ONLY on production: schema DDL (retail_schema_extract.sql) and the retail function_backup rows, via the
#      Supabase CLI (`supabase login` first). Nothing is written to production.
#   2. Loads them into a fresh LOCAL database (PostgreSQL 16+, contrib), with stub auth/net/vault schemas, function
#      bodies unchecked and views retried until their dependencies exist.
#   3. Seeds synthetic reference data only (departments, Square categories, staff names, dry_run set-up mode) and the
#      production rule "app functions: service_role only".
# The snapshot stays in $WORK (default: a temp dir). Do not commit it: this repository is public.
#   4. Marks it with public._rl_isolated_base; db/tests/run_retail_lines_local.sh refuses any template without it.
# Refuses unless PGHOST is local; replaces BASE only if it already carries that marker.
# Usage: PGHOST=localhost PGPORT=54330 PGUSER=postgres db/tests/local/retail_schema_build.sh <base_db> [project_ref]
set -eu
BASE=${1:?usage: retail_schema_build.sh <base_db> [project_ref]}; REF=${2:-xcolpextsojdtbfscvse}
case "${PGHOST:-}" in localhost|127.0.0.1|::1|/*) ;; *) echo "refused: set PGHOST to a local host or socket directory"; exit 2;; esac
addr=$(psql -X -At -q -d postgres -c "select coalesce(host(inet_server_addr()), 'socket')")
case "$addr" in socket|127.0.0.1|::1) ;; *) echo "refused: server address $addr is not local"; exit 2;; esac
if [ "$(psql -X -At -q -d postgres -c "select count(*) from pg_database where datname = '$BASE'")" = 1 ]; then
  [ "$(psql -X -At -q -d "$BASE" -c "select to_regclass('public._rl_isolated_base') is not null")" = t ] \
    || { echo "refused: database $BASE exists and is not an isolated test base made by this script"; exit 2; }
fi
HERE=$(cd "$(dirname "$0")" && pwd); WORK=${WORK:-$(mktemp -d)}
supabase db query --linked --project-ref "$REF" -f "$HERE/retail_schema_extract.sql" > "$WORK/schema.json"
echo "select jsonb_agg(jsonb_build_object('label', label, 'fn_name', fn_name, 'signature', signature, 'definition', definition) order by id) b
        from function_backup where label like 'pre-retail-lines%';" > "$WORK/bk.sql"
supabase db query --linked --project-ref "$REF" -f "$WORK/bk.sql" > "$WORK/bk.json"
python3 - "$WORK" <<'PY'
import json, sys
w = sys.argv[1]
def rows(f, k):
    v = json.load(open(f))['rows'][0][k]
    return json.loads(v) if isinstance(v, str) else v
r = rows(w + '/schema.json', 'ddl')
out = ["create table _ddl (phase int, n int, kind text, sql text, done boolean default false, err text);"]
i = 0
for p, k in enumerate(['types', 'seqs', 'tabs', 'cons_pkuc', 'fns', 'vws', 'cons_fk', 'idx', 'trg']):
    for s in (r.get(k) or []):
        i += 1; t = '$DDL%d$' % i
        out.append("insert into _ddl values (%d, %d, '%s', %s%s%s);" % (p, i, k, t, s, t))
open(w + '/load_ddl.sql', 'w').write('\n'.join(out) + '\n')
b = rows(w + '/bk.json', 'b') or []
out = []
for i, x in enumerate(b):
    t = '$BK%d$' % i
    out.append("insert into public.function_backup (label, fn_name, signature, definition) values (%s);"
               % ', '.join(t + x[c] + t for c in ('label', 'fn_name', 'signature', 'definition')))
open(w + '/seed_backups.sql', 'w').write('\n'.join(out) + '\n')
PY
dropdb --if-exists "$BASE"; createdb "$BASE"
psql -X -q -v ON_ERROR_STOP=1 -d "$BASE" <<SQL
do \$\$ begin
  if not exists (select 1 from pg_roles where rolname = 'anon') then create role anon nologin; end if;
  if not exists (select 1 from pg_roles where rolname = 'authenticated') then create role authenticated nologin; end if;
  if not exists (select 1 from pg_roles where rolname = 'service_role') then create role service_role nologin; end if;
end \$\$;
create schema extensions; create schema auth; create schema vault; create schema net; create schema cron;
create extension pgcrypto schema extensions; create extension "uuid-ossp" schema extensions; create extension pg_trgm schema extensions;
create function auth.uid() returns uuid language sql as 'select null::uuid';
create function auth.role() returns text language sql as 'select null::text';
create function auth.jwt() returns jsonb language sql as 'select null::jsonb';
alter database $BASE set search_path = public, extensions;
SQL
psql -X -q -v ON_ERROR_STOP=1 -d "$BASE" -f "$WORK/load_ddl.sql"
psql -X -q -v ON_ERROR_STOP=1 -d "$BASE" <<'SQL'
set check_function_bodies = off; set search_path = public, extensions;
do $$
declare r record; pass int; progress boolean;
begin
  for pass in 1..8 loop
    progress := false;
    for r in select * from _ddl where not done order by phase, n loop
      begin execute r.sql; update _ddl set done = true, err = null where n = r.n; progress := true;
      exception when others then update _ddl set err = sqlerrm where n = r.n; end;
    end loop;
    exit when not progress;
  end loop;
end $$;
SQL
psql -X -d "$BASE" -c "select kind, count(*) filter (where done) loaded, count(*) filter (where not done) skipped, string_agg(distinct left(err, 80), '; ') from _ddl group by kind order by min(phase)"
psql -X -q -v ON_ERROR_STOP=1 -d "$BASE" -f "$WORK/seed_backups.sql"
psql -X -q -v ON_ERROR_STOP=1 -d "$BASE" <<'SQL'
drop table _ddl;
insert into departments (id, name, sort) values (1, 'Cafe', 1), (2, 'Grocer', 2), (3, 'Gift Store', 3), (4, 'Garden', 4) on conflict do nothing;
insert into square_categories (square_category_id, name, parent_id, root_id, department_id, category_type, is_top_level, level)
select 'RLROOT' || d.id, d.name, null, 'RLROOT' || d.id, d.id, 'REGULAR_CATEGORY', true, 0 from departments d
union all select 'RLCAT' || d.id, d.name || ' general', 'RLROOT' || d.id, 'RLROOT' || d.id, d.id, 'REGULAR_CATEGORY', false, 1 from departments d
on conflict do nothing;
insert into app_config (key, value) values ('delivery_staff_names', 'Tess Tester,Sam Sample'), ('new_stock_mode', 'dry_run'),
  ('produce_autoprice_suppliers', 'RL Produce Co'), ('invoice_fn_mode', 'off') on conflict (key) do update set value = excluded.value;
do $$ declare f text; begin
  for f in select oid::regprocedure::text from pg_proc where pronamespace = 'public'::regnamespace and prokind = 'f' loop
    execute format('revoke all on function %s from public, anon, authenticated', f);
    execute format('grant execute on function %s to service_role', f);
  end loop;
end $$;
revoke all on all tables in schema public from anon, authenticated;
create table public._rl_isolated_base (purpose text not null, built_at timestamptz not null default now());
insert into public._rl_isolated_base (purpose) values ('retail-lines isolated test base');
SQL
echo "built $BASE (snapshot files in $WORK; do not commit them)"
