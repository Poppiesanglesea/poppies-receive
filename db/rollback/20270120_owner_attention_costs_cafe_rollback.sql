-- Rollback of 20270120_owner_attention_costs_cafe: puts back the 20270108 owner_attention (five sections) from its backup.
-- Run after rolling back delivery-app to v52.1 (v53 would show the two new sections as "Couldn't check").
do $do$
declare d text;
begin
  if (select md5(prosrc) from pg_proc where oid = 'public.owner_attention(timestamptz)'::regprocedure) = 'e538f891397729327c17359b33e6a34f' then
    raise notice 'already the 20270108 version; nothing to do'; return;
  end if;
  select definition into d from function_backup where label = 'pre-owner-attention-v2-2026-12-21';
  if d is null then raise exception 'backup pre-owner-attention-v2-2026-12-21 missing; not rolled back'; end if;
  execute d;
end $do$;
