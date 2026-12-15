-- Run against an isolated database with the pilot migration applied.
begin;
do $$
declare
  a uuid:=gen_random_uuid(); b uuid:=gen_random_uuid(); t jsonb;
begin
  assert public.help_access(a,'use')->>'ok'='false';
  assert public.help_access(a,'ipad')->>'ok'='false';
  assert public.help_access(a,'check')->>'ok'='true';
  assert public.help_access(b,'check')->>'ok'='false';
  update public.help_pilot set phase='ipad',installation=null,started_at=null,ends_at=null;
  assert public.help_access(a,'check')->>'ok'='false';
  assert public.help_access(a,'use')->>'ok'='false';
  t:=public.help_access(b,'ipad');
  assert t->>'ok'='true';
  assert (select ends_at-started_at=interval '336 hours' from public.help_pilot);
  assert public.help_access(a,'ipad')->>'ok'='false';
  assert public.help_access(b,'use')=t;
  assert public.help_access(b,'ipad')=t;
  update public.help_pilot set started_at=now()-interval '15 days',ends_at=now()-interval '1 day';
  assert public.help_access(b,'use')->>'ok'='false';
  assert public.help_access(b,'ipad')->>'ok'='false';
  assert public.help_access(a,'ipad')->>'ok'='false';
end $$;
rollback;
