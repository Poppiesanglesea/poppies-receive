-- Local base for db/tests/run_garden_lookup_local.sh (5 Dec 2026). Structure only, synthetic rows. NEVER run against production.
-- square_variation_identity / square_categories carry the production columns (information_schema, 5 Dec 2026).
-- storage.buckets / storage.objects are minimal stand-ins with the columns the migration and rollback use.
do $$ begin
  if not exists (select 1 from pg_roles where rolname = 'anon') then create role anon nologin; end if;
  if not exists (select 1 from pg_roles where rolname = 'authenticated') then create role authenticated nologin; end if;
  if not exists (select 1 from pg_roles where rolname = 'service_role') then create role service_role nologin bypassrls; end if;
end $$;
alter default privileges in schema public grant all on tables to anon, authenticated, service_role;
alter default privileges in schema public grant all on functions to anon, authenticated, service_role;
grant usage on schema public to anon, authenticated, service_role;

create schema storage;
create table storage.buckets (id text primary key, name text not null, owner uuid, created_at timestamptz default now(), updated_at timestamptz default now(),
  public boolean default false, avif_autodetection boolean default false, file_size_limit bigint, allowed_mime_types text[], owner_id text);
create table storage.objects (id uuid primary key default gen_random_uuid(), bucket_id text references storage.buckets(id), name text);
insert into storage.buckets (id, name) values ('delivery-photos', 'delivery-photos');

create table public.square_categories (square_category_id text primary key, name text, parent_id text, root_id text, department_id integer,
  category_type text, is_top_level boolean, level integer, path_text text, is_deleted boolean, synced_at timestamptz);
create table public.square_variation_identity (variation_id text primary key, item_id text, item_name text, variation_name text, sku text, upc text,
  price numeric, live boolean, is_archived boolean, vendor_infos jsonb, reporting_category_id text, synced_at timestamptz);
insert into public.square_categories (square_category_id, name, path_text, is_deleted) values
  ('CAT_POTS', 'Pots', 'Garden > Pots', false), ('CAT_ORN', 'Ornaments', 'Garden > Ornaments', false),
  ('CAT_GROCER', 'Fruit', 'Grocer > Fruit', false);
-- Every SKU of the size list, one live variation each (synthetic names and prices)
insert into public.square_variation_identity (variation_id, item_id, item_name, variation_name, sku, price, live, is_archived, reporting_category_id) values
('VSEED000', 'ISEED-32430', 'Seed pot 32430', 'Seed 32430-L', '32430-L', 10, true, false, 'CAT_POTS'),
('VSEED001', 'ISEED-32430', 'Seed pot 32430', 'Seed 32430-M', '32430-M', 10, true, false, 'CAT_POTS'),
('VSEED002', 'ISEED-32430', 'Seed pot 32430', 'Seed 32430-S', '32430-S', 10, true, false, 'CAT_POTS'),
('VSEED003', 'ISEED-32447', 'Seed pot 32447', 'Seed 32447-L', '32447-L', 10, true, false, 'CAT_POTS'),
('VSEED004', 'ISEED-32447', 'Seed pot 32447', 'Seed 32447-M', '32447-M', 10, true, false, 'CAT_POTS'),
('VSEED005', 'ISEED-32447', 'Seed pot 32447', 'Seed 32447-S', '32447-S', 10, true, false, 'CAT_POTS'),
('VSEED006', 'ISEED-29034', 'Seed pot 29034', 'Seed 29034-L', '29034-L', 10, true, false, 'CAT_POTS'),
('VSEED007', 'ISEED-29034', 'Seed pot 29034', 'Seed 29034-M', '29034-M', 10, true, false, 'CAT_POTS'),
('VSEED008', 'ISEED-29034', 'Seed pot 29034', 'Seed 29034-S', '29034-S', 10, true, false, 'CAT_POTS'),
('VSEED009', 'ISEED-32102', 'Seed pot 32102', 'Seed 32102-L', '32102-L', 10, true, false, 'CAT_POTS'),
('VSEED010', 'ISEED-32102', 'Seed pot 32102', 'Seed 32102-M', '32102-M', 10, true, false, 'CAT_POTS'),
('VSEED011', 'ISEED-32102', 'Seed pot 32102', 'Seed 32102-S', '32102-S', 10, true, false, 'CAT_POTS'),
('VSEED012', 'ISEED-32423', 'Seed pot 32423', 'Seed 32423-L', '32423-L', 10, true, false, 'CAT_POTS'),
('VSEED013', 'ISEED-32423', 'Seed pot 32423', 'Seed 32423-S', '32423-S', 10, true, false, 'CAT_POTS'),
('VSEED014', 'ISEED-32072', 'Seed pot 32072', 'Seed 32072-L', '32072-L', 10, true, false, 'CAT_POTS'),
('VSEED015', 'ISEED-32072', 'Seed pot 32072', 'Seed 32072-S', '32072-S', 10, true, false, 'CAT_POTS'),
('VSEED016', 'ISEED-32119', 'Seed pot 32119', 'Seed 32119-L', '32119-L', 10, true, false, 'CAT_POTS'),
('VSEED017', 'ISEED-32119', 'Seed pot 32119', 'Seed 32119-S', '32119-S', 10, true, false, 'CAT_POTS'),
('VSEED018', 'ISEED-28839', 'Seed pot 28839', 'Seed 28839-L', '28839-L', 10, true, false, 'CAT_POTS'),
('VSEED019', 'ISEED-28839', 'Seed pot 28839', 'Seed 28839-M', '28839-M', 10, true, false, 'CAT_POTS'),
('VSEED020', 'ISEED-28839', 'Seed pot 28839', 'Seed 28839-S', '28839-S', 10, true, false, 'CAT_POTS'),
('VSEED021', 'ISEED-PR2617-CH', 'Seed pot PR2617-CH', 'Seed PR2617-CH-L', 'PR2617-CH-L', 10, true, false, 'CAT_POTS'),
('VSEED022', 'ISEED-PR2617-CH', 'Seed pot PR2617-CH', 'Seed PR2617-CH-M', 'PR2617-CH-M', 10, true, false, 'CAT_POTS'),
('VSEED023', 'ISEED-PR2617-CH', 'Seed pot PR2617-CH', 'Seed PR2617-CH-S', 'PR2617-CH-S', 10, true, false, 'CAT_POTS'),
('VSEED024', 'ISEED-PR2617-GR', 'Seed pot PR2617-GR', 'Seed PR2617-GR-L', 'PR2617-GR-L', 10, true, false, 'CAT_POTS'),
('VSEED025', 'ISEED-PR2617-GR', 'Seed pot PR2617-GR', 'Seed PR2617-GR-M', 'PR2617-GR-M', 10, true, false, 'CAT_POTS'),
('VSEED026', 'ISEED-PR2617-GR', 'Seed pot PR2617-GR', 'Seed PR2617-GR-S', 'PR2617-GR-S', 10, true, false, 'CAT_POTS'),
('VSEED027', 'ISEED-PR2617-GY', 'Seed pot PR2617-GY', 'Seed PR2617-GY-L', 'PR2617-GY-L', 10, true, false, 'CAT_POTS'),
('VSEED028', 'ISEED-PR2617-GY', 'Seed pot PR2617-GY', 'Seed PR2617-GY-M', 'PR2617-GY-M', 10, true, false, 'CAT_POTS'),
('VSEED029', 'ISEED-PR2617-GY', 'Seed pot PR2617-GY', 'Seed PR2617-GY-S', 'PR2617-GY-S', 10, true, false, 'CAT_POTS'),
('VSEED030', 'ISEED-PR2617-RD', 'Seed pot PR2617-RD', 'Seed PR2617-RD-L', 'PR2617-RD-L', 10, true, false, 'CAT_POTS'),
('VSEED031', 'ISEED-PR2617-RD', 'Seed pot PR2617-RD', 'Seed PR2617-RD-M', 'PR2617-RD-M', 10, true, false, 'CAT_POTS'),
('VSEED032', 'ISEED-PR2617-RD', 'Seed pot PR2617-RD', 'Seed PR2617-RD-S', 'PR2617-RD-S', 10, true, false, 'CAT_POTS'),
('VSEED033', 'ISEED-NO2603-AT', 'Seed pot NO2603-AT', 'Seed NO2603-AT-L', 'NO2603-AT-L', 10, true, false, 'CAT_POTS'),
('VSEED034', 'ISEED-NO2603-AT', 'Seed pot NO2603-AT', 'Seed NO2603-AT-M', 'NO2603-AT-M', 10, true, false, 'CAT_POTS'),
('VSEED035', 'ISEED-NO2603-AT', 'Seed pot NO2603-AT', 'Seed NO2603-AT-S', 'NO2603-AT-S', 10, true, false, 'CAT_POTS'),
('VSEED036', 'ISEED-CL2537SM-BLK', 'Seed pot CL2537SM-BLK', 'Seed CL2537SM-BLK', 'CL2537SM-BLK', 10, true, false, 'CAT_POTS'),
('VSEED037', 'ISEED-CL2537SM-CY', 'Seed pot CL2537SM-CY', 'Seed CL2537SM-CY', 'CL2537SM-CY', 10, true, false, 'CAT_POTS'),
('VSEED038', 'ISEED-CL261004-GRN', 'Seed pot CL261004-GRN', 'Seed CL261004-GRN', 'CL261004-GRN', 10, true, false, 'CAT_POTS'),
('VSEED039', 'ISEED-CL261004-RSE', 'Seed pot CL261004-RSE', 'Seed CL261004-RSE', 'CL261004-RSE', 10, true, false, 'CAT_POTS'),
('VSEED040', 'ISEED-CL261004-SND', 'Seed pot CL261004-SND', 'Seed CL261004-SND', 'CL261004-SND', 10, true, false, 'CAT_POTS'),
('VSEED041', 'ISEED-CL262007', 'Seed pot CL262007', 'Seed CL262007', 'CL262007', 10, true, false, 'CAT_POTS'),
('VSEED042', 'ISEED-PR2021-BL', 'Seed pot PR2021-BL', 'Seed PR2021-BL-L', 'PR2021-BL-L', 10, true, false, 'CAT_POTS'),
('VSEED043', 'ISEED-PR2021-BL', 'Seed pot PR2021-BL', 'Seed PR2021-BL-M', 'PR2021-BL-M', 10, true, false, 'CAT_POTS'),
('VSEED044', 'ISEED-PR2021-BL', 'Seed pot PR2021-BL', 'Seed PR2021-BL-S', 'PR2021-BL-S', 10, true, false, 'CAT_POTS'),
('VSEED045', 'ISEED-PR2021-BL', 'Seed pot PR2021-BL', 'Seed PR2021-BL-XL', 'PR2021-BL-XL', 10, true, false, 'CAT_POTS'),
('VSEED046', 'ISEED-PR2021-GR', 'Seed pot PR2021-GR', 'Seed PR2021-GR-L', 'PR2021-GR-L', 10, true, false, 'CAT_POTS'),
('VSEED047', 'ISEED-PR2021-GR', 'Seed pot PR2021-GR', 'Seed PR2021-GR-M', 'PR2021-GR-M', 10, true, false, 'CAT_POTS'),
('VSEED048', 'ISEED-PR2021-GR', 'Seed pot PR2021-GR', 'Seed PR2021-GR-S', 'PR2021-GR-S', 10, true, false, 'CAT_POTS'),
('VSEED049', 'ISEED-PR2021-GR', 'Seed pot PR2021-GR', 'Seed PR2021-GR-XL', 'PR2021-GR-XL', 10, true, false, 'CAT_POTS'),
('VSEED050', 'ISEED-PR2021-YE', 'Seed pot PR2021-YE', 'Seed PR2021-YE-L', 'PR2021-YE-L', 10, true, false, 'CAT_POTS'),
('VSEED051', 'ISEED-PR2021-YE', 'Seed pot PR2021-YE', 'Seed PR2021-YE-M', 'PR2021-YE-M', 10, true, false, 'CAT_POTS'),
('VSEED052', 'ISEED-PR2021-YE', 'Seed pot PR2021-YE', 'Seed PR2021-YE-S', 'PR2021-YE-S', 10, true, false, 'CAT_POTS'),
('VSEED053', 'ISEED-PR2021-YE', 'Seed pot PR2021-YE', 'Seed PR2021-YE-XL', 'PR2021-YE-XL', 10, true, false, 'CAT_POTS'),
('VSEED054', 'ISEED-CL262010-GRN', 'Seed pot CL262010-GRN', 'Seed CL262010-GRN', 'CL262010-GRN', 10, true, false, 'CAT_POTS'),
('VSEED055', 'ISEED-CL262010-RED', 'Seed pot CL262010-RED', 'Seed CL262010-RED', 'CL262010-RED', 10, true, false, 'CAT_POTS'),
('VSEED056', 'ISEED-CL262010-WHT', 'Seed pot CL262010-WHT', 'Seed CL262010-WHT', 'CL262010-WHT', 10, true, false, 'CAT_POTS'),
('VSEED057', 'ISEED-MS12044-ATMG', 'Seed pot MS12044-ATMG', 'Seed MS12044-ATMG-L', 'MS12044-ATMG-L', 10, true, false, 'CAT_POTS'),
('VSEED058', 'ISEED-MS12044-ATMG', 'Seed pot MS12044-ATMG', 'Seed MS12044-ATMG-M', 'MS12044-ATMG-M', 10, true, false, 'CAT_POTS'),
('VSEED059', 'ISEED-MS12044-ATMG', 'Seed pot MS12044-ATMG', 'Seed MS12044-ATMG-S', 'MS12044-ATMG-S', 10, true, false, 'CAT_POTS'),
('VSEED060', 'ISEED-MS12044-ATMG', 'Seed pot MS12044-ATMG', 'Seed MS12044-ATMG-XL', 'MS12044-ATMG-XL', 10, true, false, 'CAT_POTS'),
('VSEED061', 'ISEED-PA66', 'Seed pot PA66', 'Seed PA66-L', 'PA66-L', 10, true, false, 'CAT_POTS'),
('VSEED062', 'ISEED-PA66', 'Seed pot PA66', 'Seed PA66-M', 'PA66-M', 10, true, false, 'CAT_POTS'),
('VSEED063', 'ISEED-PA66', 'Seed pot PA66', 'Seed PA66-S', 'PA66-S', 10, true, false, 'CAT_POTS'),
('VSEED064', 'ISEED-PA66', 'Seed pot PA66', 'Seed PA66-XL', 'PA66-XL', 10, true, false, 'CAT_POTS'),
('VSEED065', 'ISEED-PR2022-BL', 'Seed pot PR2022-BL', 'Seed PR2022-BL-L', 'PR2022-BL-L', 10, true, false, 'CAT_POTS'),
('VSEED066', 'ISEED-PR2022-BL', 'Seed pot PR2022-BL', 'Seed PR2022-BL-M', 'PR2022-BL-M', 10, true, false, 'CAT_POTS'),
('VSEED067', 'ISEED-PR2022-BL', 'Seed pot PR2022-BL', 'Seed PR2022-BL-S', 'PR2022-BL-S', 10, true, false, 'CAT_POTS'),
('VSEED068', 'ISEED-PR2022-BL', 'Seed pot PR2022-BL', 'Seed PR2022-BL-XL', 'PR2022-BL-XL', 10, true, false, 'CAT_POTS'),
('VSEED069', 'ISEED-PR2022-GR', 'Seed pot PR2022-GR', 'Seed PR2022-GR-L', 'PR2022-GR-L', 10, true, false, 'CAT_POTS'),
('VSEED070', 'ISEED-PR2022-GR', 'Seed pot PR2022-GR', 'Seed PR2022-GR-M', 'PR2022-GR-M', 10, true, false, 'CAT_POTS'),
('VSEED071', 'ISEED-PR2022-GR', 'Seed pot PR2022-GR', 'Seed PR2022-GR-S', 'PR2022-GR-S', 10, true, false, 'CAT_POTS'),
('VSEED072', 'ISEED-PR2022-GR', 'Seed pot PR2022-GR', 'Seed PR2022-GR-XL', 'PR2022-GR-XL', 10, true, false, 'CAT_POTS'),
('VSEED073', 'ISEED-PR2022-YE', 'Seed pot PR2022-YE', 'Seed PR2022-YE-L', 'PR2022-YE-L', 10, true, false, 'CAT_POTS'),
('VSEED074', 'ISEED-PR2022-YE', 'Seed pot PR2022-YE', 'Seed PR2022-YE-M', 'PR2022-YE-M', 10, true, false, 'CAT_POTS'),
('VSEED075', 'ISEED-PR2022-YE', 'Seed pot PR2022-YE', 'Seed PR2022-YE-S', 'PR2022-YE-S', 10, true, false, 'CAT_POTS'),
('VSEED076', 'ISEED-PR2022-YE', 'Seed pot PR2022-YE', 'Seed PR2022-YE-XL', 'PR2022-YE-XL', 10, true, false, 'CAT_POTS'),
('VSEED077', 'ISEED-FEA0056', 'Seed pot FEA0056', 'Seed FEA0056', 'FEA0056', 10, true, false, 'CAT_POTS'),
('VSEED078', 'ISEED-CL262006', 'Seed pot CL262006', 'Seed CL262006-M', 'CL262006-M', 10, true, false, 'CAT_POTS'),
('VSEED079', 'ISEED-CL262006', 'Seed pot CL262006', 'Seed CL262006-S', 'CL262006-S', 10, true, false, 'CAT_POTS'),
('VSEED080', 'ISEED-UL2603-BG', 'Seed pot UL2603-BG', 'Seed UL2603-BG-L', 'UL2603-BG-L', 10, true, false, 'CAT_POTS'),
('VSEED081', 'ISEED-UL2603-BG', 'Seed pot UL2603-BG', 'Seed UL2603-BG-M', 'UL2603-BG-M', 10, true, false, 'CAT_POTS'),
('VSEED082', 'ISEED-UL2603-BG', 'Seed pot UL2603-BG', 'Seed UL2603-BG-S', 'UL2603-BG-S', 10, true, false, 'CAT_POTS'),
('VSEED083', 'ISEED-UL2603-GR', 'Seed pot UL2603-GR', 'Seed UL2603-GR-L', 'UL2603-GR-L', 10, true, false, 'CAT_POTS'),
('VSEED084', 'ISEED-UL2603-GR', 'Seed pot UL2603-GR', 'Seed UL2603-GR-M', 'UL2603-GR-M', 10, true, false, 'CAT_POTS'),
('VSEED085', 'ISEED-UL2603-GR', 'Seed pot UL2603-GR', 'Seed UL2603-GR-S', 'UL2603-GR-S', 10, true, false, 'CAT_POTS');
-- Items the settings refer to, plus test items
insert into public.square_variation_identity (variation_id, item_id, item_name, variation_name, sku, price, live, is_archived, reporting_category_id, synced_at) values
  ('V_BEE_OLD', 'EFRBI2OMFCIL42I5IFJNJHLM', 'Alfresco - Bee Wire on Stick Large', 'Regular', null, 5.5, true, false, 'CAT_ORN', '2026-12-05 12:40+11'),
  ('V_TERRA', 'REQNN4DDPM6VDJ5S5FK7KMHK', 'Alfresco - Pot Terracotta Aged Mixed 17cm', 'Regular', '26934', 24.9, true, false, 'CAT_ORN', '2026-12-05 12:40+11'),
  ('V_DUCK', 'I_DUCK', 'Alfresco - Duck Tall Test', 'Large', '99001-L', 34.9, true, false, 'CAT_ORN', '2026-12-05 12:40+11'),
  ('V_ARCH', 'I_DUCK', 'Alfresco - Duck Tall Test', 'Small', '99001-S', 19.9, true, true, 'CAT_ORN', '2026-12-05 12:40+11'),
  ('V_DEAD', 'I_DUCK', 'Alfresco - Duck Tall Test', 'Medium', '99001-M', 29.9, false, false, 'CAT_ORN', '2026-12-05 12:40+11'),
  ('V_APPLE', 'I_APPLE', 'Apples', 'Regular', 'APL', 5, true, false, 'CAT_GROCER', '2026-12-05 12:40+11');
