-- Live v_pipeline_health_trend, read 22 Dec 2026. Used by health_check_load_local.sql only.
create view v_pipeline_health_trend with (security_invoker = true) as
with cur as (select check_name, status, metric, detail from v_pipeline_health),
prev as (
  select distinct on (check_name) check_name, metric, captured_at from pipeline_health_log
   where (check_name <> 'Retail items with no par and no signal' or detail like 'Auto-reorder scope v2:%')
     and (check_name <> 'Pricing engine' or detail like '%[latest-active-labels-v2]%')
     and (check_name <> 'Invoice lines never booked' or detail like 'Known-quantity subtotal %')
     and captured_at < now() - interval '5 days'
   order by check_name, captured_at desc)
select c.check_name, c.status, c.metric as metric_now, p.metric as metric_prev, c.metric - p.metric as delta,
       case when p.metric is null or p.metric = 0 then null else round((c.metric - p.metric) / p.metric * 100, 1) end as pct_change,
       p.captured_at as compared_to,
       case when p.metric is null then 'no baseline' when c.metric > p.metric and c.status <> 'ok' then 'WORSE'
            when c.metric > p.metric then 'up' when c.metric < p.metric then 'better' else 'flat' end as direction, c.detail
  from cur c left join prev p on p.check_name = c.check_name
 order by (c.metric - p.metric) desc nulls last, c.check_name;
