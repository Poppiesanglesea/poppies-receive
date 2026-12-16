-- Private owner report. Run read-only, never expose through the staff app or a public view.
with clock as (
 select (now() at time zone 'Australia/Melbourne')::date as today,
 (select max(ran_at) from square_catalog_sync_log where not dry_run and status='ok') as synced
), allowed(dept,family) as (values
 ('Grocer','Dry Goods'),('Grocer','Fridge - Grocer'),('Grocer','Freezer'),
 ('Garden','Plants'),('Garden','Pots'),('Garden','Ornaments'),
 ('Gift Store','Homewares'),('Gift Store','Books'),('Gift Store','Baby & Kids'),('Gift Store','Cards & Games')
), base as (
 select v.*, c.path_text, a.dept,a.family,
 count(*) over(partition by lower(trim(v.sku))) as sku_count,
 count(*) over(partition by trim(v.upc)) as barcode_count,
 regexp_replace(lower(v.item_name),'[^a-z0-9]','','g') as norm
 from square_variation_identity v left join square_categories c on c.square_category_id=v.reporting_category_id and c.is_deleted=false
 left join allowed a on c.path_text=a.dept||' > '||a.family
 where v.live and v.is_archived=false and v.item_id is not null
), parents as (
 select item_id,min(item_name) as product,min(dept) as dept,min(family) as family,min(norm) as norm,count(*) as variants
 from base cross join clock
 group by item_id
 having bool_and(dept is not null and coalesce(price>0,false)
 and coalesce(synced_at between now()-interval '48 hours' and now(),false)
 and (nullif(trim(sku),'') is null or sku_count=1)
 and (nullif(trim(upc),'') is null or barcode_count=1)
 and length(coalesce(norm,''))>4
 and concat_ws(' ',item_name,variation_name) !~* '\m(open|misc|special|custom|test|sample|deposit|alcohol|beer|wine|cider|gin|vodka|whisky|rum|mock|voucher|kg|kilogram|staff|freight|kitchen|wholesale|nursery|garden|unknown|unassigned|assorted|multi-tool|knife|corkscrew|knives|tobacco|vape|spirits|chardonnay|shiraz|prosecco|cocktail|generic|mixed|range|various)\M|gift[ -]?card|build your own|per 100g|/kg|herbs & vegetables|meal for one|tinned fish|potted colour')
 and count(distinct path_text)=1 and count(distinct item_name)=1
), links as (
 select stock_item_id,min(square_variation_id) as variation_id from square_sync_map group by stock_item_id having count(*)=1
), deliveries as (
 select b.item_id,max(i.invoice_date) as received, bool_and(i.department is not distinct from b.dept) as consistent
 from invoice_lines i join links using(stock_item_id) join base b using(variation_id)
 join stock_items si on si.id=i.stock_item_id cross join clock
 where i.booked and i.kind='invoice' and i.qty>0 and i.line_total_ex_gst>0
 and i.invoice_date between today-89 and today and si.is_active and not si.archived and not si.is_prep
 group by b.item_id
), sales as (
 select b.item_id,count(distinct o.square_order_id) as orders,max((o.closed_at at time zone 'Australia/Melbourne')::date) as sold
 from square_orders o join square_order_lines l using(square_order_id) join base b on b.variation_id=l.catalog_object_id cross join clock
 where o.state='COMPLETED' and o.has_returns=false and o.closed_at >= ((today-89)::timestamp at time zone 'Australia/Melbourne') and o.closed_at<=now()
 and l.qty>0 and l.total_cents>0 and o.discount_cents=0 and l.discount_cents=0 and o.register_department in ('Grocer','Gift Store','Garden')
 group by b.item_id
), eligible as (
 select p.*,d.received,s.sold,coalesce(s.orders,0) as orders,today as as_of,
 exists(select 1 from garden_lookup_media m where m.item_id=p.item_id and m.removed_at is null) as internal_media
 from parents p cross join clock left join deliveries d using(item_id) left join sales s using(item_id)
 where d.consistent is not false and synced between now()-interval '48 hours' and now() and (d.received is not null or s.orders>=3)
 and not exists(select from base q where q.norm=p.norm and q.item_id<>p.item_id)
), ranked as (
 select *,row_number() over(partition by dept,family order by (received is not null and orders>=3) desc, greatest(received,sold) desc,orders desc,item_id) as slot from eligible
), shortlist as (
 select *,row_number() over(partition by dept order by slot,orders desc, family) as position from ranked
)
select dept,family,item_id,product,variants,received,sold,orders,internal_media,as_of from shortlist where position<=6 order by dept,position;
