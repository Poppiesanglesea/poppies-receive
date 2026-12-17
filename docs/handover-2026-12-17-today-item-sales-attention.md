# Handover, 17 Dec 2026 (Melbourne): Today next job, Item sales v2, owner attention

Requested by Josh (Codex handover, 17 Dec 7:27 pm). Built by Claude on branch `claude/project-thread-i21khn`, base main 46a8e43.
Nothing is merged, deployed or applied. No production writes; live database used read-only for schema and timing checks.

## What changed
1. **Today next job** (page only, commit a93395a)
   - `nextShiftJob` order: use-by due today, then resume part-done work, then the oldest carried-over delivery
     (2+ days, "Overdue" at 4+), then the next delivery, then retail matching (oldest invoice). Practice and pending
     deliveries are never offered. Fixes #95's case: one retail invoice with 3 matches counted 3 jobs but gave no next job.
   - Deliveries to finish: carried-over deliveries (2+ days) are pinned above the newest three, with "Carried over" or
     "Overdue · N days" pills; no duplicates; "Show N more" kept.
   - After a job, Back returns to the same tab, open folds and scroll position (`openWork` / `placeRestore`). Drafts unchanged.
2. **Item sales v2** (commit 711b343, SQL 20270107 + Edge v51 + page)
   - "As of" is the last good Square poll (`square_poll_log` ok, not partial, not dry run), shown as a Melbourne date and
     time, with a warning when stale (> 75 min) or unknown. The old `data_to` was fetch time, which caused "Today up to 2:30 pm"
     on yesterday's data.
   - Weeks before Square history show "No data" (never 0); partly covered rows are starred and explained.
   - Discontinued sizes still linked only to this product are kept and labelled; a size also linked to another product
     is left out of both (no double count) and noted.
   - 4-week average, comparable previous 4 weeks and % change; days of stock left and suggested order quantity only
     when stock, unit sizes, coverage, 28 days of history, one regular supplier and confirmed delivery days all hold.
     Otherwise "not available" with a plain reason. Advisory only. Before-refunds wording kept.
3. **Needs your attention** (commit d2d6ea2, SQL 20270108 + Edge v51 + page)
   - Josh tab top panel: supplier claims open, price decisions (+ pricing-engine proposals > 3 days), staff jobs open
     4+ days, automations (latest cron run failed in 24 h, Square sync > 75 min, Xero / invoice reader / weather health),
     unusual sales (yesterday vs same weekday, outside 50 to 200%) and stock (waste/adjustment/stocktake > 7 days of sales).
   - Each area read separately: a failed source says "Couldn't check … Not an all clear". "All clear" only when every area
     was checked. Duplicates suppressed (staff-jobs and pricing-engine health rows; the old separate 4+ day list is removed).
   - `GET /owner/attention` refuses staff keys before any database call. Today unchanged.
4. Help guide (Edge) describes the new Today next job and pinned carried-over deliveries. BUILD
   "delivery-app v51 2026-12-17 owner attention item sales v2", 17 hashed files (new `attention.ts`).

## Codex review fixes (17 Dec, ~8 pm, on 33f2e78)
- Missing or malformed figures stay missing through Edge and screen: periods, weekly bars ("Missing"), sizes and estimates
  show "—", never 0 or $0. A real 0 stays 0. `Number(null)` is never used as a test (`num`/`cnt` in Edge, `isNum` on the page).
- Attention: a section is clear only when it says ok, count exactly 0 and an empty list. Anything else (missing count,
  text count, ok with items, half a pricing answer) is "Couldn't check". An attention row with a bad count says "count unknown".
- SQL estimates and comparisons use the product's own first sale (`product_first_sale`), not the store's first order.
  Any size also linked to another product blocks the average, comparison and estimate (`relinked_sizes`).
- Fresh produce, meat, seafood, dairy, milk, eggs and bakery (by category or `perishable_no_stock`) never get an estimate,
  even as scan items with a confirmed schedule (`manual_fresh`); no category blocks too (`category_unknown`).
- A missing supplier lead time blocks the order suggestion (`lead_time_unknown`); it is no longer assumed to be 1 day.
  Live, 2 of the 3 confirmed schedules (both Biodynamic) have no lead time, so they won't produce suggestions until set.
- Unknown reason codes from a newer SQL still block the numbers (`estimate_unchecked`).

## Verification (synthetic data only)
- After the review fixes: `node --test test/*.test.mjs` 690/690; `node scripts/check-edge.mjs` ok.
- Local PG 16: `db/tests/item_sales_v2_local.sql` 18 checks (incl. product history, mixed relinked sizes, fresh categories,
  missing lead time), `db/tests/owner_attention_local.sql` 7 checks, original
  `db/tests/item_sales_local.sql` still passes; both rollbacks tested.
- Playwright at 320, 375 and 820 px: `docs/item-sales/item-sales-mobile.mjs` 33/33,
  `docs/attention/attention-mobile.mjs` 24/24 (Today and Deliveries fit; Coming up strip scrolls sideways by design).
- Live read-only timing of the stock check: 43 ms.

## Release order (each step needs Josh's yes; Codex owns release by default)
1. Apply SQL `20270107_item_sales_v2.sql`, then `20270108_owner_attention.sql` (rollbacks in `db/rollback/`).
2. Deploy Edge v51 from the Mac checkout; confirm `/health` hashes match the PR head; `/owner/attention` without keys = 401.
3. Merge the PR (page goes live on GitHub Pages).
Page against old SQL is safe: Item sales reads as "coverage unknown"; attention says "not set up yet".

## Limitations
- Days left / order quantity will rarely show today: only scan items passing `staff_waste_target` qualify, and only ~3
  supplier schedules are confirmed. That is deliberate.
- Unusual sales uses Square order totals before refunds; the stock check skips items with no sales in 28 days.
- supplier_claims has no rows yet, so that area shows clear live.
- Not checked on a real iPhone or shop iPad.
