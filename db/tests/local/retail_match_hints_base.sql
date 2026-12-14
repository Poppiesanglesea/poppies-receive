-- Local stand-ins for the live objects 20261222_retail_match_hints touches (synthetic data; function bodies copied
-- from live 14 Dec 2026). The test runner swaps the migration's md5 guards for this file's own bodies.
create table app_config (key text primary key, value text);
create table function_backup (id bigint generated always as identity, label text, fn_name text, signature text, definition text, created_at timestamptz default now());
create table suppliers (name text, aliases text[]);
create table stock_items (id bigint primary key, name text, department text, archived boolean, is_active boolean, is_prep boolean,
  count_unit text default 'each', grams_per_count_unit numeric default 1, retail_sell_price numeric, product_group text);
create table ingest_unmatched (id bigint primary key, supplier text, description text, unit_price numeric, qty numeric, unit text,
  resolved_at timestamptz, sku text, department text, source_tag text);
create table invoice_lines (id bigint generated always as identity primary key, source_id text, supplier text, description text,
  unit_price_ex_gst numeric, booked boolean, stock_item_id bigint);
create table processed_invoices (source_id text, supplier text, invoice_number text, invoice_date date, note text);
create table delivery_retail_answers (unmatched_id bigint, action text, by_name text, created_at timestamptz, units int, stock_item_id bigint,
  name text, barcode text, no_barcode boolean, reason text, confirmed text[], receipt_id bigint, setup_mode text, promoted_at timestamptz);
create table delivery_receipts (id bigint, setup_status text);
create table new_stock_lines (receipt_id bigint, line_no int, status text, note text);
create table delivery_tasks (unmatched_id bigint);
create table supplier_catalogue_items (id bigint generated always as identity primary key, supplier_name text, sku text, units_per_carton numeric,
  unit_cost_ex_gst numeric, carton_cost_ex_gst numeric, captured_at timestamptz);
create table supplier_product_map (id bigint generated always as identity primary key, supplier text, stock_item_id bigint, pack_grams numeric);
create table supplier_prices (id bigint generated always as identity primary key, stock_item_id bigint, pack_cost numeric, pack_grams numeric, effective_from date);
create table square_sales_map (id bigint generated always as identity primary key, retail_stock_item_id bigint, square_variation_id text, active boolean);
create table square_variation_identity (variation_id text, item_name text, variation_name text, upc text, price numeric);
create table square_sync_map (stock_item_id bigint, taxable boolean);
create function canonical_supplier(p text) returns text language sql stable as $$ select nullif(btrim(p), '') $$;
create function delivery_is_test(p text) returns boolean language sql stable as $$ select false $$;
create function delivery_retail_produce_suppliers() returns text[] language sql stable as $$ select '{}'::text[] $$;
do $r$ begin create role anon; exception when duplicate_object then null; end $r$;
do $r$ begin create role authenticated; exception when duplicate_object then null; end $r$;
do $r$ begin create role service_role; exception when duplicate_object then null; end $r$;

CREATE OR REPLACE FUNCTION public.canonical_department(p text) RETURNS text LANGUAGE sql IMMUTABLE AS $function$
  select case when p is null then null when btrim(p) ~* '^food\s*store$' then 'Grocer' when btrim(p) ~* '^nursery$' then 'Garden' else p end
$function$;
CREATE OR REPLACE FUNCTION public.delivery_gtin_inner(p text) RETURNS text LANGUAGE sql IMMUTABLE AS $function$
  select case when p ~ '^[1-8][0-9]{13}$' then
    substr(p, 2, 12) || ((10 - (select sum(substr(substr(p, 2, 12), g, 1)::int * case when g % 2 = 0 then 3 else 1 end)
                                  from generate_series(1, 12) g) % 10) % 10)::text end
$function$;
CREATE OR REPLACE FUNCTION public.delivery_item_option(p_unmatched_id bigint, p_stock_item_id bigint) RETURNS jsonb LANGUAGE sql STABLE AS $function$
  select jsonb_build_object(
    'stock_item_id', s.id,
    'name', coalesce((select vi.item_name || case when coalesce(nullif(btrim(vi.variation_name), ''), 'Regular') <> 'Regular' then ' – ' || vi.variation_name else '' end
                        from square_sales_map sm join square_variation_identity vi on vi.variation_id = sm.square_variation_id
                       where sm.retail_stock_item_id = s.id and sm.active limit 1), s.name),
    'count_unit', coalesce(s.count_unit, 'each'),
    'supplied_by_this_supplier', exists (select 1 from supplier_product_map m where m.stock_item_id = s.id and m.supplier = canonical_supplier(u.supplier)),
    'last_count', (select round(m.pack_grams / nullif(s.grams_per_count_unit, 0), 2) from supplier_product_map m
                    where m.stock_item_id = s.id and m.supplier = canonical_supplier(u.supplier) and m.pack_grams is not null
                    order by m.id desc limit 1))
    from stock_items s, ingest_unmatched u
   where s.id = p_stock_item_id and u.id = p_unmatched_id
$function$;
CREATE OR REPLACE FUNCTION public.delivery_name_close(p_desc text, p_name text) RETURNS boolean LANGUAGE sql IMMUTABLE AS $function$
  with norm as (
    select regexp_replace(regexp_replace(lower(coalesce(p_desc, '')), '\m(boc|buk|pak|bok)\M', 'bok', 'g'), '\m(choi|choy)\M', 'choy', 'g') d,
           regexp_replace(regexp_replace(lower(coalesce(p_name, '')), '\m(boc|buk|pak|bok)\M', 'bok', 'g'), '\m(choi|choy)\M', 'choy', 'g') n),
       dw as (select distinct w from norm, regexp_split_to_table(norm.d, '[^a-z]+') w where length(w) >= 3),
       nw as (select distinct w from norm, regexp_split_to_table(norm.n, '[^a-z]+') w
               where length(w) >= 3
                 and w not in ('organic', 'retail', 'regular', 'bunch', 'bunches', 'punnet', 'punnets', 'each', 'loose',
                               'the', 'and', 'with', 'fresh', 'whole', 'box', 'bag', 'per'))
  select exists (select 1 from nw)
     and not exists (select 1 from nw where not exists (select 1 from dw where left(dw.w, 4) = left(nw.w, 4) or nw.w like dw.w || '%'))
$function$;
CREATE OR REPLACE FUNCTION public.delivery_retail_catalogue_pack(p_unmatched_id bigint) RETURNS jsonb LANGUAGE sql STABLE AS $function$
  select null::jsonb
$function$;
CREATE OR REPLACE FUNCTION public.delivery_retail_facts(p_unmatched_id bigint, p_stock_item_id bigint) RETURNS jsonb LANGUAGE sql STABLE AS $function$
  select jsonb_build_object(
    'last_count', null,
    'unit_cost_ex', (select round(sp.pack_cost / nullif(sp.pack_grams, 0) * coalesce(nullif(s.grams_per_count_unit, 0), 1), 4)
                       from supplier_prices sp where sp.stock_item_id = s.id and sp.pack_cost > 0 and sp.pack_grams > 0
                      order by sp.effective_from desc nulls last, sp.id desc limit 1),
    'shelf_price', coalesce((select round(vi.price, 2) from square_sales_map sm join square_variation_identity vi on vi.variation_id = sm.square_variation_id
                              where sm.retail_stock_item_id = s.id and sm.active and vi.price > 0 order by sm.id limit 1), s.retail_sell_price),
    'taxable', true,
    'upcs', coalesce((select jsonb_agg(distinct vi.upc) from square_sales_map sm join square_variation_identity vi on vi.variation_id = sm.square_variation_id
                       where sm.retail_stock_item_id = s.id and sm.active and vi.upc is not null), '[]'::jsonb))
    from stock_items s, ingest_unmatched u where s.id = p_stock_item_id and u.id = p_unmatched_id
$function$;
CREATE OR REPLACE FUNCTION public.delivery_retail_item_eligible(p_unmatched_id bigint, p_stock_item_id bigint) RETURNS boolean LANGUAGE sql STABLE AS $function$
  select exists (
    select 1 from ingest_unmatched u join stock_items s on s.id = p_stock_item_id
     where u.id = p_unmatched_id
       and s.department = canonical_department(u.department)
       and s.department in ('Grocer', 'Gift Store', 'Garden')
       and s.archived is not true and s.is_active is not false and s.is_prep is not true
       and exists (select 1 from square_sales_map sm where sm.retail_stock_item_id = s.id and sm.active)
       and (exists (select 1 from supplier_product_map m where m.stock_item_id = s.id and m.supplier = canonical_supplier(u.supplier))
            or not exists (select 1 from supplier_product_map m where m.stock_item_id = s.id
                            and m.supplier is distinct from canonical_supplier(u.supplier))))
$function$;
CREATE OR REPLACE FUNCTION public.delivery_retail_option(p_unmatched_id bigint, p_stock_item_id bigint) RETURNS jsonb LANGUAGE sql STABLE AS $function$
  select o || jsonb_build_object('unit_cost_ex', f->'unit_cost_ex', 'shelf_price', f->'shelf_price',
            'barcode_match', coalesce(delivery_gtin_inner(nullif(regexp_replace(coalesce(u.sku, ''), '\D', '', 'g'), '')) in
                                        (select lpad(x, 13, '0') from jsonb_array_elements_text(f->'upcs') x), false))
    from ingest_unmatched u,
         lateral (select delivery_item_option(p_unmatched_id, p_stock_item_id) o, delivery_retail_facts(p_unmatched_id, p_stock_item_id) f) z
   where u.id = p_unmatched_id
$function$;
CREATE OR REPLACE FUNCTION public.delivery_retail_printed_pack(p text) RETURNS integer LANGUAGE sql IMMUTABLE AS $function$
  select nullif(coalesce((regexp_match(p, '\((\d{1,3})\)\s*$'))[1],
                         (regexp_match(p, '(\d{1,3})\s*[x×]\s*\d', 'i'))[1],
                         (regexp_match(p, '(?:ctn|carton|case|box|pk|pack|tray)\s*(?:of\s*)?(\d{1,3})\M', 'i'))[1])::int, 0)
$function$;
CREATE OR REPLACE FUNCTION public.delivery_retail_line_ok(p_unmatched_id bigint, p_produce text[] DEFAULT NULL::text[]) RETURNS boolean LANGUAGE sql STABLE AS $function$
  select exists (
    select 1 from ingest_unmatched u
      join processed_invoices p on 'invoice:' || p.source_id = u.source_tag
     where u.id = p_unmatched_id
       and canonical_department(u.department) in ('Grocer', 'Gift Store', 'Garden')
       and u.qty is not null and u.qty > 0
       and u.description !~ '\[UNRESOLVED UNIT:'
       and not delivery_is_test(p.source_id)
       and coalesce(p.note, '') not like 'DUPLICATE%'
       and not exists (select 1 from delivery_tasks t where t.unmatched_id = u.id)
       and not (canonical_supplier(u.supplier) = any (coalesce(p_produce, delivery_retail_produce_suppliers()))))
$function$;
CREATE OR REPLACE FUNCTION public.delivery_retail_candidates_bulk(p_ids bigint[])
 RETURNS TABLE(unmatched_id bigint, candidates jsonb)
 LANGUAGE sql STABLE SECURITY DEFINER SET search_path TO 'public'
AS $function$
  with l as materialized (
    select u.id, regexp_replace(u.description, '\s*\[UNRESOLVED UNIT:[^\]]*\]$', '') d, canonical_department(u.department) dept,
           delivery_gtin_inner(nullif(regexp_replace(coalesce(u.sku, ''), '\D', '', 'g'), '')) inner13
      from ingest_unmatched u where u.id = any (p_ids)),
  dw as materialized (select distinct l.id, w from l, regexp_split_to_table(lower(l.d), '[^a-z]+') w where length(w) >= 3),
  it as materialized (select distinct s.id, s.department, left(w, 4) w4 from stock_items s, regexp_split_to_table(lower(s.name), '[^a-z]+') w
                       where s.department in (select dept from l) and s.archived is not true and length(w) >= 3),
  bc as materialized (select l.id lid, sm.retail_stock_item_id sid from l
                        join square_variation_identity vi on lpad(vi.upc, 13, '0') = l.inner13
                        join square_sales_map sm on sm.square_variation_id = vi.variation_id and sm.active
                       where l.inner13 is not null),
  pool as materialized (
    select dw.id lid, it.id sid from dw join l on l.id = dw.id join it on it.w4 = left(dw.w, 4) and it.department = l.dept
    union
    select dw.id, it.id from dw join l on l.id = dw.id join it on length(dw.w) = 3 and left(it.w4, 3) = dw.w and it.department = l.dept
    union
    select lid, sid from bc),
  ok as materialized (
    select p.lid, p.sid from pool p join l on l.id = p.lid join stock_items s on s.id = p.sid
     where (delivery_name_close(l.d, s.name) or exists (select 1 from bc where bc.lid = p.lid and bc.sid = p.sid))
       and delivery_retail_item_eligible(p.lid, p.sid)),
  opt as (select ok.lid, delivery_retail_option(ok.lid, ok.sid) o from ok)
  select l.id, coalesce((select jsonb_agg(o order by (o->>'barcode_match')::boolean desc, (o->>'supplied_by_this_supplier')::boolean desc, o->>'name')
                           from (select o from opt where opt.lid = l.id
                                  order by (o->>'barcode_match')::boolean desc, (o->>'supplied_by_this_supplier')::boolean desc, o->>'name' limit 10) z), '[]'::jsonb)
    from l
$function$;
CREATE OR REPLACE FUNCTION public.delivery_retail_candidates(p_unmatched_id bigint) RETURNS jsonb LANGUAGE sql STABLE AS $function$
  select coalesce((select candidates from delivery_retail_candidates_bulk(array[p_unmatched_id])), '[]'::jsonb)
$function$;
CREATE OR REPLACE FUNCTION public.delivery_retail_line_json(p_unmatched_id bigint, p_with_candidates boolean DEFAULT true)
 RETURNS jsonb LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path TO 'public'
AS $function$
declare u ingest_unmatched; a delivery_retail_answers; v_status text; v_note text; n record; v_rs text; v_promo boolean := false;
  v_mode text := coalesce((select value from app_config where key = 'new_stock_mode'), 'dry_run');
begin
  select * into u from ingest_unmatched where id = p_unmatched_id;
  select * into a from delivery_retail_answers where unmatched_id = p_unmatched_id;
  if u.resolved_at is not null then
    v_status := 'done';
  elsif a.action is null then
    v_status := 'open';
  else
    v_status := 'with_josh';
  end if;
  return jsonb_build_object(
    'unmatched_id', u.id,
    'department', canonical_department(u.department),
    'description', regexp_replace(u.description, '\s*\[UNRESOLVED UNIT:[^\]]*\]$', ''),
    'qty', u.qty, 'unit', u.unit,
    'invoice_unit_cost_ex', round(u.unit_price, 4),
    'printed_pack', delivery_retail_printed_pack(u.description),
    'catalogue_pack', case when v_status = 'open' then delivery_retail_catalogue_pack(u.id) end,
    'carton_code', nullif(btrim(u.sku), ''),
    'status', v_status, 'status_note', v_note,
    'candidates', case when v_status = 'open' and p_with_candidates then delivery_retail_candidates(u.id) end);
end $function$;
CREATE OR REPLACE FUNCTION public.delivery_retail_lines_list()
 RETURNS jsonb LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path TO 'public'
AS $function$
declare v_mode text := coalesce((select value from app_config where key = 'new_stock_mode'), 'dry_run');
  v_produce text[] := delivery_retail_produce_suppliers(); v_cards jsonb;
begin
  with recent as materialized (
         select u.id from ingest_unmatched u
           join processed_invoices p on 'invoice:' || p.source_id = u.source_tag
           left join delivery_retail_answers a on a.unmatched_id = u.id
          where p.invoice_date >= current_date - 30
            and (u.resolved_at is null or u.resolved_at > now() - interval '48 hours' or a.created_at > now() - interval '48 hours')),
       ids as materialized (select recent.id from recent where delivery_retail_line_ok(recent.id, v_produce)),
       lines as materialized (select ids.id, delivery_retail_line_json(ids.id, false) l from ids),
       cand as materialized (select * from delivery_retail_candidates_bulk(coalesce((select array_agg(id) from lines where l->>'status' = 'open'), '{}'))),
       full_lines as (select lines.id, case when cand.unmatched_id is null then lines.l else lines.l || jsonb_build_object('candidates', cand.candidates) end l
                        from lines left join cand on cand.unmatched_id = lines.id)
  select jsonb_agg(c order by c->>'invoice_date' desc, c->>'supplier', c->>'source_id') into v_cards from (
    select jsonb_build_object(
             'source_id', p.source_id, 'supplier', canonical_supplier(p.supplier), 'invoice_number', p.invoice_number,
             'invoice_date', p.invoice_date,
             'department', case when count(distinct canonical_department(u.department)) = 1 then canonical_department(min(u.department)) end,
             'open', count(*) filter (where r.l->>'status' = 'open'),
             'lines', jsonb_agg(r.l order by u.id)) c
      from full_lines r
      join ingest_unmatched u on u.id = r.id
      join processed_invoices p on 'invoice:' || p.source_id = u.source_tag
     group by p.source_id, p.supplier, p.invoice_number, p.invoice_date) z;
  return jsonb_build_object('new_stock_mode', v_mode, 'cards', coalesce(v_cards, '[]'::jsonb));
end $function$;
