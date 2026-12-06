# Calendar for use-by dates and delivery notes — 6 Dec 2026

Public repo: technical outcomes only. Branch `claude/project-thread-is8igz` from main `e7b4503`. File dated 13 Dec to
sort after the 12 Dec migration; work done 6 Dec 2026. Live at the time: Edge v34, migrations up to 20261212.
Nothing here orders, emails a supplier, posts to a ledger, or changes Square, stock, prices or invoices.

## What it adds
Josh (6 Dec) asked for a calendar like Apple Calendar: use-by dates entered when a delivery lands show on their date,
plus standing and one-off delivery/order notes. He took all 8 recommended choices from the plan.

- **Today:** a **Coming up** strip (today and the next 6 days, with an Open calendar button) above Notes for next
  shift. Today's calendar notes show at the top of the notes with **Done** and, for repeating ones, **Skip today**;
  ticked-off and skipped ones fold to one line.
- **Use soon notes on Today** now show from **3 days before** their use-by date (choice 2); the calendar shows all of
  them. Saving one further out says when it will reach Today.
- **Calendar screen** (from Today; not a new tab): month grid, Monday first, or week view. Each day shows use-by items
  (amber, red when today or past), delivery/order notes (blue), reminders (green) and the suppliers that usually
  deliver (grey, from `supplier_schedules.delivery_days`). Tap a day for its list on the right (under the grid in
  portrait) with Done, Skip this week and Stop this note. Goes back 40 days and about a year ahead.
- **Add to calendar:** Use-by date (opens the existing Use soon form on that date), Delivery or order note, or Other
  reminder; optional department; optional supplier for delivery notes (type to search the ordering-schedule suppliers, tap one); note (280);
  One day, Every week or Every 2 weeks on chosen weekdays, start date, optional end date; tap your name.
- **Add use-by dates from a delivery:** button on a delivery (Deliveries to finish) and on its Recent deliveries
  invoice. Pick a date per line (Tomorrow, the next two days or any date up to 60 days); each becomes a Use soon note
  (booked lines use their stock item, other lines the invoice words). One op_id per line, so tapping a name again
  never adds one twice.
- **Who can do what (choice 4):** anyone on the staff list can add, tick off and skip; only the person who added a
  note, or Josh with the owner key, can stop it. Notes are never deleted.

## Rules (database is the authority)
- One day: shows on its date. Every week: on the chosen weekdays from the start date. Every 2 weeks: on the chosen
  weekdays in every other week, counting weeks from the Monday of the start date's week. Optional end date.
- Done: today or up to 7 days late. Skip: today or a later day, repeating notes only. A past day left open shows as
  "Not ticked off". Stop: no more days from today on; days already marked keep their record.
- Start date from today up to a year ahead; end within 2 years; at least one day must fall between start and end.

## Where
- **Database** `db/migrations/20261213_calendar_notes.sql` (sha-256 `d77a035b8a8ea9bae9db9eb171ee09719f2174f1f4bb469297111ed41faf295b`): new tables `calendar_notes`,
  `calendar_note_days` (RLS on, service_role select/insert/update only, no delete); functions
  `calendar_note_occurs`, `calendar_note_on`, `calendar_note_json`, `calendar_suppliers`, `calendar_range`,
  `calendar_note_add`, `calendar_note_mark`, `calendar_note_stop` (service_role only); `shift_notes_list` replaced
  (only the use-by window line is new; guarded by the live md5 `0acc3034c2c28ad08af4fe5a1a7cc5aa`).
- **Edge** new `calendar.ts`, `index.ts` routes it; build **v35**. `GET /calendar?from=&to=` (up to 42 days),
  `POST /calendar`, `POST /calendar/:id/done|skip|stop`. Replies rebuilt from an allowlist; use-by notes carry no
  photo path. `scripts/check-edge.mjs` now covers 11 files.
- **Page** `index.html`: Coming up strip, today's calendar notes, calendar screen, add form, use-by from a delivery,
  `noteForm(preset)`.

## Release order (needs Josh's yes)
1. SQL: apply `20261213_calendar_notes.sql`. Safe alone: the old Edge never calls the new functions; the only
   visible change is that Use soon notes more than 3 days out leave Today (they come back 3 days before).
2. Edge v35 from Josh's Mac (`supabase functions deploy delivery-app --no-verify-jwt --use-api` from this branch),
   then `node scripts/check-edge.mjs --live '<GET /health body>'`.
3. Merge (GitHub Pages serves `index.html`). Merging before the Edge only shows "Couldn't load the calendar" in the
   Coming up strip; notes keep working.
- **Rollback:** `db/rollback/20261213_calendar_notes_rollback.sql` (restores `shift_notes_list` byte for byte; keeps
  any calendar rows as `*_archived`), redeploy Edge v34 from main, revert the page.

## Evidence (local, synthetic data)
- **SQL:** `PGHOST=/tmp PGPORT=54329 PGUSER=postgres db/tests/run_calendar_local.sh` on disposable PostgreSQL 16:
  76/76 in one rolled-back transaction (repeats incl. fortnightly week counting, validation, op_id replay and conflict,
  range limits, marks, stop permissions, the 3-day Today window at Melbourne midnight), plus privileges, RLS, no
  delete, re-run refused, refused without 20261208, rollback restores the live `shift_notes_list` md5, archive and
  re-apply.
- **Node:** `node --experimental-strip-types --test test/*.test.mjs` 425/425 (new: `calendar-edge` 7,
  `calendar-ui` 7). `node scripts/check-edge.mjs` ok.
- **Browser, end to end:** `scripts/smoke-calendar.mjs` 13/13 at iPad landscape and portrait: real Chromium, page
  requests run through the real `calendar.ts`/`notes.ts` into the real functions in a fresh local database.
- Other smokes: `smoke-notes` 12/12, `smoke-garden` 11/11. `smoke-staff` (2), `smoke-pilots` (4) and
  `smoke-ordering` (1) fail the same steps on main `e7b4503` (older This shift / tab steps), unchanged by this work.

## Not covered
- A physical iPad in Safari, and the real Supabase project until the release.
- `delivery_app_selfcheck` is not extended to the calendar functions.
