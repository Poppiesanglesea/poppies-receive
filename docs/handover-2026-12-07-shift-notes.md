# Notes for next shift (Part 1b) — 5 Dec 2026

Public repo: technical outcomes only. Branch `claude/project-thread-f533jm` (from main `d2569d5`). File dated 7 Dec to sort
after the 6 Dec migration; work done 5 Dec 2026.
Nothing here orders, emails a supplier, posts to a ledger, or changes Square, stock, prices or invoices.

## What it adds
- **Today tab:** a "Notes for next shift" section under the This shift tile, with **Add a note**.
- **Adding a note** (one screen, about 20 seconds):
  - Type (required): Use soon, Unfinished job or Heads-up.
  - Department chip (optional): Café, Grocer, Gift Store, Garden (stored as `Cafe`, like Running low).
  - Text (required): up to 280 characters, with a counter.
  - Use soon only: a use-by date (Today, Tomorrow or a date up to 60 days away), required. Optionally, an item from the
    Running low search box (type or scan; "Not listed?" keeps the typed words) and a quantity.
  - Photo (optional): shrunk to 1280 px JPEG on the iPad.
  - Name: tap your name (the staff list from `app_config.delivery_staff_names`; Josh's device also shows Josh).
  - Under the form: "All staff can read these notes across the shop’s iPads. Leave out anything personal."
- **Each note shows:** type, department, text, item/qty/use-by where set, photo thumbnail (tap to enlarge), and who/when
  ("Fern, Sat 2:40pm", Melbourne time).
- **Order:** Use soon (soonest use-by first; red when the use-by is today), then Unfinished jobs (oldest first), then
  Heads-ups (pinned first, then newest).
- **Done and Pin:** anyone can tick **Done** by tapping their name; done notes fold into "Done today". Heads-ups can be
  pinned and unpinned the same way.
- **Clearing** (Melbourne dates, worked out on every read, no cron):
  - Use soon: hidden from the day after its use-by date.
  - Heads-up: shown the day it was added and the next 2 days, hidden from the 3rd day, unless pinned.
  - Unfinished job: only when ticked Done.
  - A done note shows under "Done today" until Melbourne midnight.
- **Never deleted:** Josh tab → **shift notes history**, done and cleared notes whose last day on Today was in the last
  30 days. Owner key only; read-only.

## Decisions taken (Josh, 5 Dec 2026)
- The item is stored as `stock_item_id` (what the Running low search returns), not a Square `variation_id`.
- Heads-up "after 2 days" = the day it was added plus the next 2 days.
- Done and Pin are idempotent and carry no op_id. A second Done answers `already_done` with the first name.
- service_role cannot delete or truncate `shift_notes`.

## Deployment
Order: **SQL (done), then Edge, then merge.** GitHub Pages serves `index.html` from main, and the Today section calls `/notes`.

### SQL: applied 5 Dec 2026, ~12:58 pm Melbourne (Josh's yes)
- **File:** `db/migrations/20261207_shift_notes.sql` (sha-256 `ad8c5de492438b1af230ba0e2ecbea3b3c7fa1155296e6c3fe056ea09cf77ae1`).
  - Applied via Supabase `apply_migration` as `shift_notes`.
  - Its header still reads "STAGED" because the file is kept byte-identical to what was applied.
- **Creates:**
  - table `shift_notes` (RLS on; no anon/authenticated access; `op_id` unique);
  - functions `shift_note_day`, `shift_note_hide_from`, `shift_note_json`, `shift_note_reply`, `shift_notes_list`,
    `shift_note_add`, `shift_note_done`, `shift_note_pin`, `shift_notes_history` (SECURITY DEFINER, service_role only);
  - private Storage bucket `shift-note-photos` (JPEG only, 2 MB).
- **Nothing existing changed.**
- **Post-apply (live):**
  - all 9 function bodies md5-match a local apply of the file;
  - anon/authenticated cannot execute or read;
  - service_role has no delete;
  - bucket private;
  - `shift_notes_list()` and `shift_notes_history()` answer empty;
  - `delivery_app_selfcheck()` ok.
- **Not done:** `delivery_app_selfcheck` is not extended to cover `shift_note%`.
- **Rollback:** `db/rollback/20261207_shift_notes_rollback.sql` drops the functions. An empty table is dropped; a table
  with notes is renamed `shift_notes_archived`. The bucket is left in place.

### Edge `delivery-app` v29 (not deployed)
- **Files:** deploy exactly the 9 files in `supabase/functions/delivery-app/MANIFEST.json`.
  - `notes.ts` is new; `index.ts` changed.
  - Build `delivery-app v29 2026-12-05 shift-notes`.
- **Live is behind:** the live function is Supabase version 27 (build v27). Main is already v28 (bread helper route
  removed), so this deploy also ships v28's change.
- **Version clash:** the Garden lookup branch also bumps the Edge build. Whichever merges second rebases to v30 and
  re-runs `node scripts/check-edge.mjs --write`.
- **Routes (device key):**
  - `GET /notes` (open + done today, staff names, signed photo links);
  - `POST /notes` (`op_id` required; photo stored at `notes/<op_id>.jpg` before the add, so a retry finds it);
  - `POST /notes/:id/done`;
  - `POST /notes/:id/pin` (`pinned` true/false).
- **Route (owner key):** `GET /notes/history`.
- **Replies:** rebuilt from an allowlist. The storage path never leaves the Edge; signed links last 1 hour.
- **Verify:** `node scripts/check-edge.mjs --live '<GET /health body>'`.
- **Config:** no new secrets or env vars.
- **Rollback:** redeploy the v28 files from main.
- **Who deploys:** a byte-exact deploy has needed Codex before (4 Dec). If the Supabase MCP deploy can't reproduce the
  manifest hashes, hand it to Codex.

## Evidence (local, synthetic data)
- **SQL:** `PGHOST=/tmp PGPORT=54329 PGUSER=postgres db/tests/run_shift_notes_local.sh` on disposable PostgreSQL 16.
  - Test 67/67 (one transaction, rolled back): validation, op_id replay and conflict, ordering, done/pin, history.
  - Melbourne boundaries: use-by at 23:59 vs 00:00 Melbourne; a heads-up added 00:30 Sunday, which is Saturday in UTC;
    done-today at midnight; the 60-day limit; the 30-day history edge.
  - Also: privileges, RLS, re-run refused, clean rollback, rollback archives notes, re-apply, applies without a storage
    schema, refused without `order_staff_ok`.
  - Two-session race on one op_id: one note, same answer for both.
- **Node:** `node --experimental-strip-types --test test/*.test.mjs` 329/329 (new: `test/notes-edge.test.mjs` 13,
  `test/notes-ui.test.mjs` 12). `node scripts/check-edge.mjs` ok.
- **Chromium smoke tests**, every request answered in-page:
  - `scripts/smoke-notes.mjs` 9/9 at iPad landscape 1180×820, touch, Sat 5 Dec 3:30pm Melbourne. Screenshots in project files.
  - `smoke-staff` 15/15, `smoke-pilots` 9/9, `smoke-ordering` 11/11. The ordering smoke now answers `/notes` on Today.

## Not covered
- A physical iPad in Safari.
- The Edge on the real project (until v29 is deployed): photo upload and signed links are covered only by the stubbed
  tests.
- An orphan photo can stay in the bucket if the database refuses a note after its photo uploaded. The Edge runs the same
  checks first, so this needs, for example, a staff name removed between the two calls.
