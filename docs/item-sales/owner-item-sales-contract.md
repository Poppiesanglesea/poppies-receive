# Owner item sales: server contract (v50 draft, 17 Dec 2026)

Josh's ask (17 Dec): units **and** money figures for one product on his iPhone. Owner devices only. Not part of Help.
Staff will later get a units-only look-up through Help (approved for after the 29 Dec pilot review; not in this PR).

Split: Claude owns the SQL, the Edge route and their tests (this PR). Codex owns the screen in `index.html`.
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

## Suggested screen (Codex's call)
Josh -> More -> Item sales. Search box, then one card: name, Last 7 days and Last 28 days (units, net $, discounts $),
an 8-week units bar or list, sizes when there are several, footer "Up to <data_to time>. GST incl, before refunds."
