-- Synthetic join check. Expect passed=true. No writes.
with lines(ord,line) as (select i,jsonb_build_object('description','Test '||i) from generate_series(1,9) i),
matches(ord,stock_item_id,rank,stage,match_text,line) as (select ord,ord,1,'sku','',line from lines where ord<>3 union all select 8,9,2,'sku','','{}'::jsonb),
stock_items as (select id,true is_active,false archived,false is_prep,'Grocer' department from generate_series(1,9) id),
square_sync_map(stock_item_id,square_variation_id) as (values (1,'a'),(2,'b'),(4,'d'),(5,'e'),(6,'f'),(7,'g'),(8,'h'),(9,'i')),
square_sales_map(retail_stock_item_id,square_variation_id,active) as (values (1,'a',true),(6,'g',true)),
square_variation_identity(variation_id,upc,is_archived,synced_at,live,item_name,variation_name) as (
select id,upc,arch,dt,true,'Example','Regular' from (values ('a','00123',false,now()),('b',' ',false,now()),('d','4',true,now()),('e','5',false,now()-interval '5 days'),('f','6',false,now()),('g','7',false,now()),('h','8',false,now())) v(id,upc,arch,dt)
), chosen as (
  select a.ord,a.stock_item_id
  from matches a join stock_items s on s.id=a.stock_item_id
  where a.rank=1 and s.is_active and not s.archived and not coalesce(s.is_prep,false)
    and s.department='Grocer'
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
select coalesce(jsonb_agg(v.info order by l.ord),'[]'::jsonb) = '[{"name":"Example","upc":"00123"},{"name":"Example","upc":null},null,null,null,null,{"name":"Example","upc":"7"},null,null]'::jsonb as passed from lines l left join verified v using(ord)
;
