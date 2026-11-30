# Supplier ordering v1: handover, 30 Nov 2026

Public repo: technical outcomes only. Supplier terms, prices and the schedule prefill stay in the restricted project record.

## Live status (30 Nov 2026, from Codex's rollout receipts on PR #23)
**Rolled out.** Josh approved apply, deploy and merge. Codex was the single operator, about 20:33–20:37 AEDT.
This supersedes the "staged" wording further down: those sections record how the build was reviewed.

The facts below are quoted from Codex's receipts on PR #23: [rollout receipt, 20:37 AEDT](https://github.com/Poppiesanglesea/poppies-receive/pull/23#issuecomment-7274470427) and [post-rollout verification, 20:43 AEDT](https://github.com/Poppiesanglesea/poppies-receive/pull/23#issuecomment-7274588238). They were not re-queried for this update.

| Step | Status | Evidence (Codex) |
|---|---|---|
| Migration `ordering_v1_01` applied (from 03c0ce3) | Done | Preflight clean. After apply: `delivery_app_selfcheck()` ok, no anon/authenticated privilege violations, and the exact post-migration selfcheck backup matches |
| Order-sheet snapshot | Done | Initial build 230 lines (metadata count = actual count, about 12 s). Cron `order-sheet-snapshot` `*/20 * * * *` active. **First scheduled run succeeded at 20:40 AEDT** (about 14 s), and metadata advanced |
| Edge `delivery-app` v25 deployed | Done | ACTIVE, `verify_jwt=false` kept (auth is in the function). All 6 files match the manifest byte for byte. `/health` passed `check-edge.mjs --live` |
| Live route smoke | 7/7 | Unauthenticated 401; staff list and search read; device key on the owner board 403; owner board and calendar read; malformed add 400 before any save. Temporary credentials removed |
| PR #23 merged | Done | Expected-head guard; merge commit `eca82354377275fd67ac0220dffe90daa627bc55` |
| GitHub Pages | Done | Serves `index.html` matching the reviewed commit (SHA-256 `09f659a4…f97e76f`). https://poppiesanglesea.github.io/poppies-receive/ |
| Live staff add (Running low, Chrome) | **Verified** | A clearly labelled free-text smoke-test request was submitted through the live page |
| Cancel of that test request | **Verified at database level only** | Cancelled through `order_request_set_status` (audit history kept); the live Running low list then showed empty |
| Calendar fields | Empty | No calendar values entered; no order requests remain open |

### Still unverified (needs Josh, or an owner-key device)
1. **Owner screens in a live browser.** Owner UI interactions were not verified in this rollout. To check:
   - "Orders due today": cards, countdown, Copy order, and the **On order / Cancel buttons**;
   - the Today/Tomorrow toggle, including a cancelled request leaving the board;
   - the "Supplier calendar" editor, including a save.

   Codex's Chrome session had staff access only. Claude Code has no owner browser session either (this container can't reach the live site).
2. **The physical iPad in Safari:**
   - add a clearly labelled Running low item, then cancel it from the owner board;
   - the camera barcode scanner (permission and scanning);
   - Copy order (iOS clipboard permission, with the text-box fallback);
   - the layout at iPad size in WebKit. The synthetic smoke test used Chromium only.
3. **Calendar data.** Until order days are set, the board shows no supplier cards; staff requests still appear under "not ordering today".
   - The prefill review list is kept in the restricted record: private repo `Poppiesanglesea/Poppie-s-build`, branch `claude/supplier-ordering-v1-wkixo4`, file `ordering/calendar-prefill-review-2026-11-30.md`. Its contents stay out of this public repo.
   - Each entry needs Josh's review. Some cut-offs, for example one quoted in another time zone, are marked unresolved until the source wording is checked.

No further apply, deploy or merge is needed for v1.

### Follow-up staged 30 Nov (branch `delivery-detail-2026-12`; not applied or deployed)
Josh decided on 30 Nov: the Running low list gets "Got it" and "Cancel", on his device only; delivery details hide costs from staff.
- **Running low list.** On the owner device each request has **Got it** (received) and **Cancel**. These use the existing owner route, so no database or Edge change is needed for this part. Staff see no buttons, and the server refuses them anyway.
- **Delivery details.** Tapping an invoice row under Recent deliveries opens its retail lines: as invoiced, qty and unit, status, and the booked product.
  - Costs appear on the owner device only. The Edge rebuilds the reply from an allowlist of fields, so staff replies never carry cost fields or raw invoice data.
  - This needs migration `20261130_delivery_invoice_lines` (read-only function) and Edge v26 (`recent.ts`).
  - Rollout order: migration, then Edge, then merge the page.

### Original build record
Built on branch `ordering-v1-2026-12` (PR #23) and reviewed by Codex. The sections below were written while it was staged.

Ordering is suggest-only. Nothing in v1 places an order, emails a supplier, changes Square, stock, prices or invoices.

## What is staged
- **Migration** `db/migrations/20261130_ordering_v1_01.sql`, with rollback `db/rollback/20261130_ordering_v1_01_rollback.sql`.
  - `supplier_schedules`: nine new nullable columns with checks: `order_days`, `cutoff_local` (Melbourne wall-clock),
    `delivery_days`, `order_channel` (ordermentum, portal, email, excel_form, phone, rep, other), `order_target`,
    `standing_order`, `standing_order_note`, `departments`, `schedule_confirmed_on`.
    - No defaults, so no row is written on apply and unknown stays null.
    - Existing columns are unchanged.
  - New table `order_request_add_ops` (rev 2): op_id replay for "already on the list" answers.
  - New table `order_requests` (staff "Running low"). Either `stock_item_id` or `free_text` is required.
    - `supplier` comes from the newest `supplier_product_map` row; it can be overridden.
    - `requested_by` must be in `app_config.delivery_staff_names`; the database checks this as well as the Edge.
    - `op_id` is unique; `op_body` tells a replay apart from a reuse of the same op_id with different details.
  - New table `order_request_ops`: op_id replay for owner status changes.
  - New view `v_order_requests` with the effective status (auto-close, below).
  - New tables `order_sheet_snapshot` / `order_sheet_snapshot_meta` plus `order_sheet_refresh()`, and pg_cron job
    `order-sheet-snapshot` every 20 minutes (sets its own 2-minute statement timeout). The migration fills the snapshot once.
  - RPCs, all `order_*`, SECURITY DEFINER like `delivery_*`, execute for service_role only:
    - `order_request_add(body, op_id, by)`;
    - `order_request_list_open([supplier])`;
    - `order_request_set_status(id, status, op_id, by)`;
    - `order_item_search(q)`: active items, name words in any order, or the barcode of the linked Square variation;
    - `order_due_today([date], [now])`;
    - `order_schedule_list()`;
    - `order_schedule_upsert(supplier, body)`.
    - Helpers: `order_staff_ok`, `order_supplier_name`, `order_item_supplier`, `order_request_json`, `order_weekday`.
  - `delivery_app_selfcheck` now also covers `order\_%` functions. It also checks that anon cannot read `order_requests`,
    `order_request_ops`, `v_order_requests` and `supplier_schedules`.
    - This is an anchored, asserted patch; the backup label is `pre-ordering-v1-2026-11-30`.
  - Guarded: it refuses to re-run, refuses if a new column already exists, and refuses if a table it reads is missing.
- **Edge** build `delivery-app v25 2026-11-30 ordering-v1`. `ordering.ts` is new; `index.ts` gains the routes;
  `MANIFEST.json` and `scripts/check-edge.mjs` now include `ordering.ts`.

  | Route | Key | RPC |
  |---|---|---|
  | `POST /order-requests` | device | `order_request_add` (op_id, staff name) |
  | `GET /order-requests` | device | `order_request_list_open` (+ staff names, owner flag) |
  | `GET /order-items/search?q=` | device | `order_item_search` |
  | `GET /owner/due-today[?date=YYYY-MM-DD]` | owner | `order_due_today` + `order_request_list_open` (requests for suppliers not due) |
  | `POST /owner/order-requests/:id/status` | owner | `order_request_set_status` (op_id; actor "Josh") |
  | `GET /owner/supplier-schedules` | owner | `order_schedule_list` |
  | `POST /owner/supplier-schedules` | owner | `order_schedule_upsert` (calendar fields only) |

  - Auth reuses `auth.ts`: owner routes sit behind the existing `/owner` check, and `orderOwnerRoute` also refuses without the owner flag.
  - Errors follow `retail.ts`:
    - a config read failure is 503;
    - a failed read is 500, never an empty success;
    - a failed or lost write is 503 `uncertain`, and re-sending the same op_id replays the stored answer.
  - Schedule saves set values, so re-sending one is safe.
- **Page** `index.html`:
  - Home has a large "Running low" button. Flow: type or scan, tap the product (or "Not listed?"), optional "how many left" and note, then tap your name, which saves.
    - "Already on the list" shows who added it and when, without saving again.
    - The list below is grouped by supplier.
  - Owner only, "Orders due today", with a Today/Tomorrow toggle. There is one card per supplier, ordered by cut-off: still open first, then no cut-off, then closed.
    - Each card has a countdown that refreshes every 30 s on the iPad, the method and target, the minimum (marked unconfirmed when it is), and a basket estimate from lines with a known value.
    - Lines are order-sheet suggestions merged with staff requests, tagged Suggested/Staff.
    - Hold reasons are shown in full, and purchase-history lines carry "check the count".
    - Manual-retail lines with no request fold into "Check shelves — manual lines (n)". They are still listed when opened.
    - Each request has On order / Cancel buttons.
    - − / + quantity nudges stay client-side and are not saved.
    - "Copy order" puts a plain-text order on the clipboard, or in a text box where the clipboard isn't allowed.
    - Requests for suppliers not ordering that day are listed under the cards.
  - Owner only, "Supplier calendar": every regular supplier (`suppliers.ad_hoc = false`). Missing fields are orange, there is a "Missing only" filter, and editing uses day toggles, a time field, a method list, the target, departments, standing order and "confirmed".
    - A schedule row that matches no regular supplier is flagged "no supplier match".

## Rev 2, 30 Nov (after Codex review of a2e5dec)
1. **Rollback guard is exact.** The migration records the patched `delivery_app_selfcheck` as `post-ordering-v1-2026-11-30`.
   The rollback restores the backup only while the live definition equals that record byte for byte. Any later edit, including one that keeps the `order_` check, makes it refuse.
   - Local test: a later edit that keeps the predicate is refused, and the edit is kept.
2. **"Already on the list" answers are stored per op_id** in the new table `order_request_add_ops` (op_id, normalised input, request). New helper `order_request_replay`.
   - A retry after the request closes replays the first answer and creates no new row.
   - Reusing that op_id with other details is `op_conflict`.
   - The rollback drops this table, or archives it with the requests.
3. **Copy order keeps unquantified staff requests.** A line with an open staff request and no quantity chosen is copied as "qty to confirm", whether it is staff-only or merged with a held suggestion. A quantity Josh set to 0 on purpose leaves it out.
4. **Closed requests leave the board.** After Cancel, or a 409 `already_closed` / received reply:
   - the request is removed;
   - a staff-only line goes, along with its quantity;
   - a suggestion it was merged with stays as a plain suggestion and keeps its nudged quantity;
   - it drops off the "not ordering today" list.
   - Quantities are now keyed by product or by request, not by position.
5. (Optional item) **Snapshot age.** The board shows the full date and age of the stock suggestions. After 45 minutes it shows a red "out of date" note.

Each fix has a regression test that fails on a2e5dec: 4 page tests, 6 SQL checks and 2 local rollback checks.
Rev 2 evidence:
- Node 187/187; check-edge ok.
- Local SQL 113/113, plus 17 rollback checks.
- Live rolled-back run **115/115**.
- Residue check 13/13 clean.

## Rev 3, 30 Nov (Codex hardening pass on 28d7657; local verification only)
1. **Concurrent adds.** `order_request_add` re-checks the op_id replay after it takes the item lock.
   - Before this, a retry racing its original, or a conflicting reuse of the op_id, answered "already on the list".
   - That stored the op twice; the op_conflict was missed.
   - New `db/tests/ordering_v1_concurrency.sh` races two real sessions in 4 cases: same op; two ops on one item; the same already-listed op; the same op with other details.
   - Cases A and D fail on 28d7657 and pass now. `run_ordering_local.sh` runs it.
2. **Countdowns survive a redraw.** Closing a request redraws the board, and the redraw now starts a fresh 30 s timer for that view (`startDueTick`). Before this, the countdowns froze.
3. **Missing snapshot is visible.** Suppliers due with no stock snapshot ever built now show a red "stock suggestions aren't available yet" note, instead of what looked like an empty board.

Evidence for rev 3 (local, disposable PostgreSQL 16; not run against live):
- Node 189/189; check-edge ok.
- SQL 113/113.
- Concurrency 11/11.
- Rollback and re-apply checks 17/17.
- The 2 new page tests and concurrency cases A and D fail on 28d7657.

Live evidence is unchanged from rev 2 (115/115 on the 1093193 migration, residue 13/13). Rev 3 adds only the replay re-check to the database side.

## Rev 4, 30 Nov (Codex finding on 3cc01b4; local verification only)
- **op_id is serialised across both add tables.** `order_request_add` now takes an op_id-scoped transaction lock before the replay check, then the item lock. Both are held to commit, and the order is always op_id then item.
  - Before this, two calls with the same op_id for different items took different item locks. One could record the op in `order_requests` and the other in `order_request_add_ops`, which broke later replays.
  - Concurrency cases E (new request first, then "already on the list") and F (the reverse) each check:
    - one success and one `op_conflict`;
    - the op recorded once;
    - the first call's retry still replays.
  - E and F fail on 3cc01b4 and pass now.

Evidence for rev 4 (local, disposable PostgreSQL 16; not run against live):
- Node 189/189; check-edge ok.
- SQL 113/113.
- Concurrency 17/17.
- Rollback and re-apply checks 17/17.

## Rev 5, 30 Nov (Codex findings on 8002121; local verification only)
1. **Status changes are serialised by op_id.** `order_request_set_status` takes an op_id-scoped lock before its replay lookup, then the row lock (the same order every time).
   - Before this, an identical retry racing its original raised a duplicate-key SQL error (shown as "uncertain"), and so did a conflicting reuse.
   - Now the retry replays, and a reuse for another request is `op_conflict`.
   - Concurrency cases G and H fail on 8002121.
2. **The board only believes a real answer.** A status reply is applied only when it names this request with a real status and is either a success or `already_closed` (cancelled or received).
   - Any other 409, for example `op_conflict`, shows as an error and the item stays.
   - The page no longer infers the saved state from the status it asked for.
3. **Late replies never redraw a screen the user has left.** `SCREEN` records which screen is showing, and any render resets it.
   - A late status reply still updates the board data it was made from, but redraws only if that board is still showing.
   - After Today/Tomorrow, the new load is left untouched.
   - Leaving the calendar editor (Back now clears `CALF`, or Home) means a late save updates the list but never redraws.
   - The 4 page tests fail on 8002121.

Evidence for rev 5 (local, disposable PostgreSQL 16; not run against live):
- Node 193/193; check-edge ok.
- SQL 113/113.
- Concurrency 21/21.
- Rollback and re-apply checks 17/17.

## Rev 6, 30 Nov (closes the Codex hardening pass; local verification only)
- **Daylight-saving test now actually runs.** For two checks the fixture gets a Sunday order day; before, the query returned no row and passed anyway.
  - Each check requires exactly one row, with the right UTC instant and 13:00 local.
  - DST starts Sun 4 Oct 2026 (AEDT, 02:00 UTC); DST ends Sun 5 Apr 2026 (AEST, 03:00 UTC).
- **Browser smoke** `scripts/smoke-ordering.mjs` (Playwright, not a repo dependency): real Chromium at iPad size (820×1180, touch), this repo's `index.html`, with the API mocked in the page (synthetic data, no network or keys). It walks through:
  - Running low: search, tap, then a name saves (two taps after search); "already on the list" saves nothing; "Not listed?" with a department;
  - the board: countdown, hold reason, who asked, snapshot age, a + nudge, Copy order, Cancel, and the countdown still running;
  - Tomorrow;
  - the calendar: missing fields highlighted, edit and save;
  - no page or console errors throughout.
  - Result: 10/10.
- **Not covered by any automated check (interaction gap):**
  - a real iPad and Safari (WebKit; the smoke test uses Chromium);
  - the camera barcode scanner (ZXing, camera permission);
  - iOS clipboard permission for Copy order (falls back to a text box);
  - the deployed Edge function and live database together.
  - These are covered by rollout step 5, the iPad smoke check after Josh approves the deploy.

Evidence for rev 6 (local; not run against live):
- Node 193/193; check-edge ok.
- SQL 114/114.
- Concurrency 21/21.
- Rollback and re-apply checks 17/17.
- Browser smoke 10/10.

## Rev 7, 30 Nov (Codex follow-up on 94b129a)
- **A confirmed close applies to whatever board is loaded.** Cancelled and received never change again. So when a trusted cancelled or received reply arrives, the request is reconciled out of the board that is loaded now, even if a Today/Tomorrow reload read it before the change committed. The selected day and other edits are kept, and the board redraws only when it is showing and the request was on it.
  - An open or on-order reply still leaves a newer load alone.
  - The Today/Tomorrow test now expects the request removed while staying on Tomorrow, with an unrelated nudge kept. It fails on afb46e8.
- Evidence (local): Node 193/193; browser smoke 10/10.
  - Database unchanged since rev 6: SQL 114/114, concurrency 21/21, rollback 17/17.

## Decisions taken in the build
- **Auto-close is a view-time rule, not a trigger or job.**
  - The rule: a request for a stock item is effectively `received` once `stock_ledger` has a `movement_type = 'delivery'`, `qty_base > 0` row for that item with `created_at > requested_at`.
  - It applies to `open` and `on_order` requests.
  - Why:
    - `ingest_invoice_line` (a large, patched booking function) is untouched;
    - nothing extra runs on every booking;
    - there is no scheduler to monitor;
    - the answer is never stale.
  - The stored `status` column stays `open` and `v_order_requests.effective_status` says `received`. Every RPC reads the view.
  - It uses `created_at` (when the delivery was booked), not `occurred_at` (the invoice date). A backdated invoice booked after the request still closes it, as asked.
  - Free-text requests never auto-close; Josh marks them on order or cancelled.
  - A later job can persist the effective status if history reports need it. No v1 screen does.
- **The board reads a 20-minute snapshot of the order sheet, not the live view.**
  - Measured live, 30 Nov: reading `v_supplier_order_sheet` takes 7–11 s, and a supplier filter does not push down into it.
  - The API's statement timeout is 8 s (the `authenticator` role), so the board would fail intermittently if it read the view directly.
  - The snapshot holds only the lines the board uses (about 230). Reading it takes milliseconds.
  - The board shows "stock suggestions as at HH:MM". Staff requests are always live.
  - The cron job follows the existing `refresh_grocer_supplier_products` pattern. The rollback unschedules it.
  - Making the view itself faster is a separate job; it is not touched here.
- **Supplier names.** Schedule rows use short keys ("harvey", "forage") while the order sheet uses `suppliers.name`.
  - `order_supplier_name` resolves through `canonical_supplier` (aliases), then retries without a leading "The ".
  - Live check, 30 Nov: all 27 existing schedule rows resolve to a supplier.
  - A new schedule row made from the editor uses the supplier name as its key.
- **What goes on a card:** `needs_order`, or a hold reason other than "above reorder point". "Above reorder point" (about 580 lines) is left off.
  - Purchase-history lines never show an on-hand figure, because the sheet can't see one.
- **Minutes to cut-off** come from the database at load and are recomputed on the iPad from `cutoff_at`.
  - `cutoff_at = (date + cutoff_local) at time zone 'Australia/Melbourne'`, so daylight saving is handled by Postgres.
- **Staff requests use the device key with no sign-in**, as agreed. The name must be on the staff list.

## Evidence
- Node: `node --experimental-strip-types --test test/*.test.mjs` passes 187/187.
  - That is the 151 existing tests, plus 23 Edge tests in `test/ordering-edge.test.mjs` and 13 page tests in `test/ordering-ui.test.mjs`.
  - Edge tests cover auth (owner-only, 403 before any database call), validation before any database call, idempotent retry with the same op_id after a 503, database code mapping, 500 on read errors, the 503 path for config failure, the date check and Melbourne "today".
- `node scripts/check-edge.mjs` reports ok.
- Local (`db/tests/local/ordering_base.sql` includes a pg_cron stand-in): `PGHOST=/tmp PGPORT=54329 PGUSER=postgres db/tests/run_ordering_local.sh` builds a disposable PostgreSQL 16 from `db/tests/local/ordering_base.sql`, which has production column lists and verbatim helper functions.
  - SQL test 113/113, rolled back.
  - The selfcheck is ok after apply.
  - A re-run is refused.
  - A clean rollback drops the empty tables and the nine columns, and restores `delivery_app_selfcheck` byte-for-byte.
  - Rollback is refused, with nothing changed, while any calendar value is set.
  - A rollback with requests archives them (not readable by anon), and the migration re-applies afterwards.
- Live rolled-back run (`db/tests/ordering_v1_rollback_test.sql` appended to the migration, one query, ends in a raise), 30 Nov: **108/108**. That is the 106 local checks plus 2 that only run on real data: the board loads from the snapshot in under 1 s, and the snapshot holds the same lines as the live view.
  - The first live run (board reading the view directly) passed 102/103. The failure was a 12.8 s board load, which led to the snapshot.
  - Residue check afterwards (`db/tests/ordering_v1_residue_check.sql`): 12/12 clean, and `delivery_app_selfcheck` is ok.
  - It covers Melbourne weekday and cut-off: AEDT, AEST, the day DST starts, and the default date at UTC/Melbourne midnight.
  - It also covers auto-close (after, before, a negative delivery, a non-delivery movement, free text), idempotency, already-listed, status transitions, upsert validation, privileges and the selfcheck.
  - Inside the transaction, the order sheet is timed for real first, then replaced by a stub with the same columns so line merging is checked against known rows.

## Rollout order (each step needs Josh's yes) — steps 1–4 done 30 Nov (see Live status)
1. Codex reviews the PR.
2. Apply `ordering_v1_01` as one transaction (about 10 s: it fills the snapshot once). Then run:
   - `select delivery_app_selfcheck();` (expect ok);
   - `select count(*) from supplier_schedules where order_days is not null;` (expect 0);
   - `select * from order_sheet_snapshot_meta;` (one row, built just now);
   - `select jobname, schedule from cron.job where jobname = 'order-sheet-snapshot';` (one row).
3. Deploy Edge v25 from `MANIFEST.json`. Then fetch `/health` and run `node scripts/check-edge.mjs --live '<json>'`.
   - The migration must come first: the new routes call the `order_*` RPCs.
   - Existing routes don't depend on it.
4. Merge the PR (GitHub Pages).
5. Smoke check on the iPad: add one Running low item, see it under Josh's "Orders due today" (Tomorrow toggle if needed), then cancel it.
6. Calendar data: Josh reviews the prefill list (restricted record) and enters or approves values through the editor or a reviewed data script. Each save is a write to `supplier_schedules`.

## Rollback
- Roll back the Edge function to v24 first; the page's new buttons then show "couldn't load".
- Then run the rollback file. It refuses while any calendar value is set, so clear or copy those first (owner decision).

## Known limits / open
- Quantity nudges are not saved. Reloading the board resets them.
- No cart, no order history, no supplier email/portal hand-off (v2).
- `order_item_search` matches names and Square UPCs. Products with no Square link can only be found by name.
- Two schedule rows that resolve to the same supplier: the board and editor use the first by key. The editor flags schedule rows that match no regular supplier.
- The order sheet lists some suppliers under two spellings (for example with and without "The "). Both resolve to one supplier here, but the source data still has both.
