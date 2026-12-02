-- Fixture prelude for ordering_multi_schedule_rollback_test.sql (runs BEFORE the migration in the same query).
create temp table oms_t (n serial, name text, ok boolean, detail text) on commit drop;
create function pg_temp.ck(p_name text, p_ok boolean, p_detail text default null) returns void language sql
  as $$ insert into oms_t (name, ok, detail) values (p_name, coalesce(p_ok, false), p_detail) $$;
create temp table oms_before on commit drop as
  select d::date as day, x.supplier from generate_series(date '2026-12-07', date '2026-12-13', interval '1 day') d,
    lateral order_due_today(d::date, d::date + time '06:00') x where x.supplier <> 'Biodynamic';
