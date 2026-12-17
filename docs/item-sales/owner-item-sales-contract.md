# Owner item sales: server contract (v50 draft, 17 Dec 2026)

Josh's ask (17 Dec): units **and** money figures for one product on his iPhone. Owner devices only. Not part of Help.
Staff will later get a units-only look-up through Help (approved for after the 29 Dec pilot review; not in this PR).

Claude built the SQL, the Edge route and the screen (Josh said "Go ahead" / "Build", 17 Dec). The screen is a self-contained block in `index.html` (`itemSalesScreen`, `itemSalesFind`, `itemSalesShow`) plus one owner-only button in Josh -> More.
Release on Josh's yes: SQL `20270105_item_sales`, then Edge v50 from the Mac, then merge.

## Find the product (existing)
`GET /order-items/search?q=<name or barcode>` (device key) returns up to 20 `{stock_item_id, name, department, ...}`.

## GET /owner/item-sales/:stock_item_id  (device key + owner key)
- 403 without the owner key (checked before any database call), 405 for non-GET, 404 `No such product.`,
  503 `Item sales aren't set up yet.` before the migration, 503 `Couldn't load item sales. Try again.` otherwise.
- 200, product not linked to Square: `{ ok, stock_item_id, name, linked: false, money: true }`.
  Show "Not linked to Square, so no sales can be shown" (never "0 sold").
- 200, linked:
```json
{ "ok": true, "stock_item_id": 5, "name": "Oats 500g", "linked": true, "money": true,
  "today": "2026-12-17", "data_to": "2026-12-17T06:30:00+00:00", "variations": 2, "refunds_included": false,
  "last_7":  { "from": "2026-12-11", "to": "2026-12-17", "units": 3, "orders": 2,
               "gross_cents": 2500, "discount_cents": 100, "net_cents": 2400, "gst_cents": 218 },
  "last_28": { "...": "same keys" },
  "weeks":   [ { "from": "2026-10-27", "to": "2026-11-02", "...": "same keys" }, "8 Monday-Sunday weeks, oldest first, last one partial" ],
  "by_size": [ { "size": "500g", "...": "same keys, last 28 days" } ] }
```
- Days are Melbourne days and include today so far. `data_to` = when Square orders were last fetched (every 30 min).
- Money is in cents and GST inclusive: gross (before discounts), discounts, net (= gross - discounts, what was taken),
  GST (included in net). Net ex GST = net - gst.
- `units` can be fractional for weighed items. `by_size` is empty when the product has one Square variation.
- Refunds are not deducted (`refunds_included: false`): say "before refunds" near the money.
- No margin: sales lines carry no cost.

## Screen
Josh -> More -> Item sales (owner devices only). Search box, then: 7 and 28 days (units, net $, discounts $), 28-day gross, GST and
number of sales, 8 weekly unit bars, sizes when there are several, footer with the fetch time (Melbourne), GST incl, before refunds.
Check: `docs/item-sales/item-sales-mobile.mjs` (27 checks at 320/375/820, staff device, unlinked, not set up, escaping).

## v51 additions (17 Dec 2026, migration 20270107_item_sales_v2, Edge v51)
- `data_to` (and `covered_to`) is now the last good Square poll (`square_poll_log` status ok, not partial, not dry run), not
  the order fetch time. `coverage`: `ok` (within 75 min), `stale` or `unknown`. `today_included` is true only when that poll
  was today in Melbourne. The screen shows the Melbourne date and time and warns when stale or unknown.
- `data_from`: first Square order on record. Weeks wholly before it come back `{units: null, no_data: true}` and show "No data",
  never 0. Rows partly before it carry `partial_history: true` (starred on screen).
- `history`: `discontinued_included` (inactive variations still linked only to this product: kept, their sales count),
  `relinked_excluded` (a variation also linked to another product at any time: left out of both, so nothing double counts),
  `incomplete`. `by_size[].discontinued` marks sizes no longer sold.
- `avg_weekly_units` (last 28 complete days / 4, only with 28 days of history), `prev_avg_weekly_units` and `change_pct`
  (the 28 days before that, only with 56 days of history and a non-zero earlier period).
- `estimate` (owner only, advisory, never orders or changes stock): `days_left` and `suggested_qty` only when stock is reliable
  (`staff_waste_target`: strict scan item, recent good count, ledger = Square), all sizes have a unit size, coverage is ok, 28 days of
  history and sales in them; the order also needs one regular supplier (last 120 days of booked invoices) with confirmed delivery
  days. `suggested_qty` = daily rate x days to the delivery after next (lead time respected) - on hand, rounded up, never below 0.
  `reasons[]` explains any gap: purchase_only, stock_unreliable, units_unknown, history_short, coverage_not_ok, no_recent_sales,
  supplier_unknown, schedule_unconfirmed. Manual departments and purchase-only items are untouched.
- `item_sales(id, false)` (later staff look-up) still returns units only and no `estimate` key.
- Review fixes: missing figures come back `{units: null, missing: true}` (money keys null), never 0. `product_first_sale` and
  `comparison_available` added; average needs 28 days of this product's own sales and no relinked size, comparison 56.
  Extra reasons: manual_fresh, category_unknown, relinked_sizes, lead_time_unknown, estimate_unchecked (unknown code).
