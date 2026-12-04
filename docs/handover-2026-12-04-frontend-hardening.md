# Frontend hardening and Recent "Café" tab — 4 Dec 2026

Public repo: technical outcomes only. This branch changes the page (`index.html`), tests and browser smoke scripts only.
No database or Edge change. Codex owns all database migrations and the back-end list/detail SQL. Not deployed.

## Back-end fields this page reads (contract with Codex)
Each one is optional: the page falls back safely when it is absent.

| Field | Where | Fallback |
|---|---|---|
| `answer.setup` = `automatic` \| `manual` | count task (and optionally the count POST reply as `setup`) | neutral wording for older counts (no "sent for set-up"); owner screen lists them as "counted earlier" with no create instruction |
| `one_off: true` (no `match_text`) | café `preview` / `map` body for Sundry/Misc/Assorted/Various lines | preview must return exactly this line, otherwise Book is not offered |
| `setups: [{description, setup_status}]` | invoice rows in `/recent-deliveries` (current and month rows) | nothing shown |
| `by_dept: {Cafe: n, Grocer: n, …}` | month rows in `/recent-deliveries` | the overall `count` |
| `Cafe` in `depts` / line `department` | invoice rows and detail lines | shown as "Café" |

## What changed
1. **Count set-up guidance.**
   - A new-product count says whether set-up is automatic (follow the delivery in Recent deliveries), manual (Josh), or unknown (neutral).
   - "None of these" needs a confirming second tap when products are listed or the line is a one-off.
2. **Count saves.**
   - The chosen product, unit and count are kept per task and put back after any redraw, until the save succeeds.
   - An uncertain reply (no connection or 5xx) re-reads `/deliveries`. If the job is no longer open, the saved result is shown. If it's still open, the answers stay and staff tap Save again. Nothing is resent automatically.
   - Nothing redraws a screen the user has left.
   - Per-unit checks: validation wording names the unit. On a per-kg or per-bunch line counted in the same unit, any value other than 1 needs a confirming tap, and that check replaces the "last time" check, so there's only one confirmation.
3. **Running low.** An uncertain save shows one inline message ("Tap <name> again — it won't be added twice") and no top 503 banner (`api(…, { inline: true })`). The same name re-sends the same op_id.
4. **Owner café lines.**
   - The same supplier and words waiting on more than one line are listed first, with line and invoice counts, the invoices, and pack checks (units differ, or unit price more than 20% apart).
   - Generic one-off lines are never grouped. They show "This delivery only", have no match-words field, and preview/book with `one_off: true`. Normal lines keep Check → Book.
5. **Recent deliveries.**
   - New "Café" tab. A mixed invoice shows under each of its departments.
   - Month headings use `by_dept` for the selected tab, and a month with none for that tab is hidden.
   - Set-up statuses are shown under their invoice.
   - Returning from a delivery keeps the tab and reopens the months that were open.
   - Detail: line department shown as Café; costs stay owner-only; an owner-only "Match café lines" link appears when a café line isn't booked.
6. **Smoke isolation.**
   - `scripts/smoke-ordering.mjs` now answers every request in-page: delivery-app, owner-cafe-lines and owner-tag-price are mocked; any other Supabase host fails the run; fonts are stubbed. The earlier failure was the owner home page calling the real `owner-cafe-lines`.
   - New `scripts/smoke-staff.mjs` uses the same isolation.

## Final review fixes (Codex, PR #31)
- **Count limit.** The count RPC accepts at most 1000, so the page now refuses values above 1000 before sending ("1000 is the most per box/kg/bunch"). Edge `parseCount` still allows up to 100000; the database is the authority.
- **Only an explicit `{ok: true}` counts as a save.** An empty or other 2xx reply is treated as unconfirmed.
- **After an unconfirmed reply, the page re-reads the delivery and shows what the server actually has:**
  - our own stored answer (same person, count, product or new-product unit): saved, with the server's details;
  - someone else's answer, a different count, or a system close: "Already sorted — <actual details>", never "our" booking;
  - job still open: "Not saved yet", answers kept;
  - job missing or the re-read malformed: neutral "couldn't confirm", answers kept.
- **`fetchDeliveries` only replaces the shown data with a well-formed reply** (`cards` array).
- **Older counts with no set-up status get neutral wording**: no "sent for set-up".
- **Owner screen new-product list.** Automatic set-ups are left out (nothing for Josh to do). Manual ones are under "New products to set up (manual)". Older counts with no set-up status are under "New products counted earlier" with a neutral check-first note and no instruction to create.
- **A café one-off preview must name this exact line id** (`would_book[0].id`); a missing or other id is refused.

## Evidence (local, synthetic)
- Node 268/268; `check-edge` ok.
- `smoke-ordering` 11/11; `smoke-staff` 14/14 (Chromium, 820×1180, touch). No request reached a production service.

## Not covered
A physical iPad in Safari, the camera, the real back end (fields above), and live data.
