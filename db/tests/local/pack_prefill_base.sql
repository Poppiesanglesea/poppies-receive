-- Minimal stand-ins for the live objects delivery_retail_line_json touches (pack prefill test only, synthetic data).
create table app_config (key text primary key, value text);
create table function_backup (id bigint generated always as identity, label text, fn_name text, signature text, definition text, created_at timestamptz default now());
create table stock_items (id bigint primary key, name text);
create table ingest_unmatched (id bigint primary key, supplier text, description text, unit_price numeric, qty numeric, unit text,
  resolved_at timestamptz, sku text, department text);
create table delivery_retail_answers (unmatched_id bigint, action text, by_name text, created_at timestamptz, units int, stock_item_id bigint,
  name text, barcode text, no_barcode boolean, reason text, confirmed text[], receipt_id bigint, setup_mode text, promoted_at timestamptz);
create table delivery_receipts (id bigint, setup_status text);
create table new_stock_lines (receipt_id bigint, line_no int, status text, note text);
create table supplier_catalogue_items (id bigint generated always as identity primary key, supplier_name text, sku text, units_per_carton numeric,
  unit_cost_ex_gst numeric, carton_cost_ex_gst numeric, captured_at timestamptz);
create index sci_lsku_idx on supplier_catalogue_items (lower(sku));
create function canonical_supplier(p text) returns text language sql stable as $$ select lower(btrim(p)) $$;
create function canonical_department(p text) returns text language sql stable as $$ select p $$;
create function delivery_retail_candidates(p bigint) returns jsonb language sql stable as $$ select '[]'::jsonb $$;
create function delivery_retail_printed_pack(p text) returns integer language sql immutable as $$
  select nullif((regexp_match(p, '\((\d{1,3})\)\s*$'))[1]::int, 0) $$;
do $r$ begin create role anon; exception when duplicate_object then null; end $r$;
do $r$ begin create role authenticated; exception when duplicate_object then null; end $r$;
do $r$ begin create role service_role; exception when duplicate_object then null; end $r$;
