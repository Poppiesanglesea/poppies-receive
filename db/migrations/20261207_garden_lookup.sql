-- garden_lookup — Garden pots and ornaments lookup for the Find tab's Garden chip (Part 2).
-- 5 Dec 2026. STATUS: APPLIED to production 5 Dec 2026 (~11:58 pm Melbourne) on Josh's yes, as migration 20261205125807 garden_lookup.
-- Handover: docs/handover-2026-12-05-garden-lookup.md
-- Tests: db/tests/run_garden_lookup_local.sh (disposable PostgreSQL 16+; never production).
--
-- Read-only to Square: nothing here writes to Square, stock, prices, invoices or the ledger. Products, prices, SKUs
-- and archiving come from the existing Square mirror (square_variation_identity + square_categories), so new items
-- and price changes show up on the next Square sync with no work here.
--
-- What it does
--  * garden_lookup_sizes: cm per Square variation (diameter x height, measured across the top). Seeded from Josh's
--    supplier size list (5 Dec 2026), matched by exact SKU. Unknown sizes are stored as unknown (both cm null).
--  * garden_lookup_media: photos kept in the private Storage bucket 'garden-lookup' (product tile, colour, shop photo).
--    variation_id null = the product photo. Removing a photo only stamps removed_at; the file stays in Storage.
--  * garden_lookup_settings: exclude (item or variation id), category_override (item id -> Pots/Ornaments), colour_word
--    (supplier colour name -> plain words staff would type).
--  * garden_lookup_unmatched: "Can't find it" reports (photo required), reviewed by Josh; op_id makes a re-send safe.
--  * Functions (SECURITY DEFINER, service_role only): garden_catalogue(), garden_media_add(), garden_media_remove(),
--    garden_unmatched_add(), garden_unmatched_list(), garden_unmatched_done().
--  * Storage: creates the private bucket 'garden-lookup' (5 MB per file, jpeg/png/webp). Served only through signed
--    links made by the delivery-app Edge function.
-- Mutations on apply: four new tables (+ seed rows in sizes and settings), six functions, one private bucket.
-- No existing table, row or function changes.
-- Rollback: db/rollback/20261207_garden_lookup_rollback.sql

do $guard$ begin
  if to_regclass('public.garden_lookup_sizes') is not null or to_regclass('public.garden_lookup_media') is not null
     or to_regclass('public.garden_lookup_settings') is not null or to_regclass('public.garden_lookup_unmatched') is not null then
    raise exception 'garden_lookup refused: already applied (garden_lookup_* exists). Roll it back first to re-apply.';
  end if;
  if to_regclass('public.square_variation_identity') is null or to_regclass('public.square_categories') is null then
    raise exception 'garden_lookup refused: the Square mirror tables are missing';
  end if;
  if to_regclass('storage.buckets') is null then
    raise exception 'garden_lookup refused: storage.buckets is missing';
  end if;
  if exists (select 1 from storage.buckets where id = 'garden-lookup') then
    raise exception 'garden_lookup refused: bucket garden-lookup already exists';
  end if;
end $guard$;

-- 1. tables -----------------------------------------------------------------------------------------------------------
create table public.garden_lookup_sizes (
  variation_id text primary key,
  diameter_cm numeric check (diameter_cm is null or (diameter_cm > 0 and diameter_cm < 500)),
  height_cm numeric check (height_cm is null or (height_cm > 0 and height_cm < 500)),
  source text not null check (length(source) between 1 and 200),
  checked_on date not null
);
comment on table public.garden_lookup_sizes is 'Garden lookup: cm per Square variation (diameter across the top x height). Both null = checked, size unknown.';

create table public.garden_lookup_media (
  id bigint generated always as identity primary key,
  item_id text not null,
  variation_id text,
  kind text not null check (kind in ('product', 'colour', 'shop')),
  storage_path text not null check (length(storage_path) between 1 and 300 and storage_path !~ '\.\.'),
  source text check (source is null or length(source) <= 200),
  added_by text check (added_by is null or length(added_by) <= 40),
  added_at timestamptz not null default now(),
  removed_at timestamptz,
  removed_by text check (removed_by is null or length(removed_by) <= 40),
  check (kind = 'product' or variation_id is not null)
);
create unique index garden_lookup_media_path_var on public.garden_lookup_media (storage_path, coalesce(variation_id, ''));
create index garden_lookup_media_item on public.garden_lookup_media (item_id) where removed_at is null;
comment on table public.garden_lookup_media is 'Garden lookup photos in Storage bucket garden-lookup. variation_id null = product photo. One colour photo can cover several variations (one row each).';

create table public.garden_lookup_settings (
  id bigint generated always as identity primary key,
  kind text not null check (kind in ('exclude', 'category_override', 'colour_word')),
  key text not null check (length(key) between 1 and 200),
  value text check (value is null or length(value) <= 300),
  note text check (note is null or length(note) <= 300),
  unique (kind, key),
  check (kind <> 'category_override' or value in ('Pots', 'Ornaments')),
  check (kind <> 'colour_word' or (value is not null and key = lower(key)))
);
comment on table public.garden_lookup_settings is 'Garden lookup settings: exclude (item/variation id), category_override (item id -> Pots/Ornaments), colour_word (lower-case supplier colour name -> plain words).';

create table public.garden_lookup_unmatched (
  id bigint generated always as identity primary key,
  op_id uuid not null unique,
  photo_path text not null check (length(photo_path) between 1 and 300 and photo_path !~ '\.\.'),
  note text check (note is null or length(note) <= 300),
  charged numeric check (charged is null or (charged >= 0 and charged < 10000)),
  closest_variation_id text,
  staff_name text not null check (length(staff_name) between 1 and 40),
  created_at timestamptz not null default now(),
  done_at timestamptz,
  done_by text check (done_by is null or length(done_by) <= 40)
);
create index garden_lookup_unmatched_open on public.garden_lookup_unmatched (created_at desc) where done_at is null;
comment on table public.garden_lookup_unmatched is 'Garden lookup "Can''t find it" reports from staff, reviewed by Josh (Done tick).';

alter table public.garden_lookup_sizes enable row level security;
alter table public.garden_lookup_media enable row level security;
alter table public.garden_lookup_settings enable row level security;
alter table public.garden_lookup_unmatched enable row level security;
revoke all on public.garden_lookup_sizes, public.garden_lookup_media, public.garden_lookup_settings, public.garden_lookup_unmatched from anon, authenticated;
grant all on public.garden_lookup_sizes, public.garden_lookup_media, public.garden_lookup_settings, public.garden_lookup_unmatched to service_role;

-- 2. seed: settings ---------------------------------------------------------------------------------------------------
-- Old no-SKU duplicates (also archived in Square today; excluded here too so they never come back).
insert into public.garden_lookup_settings (kind, key, value, note) values
  ('exclude', 'EFRBI2OMFCIL42I5IFJNJHLM', 'Alfresco - Bee Wire on Stick Large', 'old no-SKU duplicate'),
  ('exclude', 'W7F4CDJRUFDDQH66YCN23WG2', 'Alfresco - Bee Wire on Stick Medium', 'old no-SKU duplicate'),
  ('exclude', 'AHGJXKTTUAYYGXAGFHSMOFVW', 'Alfresco - Bee Wire on Stick Small', 'old no-SKU duplicate'),
  ('exclude', 'QH7YRPWHIP7QAUCLNR2ILLJY', 'Alfresco - Bowl Stone Deep Large', 'old no-SKU duplicate'),
  ('exclude', '6A6NYKSHYK7WA32TF7XANEYW', 'Alfresco - Bowl Stone Deep Medium', 'old no-SKU duplicate'),
  ('exclude', '54ZEJQ6OESK5PJWNDUEJWDZ2', 'Alfresco - Echidna Large Rust (old)', 'old no-SKU duplicate'),
  ('category_override', 'REQNN4DDPM6VDJ5S5FK7KMHK', 'Pots', 'Alfresco - Pot Terracotta Aged Mixed 17cm: filed under Ornaments in Square');
-- Colour words are loaded separately (20261207_garden_lookup_02_colour_words.sql) once Josh has settled them.

-- 3. seed: sizes (Josh's supplier size list, 5 Dec 2026). Matched by exact SKU to ONE live, non-archived variation;
-- refuses if any SKU matches none or more than one. Null cm = size unknown (Swan Planter, Natural Dark Brown).
create temporary table garden_size_seed (sku text primary key, d numeric, h numeric) on commit drop;
insert into garden_size_seed (sku, d, h) values
  ('32430-L', 23, 23),
  ('32430-M', 18, 18),
  ('32430-S', 15, 15),
  ('32447-L', 23, 23),
  ('32447-M', 18, 18),
  ('32447-S', 15, 15),
  ('29034-L', 22, 23),
  ('29034-M', 20, 21.5),
  ('29034-S', 18, 20),
  ('32102-L', 23, 20),
  ('32102-M', 19, 16),
  ('32102-S', 15, 13),
  ('32423-L', 18, 18),
  ('32423-S', 15, 15),
  ('32072-L', null, null),
  ('32072-S', null, null),
  ('32119-L', 14.5, 13.5),
  ('32119-S', 11, 10),
  ('28839-L', 23, 23),
  ('28839-M', 18, 18),
  ('28839-S', 15, 15),
  ('PR2617-CH-L', 36, 35),
  ('PR2617-CH-M', 29, 27),
  ('PR2617-CH-S', 21, 21),
  ('PR2617-GR-L', 36, 35),
  ('PR2617-GR-M', 29, 27),
  ('PR2617-GR-S', 21, 21),
  ('PR2617-GY-L', 36, 35),
  ('PR2617-GY-M', 29, 27),
  ('PR2617-GY-S', 21, 21),
  ('PR2617-RD-L', 36, 35),
  ('PR2617-RD-M', 29, 27),
  ('PR2617-RD-S', 21, 21),
  ('NO2603-AT-L', 50, 43),
  ('NO2603-AT-M', 32, 28),
  ('NO2603-AT-S', 21, 18),
  ('CL2537SM-BLK', 19, 15),
  ('CL2537SM-CY', 19, 15),
  ('CL261004-GRN', 16.5, 16.5),
  ('CL261004-RSE', 16.5, 16.5),
  ('CL261004-SND', 16.5, 16.5),
  ('CL262007', 17.5, 15),
  ('PR2021-BL-L', 37, 30),
  ('PR2021-BL-M', 28, 22),
  ('PR2021-BL-S', 20, 17),
  ('PR2021-BL-XL', 44, 36),
  ('PR2021-GR-L', 37, 30),
  ('PR2021-GR-M', 28, 22),
  ('PR2021-GR-S', 20, 17),
  ('PR2021-GR-XL', 44, 36),
  ('PR2021-YE-L', 37, 30),
  ('PR2021-YE-M', 28, 22),
  ('PR2021-YE-S', 20, 17),
  ('PR2021-YE-XL', 44, 36),
  ('CL262010-GRN', 15.5, 16),
  ('CL262010-RED', 15.5, 16),
  ('CL262010-WHT', 15.5, 16),
  ('MS12044-ATMG-L', 44, 44),
  ('MS12044-ATMG-M', 34, 34),
  ('MS12044-ATMG-S', 26, 26),
  ('MS12044-ATMG-XL', 54, 54),
  ('PA66-L', 40, 18),
  ('PA66-M', 34, 15),
  ('PA66-S', 28, 13),
  ('PA66-XL', 51, 22),
  ('PR2022-BL-L', 36, 37),
  ('PR2022-BL-M', 30, 31),
  ('PR2022-BL-S', 24, 26),
  ('PR2022-BL-XL', 44, 42),
  ('PR2022-GR-L', 36, 37),
  ('PR2022-GR-M', 30, 31),
  ('PR2022-GR-S', 24, 26),
  ('PR2022-GR-XL', 44, 42),
  ('PR2022-YE-L', 36, 37),
  ('PR2022-YE-M', 30, 31),
  ('PR2022-YE-S', 24, 26),
  ('PR2022-YE-XL', 44, 42),
  ('FEA0056', null, null),
  ('CL262006-M', 26, 21),
  ('CL262006-S', 17.5, 15.5),
  ('UL2603-BG-L', 44, 44),
  ('UL2603-BG-M', 32, 32),
  ('UL2603-BG-S', 22, 22),
  ('UL2603-GR-L', 44, 44),
  ('UL2603-GR-M', 32, 32),
  ('UL2603-GR-S', 22, 22);
do $sizes$ declare bad text; begin
  select string_agg(s.sku || ' (' || coalesce(n.c, 0) || ' matches)', ', ') into bad
    from garden_size_seed s
    left join (select sku, count(*) c from public.square_variation_identity where live and not coalesce(is_archived, false) group by sku) n on n.sku = s.sku
   where coalesce(n.c, 0) <> 1;
  if bad is not null then raise exception 'garden_lookup refused: size list SKUs not matching exactly one live variation: %', bad; end if;
end $sizes$;
insert into public.garden_lookup_sizes (variation_id, diameter_cm, height_cm, source, checked_on)
select v.variation_id, s.d, s.h,
       case when s.d is null then 'Josh size list 5 Dec 2026: size unknown' else 'Josh size list 5 Dec 2026 (supplier sizes)' end,
       date '2026-12-05'
  from garden_size_seed s join public.square_variation_identity v on v.sku = s.sku and v.live and not coalesce(v.is_archived, false);

-- 4. storage: one private bucket, served only through signed links from the Edge function -----------------------------
insert into storage.buckets (id, name, public, file_size_limit, allowed_mime_types)
values ('garden-lookup', 'garden-lookup', false, 5242880, array['image/jpeg', 'image/png', 'image/webp']);

-- 5. functions --------------------------------------------------------------------------------------------------------
-- The whole Garden catalogue in one read: live, non-archived variations under Garden > Pots / Garden > Ornaments,
-- minus exclusions, with group overrides, sizes, photos (not removed) and colour words. Shaping (colour/size split,
-- ranges, search) is done in the Edge function and the page.
create function public.garden_catalogue() returns jsonb
language sql stable security definer set search_path = public, pg_temp as $fn$
  with v as (
    select v.variation_id, v.item_id, v.item_name, v.variation_name, v.sku, v.price,
           coalesce(o.value, case c.path_text when 'Garden > Pots' then 'Pots' else 'Ornaments' end) as grp,
           s.diameter_cm, s.height_cm
      from square_variation_identity v
      join square_categories c on c.square_category_id = v.reporting_category_id and not coalesce(c.is_deleted, false)
      left join garden_lookup_settings o on o.kind = 'category_override' and o.key = v.item_id
      left join garden_lookup_sizes s on s.variation_id = v.variation_id
     where c.path_text in ('Garden > Pots', 'Garden > Ornaments')
       and v.live and not coalesce(v.is_archived, false)
       and not exists (select 1 from garden_lookup_settings x where x.kind = 'exclude' and x.key in (v.variation_id, v.item_id))
  )
  select jsonb_build_object(
    'synced_at', (select max(synced_at) from square_variation_identity),
    'variations', coalesce((select jsonb_agg(jsonb_build_object('variation_id', variation_id, 'item_id', item_id, 'item_name', item_name,
        'variation_name', variation_name, 'sku', sku, 'price', price, 'group', grp, 'diameter_cm', diameter_cm, 'height_cm', height_cm)
        order by item_name, sku) from v), '[]'::jsonb),
    'media', coalesce((select jsonb_agg(jsonb_build_object('id', m.id, 'item_id', m.item_id, 'variation_id', m.variation_id, 'kind', m.kind,
        'storage_path', m.storage_path, 'added_by', m.added_by, 'added_at', m.added_at) order by m.added_at desc, m.id desc)
        from garden_lookup_media m where m.removed_at is null and m.item_id in (select item_id from v)), '[]'::jsonb),
    'colour_words', coalesce((select jsonb_object_agg(key, value) from garden_lookup_settings where kind = 'colour_word'), '{}'::jsonb));
$fn$;

-- Record a photo already uploaded to Storage. A re-send of the same path returns the existing row (no duplicate).
create function public.garden_media_add(p_item_id text, p_variation_id text, p_kind text, p_path text, p_source text, p_by text)
returns jsonb language plpgsql security definer set search_path = public, pg_temp as $fn$
declare r garden_lookup_media; begin
  if p_kind not in ('product', 'colour', 'shop') then
    return jsonb_build_object('http', 400, 'body', jsonb_build_object('ok', false, 'code', 'invalid', 'error', 'Unknown photo kind.'));
  end if;
  if p_kind <> 'product' and p_variation_id is null then
    return jsonb_build_object('http', 400, 'body', jsonb_build_object('ok', false, 'code', 'invalid', 'error', 'Pick the colour first.'));
  end if;
  if not exists (select 1 from square_variation_identity v join square_categories c on c.square_category_id = v.reporting_category_id
                  where v.item_id = p_item_id and (p_variation_id is null or v.variation_id = p_variation_id)
                    and c.path_text in ('Garden > Pots', 'Garden > Ornaments')) then
    return jsonb_build_object('http', 404, 'body', jsonb_build_object('ok', false, 'code', 'not_found', 'error', 'That product isn''t in the Garden list.'));
  end if;
  insert into garden_lookup_media (item_id, variation_id, kind, storage_path, source, added_by)
  values (p_item_id, p_variation_id, p_kind, p_path, left(p_source, 200), left(p_by, 40))
  on conflict (storage_path, coalesce(variation_id, '')) do nothing returning * into r;
  if r.id is null then
    select * into r from garden_lookup_media where storage_path = p_path and coalesce(variation_id, '') = coalesce(p_variation_id, '');
    return jsonb_build_object('http', 200, 'body', jsonb_build_object('ok', true, 'replayed', true, 'id', r.id));
  end if;
  return jsonb_build_object('http', 200, 'body', jsonb_build_object('ok', true, 'id', r.id));
end $fn$;

-- Josh removes a photo: stamped, not deleted (the file stays in Storage). Removing twice is a no-op.
create function public.garden_media_remove(p_id bigint, p_by text) returns jsonb
language plpgsql security definer set search_path = public, pg_temp as $fn$
declare n int; begin
  update garden_lookup_media set removed_at = now(), removed_by = left(p_by, 40) where id = p_id and removed_at is null;
  get diagnostics n = row_count;
  if n = 0 and not exists (select 1 from garden_lookup_media where id = p_id) then
    return jsonb_build_object('http', 404, 'body', jsonb_build_object('ok', false, 'code', 'not_found', 'error', 'Photo not found.'));
  end if;
  return jsonb_build_object('http', 200, 'body', jsonb_build_object('ok', true, 'unchanged', n = 0));
end $fn$;

create function public.garden_unmatched_json(u garden_lookup_unmatched) returns jsonb
language sql stable security definer set search_path = public, pg_temp as $fn$
  select jsonb_build_object('id', u.id, 'photo_path', u.photo_path, 'note', u.note, 'charged', u.charged,
    'closest_variation_id', u.closest_variation_id, 'closest_name',
    (select v.item_name || coalesce(' — ' || nullif(v.variation_name, 'Regular'), '') || coalesce(' (' || v.sku || ')', '')
       from square_variation_identity v where v.variation_id = u.closest_variation_id),
    'staff_name', u.staff_name, 'created_at', u.created_at, 'done_at', u.done_at, 'done_by', u.done_by);
$fn$;

-- A "Can't find it" report. The photo is uploaded first; the same op_id returns the saved report (no duplicate).
create function public.garden_unmatched_add(p_op_id uuid, p_photo_path text, p_note text, p_charged numeric, p_closest text, p_staff text)
returns jsonb language plpgsql security definer set search_path = public, pg_temp as $fn$
declare u garden_lookup_unmatched; begin
  if p_op_id is null or coalesce(p_photo_path, '') = '' then
    return jsonb_build_object('http', 400, 'body', jsonb_build_object('ok', false, 'code', 'invalid', 'error', 'Take a photo first.'));
  end if;
  if coalesce(trim(p_staff), '') = '' then
    return jsonb_build_object('http', 400, 'body', jsonb_build_object('ok', false, 'code', 'invalid', 'error', 'Pick your name first.'));
  end if;
  if p_charged is not null and (p_charged < 0 or p_charged >= 10000) then
    return jsonb_build_object('http', 400, 'body', jsonb_build_object('ok', false, 'code', 'invalid', 'error', 'What was charged isn''t a valid amount.'));
  end if;
  if p_closest is not null and not exists (select 1 from square_variation_identity where variation_id = p_closest) then
    return jsonb_build_object('http', 400, 'body', jsonb_build_object('ok', false, 'code', 'invalid', 'error', 'Pick the closest item again.'));
  end if;
  insert into garden_lookup_unmatched (op_id, photo_path, note, charged, closest_variation_id, staff_name)
  values (p_op_id, p_photo_path, nullif(left(trim(p_note), 300), ''), p_charged, p_closest, left(trim(p_staff), 40))
  on conflict (op_id) do nothing returning * into u;
  if u.id is null then
    select * into u from garden_lookup_unmatched where op_id = p_op_id;
    return jsonb_build_object('http', 200, 'body', jsonb_build_object('ok', true, 'replayed', true, 'report', garden_unmatched_json(u)));
  end if;
  return jsonb_build_object('http', 200, 'body', jsonb_build_object('ok', true, 'report', garden_unmatched_json(u)));
end $fn$;

-- Josh's review list: open reports and those ticked Done in the last 14 days, newest first.
create function public.garden_unmatched_list() returns jsonb
language sql stable security definer set search_path = public, pg_temp as $fn$
  select coalesce(jsonb_agg(garden_unmatched_json(u) order by u.created_at desc, u.id desc), '[]'::jsonb)
    from (select * from garden_lookup_unmatched where done_at is null or done_at > now() - interval '14 days'
           order by created_at desc, id desc limit 300) u;
$fn$;

create function public.garden_unmatched_done(p_id bigint, p_by text) returns jsonb
language plpgsql security definer set search_path = public, pg_temp as $fn$
declare u garden_lookup_unmatched; begin
  update garden_lookup_unmatched set done_at = now(), done_by = left(p_by, 40) where id = p_id and done_at is null returning * into u;
  if u.id is null then
    select * into u from garden_lookup_unmatched where id = p_id;
    if u.id is null then return jsonb_build_object('http', 404, 'body', jsonb_build_object('ok', false, 'code', 'not_found', 'error', 'Report not found.')); end if;
    return jsonb_build_object('http', 200, 'body', jsonb_build_object('ok', true, 'unchanged', true, 'report', garden_unmatched_json(u)));
  end if;
  return jsonb_build_object('http', 200, 'body', jsonb_build_object('ok', true, 'report', garden_unmatched_json(u)));
end $fn$;

revoke all on function public.garden_catalogue(), public.garden_media_add(text, text, text, text, text, text),
  public.garden_media_remove(bigint, text), public.garden_unmatched_json(public.garden_lookup_unmatched),
  public.garden_unmatched_add(uuid, text, text, numeric, text, text), public.garden_unmatched_list(),
  public.garden_unmatched_done(bigint, text) from public, anon, authenticated;
grant execute on function public.garden_catalogue(), public.garden_media_add(text, text, text, text, text, text),
  public.garden_media_remove(bigint, text), public.garden_unmatched_json(public.garden_lookup_unmatched),
  public.garden_unmatched_add(uuid, text, text, numeric, text, text), public.garden_unmatched_list(),
  public.garden_unmatched_done(bigint, text) to service_role;
