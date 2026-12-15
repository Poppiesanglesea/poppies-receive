-- Staging only, immediately after installing grocer_shadow_v1. Execute as postgres.
-- Exercises the role used by the Edge function. No stock, cost, or supplier data printed.
begin read only;
do $test$
declare fn regprocedure := 'public.grocer_shadow_v1()'::regprocedure;
begin
  if has_function_privilege('anon',fn,'execute')
     or has_function_privilege('authenticated',fn,'execute')
     or not has_function_privilege('service_role',fn,'execute') then
    raise exception 'Incorrect owner preview permissions';
  end if;
  if not exists (select from pg_proc where oid=fn and prosecdef and provolatile='s'
    and exists(select from unnest(proconfig) c where replace(c,' ','')='search_path=pg_catalog,pg_temp')) then
    raise exception 'Check preview stability and fixed search path';
  end if;
end $test$;
set local role service_role;
do $test$
declare
  snapshot jsonb := public.grocer_shadow_v1();
  rows_seen integer;
  unique_ids integer;
begin
  if jsonb_typeof(snapshot->'items') is distinct from 'array' or snapshot->>'day' is null
    or snapshot->>'asof' is null then raise exception 'Malformed snapshot'; end if;
  select count(*),count(distinct x->>'id') into rows_seen,unique_ids
    from jsonb_array_elements(snapshot->'items') x;
  if rows_seen=0 or rows_seen>78 or rows_seen<>unique_ids then
    raise exception 'Unexpected row count, empty fixture, or duplicate item';
  end if;
  if exists(select from jsonb_array_elements(snapshot->'items') x
    where (x->>'square_ready')::boolean and
      ((snapshot->>'sync_ok')::boolean is not true or x->>'counted' is null
       or x->>'balance' is null or (x->>'balance')::numeric<0)) then
    raise exception 'Unverified balance marked ready';
  end if;
end $test$;
rollback;
