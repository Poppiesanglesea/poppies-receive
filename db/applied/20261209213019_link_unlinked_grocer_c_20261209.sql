-- RECORD ONLY: applied directly to the live database as Supabase migration 20261209213019 (link_unlinked_grocer_c_20261209).
-- Copied verbatim from supabase_migrations.schema_migrations on 10 Dec 2026. Do not re-run.

-- Josh 9 Dec 2026 ("tie up loose ends"), group C resolved by hand.
-- 1) Reactivate archived stock items that are the same product as a live Square tile (skill rule: reactivate and reformat to scan/each).
-- 2) New stock items for distinct products the name-matcher wrongly paired (e.g. Butter Beans vs Black Beans).
-- Left out: weighed produce (8), GF Precinct Fruit Loaf (whole loaf vs existing by-the-slice item) — need Josh.
create table if not exists public._unlinked_c_before_20261209 as
select row_to_json(s)::jsonb j from public.stock_items s where s.id in (427,392,424,375,378,377,380,338,348,355,405,407)
union all select row_to_json(m)::jsonb from public.square_sales_map m where m.id in (238,248);
alter table public._unlinked_c_before_20261209 enable row level security;

with r(vid, sid, nm, pg, vl) as (values
 ('HJM3FKA5QS3WPOZOZHXUVIAH',427,'Annie''s - Fruit Bar - Strawberry & Apple','Annie''s - Fruit Bar','Strawberry & Apple'),
 ('J4AXLKXOPEUD6N2LOKQUOXZE',392,'Funday - Chocolate Bullets - Milk Choc Bullets','Funday - Chocolate Bullets','Milk Choc Bullets'),
 ('RAXKQ4PKCNKRDYLR5XSSV3SE',424,'Naturally Good - Snacks - Peanut','Naturally Good - Snacks','Peanut'),
 ('XZOADYZLVZSX6BWYGXJRKR4X',375,'Otway Kitchen - Preserves - Chilli Jam','Otway Kitchen - Preserves','Chilli Jam'),
 ('7M7XNDQE4NRFTNGNYBYNLZP3',378,'Otway Kitchen - Preserves - Raspberry Jam','Otway Kitchen - Preserves','Raspberry Jam'),
 ('6TUNB7VGD66GBQ3S4STKDDJH',377,'Otway Kitchen - Preserves - Tomato Kasundi','Otway Kitchen - Preserves','Tomato Kasundi'),
 ('O4I4A4Y4Y2HNB7GXNRW5PMNJ',380,'Otway Kitchen - Preserves - Zucchini Relish','Otway Kitchen - Preserves','Zucchini Relish'),
 ('SX7FKSV5XD3JMIOWFRQBALY6',338,'Remedy - Kombucha - Raspberry Lemonade','Remedy - Kombucha','Raspberry Lemonade'),
 ('AZ2WTAHAHLAZX63UYTBIE47Z',348,'Remedy - Kombucha - Peach','Remedy - Kombucha','Peach'),
 ('BHTIO6AMBX7BYAT554ECEDKK',355,'Somage - Chai 350g - 9 Spice','Somage - Chai 350g','9 Spice'),
 ('UMWBHX4BXX34NEMEA4FGD62J',405,'Spring Seed - Wine - Moscato','Spring Seed - Wine','Moscato'),
 ('JJA3DSAV7W3RIOECIWNTXQ46',407,'Spring Seed - Wine - Sauvignon Blanc','Spring Seed - Wine','Sauvignon Blanc')),
s as (update public.stock_items si set archived = false, is_active = true, inventory_mode = 'scan', count_unit = 'each',
        grams_per_count_unit = 1, department = 'Grocer', name = r.nm, product_group = r.pg, variation_label = r.vl,
        yield_note = 'reactivated_from_square_20261209'
      from r where si.id = r.sid returning si.id),
u as (update public.square_sales_map m set active = true, retail_stock_item_id = r.sid, retail_units_base = 1, menu_item_id = null,
        note = 'link_unlinked_20261209 reactivated (group C)'
      from r where m.square_variation_id = r.vid returning m.square_variation_id)
insert into public.square_sales_map (square_variation_id, square_item_name, square_variation_name, size, active, retail_stock_item_id, retail_units_base, price_source, note)
select r.vid, r.pg, r.vl, 'regular', true, r.sid, 1, true, 'link_unlinked_20261209 group C (reactivated item)'
from r where not exists (select 1 from u where u.square_variation_id = r.vid)
  and not exists (select 1 from public.square_sales_map m where m.square_variation_id = r.vid);

with b(vid, forced_name) as (values
 ('NUF5CIJRWNYOSZU5A4Q3VLXA',null),('EES3KIKNO4MC2NHEFU7Z6QIK',null),('MLEGTLGIIVX6OX7PHF2L74TG',null),('K6JM55VOAER7X5MLDGE6MU7L',null),
 ('HD3IYVXRLIZMBWAM3BKN73C7',null),('O7O5V4QEC54XUDHQUJN3AWZH',null),('U5KJQM3JWRA3MTTCJRKJJJR4',null),('6WLRT5HHP24VF4F262GZUTBW',null),
 ('OH3C2GMQD656CTEULPJ4LDUY',null),('HMM56LOVUJXNE6LEBOIG4KBD',null),('UKSTUCAONDNUKCLTMEBNI6IK',null),('S7SPQPEZEBSBJY4UHFKCS4MQ',null),
 ('FDWVPOGNVX2KEUOS4T45BXFH',null),('Z6YNSBWSPIRUWNJRSMG66YRA',null),('V5IYEB6OXEPQAIZW5ACKDSF7',null),('5EO3IRPXH4JS2GUJ3NPKKPVO',null),
 ('H2ONLTH2ONGJ3POPMUFFACMU',null),('7BP3VVSUUGEGWOU4IRN6DRNU',null),('GWIF5ZG65AR5VXU2HT4YZ5TF',null),('HHUBERDQXRLRAON2BQNVRAFF',null),
 ('IPE4I7D77C6DDCVL45YXMRAJ',null),('35MQEZVLSJSCREU5ZLIQOSZ7',null),('FSYA4D3ZWD3OJW6DZVDRM4J7',null),('PFVKICXAVCAGIZTV7SAUOP3C',null),
 ('43WMBQFG4UMMBSPPPE62RX3C',null),('RIZYQVY7IZ56QVEWPY6OTLRX',null),('3QC36BMVUAI3WGWJ6NRY2HFT',null),('GIJ2RSKFECR5Z3Q7KYDLIZT6',null),
 ('MLFYJU4QN7V4WMOKPTRLLGDI',null),('K7LNJXMRDUXCLLDDNKOVU4QR',null),('X7UKVMDHLGPQP33FNZZYTRHT',null),
 ('SCY6GCOSYJ6N6PI5TCHOFQQN','Wonder Pie (Family 1kg) - Beef & Mushroom')),
bi as (select b.vid, i.item_name, nullif(nullif(i.variation_name,''),'Regular') var, i.price, c.cat_l2, b.forced_name
       from b join public.square_variation_identity i on i.variation_id=b.vid left join public.v_catalog_tree c on c.square_variation_id=b.vid
       where not exists (select 1 from public.square_sales_map m where m.square_variation_id=b.vid)),
bn as (select bi.*, coalesce(bi.forced_name, regexp_replace(trim(bi.item_name || coalesce(' - '||bi.var,'')), '\s+', ' ', 'g')) sname from bi),
ins as (insert into public.stock_items (name, category, count_unit, grams_per_count_unit, is_prep, is_active, archived, retail_sell_price,
          perishable_no_stock, product_group, variation_label, count_method, wastage_pct, is_negligible, daily_waste_units, yield_percentage,
          department, track_stock, auto_reorder, order_basis, wastage_source, inventory_mode, yield_note)
        select bn.sname, coalesce(bn.cat_l2,'Grocer'), 'each', 1, false, true, false, bn.price,
          false, trim(bn.item_name), coalesce(bn.var,'Regular'), 'auto', 0, false, 0, 1,
          'Grocer', true, false, 'demand', 'unset', 'scan', 'created_from_square_20261209'
        from bn where not exists (select 1 from public.stock_items s where lower(s.name)=lower(bn.sname))
        returning id, name)
insert into public.square_sales_map (square_variation_id, square_item_name, square_variation_name, size, active, retail_stock_item_id, retail_units_base, price_source, note)
select bn.vid, trim(bn.item_name), bn.var, 'regular', true, ins.id, 1, true, 'link_unlinked_20261209 group C (new stock item)'
from bn join ins on ins.name = bn.sname;
