-- Read one mapped Grocer variation only when the Running low form is opened.
-- No background scan, prices, stock corrections or supplier actions.
begin;
create function public.grocer_storeroom_hint(p_stock_item_id bigint) returns integer
language plpgsql security definer set search_path=pg_catalog,pg_temp as $hint$
declare
  loc text;
  variation text;
  threshold numeric;
  reply jsonb;
  entry jsonb;
  units numeric;
begin
  if p_stock_item_id is null or p_stock_item_id<=0 then return null; end if;
  select st.location_id into loc from square_count_guard.state st
    where st.singleton and st.last_error is null and st.checked_at between now()-interval '45 minutes' and now();
  if loc is null or not coalesce((select not partial and status='ok' and ran_at between now()-interval '45 minutes' and now()
    from public.square_poll_log where not dry_run order by ran_at desc limit 1),false) then return null; end if;

  select m.square_variation_id into variation
  from public.stock_items i join public.square_sync_map m on m.stock_item_id=i.id
  join public.square_variation_identity v on v.variation_id=m.square_variation_id and v.live and not v.is_archived
  where i.id=p_stock_item_id and i.department='Grocer' and i.inventory_mode='scan'
    and i.grams_per_count_unit=1 and i.is_active and not i.archived and m.sync_inventory
    and not coalesce(i.perishable_no_stock,false) and i.category in ('Pantry','Dry Goods','Confectionery','Pantry & Grocery','Personal Care','Health & Beauty','Household','Pet')
    and (i.shelf_life_days is null or i.shelf_life_days>=30)
    and (select count(*) from public.square_sync_map b where b.sync_inventory
      and (b.stock_item_id=i.id or b.square_variation_id=m.square_variation_id))=1
    and not exists(select from square_count_guard.events e where e.variation=m.square_variation_id and e.outcome like 'review%')
    and not exists(select from public.delivery_tasks t where t.stock_item_id=i.id and t.status='open' and t.kind in ('count','boxsize'))
    and not exists(select from public.stock_ledger l where l.stock_item_id=i.id and l.movement_type='delivery'
      and l.source like 'invoice:%' and greatest(l.occurred_at,l.created_at)>now()-interval '7 days');
  if variation is null then return null; end if;

  select greatest(3,ceil(coalesce(-sum(qty_base),0)/4),
    ceil(coalesce(-sum(qty_base) filter(where occurred_at>=now()-interval '7 days'),0)))
  into threshold from public.stock_ledger
  where stock_item_id=p_stock_item_id and movement_type='sale' and occurred_at>=now()-interval '28 days' and occurred_at<=now();

  reply:=public.square_api('POST','/v2/inventory/counts/batch-retrieve',
    jsonb_build_object('location_ids',jsonb_build_array(loc),'catalog_object_ids',jsonb_build_array(variation),
      'states',jsonb_build_array('IN_STOCK')));
  if reply->>'status' is distinct from '200' or reply#>>'{body,cursor}' is not null
    or coalesce(jsonb_array_length(reply#>'{body,errors}'),0)<>0
    or jsonb_array_length(reply#>'{body,counts}') is distinct from 1 then return null; end if;
  entry:=reply#>'{body,counts,0}';
  if entry->>'location_id' is distinct from loc or entry->>'catalog_object_id' is distinct from variation
    or entry->>'state' is distinct from 'IN_STOCK' or coalesce(entry->>'quantity','') !~ '^[0-9]{1,4}([.]0+)?$' then return null; end if;
  units:=(entry->>'quantity')::numeric;
  if units>=threshold then return units::integer; end if;
  return null;
end $hint$;
revoke all on function public.grocer_storeroom_hint(bigint) from public,anon,authenticated;
grant execute on function public.grocer_storeroom_hint(bigint) to service_role;
commit;
