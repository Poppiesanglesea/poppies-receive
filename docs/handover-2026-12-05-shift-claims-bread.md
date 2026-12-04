# Staff pilots and Dench bread helper — 5 Dec 2026

Public repo: technical outcomes only. Branch `staff-pilots-bread-helper`, PR #32. **Staged, not deployed.** Codex owns deployment and the independent checks.
Nothing here orders, emails a supplier, posts to a ledger, or changes Square, stock, prices or invoices.

## What it adds
1. **This shift** (staff tile on Home). The page builds a handover from live rows, so staff type nothing. It shows:
   - still to do: open count jobs, open shelf-tag jobs, new products ready to label (set up since yesterday and not waiting for a price), and Running low items not yet ordered;
   - Running low items already on order;
   - open supplier claims;
   - done today (Melbourne day): counts saved (who, when, set-up outcome), shelf tags changed, and Running low items that arrived.
   - Read-only: `shift_handover()`.
2. **Short/damaged claims**, a pilot running 5–18 Dec 2026 (Melbourne dates).
   - **Reporting:** from a delivery in Recent deliveries, staff tap **Short/damaged** on a real invoice line. They enter how many arrived and how many are missing or damaged; the server checks both against the invoiced qty. An evidence note is optional.
   - **Who can do what:** staff report and add notes. Josh can mark a claim replacement due or credit received, and can close it.
   - **Closing:** needs an evidence note, enforced in the Edge, the function and the table check.
   - **Duplicates and retries:** one open claim per line and kind. Each save carries an op_id, so a lost reply can be re-sent without saving twice.
   - **Costs:** Josh sees the invoice value of the affected qty. Staff replies never include it.
   - **Writes:** only `supplier_claims`, `supplier_claim_events` and `supplier_claim_ops`.
   - **After 18 Dec:** reporting closes. Open claims, notes and status changes keep working until each claim is closed.
3. **Dench bread order** (Josh only). Pick a delivery weekday; the screen shows each product's quantities for that weekday over the last 8 weeks, with the median as the usual amount.
   - **Delivery dates:** the date of a docket photo linked to the invoice (`delivery_receipts.pdf_source_id`) where one exists, otherwise the invoice date. The screen says which applies to each delivery. Live data today has no linked photos, so every date is the invoice date, and the screen says so.
   - **What's left out (and listed on screen):** future-dated invoices (by invoice date, even when an earlier docket photo would date the delivery; counted in `future_ignored`), non-invoice lines, Delivery/fee lines and non-bread lines (gingerbread, biscuits, cookies, cakes, brownies).
   - **Products:** kept apart by their invoiced name, so pack sizes stay separate. Only spacing and dashes are normalised.
   - **Flags:** few deliveries, occasional, varies a lot, more than one name. A Friday standing-order note appears when Friday is selected.
   - **Adjustments:** left over and sold out early (+1) per product, and Josh can type his own number.
   - **Holiday review:** fixed-date holidays within 3 days (Christmas, Boxing Day, New Year, Australia Day, Anzac Day). Moveable and substitute holidays aren't checked, and the screen says so.
   - **Nothing is sent.** Copy gives a plain list for Josh to send himself if he wants to change the order.

## Deployment requirements (exact)
Order: **SQL, then Edge, then merge** (GitHub Pages serves `index.html` from main; the new tiles call the new routes).

### SQL
- File: `db/migrations/20261205_shift_claims_bread.sql` (sha-256 `a23c50cff3cc70d0570406f7ee569c1fd9c9c80fc530c10690d40126cc3c2994`). Apply as one transaction.
- **Requires (its guard checks):**
  - tables/views `invoice_lines`, `delivery_tasks`, `delivery_receipts`, `v_order_requests`, `v_new_stock_awaiting_price`, `supplier_schedules`;
  - functions `order_request_json(bigint)` and `order_staff_ok(text)` (ordering_v1_01);
  - the existing unique index `invoice_lines (source_id, line_no)`.
  - It refuses to run twice.
- **Creates:**
  - tables `supplier_claims`, `supplier_claim_events`, `supplier_claim_ops` (RLS on, no anon/authenticated access);
  - functions `claim_pilot(timestamptz)`, `claim_json(bigint,boolean)`, `claim_reply(integer,jsonb)`, `claim_report(uuid,text,integer,text,numeric,numeric,text,text,boolean,timestamptz)`, `claim_update(uuid,bigint,text,text,text,boolean,timestamptz)`, `claim_list(boolean,timestamptz)`, `shift_handover(timestamptz)`, `bread_order_helper(text,integer,date,integer)`.
  - Every function is SECURITY DEFINER and service_role only.
  - Nothing existing is changed: no function replaced, no row written, no cron job, no secret, no env var.
- **Not done here:** `delivery_app_selfcheck` is not patched to cover the new functions. If you want them covered, extend it separately.
- **Post-apply checks (read-only):**
  - `select shift_handover();`
  - `select claim_list(false);`
  - `select bread_order_helper('Dench', 5, (now() at time zone 'Australia/Melbourne')::date, 8);`
  - `select delivery_app_selfcheck();` (expect ok)
  - check that anon/authenticated have no execute on `claim_%`, `shift_handover` or `bread_order_helper`.
- **Rollback:** `db/rollback/20261205_shift_claims_bread_rollback.sql` (sha-256 `157d8ee38a6c86e445fbf3b6f95128ba635c0d1bf666e13c6081f4769c3ca217`). It drops the functions. Empty claim tables are dropped; tables holding claims are renamed `*_archived`, so no evidence is lost.

### Edge `delivery-app` v27
- **Files:** deploy exactly the 8 files in `supabase/functions/delivery-app/MANIFEST.json`: `index.ts auth.ts receipts.ts tags.ts retail.ts ordering.ts recent.ts pilots.ts`.
  - `pilots.ts` is new; only `index.ts` changed among the rest.
  - Build `delivery-app v27 2026-12-05 staff-pilots`.
- **Verify:** `node scripts/check-edge.mjs --live '<GET /health body>'`.
- **New routes:**
  - device key: `GET /shift`, `GET /claims`, `POST /claims`, `POST /claims/:id`;
  - owner key: `GET /owner/bread-helper?weekday=1..7[&weeks=2..26]` (supplier fixed to `Dench`, today = Melbourne date).
- **Config:** no new secrets or env vars. Staff names come from `app_config.delivery_staff_names`, as before.
- **Rollback:** redeploy the v26 files from main `a02ee45`.

## Evidence (local, synthetic data)
- SQL: `PGHOST=/tmp PGPORT=54329 PGUSER=postgres db/tests/run_shift_claims_bread_local.sh` on disposable PostgreSQL 16.
  - Test 75/75 (one transaction, rolled back), including the regression from the 4 Dec review: a future-dated invoice with an earlier docket photo is left out and counted (red on f00728c, green now).
  - Re-run refused; clean rollback; rollback archives claims and evidence; re-apply; privileges.
  - Two-session op_id race: one claim, same answer for both; a second op on the same line and kind is refused.
- Read-only dry run of the bread helper's query on live data (Dench, Fri, today 4 Dec 2026; no function created, nothing written):
  - 7 Friday deliveries, all dated by invoice date; 1 future-dated invoice ignored.
  - Delivery and gingerbread lines left out.
  - GF Precinct spelling variants merged (flagged); the two English Muffin packs kept apart.
- Node: `node --experimental-strip-types --test test/*.test.mjs` 294/294 (new: `test/pilots-edge.test.mjs`, `test/pilots-ui.test.mjs`). `node scripts/check-edge.mjs` ok.
- Chromium smoke tests at 820×1180 with touch, every request answered in-page:
  - `scripts/smoke-pilots.mjs` 9/9 (clock fixed at Sun 6 Dec 10:30 Melbourne);
  - `scripts/smoke-staff.mjs` 14/14;
  - `scripts/smoke-ordering.mjs` 11/11.
  - No request reached a production service.

## Not covered
A physical iPad in Safari; the real database and Edge (until Codex deploys); Victorian moveable public holidays; Dench's actual standing-order quantities (not recorded anywhere, so not shown).
