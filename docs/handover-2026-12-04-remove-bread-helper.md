# Remove the Dench bread order helper — 4 Dec 2026

Josh, 4 Dec 2026: remove the bread order feature ("not going to get benefit from it"). This shift and short/damaged claims stay exactly as they are.

## What changes
- **Page (`index.html`):** the **Dench bread order** button and its screen are gone. The Josh-only row keeps café lines, products waiting for a price, orders due today, supplier calendar and supplier claims.
- **Edge `delivery-app` v28** (`delivery-app v28 2026-12-04 no-bread-helper`): `GET /owner/bread-helper` removed. `pilots.ts` keeps only `/shift` and `/claims`; `index.ts` no longer imports the owner route. The same 8 files as v27 (MANIFEST.json).
- **SQL `db/migrations/20261206_drop_bread_helper.sql`:** drops `public.bread_order_helper(text,integer,date,integer)` only. It was read-only and wrote nothing, so no data is lost. Guarded: refuses if the function is already gone or 20261205 isn't fully applied; plain `drop` (no cascade). Live check before apply: nothing depends on it (no views, functions or cron jobs).
- **Rollback:** `db/rollback/20261206_drop_bread_helper_rollback.sql` recreates the function with the identical body (service_role only); then redeploy Edge v27 from `ac79ddd` and revert the page if the feature is wanted back.

## Order
Page and Edge v28 first (so nothing calls the function), then the SQL.

## Evidence (local)
- SQL: `db/tests/run_shift_claims_bread_local.sh` all OK: 75/75 plus the drop checks (bread function gone, the 7 shift/claim functions untouched and still answering, re-run refused, rollback restores an identical body with service_role only, 20261205 rollback still works after the drop).
- Node: 290/290 (bread tests replaced by checks that the button, screen, route and exports are gone). `node scripts/check-edge.mjs` ok.
- Chromium smokes at 820×1180: pilots 9/9 (owner sees no bread button), staff 14/14, ordering 11/11.
