-- Minimal stand-in for the live pricing tables (columns as live, 17 Dec 2026) for 20270110_half_tag_custom_price.
do $r$ begin create role anon; create role authenticated; create role service_role; exception when duplicate_object then null; end $r$;
create table delivery_tasks (id bigserial primary key, source_id text, kind text, status text default 'open', stock_item_id bigint,
  square_variation_id text, info jsonb default '{}', price_mode text, proposal_id bigint, apply_state text, claim_token uuid);
create table retail_price_proposal (id bigserial primary key, stock_item_id bigint, status text default 'authorised', parts jsonb default '[]');
create table price_apply_op (id bigserial primary key, proposal_id bigint references retail_price_proposal(id), task_id bigint references delivery_tasks(id),
  stock_item_id bigint, square_variation_id text, role text check (role in ('main','part')), label jsonb default '{}', expected_cents int,
  expect_unpriced boolean default false, target_cents int, gen int default 0,
  state text default 'ready' check (state in ('ready','blocked','applying','applied','ambiguous','failed','conflict','skipped','superseded')),
  claim_token uuid, claimed_at timestamptz, attempts int default 0, last_result jsonb, created_at timestamptz default now(), updated_at timestamptz default now(),
  check (state in ('blocked','skipped','superseded') or expected_cents is not null or expect_unpriced), unique (proposal_id, square_variation_id));
create table price_apply_audit (id bigserial primary key, task_id bigint, proposal_id bigint, op_id bigint, idem_key text, source_id text, stock_item_id bigint,
  square_variation_id text, expected_old numeric, new_price numeric, square_before jsonb, square_after jsonb, outcome text, by text, at timestamptz default now());
create table square_sync_map (stock_item_id bigint, retail_category text);
create function price_item_lock(p_stock_item_id bigint) returns void language sql set search_path to 'public'
as $$ select pg_advisory_xact_lock(726101, (p_stock_item_id % 2147483647)::int) $$;
create function price_guard_applies(p_item bigint) returns boolean language sql stable set search_path to 'public', 'pg_temp'
as $$ select exists (select 1 from square_sync_map m where m.stock_item_id = p_item and m.retail_category = 'Produce') $$;
create function price_op_key(p_op_id bigint, p_gen integer) returns text language sql immutable set search_path to 'public', 'pg_temp'
as $$ select 'poppies-op-' || p_op_id || '-g' || p_gen $$;
-- stand-in list with the live half/quarter object text (the live function has this exactly once, checked 17 Dec 2026)
create function delivery_tasks_list() returns jsonb language sql stable set search_path to 'public'
as $$ select coalesce(jsonb_agg(jsonb_build_object('op', o.id, 'name', o.label->>'name', 'per', o.label->>'per', 'old', round(o.expected_cents / 100.0, 2), 'new', round(o.target_cents / 100.0, 2), 'state', o.state) order by o.id), '[]') from price_apply_op o where o.role = 'part' $$;

-- Cauliflower (as live job 279): whole applied 5.70, half ready 4.00 -> 3.15
insert into square_sync_map values (1855, 'Produce'), (77, 'Bakery');
insert into retail_price_proposal (id, stock_item_id, parts) values (474, 1855, '[{"variation":"HALF","from":4.00,"to":3.15,"name":"Cauliflower Half – Organic"}]'),
  (500, 77, '[]'), (501, 1855, '[]');
insert into delivery_tasks (id, source_id, kind, stock_item_id, price_mode, proposal_id, apply_state)
values (279, 'src1', 'tag', 1855, 'apply_on_confirm', 474, 'partial'), (300, 'src2', 'tag', 77, 'apply_on_confirm', 500, 'ready');
insert into price_apply_op (id, proposal_id, task_id, stock_item_id, square_variation_id, role, label, expected_cents, target_cents, state) values
 (50, 474, 279, 1855, 'WHOLE', 'main', '{"name":"Cauliflower Whole – Organic"}', 750, 570, 'applied'),
 (51, 474, 279, 1855, 'HALF', 'part', '{"name":"Cauliflower Half – Organic","per":"each"}', 400, 315, 'ready'),
 (60, 500, 300, 77, 'BREADHALF', 'part', '{"name":"Loaf Half"}', 300, 350, 'ready');
