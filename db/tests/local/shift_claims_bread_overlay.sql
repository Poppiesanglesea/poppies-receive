-- Test-only overlay for db/tests/run_shift_claims_bread_local.sh. NEVER run against production.
-- Runs after tests/local/ordering_base.sql + migrations/20261130_ordering_v1_01.sql. Gives delivery_tasks and
-- delivery_receipts the production columns this migration reads (structure only, no business data) and a fixture for
-- v_new_stock_awaiting_price (FIXTURE: production derives it from Square prices; tests fill awaiting_fixture directly).
alter table delivery_tasks add column supplier text, add column invoice_number text, add column invoice_date date,
  add column department text, add column info jsonb, add column done_by text, add column done_at timestamptz,
  add column answer jsonb, add column created_at timestamptz default now();
drop table delivery_receipts;
create table delivery_receipts (id uuid primary key default gen_random_uuid(), source_id text, supplier text, department text,
  status text, setup_status text, origin text, is_fixture boolean default false, pdf_source_id text,
  created_at timestamptz default now(), submitted_at timestamptz);
create table awaiting_fixture (receipt_id uuid, line_id bigint);
create view v_new_stock_awaiting_price as select receipt_id, line_id from awaiting_fixture;
