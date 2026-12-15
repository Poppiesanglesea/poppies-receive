-- Restore the unfiltered report before removing the pilot table.
create or replace function public.help_report(p_days integer)
returns jsonb language sql stable security definer set search_path = pg_catalog, pg_temp as $$
  with w as (
    select * from public.help_chats
     where (created_at at time zone 'Australia/Melbourne')::date
           > (now() at time zone 'Australia/Melbourne')::date - least(greatest(coalesce(p_days, 14), 1), 14)
  ), c as (
    select chat_id, bool_or(offered_josh or outcome in ('refusal', 'model_error', 'no_answer')) as needs_josh,
           bool_or(escalated_at is not null) as escalated
      from w group by chat_id
  )
  select jsonb_build_object(
    'questions', (select count(*) from w),
    'chats', (select count(*) from c),
    'cost_usd', (select coalesce(sum(cost_usd), 0) from w),
    'offered_josh', (select count(*) from c where needs_josh),
    'escalated', (select count(*) from c where escalated),
    'unresolved', (select count(*) from c where needs_josh and not escalated),
    'outcomes', coalesce((select jsonb_agg(jsonb_build_object('outcome', outcome, 'n', n) order by n desc)
                            from (select outcome, count(*) n from w group by outcome) o), '[]'::jsonb),
    'topics', coalesce((select jsonb_agg(jsonb_build_object('topic', topic, 'questions', q, 'offered_josh', o, 'escalated', e) order by q desc)
                          from (select topic, count(*) q, count(*) filter (where offered_josh) o,
                                       count(distinct chat_id) filter (where escalated_at is not null) e
                                  from w group by topic) t), '[]'::jsonb),
    'by_day', coalesce((select jsonb_agg(jsonb_build_object('day', d, 'questions', n) order by d)
                          from (select (created_at at time zone 'Australia/Melbourne')::date d, count(*) n from w group by 1) x), '[]'::jsonb));
$$;
