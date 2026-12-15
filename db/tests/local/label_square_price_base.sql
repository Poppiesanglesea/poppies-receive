-- Minimal local schema for 20261231_label_square_price (synthetic data only). Column types as the migration guard expects.
create table if not exists public.function_backup (id bigint generated always as identity, label text, fn_name text, signature text, definition text, created_at timestamptz default now());
create table public.stock_items (id bigint primary key, name text, count_unit text);
create table public.square_variation_identity (variation_id text primary key, item_id text, item_name text, variation_name text, sku text, upc text,
  price numeric, live boolean, is_archived boolean, vendor_infos jsonb, reporting_category_id text, synced_at timestamptz);
create table public.square_sync_map (stock_item_id bigint primary key, square_variation_id text, square_item_name text, sync_price boolean, sync_inventory boolean);
create table public.new_stock_lines (id bigint generated always as identity primary key, receipt_id uuid, line_no integer, status text, square_variation_id text, stock_item_id bigint);
-- shift_handover stand-in: the real one decides which receipts are listed; this returns a fixed list.
create table public.test_handover (data jsonb);
create function public.shift_handover() returns jsonb language sql stable as $$ select data from public.test_handover $$;
