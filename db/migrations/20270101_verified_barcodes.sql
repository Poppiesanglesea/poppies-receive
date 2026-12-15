-- Read-only, service-role lookup. Deliberately separate from the legacy RPC.
-- Keep the original array position even for a missing or ambiguous mapping.
create function public.delivery_line_verified(p_supplier text,p_department text,p_lines jsonb)
returns jsonb language sql stable security definer set search_path=pg_catalog,public as $fn$
with lines as (
  select line,ord from jsonb_array_elements(case when jsonb_typeof(p_lines)='array' then p_lines else '[]'::jsonb end)
  with ordinality as l(line,ord)
), matches as materialized (
  select l.ord, m.stock_item_id, m.rank, m.stage, m.match_text, l.line
  from lines l
  cross join lateral match_product_map(canonical_supplier(p_supplier),l.line->>'description',
      nullif(l.line->>'sku',''),canonical_department(p_department)) m
  where nullif(btrim(l.line->>'description'),'') is not null
), chosen as (
  select a.ord,a.stock_item_id
  from matches a join stock_items s on s.id=a.stock_item_id
  where a.rank=1 and s.is_active and not s.archived and not coalesce(s.is_prep,false)
    and s.department=canonical_department(p_department)
    and (a.stage='sku' or (a.stage='text' and lower(btrim(a.match_text))=lower(btrim(a.line->>'description'))))
    and not exists(select 1 from matches b where b.ord=a.ord and b.stage=a.stage and b.stock_item_id is distinct from a.stock_item_id)
), links as (
  select c.ord,sm.square_variation_id vid from chosen c join square_sync_map sm on sm.stock_item_id=c.stock_item_id
  union
  select c.ord,m.square_variation_id from chosen c join square_sales_map m on m.retail_stock_item_id=c.stock_item_id and m.active
), unique_link as (
  select ord,min(vid) vid from links where vid is not null group by ord having count(*)=1
), verified as (
  select u.ord,jsonb_build_object('name',v.item_name || case when coalesce(v.variation_name,'') in ('','Regular') then '' else ' – '||v.variation_name end,
    'upc',nullif(btrim(v.upc),'')) info
  from unique_link u join square_variation_identity v on v.variation_id=u.vid
  where v.live and not v.is_archived and v.synced_at>=now()-interval '48 hours'
    and nullif(btrim(v.item_name),'') is not null
)
select coalesce(jsonb_agg(v.info order by l.ord),'[]'::jsonb) from lines l left join verified v using(ord)
$fn$;
revoke all on function public.delivery_line_verified(text,text,jsonb) from public,anon,authenticated;
grant execute on function public.delivery_line_verified(text,text,jsonb) to service_role;
