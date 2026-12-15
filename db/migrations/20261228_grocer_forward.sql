-- Six consecutive weeks, fixed before trading. No order or inventory writes.
begin;
create table if not exists grocer_trial.forecasts(
  starts date not null, item_id bigint not null, vendor bigint not null,
  captured timestamptz not null, predicted numeric, baseline numeric,
  counted boolean not null, primary key(starts,item_id),
  check ((captured at time zone 'Australia/Melbourne')::date=starts-1),
  check ((predicted is null)=(baseline is null))
);
alter table grocer_trial.forecasts enable row level security;
revoke all on grocer_trial.forecasts from public,anon,authenticated,service_role;

create function grocer_trial.results() returns jsonb language sql stable
set search_path=pg_catalog,pg_temp as $results$
with pairs as (
  select f.*, (now() at time zone 'Australia/Melbourne') >= f.starts+7+time '06:00' as finished,
    coalesce(-sum(l.qty_base),0) as sold
  from grocer_trial.forecasts f left join public.stock_ledger l on l.stock_item_id=f.item_id
    and l.movement_type='sale'
    and l.occurred_at >= (f.starts::timestamp at time zone 'Australia/Melbourne')
    and l.occurred_at < ((f.starts+7)::timestamp at time zone 'Australia/Melbourne')
    and l.created_at<=now() and l.occurred_at<=now()
  group by f.starts,f.item_id
), scores as (
  select starts, vendor, finished, count(*) as lines, count(predicted) as eligible,
    count(*) filter(where counted) as verified, sum(predicted) as predicted,
    case when finished then sum(sold) filter(where predicted is not null) end as sold,
    case when finished then sum(abs(predicted-sold)) end as error,
    case when finished then sum(abs(baseline-sold)) end as simple_error,
    case when finished then sum(sold) filter(where predicted is null) end as excluded_sales
  from pairs group by starts,vendor,finished
)
select coalesce(jsonb_agg(to_jsonb(scores)||jsonb_build_object('complete',coverage.ok)
  order by starts desc,vendor),'[]'::jsonb)
from scores cross join lateral (
  select count(distinct floor(extract(epoch from (p.ran_at-(scores.starts::timestamp at time zone 'Australia/Melbourne')))/7200))=84 ok
  from public.square_poll_log p
  where scores.finished and not p.dry_run and p.status='ok' and not p.partial
    and p.ran_at>=(scores.starts::timestamp at time zone 'Australia/Melbourne')
    and p.ran_at<((scores.starts+7)::timestamp at time zone 'Australia/Melbourne')
) coverage
$results$;
revoke all on function grocer_trial.results() from public,anon,authenticated,service_role;

-- Keep the existing RPC identity, role grants and all its current stock checks.
do $patch$
declare original text:=pg_get_functiondef('public.grocer_shadow_v1()'::regprocedure);
  marker text:=$m$jsonb_build_object('asof',now(),$m$;
begin
  if array_length(string_to_array(original,marker),1)<>2 or position('grocer_trial.results()' in original)>0
    then raise exception 'Unexpected owner preview definition'; end if;
  execute replace(original,marker,marker||$m$'forward',grocer_trial.results(),$m$);
end $patch$;

create function grocer_trial.capture_week() returns integer language plpgsql
set search_path=pg_catalog,pg_temp as $capture$
declare
  d date:=(now() at time zone 'Australia/Melbourne')::date;
  payload jsonb;
  n integer;
begin
  if d>date '2027-01-19' then
    perform cron.unschedule('grocer-forward-six-weeks');
    return 0;
  end if;
  if d<date '2026-12-15' or extract(isodow from d)<>2 or
    exists(select from grocer_trial.forecasts where starts=d+1) then return 0; end if;
  payload:=public.grocer_shadow_v1();
  if (payload->>'sync_ok')::boolean is not true or (payload->>'day')::date is distinct from d then
    raise exception 'Cannot capture with stale Square data';
  end if;
  insert into grocer_trial.forecasts(starts,item_id,vendor,captured,predicted,baseline,counted)
  select d+1,id,vendor,now(),
    case when ok then case when d-first_seen>=56 then sold7/4+sold28/8+sold56/32
      else (sold7+sold28/2)/3 end end,
    case when ok then sold28/4 end, coalesce(square_ready,false)
  from jsonb_to_recordset(payload->'items') as x(id bigint,vendor bigint,first_seen date,
    sold7 numeric,sold28 numeric,sold56 numeric,square_ready boolean)
  cross join lateral (select d-first_seen>=28 and sold28>0 and sold7>=0 and sold7<=sold28 and sold28<=sold56
    and trunc(sold7)=sold7 and trunc(sold28)=sold28 and trunc(sold56)=sold56 as ok) k;
  get diagnostics n=row_count;
  if n<1 or n>78 then raise exception 'Unexpected pilot size %',n; end if;
  return n;
end $capture$;
revoke all on function grocer_trial.capture_week() from public,anon,authenticated,service_role;
-- Tue 20:15 and 21:15 Melbourne during this summer. Second attempt is a no-op on success.
select cron.schedule('grocer-forward-six-weeks','15 9,10 * * 2','select grocer_trial.capture_week()');
commit;
