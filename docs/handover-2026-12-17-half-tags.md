# Half/quarter shelf tags: wording + Josh's half price (17 Dec 2026)

Josh's ask (17 Dec, live iPhone screenshots): the half tag had no options like the whole, and "Try again — smaller tags" was unclear.

## What was going on (read-only checks, 17 Dec)
- Half/quarter tags are part variations on the whole's tag job; one button applies them all.
- Half = 55%, quarter = 30% of the whole's new price, rounded up to 5c. That rule went live about 9:03 pm on 17 Dec (migration produce_part_price_55_30). Another session applied it and it wasn't in the repo; it's now recorded as `db/migrations/20270109_produce_part_price_55_30.sql` (record only, md5 of both functions = live).
- Cauliflower job 279: the whole went from $7.50 to $5.70 (applied 7 Dec, Talia). The half was blocked because it had no recorded price. Baseline half prices were recorded from Square on 17 Dec, so the half is now ready: $4.00 → $3.15. Square showed $4.00. The page said "Try again — smaller tags" for this state.

## This change
- Page wording: "(+ half tag)", "Change both tags (whole and half) first.", "Both tags changed — update register"; "Whole stays $4.70. Only the half tag changes." + "Half tag changed — update register" when only the half moves; partial = "Whole price is in the register. Half price is still to go." + "Half tag changed — update register". Half rows show "55% of the whole price" (quarter 30%) and "not in the register yet".
- Josh's phone: Custom price on each half/quarter row → `owner-tag-price` v2 `POST /parts/:op/custom-price` → `delivery_tag_part_custom_price` (migration 20270110). The operation must be in the ready or failed state, on an open Produce tag job that isn't being applied. Refused above the whole's new price. The idempotency generation is bumped. The register still changes only on tag confirm. A later custom price on the whole re-derives the halves at 55%.
- `delivery_tasks_list` half rows gain `custom` + `worked_out` (guarded replace, refused if the live text moved).
- Help guide wording (delivery-app v53, built AFTER PR 99's v52).

## Tests
- 698/698 unit (`node --experimental-strip-types --test test/*.test.mjs`), incl. new `test/half-tags.test.mjs`.
- `db/tests/run_half_tag_custom_price_local.sh`: 28 checks on disposable PG16 (refusals by state, above-whole, non-produce, main op, replaced/done job, audit, gen bump, list fields, rollback).
- Screens at 375 and 820, staff and owner: /mnt/project-files/half-tags/screens/ (no sideways scroll, no page errors).

## Release order (each step needs Josh's yes)
1. PR 99 first (it changes delivery-app). Then rebase this branch, re-run `node scripts/check-edge.mjs --write`.
2. SQL 20270110 (20270109 is record only: do NOT run).
3. Deploy owner-tag-price v2 and delivery-app v53 from the Mac.
4. Merge (page goes live through Pages).
Rollback: `db/rollback/20270110_half_tag_custom_price_rollback.sql`; page/Edge revert by git.
