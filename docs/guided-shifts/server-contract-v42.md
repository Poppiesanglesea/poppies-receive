# Guided shifts: server contract for delivery-app v42 (Claude, 14 Dec 2026)

STAGED on `claude/project-thread-brl00c`. Not applied, not deployed. Release order, each with Josh's yes:
1. SQL `db/migrations/20261223_guided_shifts_server.sql` (md5-guarded on live `shift_note_done` 5ea250a7…, `shift_note_json` bd2fc6f4…; backups label `pre-guided-shifts-server-2026-12-14`; rollback `db/rollback/20261223_guided_shifts_server_rollback.sql`).
2. Edge delivery-app v42 from Josh's Mac clone (`node scripts/check-edge.mjs`, then the usual deploy, then compare files).
3. Page (PR 75 with the wiring below), merge.
Before step 1 the page works as today; between 1 and 2 the old Edge still works (new SQL is additive, except that a staff Done on an Ask Josh question now answers 403).

## Routes (all keyed like every other route; costs only with the owner key)
| Route | Body / reply | Notes |
|---|---|---|
| `POST /notes/:id/check` | `{by, op_id (uuid), body? ≤200}` → `{ok, note, already_checked?, replayed?}` | One check per Use soon note per Melbourne day. Second device: `already_checked:true` with the note showing who. Same `op_id` replays. Lost reply → 503 `uncertain`: retry with the same `op_id`. 409 `closed` if the note was done/removed. |
| every note (`GET /notes`, replies) | `checked_today: {by, at, text} \| null` | Draw "Checked 3:10 pm by Sam · 2 left" on the use-by card instead of adding a heads-up note. |
| `POST /notes/:id/done` | unchanged, plus 403 `{code:"owner_only"}` | For a staff key on an "Ask Josh: " unfinished note. Josh's key closes it. Page: hide Done on questions for staff and show "Waiting for Josh". |
| `GET /product-history/:stock_item_id` | `{stock_item_id, name, department, since, owner, deliveries[], shelf_changes[], open_jobs}` | `deliveries`: booked invoice lines, 90 days, newest first, max 30: `{source_id, supplier, invoice_number, invoice_date, description, qty, unit}` (+ `unit_price_ex_gst`, `line_total_ex_gst` for owner). `shelf_changes`: tag jobs, 90 days, max 20: `{at, old, new, per, status, done_by, done_at}`. Holds (cost notes) are never included. 404 unknown item. |

## Evidence
- `db/tests/run_guided_shifts_server_local.sh`: 37/37 on local PostgreSQL 16 (repo bodies equal the live md5s; guard refusals; idempotency; two-device check; owner-only close; history windows and cost filtering; grants service_role only; rollback byte-identical; re-apply).
- `test/guided-shifts-server-edge.test.mjs`: 7 tests; whole suite 504/504 on this branch.
- `scripts/check-edge.mjs`: ok, MANIFEST rewritten for v42.

## Page patch offered to Codex
`docs/guided-shifts/patches/0001-keep-work-in-progress-on-device.patch` (against 5303fc4): resume target and count answers in `localStorage` (`pd_wip`, per device key, 12 h), cleared once a count is confirmed or the job is closed elsewhere. Checked with `docs/guided-shifts/harness/review-harness.mjs`: after an app relaunch the Resume button shows and the count (11) is still filled in; after a confirmed save nothing is kept. 503/503 tests with the patch.

## Old staff jobs (added 14 Dec, Josh: "go ahead with the unfinished job suggestion")

- Rule: a shelf-tag or count job that's still open is **carried over** from 2 Melbourne days after it was created (page badge on the shop iPad), and goes to **Josh's inbox** from 4 days.
- `GET /owner/aged-jobs[?days=N]` (owner key only; days 0–30, default 4) → `{days, total, jobs:[{id, kind, supplier, invoice_number, invoice_date, source_id, stock_item_id, name, old, new, per, age_days}]}`, oldest first, max 50. There are no cost fields, and price holds are never listed.
- SQL: `delivery_aged_jobs(p_days, p_now)` and `delivery_job_age_days(created, now)`, granted to service_role only. Local tests 44/44.
- Price holds: Josh decided (14 Dec) to take them off staff screens entirely, including the "Leave these tags as they are · Josh is deciding" line. They stay in Josh's own price screen.
- Live on 15 Dec at release-planning time: 8 staff jobs are 4+ days old (5 tag, 3 count), so Josh's inbox starts with 8.

## Codex's review of #76 (14 Dec): added

- **`age_days` on /deliveries and on /today** (the bundle calls /deliveries). Each open `tag` or `count` task has `age_days`, a whole number of Melbourne days since the job was created, from `delivery_open_job_ages()`. It's read alongside `delivery_tasks_list` and never blocks the cards. If it fails, tasks have no `age_days`, so the page should show no mark rather than guess. Done or closed tasks never carry it.
- **Staff payload:** without the owner key, `hold` and `noprice` tasks are removed from every card and the card's `open` is recounted. The owner key gets everything as before (`cards.ts`).
- **Other staff counts fixed:**
  - "Open jobs" on Recent deliveries (`delivery_recent_list`) counts open tag/count only.
  - "Open jobs" on one invoice's lines (`delivery_invoice_lines`) counts open tag/count only.
  - Already tag/count only: `shift_handover` (counts only), product history `open_jobs`, and aged jobs.
  - Owner-only, unchanged: `grocer_owner_inbox`.
  - Not changed: `boxsize`. Staff report box sizes, so it was left as is.
- **Removing a question:** the asker can take back an "Ask Josh: " question within 15 minutes, to fix a mistake. After that, removing it is owner only (403 `owner_only`), the same as Done. Other notes keep the old rule (the creator or Josh).
- Tests: unit 507/507, local Postgres 54/54, check-edge OK.
