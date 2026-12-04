# Café lines in Josh's owner view — handover (4 Dec 2026)

Josh, 4 Dec 2026: "Make a spot for cafe items in app like you mentioned but just for my app, not the staff iPad."

## What Josh sees
Home → Josh-only row → **café lines (N)**. Invoices with café lines the system couldn't match. On each line:
1. Pick the item (suggested matches from the same supplier first, or search café items).
2. Type how many of the item's count unit are in one invoice unit (never pre-filled; earlier packs from that supplier are shown as a hint only).
3. Trim the match words to the part that stays the same on future invoices.
4. **Check** → preview of every waiting line it will book (same words, same department), cost per unit, and warnings (cost more than 40% off the current cost, other mappings with similar words, item in another department, no quantity on the invoice).
5. **Book it** → `map_unmatched` live: the map row is made and every covered waiting line is booked at its own invoice date.
Or **Not stock** with a reason (optionally ignore that exact line on future invoices).

## Where it runs
- Edge function **`owner-cafe-lines`** (separate from `delivery-app`, same pattern as `owner-tag-price`): owner key only; device key → 403. v2 `owner-cafe-lines v2 2026-12-04 suggest`.
- SQL (migrations `cafe_lines_owner_01`, `cafe_lines_owner_02_fast_list`): `delivery_cafe_lines_list()`, `delivery_cafe_suggest(ids)`, `delivery_cafe_search(id,q)`, `delivery_cafe_preview(id,body)`, `delivery_cafe_answer(id,action,body,op_id,by)` (only writer, idempotent on op_id), table `delivery_cafe_answers`.
- Scope: open lines in `v_ingest_unmatched_open` whose department is Cafe (or blank).

## Verified 4 Dec 2026
- SQL in rolled-back transactions: list, search, preview, map (2 lines booked, op_id replay booked nothing twice), not-stock, invalid amount / reason / resolved line.
- Live: health 200; owner list 200 (~0.7 s); suggestions 200; shop device key 403 on list and suggest.
- Tests: 241 pass (`test/cafe-lines-edge.test.mjs`, `test/cafe-lines-ui.test.mjs` new).
- **Not yet used on Josh's phone.** First real booking changes stock.

## Rollback
- Page: revert this commit (removes the button and screen).
- Function: delete `owner-cafe-lines` (nothing else calls it).
- SQL: `db/rollback/20261204_cafe_lines_owner_01_rollback.sql` (mappings already made stay; they are ordinary map rows).
