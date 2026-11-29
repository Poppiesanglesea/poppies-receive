-- Applied live 29 Nov 2026 as migration supplier_aliases_lowercase.
-- canonical_supplier() compares lower(name) with the stored aliases, so a mixed-case alias never matched.
-- Before (for rollback): 67 Unique Products {"Unique Health Products",UHP,Unique}; 72 Aunty Em's Pawtisserie
-- {"Aunty Ems Pawtisserie","AUNTY EMS PAWTISSERIE","Aunty Em's","Aunty Ems"}.
create or replace function suppliers_aliases_normalise()
returns trigger language plpgsql set search_path to 'public' as $$
begin
  if new.aliases is not null then
    new.aliases := coalesce((select array_agg(distinct lower(btrim(a)) order by lower(btrim(a)))
                               from unnest(new.aliases) a where btrim(coalesce(a, '')) <> ''), '{}');
  end if;
  return new;
end $$;
revoke all on function suppliers_aliases_normalise() from public, anon, authenticated;

create trigger suppliers_aliases_normalise_trg before insert or update of aliases on suppliers
  for each row execute function suppliers_aliases_normalise();

update suppliers set aliases = aliases
 where exists (select 1 from unnest(aliases) a where a <> lower(btrim(a)));
