-- Rollback for 20270113_lock_parked_prices_backup.sql: puts back the state seen 18 Dec 2026 (not recommended).
alter table public.supplier_prices_parked_cleared_20261212 disable row level security;
grant truncate, references, trigger on table public.supplier_prices_parked_cleared_20261212 to anon, authenticated;
