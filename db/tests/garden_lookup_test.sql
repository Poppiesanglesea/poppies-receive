-- Garden lookup (5 Dec 2026): run appended to the migration in ONE transaction on a disposable database
-- (db/tests/run_garden_lookup_local.sh). Always raises GL-RESULTS at the end, so everything rolls back.
create temporary table t_res (n serial, name text, ok boolean);
create function pg_temp.chk(p_name text, p_ok boolean) returns void language sql as $$ insert into t_res (name, ok) values (p_name, coalesce(p_ok, false)) $$;

-- sizes
select pg_temp.chk('86 size rows, 83 with cm, 3 unknown', (select count(*) = 86 and count(diameter_cm) = 83 and count(*) filter (where diameter_cm is null and height_cm is null) = 3 from garden_lookup_sizes));
select pg_temp.chk('PR2021-GR-XL is 44 x 36', (select diameter_cm = 44 and height_cm = 36 from garden_lookup_sizes s join square_variation_identity v using (variation_id) where v.sku = 'PR2021-GR-XL'));
select pg_temp.chk('Flower Zinc M is 20 x 21.5', (select diameter_cm = 20 and height_cm = 21.5 from garden_lookup_sizes s join square_variation_identity v using (variation_id) where v.sku = '29034-M'));
select pg_temp.chk('Swan Planter unknown, said so', (select diameter_cm is null and source like '%unknown%' from garden_lookup_sizes s join square_variation_identity v using (variation_id) where v.sku = 'FEA0056'));
-- settings
select pg_temp.chk('6 excludes, 1 override, no colour words yet', (select count(*) filter (where kind = 'exclude') = 6 and count(*) filter (where kind = 'category_override') = 1 and count(*) filter (where kind = 'colour_word') = 0 from garden_lookup_settings));
insert into garden_lookup_settings (kind, key, value) values ('colour_word', 'atlantic moss', 'green');
-- catalogue
select pg_temp.chk('catalogue: excluded, archived, not live and non-Garden left out', (select not exists (select 1 from jsonb_array_elements(garden_catalogue()->'variations') e where e->>'variation_id' in ('V_BEE_OLD', 'V_ARCH', 'V_DEAD', 'V_APPLE'))));
select pg_temp.chk('catalogue: Terracotta overridden to Pots', (select e->>'group' = 'Pots' from jsonb_array_elements(garden_catalogue()->'variations') e where e->>'variation_id' = 'V_TERRA'));
select pg_temp.chk('catalogue: Duck stays Ornaments, cm null', (select e->>'group' = 'Ornaments' and e->'diameter_cm' = 'null'::jsonb from jsonb_array_elements(garden_catalogue()->'variations') e where e->>'variation_id' = 'V_DUCK'));
select pg_temp.chk('catalogue: colour word atlantic moss = green', (select garden_catalogue()->'colour_words'->>'atlantic moss' = 'green'));
select pg_temp.chk('catalogue: synced_at present', (select garden_catalogue()->>'synced_at' is not null));
-- media
select pg_temp.chk('media add product photo', (select (garden_media_add('I_DUCK', null, 'product', 'product/I_DUCK.jpg', 'Square tile', 'loader')->>'http')::int = 200));
select pg_temp.chk('media add replays same path', (select (garden_media_add('I_DUCK', null, 'product', 'product/I_DUCK.jpg', 'Square tile', 'loader')->'body'->>'replayed')::boolean));
select garden_media_add('I_DUCK', 'V_DUCK', 'colour', 'colour/X.jpg', null, 'loader');
select garden_media_add('REQNN4DDPM6VDJ5S5FK7KMHK', 'V_TERRA', 'colour', 'colour/X.jpg', null, 'loader');
select pg_temp.chk('one colour file, two variations: two rows', (select count(*) = 2 from garden_lookup_media where storage_path = 'colour/X.jpg'));
select pg_temp.chk('media refuses non-Garden item', (select (garden_media_add('I_APPLE', 'V_APPLE', 'shop', 'shop/a.jpg', null, 'Fern')->>'http')::int = 404));
select pg_temp.chk('media refuses variation of another item', (select (garden_media_add('I_DUCK', 'V_TERRA', 'shop', 'shop/b.jpg', null, 'Fern')->>'http')::int = 404));
select pg_temp.chk('media refuses shop photo without colour', (select (garden_media_add('I_DUCK', null, 'shop', 'shop/c.jpg', null, 'Fern')->>'http')::int = 400));
select pg_temp.chk('media refuses unknown kind', (select (garden_media_add('I_DUCK', 'V_DUCK', 'selfie', 'shop/d.jpg', null, 'Fern')->>'http')::int = 400));
select pg_temp.chk('shop photo add', (select (garden_media_add('I_DUCK', 'V_DUCK', 'shop', 'shop/V_DUCK/e.jpg', null, 'Fern')->>'http') = '200'));
select pg_temp.chk('shop photo shows in catalogue straight away', (select exists (select 1 from jsonb_array_elements(garden_catalogue()->'media') m where m->>'storage_path' = 'shop/V_DUCK/e.jpg' and m->>'kind' = 'shop' and m->>'added_by' = 'Fern')));
select pg_temp.chk('remove', (select (garden_media_remove((select id from garden_lookup_media where storage_path = 'shop/V_DUCK/e.jpg'), 'Josh')->>'http') = '200'));
select pg_temp.chk('removed photo hidden, row kept', (select not exists (select 1 from jsonb_array_elements(garden_catalogue()->'media') m where m->>'storage_path' = 'shop/V_DUCK/e.jpg')
  and exists (select 1 from garden_lookup_media where storage_path = 'shop/V_DUCK/e.jpg' and removed_by = 'Josh')));
select pg_temp.chk('remove twice unchanged; unknown id 404', (select (garden_media_remove((select id from garden_lookup_media where storage_path = 'shop/V_DUCK/e.jpg'), 'Josh')->'body'->>'unchanged')::boolean
  and (garden_media_remove(999999, 'Josh')->>'http')::int = 404));
select garden_media_add('EFRBI2OMFCIL42I5IFJNJHLM', null, 'product', 'product/bee.jpg', null, 'loader');
select pg_temp.chk('media of excluded item not in catalogue', (select not exists (select 1 from jsonb_array_elements(garden_catalogue()->'media') m where m->>'item_id' = 'EFRBI2OMFCIL42I5IFJNJHLM')));
-- unmatched
select pg_temp.chk('unmatched add', (select (garden_unmatched_add('00000000-0000-4000-8000-000000000001', 'unmatched/1.jpg', ' blue pot ', 29.95, 'V_DUCK', 'Fern')->'body'->'report'->>'note') = 'blue pot'));
select pg_temp.chk('unmatched replay same op', (select (garden_unmatched_add('00000000-0000-4000-8000-000000000001', 'unmatched/1.jpg', 'x', 1, null, 'Fern')->'body'->>'replayed')::boolean));
select pg_temp.chk('replay kept one row with the first note', (select count(*) = 1 and min(note) = 'blue pot' from garden_lookup_unmatched));
select pg_temp.chk('unmatched closest name', (select garden_unmatched_list()->0->>'closest_name' = 'Alfresco - Duck Tall Test — Large (99001-L)'));
select pg_temp.chk('unmatched refuses no photo / no name / bad price / bad closest', (select
  (garden_unmatched_add('00000000-0000-4000-8000-000000000002', '', null, null, null, 'Fern')->>'http') = '400'
  and (garden_unmatched_add('00000000-0000-4000-8000-000000000002', 'u/2.jpg', null, null, null, ' ')->>'http') = '400'
  and (garden_unmatched_add('00000000-0000-4000-8000-000000000002', 'u/2.jpg', null, -1, null, 'Fern')->>'http') = '400'
  and (garden_unmatched_add('00000000-0000-4000-8000-000000000002', 'u/2.jpg', null, null, 'NOPE', 'Fern')->>'http') = '400'
  and (select count(*) from garden_lookup_unmatched) = 1));
select garden_unmatched_add('00000000-0000-4000-8000-000000000003', 'unmatched/3.jpg', null, null, null, 'Rach');
update garden_lookup_unmatched set created_at = created_at + interval '1 minute' where op_id = '00000000-0000-4000-8000-000000000003';
select pg_temp.chk('list newest first', (select garden_unmatched_list()->0->>'staff_name' = 'Rach' and jsonb_array_length(garden_unmatched_list()) = 2));
select pg_temp.chk('done ticks', (select (garden_unmatched_done((select id from garden_lookup_unmatched where staff_name = 'Fern'), 'Josh')->'body'->'report'->>'done_by') = 'Josh'));
select pg_temp.chk('done twice unchanged; unknown 404', (select (garden_unmatched_done((select id from garden_lookup_unmatched where staff_name = 'Fern'), 'Josh')->'body'->>'unchanged')::boolean
  and (garden_unmatched_done(999999, 'Josh')->>'http') = '404'));
update garden_lookup_unmatched set done_at = now() - interval '20 days' where staff_name = 'Fern';
select pg_temp.chk('done more than 14 days ago drops off the list', (select jsonb_array_length(garden_unmatched_list()) = 1));
-- privileges and bucket
select pg_temp.chk('anon/authenticated cannot execute garden_*', (select count(*) = 0 from pg_proc p where p.proname like 'garden\_%'
  and (has_function_privilege('anon', p.oid, 'execute') or has_function_privilege('authenticated', p.oid, 'execute'))));
select pg_temp.chk('anon/authenticated cannot read garden tables', (select not (has_table_privilege('anon', 'garden_lookup_unmatched', 'select')
  or has_table_privilege('authenticated', 'garden_lookup_media', 'select') or has_table_privilege('anon', 'garden_lookup_sizes', 'insert'))));
select pg_temp.chk('functions are security definer with search_path', (select bool_and(prosecdef and proconfig is not null) from pg_proc where proname like 'garden\_%'));
select pg_temp.chk('bucket private, 5 MB, images only', (select not public and file_size_limit = 5242880 and allowed_mime_types = array['image/jpeg', 'image/png', 'image/webp'] from storage.buckets where id = 'garden-lookup'));
select pg_temp.chk('nothing outside garden_* written', (select count(*) = 92 from square_variation_identity));

do $done$ declare r jsonb; begin
  select jsonb_build_object('passed', count(*) filter (where ok), 'failed', count(*) filter (where not ok),
    'failures', coalesce(jsonb_agg(name) filter (where not ok), '[]'::jsonb)) into r from t_res;
  raise exception 'GL-RESULTS %', r;
end $done$;
