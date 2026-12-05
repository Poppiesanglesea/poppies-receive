# Database changes for the staff app

| File | Status |
|---|---|
| `migrations/20261126_provenance_01_function_backup.sql` | Applied 26 Nov 2026 |
| `migrations/20261126_provenance_02_schema.sql` (rev 2) | **Staged, not applied** — validated locally. Original approval declined (Codex handover, 26 Nov) |
| `rollback/20261126_provenance_02_schema_rollback.sql` | Validated locally (refuses if tables used / exceptions reviewed) |
| `migrations/20261126_pricing_03_tag_confirm.sql` (rev 2) | **Applied 26 Nov 2026** (~22:31 Melbourne, via Supabase apply_migration; post-apply `delivery_app_selfcheck` ok, all 16 function bodies matched e0e8301 — Codex handover record) |
| `rollback/20261126_pricing_03_tag_confirm_rollback.sql` | Validated locally (refuses while a register update is in flight or in doubt; keeps audit + operation evidence). **Order:** refuses while pricing_repair_01 is applied (run its rollback first) or while `produce_price_items` carries the 28 Nov markup decision |
| `migrations/20261128_produce_markup_no_decision.sql` | **Applied 28 Nov 2026** directly in production (Josh: produce prices that needed his decision now just take the markup, produce only; the >max-% owner hold no longer applies to produce). Recorded afterwards; keeps the previous version as `produce_price_items_bak_20261128`. Do not re-run: a second run overwrites that backup with the new version |
| `migrations/20261128_pricing_repair_01.sql` | **Applied 28 Nov 2026** (~15:12 Melbourne; confirmed from the live database 29 Nov: functions carry the `pricing-repair-2026-11-28` marker). Do not re-run (its re-run guard refuses). Tests: `tests/run_pricing_repair_local.sh` |
| `rollback/20261128_pricing_repair_01_rollback.sql` | Validated locally (refuses unless every replaced object still carries the repair marker) |
| `migrations/20261128_retail_lines_01.sql` | **Applied 28 Nov 2026** (~14:15 Melbourne) as rev 2, **before** the 28 Nov review fixes were added to this file — live gets those through retail_lines_02 below. Do not re-run (its re-run guard refuses). Retail waiting-line jobs (contract: docs/retail-lines-contract.md). Tested rolled back on live data 28 Nov 2026: `tests/retail_lines_pre.sql` + migration + `tests/retail_lines_rollback_test.sql` 82/82, residue check clean (`tests/retail_lines_residue_check.sql`) |
| `rollback/20261128_retail_lines_01_rollback.sql` | Validated locally (refuses while a set-up is in flight or if the patched functions changed since; archives answer tables). Run the retail_lines_02 rollback first |
| `migrations/20261129_retail_lines_02_review_fixes.sql` | **Applied 29 Nov 2026** (~14:02 Melbourne, via `supabase db query`, one transaction; post-apply: sibling fix present, carton check 1–9 in both places, backups `pre-retail-lines-02-2026-11-29` ×2, anon no execute, `delivery_app_selfcheck` ok). Do not re-run (its guard refuses) — replaces `delivery_retail_answer` with the reviewed version (sibling_in_setup lock, whole stock_item_id, carton 1–9) and changes `new_stock_apply`'s carton check from 1–8 to 1–9. Only for databases that got retail_lines_01 before the fixes; refuses otherwise. Tested rolled back on live data 29 Nov 2026: `tests/retail_lines_pre.sql` + 02 + `tests/retail_lines_rollback_test.sql` 82/82, changed exactly those two functions, its rollback restored both byte-for-byte, live unchanged afterwards |
| `rollback/20261129_retail_lines_02_review_fixes_rollback.sql` | Tested rolled back on live (restores both functions from `pre-retail-lines-02-2026-11-29`; refuses if either changed since) |
| `migrations/20261129_square_only_match.sql` | **Applied 29 Nov 2026** (~20:32 Melbourne as `square_only_match_v2`, barcode fix `square_only_match_v3_barcode` ~20:47). Adds `square_variation_department`, `delivery_square_adopt` (idempotent link of a live Square variation to a new stock item + sync/sales maps; never changes Square), `delivery_square_option`, `delivery_retail_search_all`; `delivery_retail_search` now matches words in any order (same signature). Nothing dropped. service_role only. Tests: `tests/packaged_v4_square_match_tests.sql` (`tests.square_match_suite()` 19/19 on live, rolled back) |
| `rollback/20261129_square_only_match_rollback.sql` | Restores the whole-phrase `delivery_retail_search`; validated locally. Links already made stay (they are real Square products) |
| `migrations/20261129_packaged_price_v4.sql` | **Applied 29 Nov 2026** (~20:48 Melbourne). Packaged price check: same-supplier comparison (`supplier_change` jobs, no suggested price), fresh-only supplier RRP, `200g x 6 (Carton)` packs, re-check refreshes/closes open jobs. Backs up `packaged_price_for_invoice` as `pre-packaged-v4-2026-11-29`. Tests: `tests.packaged_price_v4_suite()` 29/29 + `tests.packaged_price_suite()` 30/30 on live, rolled back, no residue; `delivery_app_selfcheck` ok |
| `rollback/20261129_packaged_price_v4_rollback.sql` | Validated locally: restores `packaged_price_for_invoice` byte-for-byte from the backup |
| `migrations/20261129_ingest_printed_pack.sql` | **Applied 29 Nov 2026** (~20:58 Melbourne). `ingest_invoice_line`: when a line has no unit and the pack is inferred from price, the box size printed in the description (e.g. `12x50g`, `200g x 6 (Carton)`) is now a candidate, so a carton priced line books the right number of items (the Buderim chews were booked as 2 instead of 24). Exact-text patch with guard; backup `pre-ingest-printed-pack-2026-11-29`. Tests: `tests/ingest_printed_pack_tests.sql` 4/4 on live (rolled back); before the fix 2/4 |
| `rollback/20261129_ingest_printed_pack_rollback.sql` | Validated locally (restores `ingest_invoice_line` from the backup) |
| (data) `supplier_aliases_lowercase` | **Applied 29 Nov 2026.** Lower-cased the mixed-case aliases on Unique Products (67) and Aunty Em's Pawtisserie (72) — `canonical_supplier()` only matches lower case — and added trigger `suppliers_aliases_normalise_trg` so aliases are always stored lower case. Before: 67 `{"Unique Health Products",UHP,Unique}`, 72 `{"Aunty Ems Pawtisserie","AUNTY EMS PAWTISSERIE","Aunty Em's","Aunty Ems"}` |
| `migrations/20261129_packaged_supplier_switch_quiet.sql` | **Applied 29 Nov 2026** (~21:08 Melbourne). Suppliers alternate (delivery days, minimum orders), so a first delivery from another supplier only raises a job when the shelf price doesn't work at its cost (cost > `app_config.packaged_cogs_ceiling_pct`, 70%, of the ex-GST shelf price); box/stock mismatches still flag. Each supplier is compared with its own last price. Backups `pre-supplier-switch-quiet-2026-11-29`; rollback validated locally. Tests on live: all suites 84/84 |
| `migrations/20261130_retail_awaiting_price.sql` | **Applied 30 Nov 2026** (~14:20 Melbourne, via `supabase db query`, one transaction; post-apply: service_role only, 23 no price / 18 not linked; Edge v24 deployed, `check-edge --live` ok). Read-only view `v_retail_awaiting_price` (service_role only) for Josh's "Waiting for a price" screen: retail products booked in the last 60 days with no price in Square, or no Square link. Test: `tests/retail_awaiting_price_test.sql` (24/24 on a local copy, rolled back); query checked read-only on live 30 Nov (23 no price, 18 not linked) |
| `rollback/20261130_retail_awaiting_price_rollback.sql` | Drops the view (tested in the same file) |
| `migrations/20261130_retail_awaiting_price_02_no_meat.sql` | **Applied 30 Nov 2026** (~14:23 Melbourne, one transaction). Leaves meat ('Meat & Seafood' in Supabase or Square) off the list: Josh keeps meat at variable price on purpose. Live after: 5 no price, 15 not linked. Test 30/30 locally (rolled back) |
| `rollback/20261130_retail_awaiting_price_02_rollback.sql` | Puts back rev 1 of the view (tested in `tests/retail_awaiting_price_test.sql`) |
| `migrations/20261130_ordering_v1_01.sql` | **Applied 30 Nov 2026** (~20:33–20:37 Melbourne, by Codex from reviewed commit 03c0ce3, with Josh's approval. Post-apply: selfcheck ok, snapshot 230 lines, cron `order-sheet-snapshot` active, first scheduled run ok at 20:40; Edge v25 deployed, check-edge --live ok). Do not re-run (its guard refuses). Supplier ordering v1: nine nullable ordering columns on `supplier_schedules` (no row written), tables `order_requests` / `order_request_ops` / `order_request_add_ops`, view `v_order_requests` (auto-close at read time), `order_*` RPCs (service_role only), `delivery_app_selfcheck` covers `order_%` (backup `pre-ordering-v1-2026-11-30`). Handover: `docs/handover-2026-11-30-ordering-v1.md`. Tests (final, local, at 03c0ce3): `tests/run_ordering_local.sh` runs the SQL test 114/114, concurrency 21/21 (`tests/ordering_v1_concurrency.sh`) and rollback/re-apply 17/17. Historical, not part of this rollout: earlier versions of `tests/ordering_v1_rollback_test.sql` were run appended to the migration on live and rolled back (115/115 at 1093193, residue clean) |
| `rollback/20261130_ordering_v1_01_rollback.sql` | Validated locally: refuses while any calendar value is set; drops empty tables or archives requests; restores `delivery_app_selfcheck` byte-for-byte, and refuses if it changed after the migration (exact match against `post-ordering-v1-2026-11-30`) |
| `migrations/20261130_delivery_invoice_lines.sql` | **Staged, not applied** (needs Josh's yes). Read-only STABLE function `delivery_invoice_lines(source_id, owner)`: one invoice's retail lines (qty, unit, status booked/waiting/not_booked, booked product) for the Recent deliveries screen; costs only when `owner`. service_role only; covered by `delivery_app_selfcheck`. Lookup uses the existing unique index `invoice_lines (source_id, line_no)`. Tests: `tests/run_delivery_lines_local.sh` (17/17, rolled back) |
| `rollback/20261130_delivery_invoice_lines_rollback.sql` | Drops the function (tested in the same file) |
| `migrations/20261204_count_one_off_lines.sql` | **Applied 4 Dec 2026** (~16:34 Melbourne, Josh's yes 16:31; migration `count_one_off_lines`). "Sundry/Misc/Assorted/Various" count answers book that one line only (temporary map, removed in the same transaction) instead of saving a standing map and replaying other open lines. New `delivery_is_one_off_line`, `delivery_book_one_off` (service_role only); `delivery_count_answer` changes only its map step. Backup `pre-count-one-off-2026-12-04`. Tested on live in a forced-rollback block: 1 line booked (qty 1), 0 maps left, other 5 Sundry lines still open |
| `rollback/20261204_count_one_off_lines_rollback.sql` | Restores `delivery_count_answer` from the backup and drops both helpers |
| `migrations/20261205_shift_claims_bread.sql` | **Applied 4 Dec 2026** (PR #32, Codex). `shift_handover`, short/damaged claims (`supplier_claims` + events + op replay, pilot 5–18 Dec), `bread_order_helper`. New objects only, service_role only. Tests: `tests/run_shift_claims_bread_local.sh` (74/74 + rollback/race checks) |
| `rollback/20261205_shift_claims_bread_rollback.sql` | Drops the functions; empty claim tables dropped, tables with claims kept as `*_archived` |
| `migrations/20261206_drop_bread_helper.sql` | **Staged, not applied** (Codex applies, after Edge v28). Drops `bread_order_helper` only (Josh removed the bread helper 4 Dec). Tests in `tests/run_shift_claims_bread_local.sh` |
| `rollback/20261206_drop_bread_helper_rollback.sql` | Recreates `bread_order_helper` with the identical body, service_role only |
| `migrations/20261207_shift_notes.sql` | **Applied 5 Dec 2026** (~12:58 pm Melbourne, Supabase migration `shift_notes`, on Josh's yes). Notes for next shift: table `shift_notes` (RLS on, no anon/authenticated access; service_role select/insert/update, no delete), 9 `shift_note*` functions (SECURITY DEFINER, service_role only), private bucket `shift-note-photos` (JPEG, 2 MB). New objects only. Post-apply: all 9 function bodies md5-match this file, `delivery_app_selfcheck` ok, 0 rows. Tests: `tests/run_shift_notes_local.sh` (67/67 + privileges, rollback, re-run, race) |
| `rollback/20261207_shift_notes_rollback.sql` | Drops the functions; empty table dropped, a table with notes kept as `shift_notes_archived`. Leaves the photo bucket (remove it in the Storage dashboard if wanted) |
| `migrations/20261207_garden_lookup.sql` | **Applied 5 Dec 2026** (~11:58 pm Melbourne, Josh's yes; migration `garden_lookup`). Garden lookup (Find > Garden): `garden_lookup_sizes` (86 cm sizes from Josh's list, matched by SKU), `garden_lookup_media`, `garden_lookup_settings` (6 no-SKU duplicates excluded, Terracotta Aged Mixed forced to Pots), `garden_lookup_unmatched`; private Storage bucket `garden-lookup`; functions `garden_catalogue`, `garden_media_add/remove`, `garden_unmatched_add/list/done`. Reads the Square mirror only. service_role only. Tests: `tests/run_garden_lookup_local.sh` (37 checks + re-run, rollback, archive and size-guard checks) |
| `migrations/20261207_garden_lookup_02_colour_words.sql` | **Applied 5 Dec 2026** (Josh's yes; migration `garden_lookup_02_colour_words`). 24 colour words (e.g. Atlantic Moss → green); shown in brackets on screen |
| `rollback/20261207_garden_lookup_rollback.sql` | Drops functions, sizes and settings; media and Can't-find-it reports kept as `*_archived` if they hold rows; bucket deleted only if empty. Colour words alone: `delete from garden_lookup_settings where kind='colour_word'` |
| `tests/run_local.sh` | Reproducible local run of everything below (disposable PostgreSQL 16+ with dblink) |

Statuses re-read from the live database 29 Nov 2026 (function markers and `function_backup` labels); provenance_02 confirmed not applied.
Confirm with `select delivery_app_selfcheck();` and `select distinct label from function_backup;` before relying on them.

Applied directly (narrowing / read-only, before or alongside this folder): app RPC privilege narrowing,
`delivery_app_selfcheck()` (now also flags SECURITY DEFINER pricing functions callable by anon/authenticated and lists
invoker pricing functions still callable by them), `produce_price_items` narrowed to service_role.

## Local validation (reproducible)
`PGHOST=/tmp PGPORT=54329 PGUSER=postgres db/tests/run_local.sh` builds fresh databases from `tests/local/base.sql`
(production table structure, no data; production helpers that the tests exercise are copied verbatim — including the
caller chain `produce_price_for_invoice` -> `produce_price_items` -> `delivery_tasks_add`; unrelated helpers and the
pricing-maths view are explicit fixtures), applies 01 / 02 / 03 as single transactions and runs:
- `tests/provenance_02_checks.sql` + 02 rollback guard / clean rollback / re-apply;
- `tests/pricing_03_selftest.sql` against a Square stand-in in a SEPARATE database reached through dblink
  (`tests/local/square_mock_store.sql`), so a "Square" write survives a rollback here exactly like a real call; the
  stand-in enforces versions and idempotency keys. The real Square call (`square_api`) raises if reached;
- `tests/pricing_03_concurrency.sh`: three sessions (slow confirm holding the item lock, newer invoice touching two items
  in reverse order, confirm on the other item): no deadlock, one write, correct supersede order;
- 03 rollback guard and evidence-preserving rollback (`tests/pricing_03_rollback_checks.sql`).
Last run (26 Nov 2026, rev 2c): provenance_02 8/8 + 4 rollback checks; pricing_03 84/84; concurrency 6/6; 03 rollback 2 + 9/9.
Rev 2c: when Josh leaves a register price as it is after staff already confirmed the group, the job asks staff to put
those physical tags back to the register price ('restore'), then closes; rollback refuses while such a step is open.
Rev 2b (after review of 49f251a): unknown-price halves can close as skipped/superseded without inventing a price
(owner skip, newer price, Keep, rollback all tested); every job reads only its CURRENT proposal's operations when a
delivery card is reused by a newer revision (tested); owner resolution is wired end to end — Edge
`POST /owner/price-ops/:id/resolve` and a "Register prices to check" section on Josh's screen (active once 03 is applied).

## Pending approvals (each needs a specific yes; the Supabase prompt shows potentially destructive SQL)
1. `provenance_02_schema` (rev 2): adds 4 derived key columns to processed_invoices and fills them; new trigger;
   new tables invoice_identity_exception (seeded with existing collision groups — count in the restricted record),
   invoice_line_stock, ingest_unmatched_line. No deletes; no changes to stock, lines, prices, Square or email.
2. `pricing_03_tag_confirm` (rev 2): owner-approved pricing workflow. Adds columns/status values and two evidence tables
   (price_apply_op, price_apply_audit), backs up 6 functions, marks every existing tag job `tag_only`, replaces the 4
   price-writing paths so they create authorised proposals + tag jobs. Applying it changes no prices; afterwards the
   register changes only on staff confirmation (or owner flow -> staff confirmation). Live effect: the 5-minute
   produce sweep and nightly rules stop writing Square directly. Deploy order: Edge build with the two-call confirm
   (claim, then apply; falls back to the old single call before 03 exists) first, then 03.

## Not yet written (next packet)
Line-aware booking (`ingest_invoice_line_for`), ingest_invoice reservation/lock + identity policy, resolver wrapper,
exceptions view, rollback-only provenance tests; receipt dispatch reconciliation and mocked Edge receipt tests.

## New-stock setup repair evidence

See [the 30 November handover](../docs/handover-2026-11-30-new-stock-hardening.md) and `history/20261130_new_stock_hardening/` for the six applied records, capture hashes and rollback constraints. Historical records are not fresh-install migrations.
