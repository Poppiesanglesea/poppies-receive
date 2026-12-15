-- One installation. Verification and staff phases cannot overlap. Only a privileged release
-- operation may advance the phase. An expired lease never automatically reopens.
create table public.help_pilot (
  singleton boolean primary key default true check(singleton),
  phase text not null check(phase in ('check','ipad','off')),
  installation uuid, started_at timestamptz, ends_at timestamptz,
  check ((installation is null and started_at is null and ends_at is null) or
         (installation is not null and started_at is not null and ends_at is not null and ends_at > started_at))
);
alter table public.help_pilot enable row level security;
revoke all on public.help_pilot from public, anon, authenticated;
insert into public.help_pilot(phase) values ('check');

create function public.help_access(p_install uuid, p_mode text)
returns jsonb language plpgsql security definer set search_path=pg_catalog,pg_temp as $$
declare r public.help_pilot%rowtype;
begin
  if p_install is null or p_mode is null or p_mode not in ('check','ipad','use') then
    return jsonb_build_object('ok',false);
  end if;
  select * into r from public.help_pilot where singleton for update;
  if not found or r.phase='off' or (p_mode<>'use' and p_mode<>r.phase) then
    return jsonb_build_object('ok',false);
  end if;
  if r.installation is null and p_mode=r.phase then
    update public.help_pilot set installation=p_install, started_at=now(),
      ends_at=now()+case when r.phase='check' then interval '1 hour' else interval '336 hours' end
      where singleton returning * into r;
  end if;
  if r.installation is distinct from p_install or r.ends_at<=now() then
    return jsonb_build_object('ok',false);
  end if;
  return jsonb_build_object('ok',true,'until_ms',floor(extract(epoch from r.ends_at)*1000)::bigint);
end $$;
revoke all on function public.help_access(uuid,text) from public,anon,authenticated;
grant execute on function public.help_access(uuid,text) to service_role;
