# Use soon needs an item; clearer supplier-claims entry — 5 Dec 2026

Public repo: technical outcomes only. Branch `claude/project-thread-nanhqv` from main `d12620c` (Edge v30 live).
File dated 8 Dec to sort after the 7 Dec migrations; work done 5 Dec 2026.
Nothing here orders, emails a supplier, posts to a ledger, or changes Square, stock, prices or invoices.

## 1. Use soon needs an item

**Rule (new saves only):** a Use soon note needs either a stock item picked from the Running low search, or words typed
in the search box and sent with **Not listed?**. Blank means nothing but spaces, tabs, newlines, no-break or other
Unicode spaces, or zero-width characters/BOM.

**Kept as before:**
- Unfinished jobs and Heads-ups need no item, and still refuse one.
- Notes already saved without an item still show on Today and in history, and can still be ticked Done.
- A retry with the same `op_id` replays the stored note, even if it was saved before this rule, or its item was
  archived since. The same `op_id` with other details is still `op_conflict`.

**Where it is enforced:**
- **Page:** the heading reads **Item** (not optional), with "Search and tap the item. Not in the list? Type it and tap
  Not listed?".
  - Saving with no item says so. If words are typed but nothing is picked, it names them: "Tap the item in the list,
    or tap Not listed? to use “…”".
  - **Not listed?** uses the words in the box at the moment it is tapped, not the words of the last search. Its label
    follows typing, it hides while the box is blank, and it is offered even when the search fails.
  - A stale pick (the server answers `item_stale`) clears the pick, puts the name back in the search box and keeps
    the note. Re-picking gets a new `op_id`.
  - A note text of invisible characters counts as blank.
- **Edge (`notes.ts`, build v31):** blank typed words count as no item.
  - A Use soon add with no item uploads **no photo**, but still calls the database with the photo path it would have
    used. A legacy retry therefore replays, and a new note is refused with nothing left in the bucket.
  - The database's `item_required` / `item_stale` codes pass through unchanged.
- **Database (`20261208_shift_notes_use_soon_item.sql`):**
  - New `shift_note_blank(text)`.
  - `shift_note_add` replaced, with the same signature and replies, after its replay check:
    - `item_required`: no stock item, and the typed words are blank.
    - `item_stale`: the stock item is missing, inactive or archived. The search lists active items only.
  - Trigger `shift_notes_use_soon_item`, BEFORE INSERT and BEFORE UPDATE OF kind, stock_item_id, item_text, refuses a
    Use soon row with no item, whoever writes it.
  - Not a CHECK constraint: even NOT VALID, it would be re-checked when Done updates an old row.

**Live check, 5 Dec:**
- `shift_notes` has 0 rows, so there are no legacy no-item notes today.
- `shift_note_add` md5 `7b535e81dfa0a02690568c6b2204d4c0` matches the repo. The migration refuses to apply over any
  other body.
- `supplier_claims` has 0 rows.
- Claims pilot `{from 2026-12-05, to 2026-12-18, open: true}`.

## 2. Supplier claims: clear entry point

**The problem:** "Supplier claims" (from This shift, Deliveries or the Josh tab) opened a list that said "open the
delivery in Recent deliveries and tap the line", with no way to get there.

**Claims list:**
- It now says who does what: "Staff report a short or damaged delivery against the invoice line it came on. Josh then
  follows it up with the supplier and tracks the credit or replacement here. Nothing changes stock, the invoice or
  Square."
- While reporting is open, it has one primary button: **Report short or damaged delivery**.

**The Report action:**
- It opens the Deliveries tab with a banner over the page: "In Recent deliveries below, tap the delivery it came on,
  then tap Short/damaged on that line. Josh then tracks the credit or replacement…". The banner has a **Cancel**
  button.
- The opened invoice says "Tap Short/damaged on the line that was short or damaged", or that it has no lines to
  report against.
- The action ends on a saved claim, Cancel, a tab change, or opening the claims list.

**This shift:**
- The section is renamed "Supplier claims — Josh is following up", with one explaining line.
- The bottom row gains **Report short or damaged delivery** while reporting is open.

**Unchanged:**
- Cutoff: the Report button and banner need the page's Melbourne date in 5–18 Dec **and** the server not saying the
  pilot is closed. The line buttons and server refusal are as before.
- Department buttons on Recent deliveries are untouched; the banner does not change the selected department.
- Evidence rules: close needs a note; status changes are Josh only.
- No SQL or Edge change for claims.

## Release (Codex) — in this order
1. **SQL**
   - Apply `db/migrations/20261208_shift_notes_use_soon_item.sql`
     (sha-256 `51ae45e1c173d70c223b6ec63c4ffa6505a428eb248cdab3b5a5b9dfa7cf2832`) as `shift_notes_use_soon_item`.
     It refuses if already applied, if `shift_notes` is missing, or if `shift_note_add` isn't the 20261207 body.
   - Post-check:
     - trigger present;
     - `shift_note_blank` and `shift_note_add` are executable by service_role only;
     - a rolled-back test add of a Use soon note with no item answers 400 `item_required`;
     - `delivery_app_selfcheck()` ok.
   - The old page and Edge v30 keep working. A no-item Use soon from them gets a clear 400 with the database's
     message.
2. **Edge `delivery-app` v31**
   - Deploy exactly the 10 files in `supabase/functions/delivery-app/MANIFEST.json`. Only `notes.ts` and `index.ts`
     (build line) changed.
   - Verify with `node scripts/check-edge.mjs --live '<GET /health body>'`.
3. **Merge** (GitHub Pages serves `index.html` from main).

**Rollback:**
- Page: revert the merge.
- Edge: redeploy v30 from `d12620c`.
- SQL: `db/rollback/20261208_shift_notes_use_soon_item_rollback.sql`
  (sha-256 `655153aab0f45795f153a326fcbea8e075b1708947f6f8393b520ee7fd67c651`). It drops the trigger and helpers and
  puts back the 20261207 `shift_note_add` byte for byte (md5 checked in tests). It refuses if `shift_note_add` has
  changed since.

## Evidence (local, synthetic)
- **SQL:** `PGHOST=/tmp PGPORT=54329 PGUSER=postgres db/tests/run_use_soon_item_local.sh` on PostgreSQL 16. ALL OK.
  - `tests/use_soon_item_test.sql` 39/39 (one transaction, rolled back):
    - blank cases (no-break, zero-width, BOM, ideographic);
    - item_required, item_stale (archived, inactive, missing), one item only;
    - legacy retry replays, including with a photo path;
    - retry after the item was archived;
    - op_conflict;
    - legacy note listed, Done, history;
    - Heads-up pin;
    - trigger on insert and on clearing an item;
    - Done on a legacy row allowed.
  - Runner checks:
    - 20261207 md5 equals live;
    - privileges;
    - re-run refused;
    - refused without 20261207 or over another `shift_note_add`;
    - rollback restores md5, keeps notes, restores the old rule;
    - rollback re-run refused;
    - rollback refused over a changed function;
    - re-apply with a no-item note stored;
    - two-session race on one op_id gives one note.
  - `run_shift_notes_local.sh` (20261207 alone) still ALL OK.
- **Node:** `node --experimental-strip-types --test test/*.test.mjs` 386/386.
  - New: `use-soon-item-edge` 8, `use-soon-item-ui` 8, `claims-entry-ui` 8.
  - Updated: `notes-ui` (item checked before quantity) and `pilots-ui` (renamed This shift section).
  - `node scripts/check-edge.mjs` ok.
- **Chromium smokes:**
  - `smoke-notes` 10/10, with a new step: no item refused, typed words named, Not listed? saves.
  - `smoke-pilots` 10/10, with a new step: claims list, Report, banner, delivery, line hint, form.
  - `smoke-garden` 11/11.
  - Screenshots in project files `claims-use-soon/screens/`.

## Findings not fixed here
- `smoke-staff` (tab bar step, locator timeout) and `smoke-ordering` (a 404 console error) fail the same way on main
  `d12620c`. They predate this branch; the smokes need updating for the tab and Garden changes.
- `delivery_app_selfcheck` still doesn't cover `shift_note%` (as noted in the 7 Dec handover).
- The page's pilot dates (`PILOT` in index.html) duplicate `claim_pilot()`. They agree; if the pilot is extended, change
  both.
- Not covered: a physical iPad in Safari, and this Edge build on the real project until it is deployed.
