-- lock_supplier_prices_parked_cleared_20261212 — RLS on + remove leftover anon/authenticated grants. 18 Dec 2026.
-- Josh, 18 Dec: "Go ahead with all suggestions and security fix".
-- Found by the front desk run (row level security off). Checked live before the change: 153 rows, RLS off,
--   0 policies, anon and authenticated held TRUNCATE/TRIGGER/REFERENCES (RLS does not stop TRUNCATE).
-- It is a 12 Dec backup table; nothing reads it through the REST API. postgres and service_role bypass RLS.
-- Applied live 18 Dec 2026 ~4:42 pm Melbourne as migration lock_supplier_prices_parked_cleared_20261212;
--   checked after: RLS on, 0 anon/authenticated grants, 153 rows kept. This file is the repo record.
-- Rollback: db/rollback/20270113_lock_parked_prices_backup_rollback.sql

do $lock$
begin
  if to_regclass('public.supplier_prices_parked_cleared_20261212') is not null then
    alter table public.supplier_prices_parked_cleared_20261212 enable row level security;
    revoke all on table public.supplier_prices_parked_cleared_20261212 from anon, authenticated;
  end if;
end $lock$;
