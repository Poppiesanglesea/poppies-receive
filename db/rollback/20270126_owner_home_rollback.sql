-- Undo 20270126_owner_home. Remove the owner-home Edge function first, or the owner page only says "couldn't load".
-- Changes already made through it (a request marked received, a renamed iPad) stay as they are. The log of them is kept, renamed.
begin;
drop function public.owner_home_act(uuid, text, jsonb, timestamptz), public.owner_home_fail(int, text, text), public.owner_home_settings(timestamptz),
  public.owner_home_performance(timestamptz), public.owner_home_team(timestamptz), public.owner_home_today(timestamptz), public.owner_home_email(timestamptz),
  public.owner_home_deliveries(timestamptz), public.owner_home_requests(timestamptz), public.owner_home_decisions(timestamptz),
  public.owner_home_device_tag(kitchen.devices), public.owner_home_dept(text), public.owner_home_day(timestamptz);
do $$ begin execute format('alter table public.owner_home_ops rename to owner_home_ops_archived_%s', to_char(now(), 'YYYYMMDDHH24MISS')); end $$;
drop table public.owner_home_prefs;
commit;
