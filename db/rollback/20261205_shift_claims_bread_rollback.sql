-- Rollback of 20261205_shift_claims_bread.sql. Drops the eight functions. Empty claim tables are dropped; claim tables
-- holding rows are kept as *_archived (renamed, still service_role only), so no reported claim or evidence is lost.
do $rb$
begin
  if to_regclass('public.supplier_claims') is null then raise exception 'shift_claims_bread rollback: not applied'; end if;
end $rb$;

drop function if exists public.shift_handover(timestamptz);
drop function if exists public.bread_order_helper(text, integer, date, integer);
drop function if exists public.claim_list(boolean, timestamptz);
drop function if exists public.claim_update(uuid, bigint, text, text, text, boolean, timestamptz);
drop function if exists public.claim_report(uuid, text, integer, text, numeric, numeric, text, text, boolean, timestamptz);
drop function if exists public.claim_json(bigint, boolean);
drop function if exists public.claim_reply(integer, jsonb);
drop function if exists public.claim_pilot(timestamptz);

do $rb$
begin
  if exists (select 1 from public.supplier_claims) then
    alter table public.supplier_claim_ops rename to supplier_claim_ops_archived;
    alter table public.supplier_claim_events rename to supplier_claim_events_archived;
    alter table public.supplier_claims rename to supplier_claims_archived;
    alter index public.supplier_claims_one_open rename to supplier_claims_archived_one_open;
  else
    drop table public.supplier_claim_ops;
    drop table public.supplier_claim_events;
    drop table public.supplier_claims;
  end if;
end $rb$;
