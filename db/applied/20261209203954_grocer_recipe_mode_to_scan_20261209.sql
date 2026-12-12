-- RECORD ONLY: applied directly to the live database as Supabase migration 20261209203954 (grocer_recipe_mode_to_scan_20261209).
-- Copied verbatim from supabase_migrations.schema_migrations on 10 Dec 2026. Do not re-run.

-- Josh approved 9 Dec 2026: 30 active Grocer shelf items wrongly set to inventory_mode 'recipe' (column default) -> 'scan'.
-- None are used in recipes or prep. Rollback: update stock_items s set inventory_mode = b.inventory_mode from _inventory_mode_before_20261209 b where b.id = s.id;
create table if not exists public._inventory_mode_before_20261209 as
select id, name, inventory_mode, now() as saved_at from public.stock_items
where id in (125,128,273,274,275,276,277,278,279,280,281,282,283,284,285,286,382,390,397,441,442,446,447,450,454,456,457,458,460,461);
alter table public._inventory_mode_before_20261209 enable row level security;
comment on table public._inventory_mode_before_20261209 is 'Rollback for grocer_recipe_mode_to_scan_20261209 (Josh, 9 Dec 2026). Drop after 9 Jan 2027.';
update public.stock_items set inventory_mode = 'scan'
where id in (125,128,273,274,275,276,277,278,279,280,281,282,283,284,285,286,382,390,397,441,442,446,447,450,454,456,457,458,460,461)
  and inventory_mode = 'recipe' and department = 'Grocer';
