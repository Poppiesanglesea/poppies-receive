# Handover: Josh's replies on waiting set-ups (PR 100), 18 Dec 2026

## What is live (released by Claude on Josh's yes, Fri 18 Dec ~10 am Melbourne)
- SQL `20270112_setup_reply` (Supabase migration `setup_reply`): `new_stock_name_blank()` (service_role only), naming step at the end of `new_stock_wire`, `josh_match` in `new_stock_apply`. Live md5: new_stock_apply 3937a22e…, new_stock_wire 18b27536….
- SQL `20270111_new_stock_brand_tiles` was already live (migration `new_stock_brand_tiles_and_guards`, 17 Dec). The repo file now matches the applied text.
- Edge `new-stock-setup` v9 (Supabase version 9), live index.ts sha256 5e56bec6…d10d = repo.
- Edge `owner-setup-reply` v1 (Supabase version 1, verify_jwt off), index.ts 9de120a5…, auth.ts 1c3f2f3f… = repo. /health ok, hook true; no key = 403.
- Page: merged with PR 100 (GitHub Pages).

## How it works
Josh tab > Waiting for a price > a waiting line shows the plan and a suggested price. Set price and create (delivery-app /owner/price), Yes match it / Yes leave it out (owner-setup-reply /confirm), or type what to change (owner-setup-reply /reply, Claude redoes the plan; saves a plan only). The price and confirm writes only take a line still `needs_josh`, so a second tap gets 409.

## Tested (Stage 1)
703/703 unit tests, deno check, browser smoke. Live rolled-back SQL test with Square mocked: staff cases identical before/after; rename sends the real Square object back with only the name changed; failed rename keeps the new product with a note; one Square create on a double tap; both rollbacks restore the exact live functions.

## Not tested yet
A real Claude re-plan, a real Square rename (same GET-then-upsert as live price changes), a real phone. Nothing was waiting on release day: test with Josh on the next new product (he types an instruction, checks the plan, taps create; then read back Square + Supabase: tile, names, price, GST, barcode, vendor link, stock, no duplicate).

## Undo
`db/rollback/20270112_setup_reply_rollback.sql`, then redeploy new-stock-setup v8 (main before PR 100) and delete owner-setup-reply if needed. Names already given in Square stay.
