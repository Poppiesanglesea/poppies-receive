-- Extra tables owner_home reads, shaped like live but empty. DISPOSABLE PostgreSQL only.
alter table delivery_tasks add column if not exists created_at timestamptz default now(), add column if not exists supplier text, add column if not exists invoice_number text,
  add column if not exists invoice_date date, add column if not exists stock_item_id bigint, add column if not exists info jsonb;
drop table if exists delivery_receipts cascade;
create table delivery_receipts (id uuid primary key default gen_random_uuid(), is_fixture boolean not null default false, created_at timestamptz not null default now());
create table new_stock_lines (id bigserial primary key, receipt_id uuid references delivery_receipts, status text);
create table v_new_stock_awaiting_price (line_id bigint);
create table v_retail_awaiting_price (stock_item_id bigint);
create table v_ingest_unmatched_open (id bigint, department text);
create function canonical_department(text) returns text language sql immutable as $$ select case when $1 is null or $1 = '' then null else $1 end $$;
create function delivery_job_age_days(timestamptz, timestamptz) returns int language sql immutable as $$ select ($2 at time zone 'Australia/Melbourne')::date - ($1 at time zone 'Australia/Melbourne')::date $$;
create function delivery_aged_jobs(p_days int default 4, p_now timestamptz default now()) returns jsonb language sql stable as $$
  select jsonb_build_object('total', count(*)) from delivery_tasks t where status = 'open' and kind in ('tag', 'count') and delivery_job_age_days(created_at, p_now) >= p_days $$;
create table labour_shifts_api (deputy_id bigserial primary key, employee_name text, area text, cal_date date, start_time timestamptz, end_time timestamptz, total_time numeric,
  is_leave boolean, discarded boolean, is_in_progress boolean, time_approved boolean);
create table labour_daily (cal_date date, area text, hours numeric, cost numeric, primary key (cal_date, area));
create table deputy_sync_runs (id bigserial primary key, finished_at timestamptz, status text);
create table square_poll_log (id bigserial primary key, ran_at timestamptz, status text, partial boolean, dry_run boolean);
create table xero_sync_state (entity text primary key, last_ok_at timestamptz);
create table v_xero_stock_purchases_daily (cal_date date, department text, amount_net numeric);
create schema reporting;
create table reporting.refresh_log (id bigserial primary key, refreshed_at timestamptz);
create table reporting.mv_daily_sales_dept (cal_date date, department text, revenue_ex_gst numeric);
create table reporting.mv_weekly_dept_pnl (week_start date, week_end date, department text, revenue_ex_gst numeric, costed_revenue numeric, theoretical_cogs_costed numeric);
