# Set-up note and "Also sold as halves" — 6 Dec 2026

**Josh's decision (6 Dec 2026):** staff can add a note to a new product, and tick "Also sold as halves". Set-up then
creates "<X> Whole" and "<X> Half" automatically, like Cabbage Whole / Cabbage Half.

## Live now (SQL, `db/migrations/20261213_setup_note_also_half.sql`)
- `new_stock_make_half(line_id)` (service_role only): after the whole is created and linked, creates "<X> Half" with the
  same variation name, category and GST, at exactly half the whole price (variable if the whole is variable), SKU
  "<whole sku>-H" when the whole has one, Harvey's/supplier vendor at half cost, **track_inventory off** (like Cabbage
  Half; the inventory push only covers the whole). Maps to the same stock item at `retail_units_base` 0.5. If "<X> Half"
  already exists in Square it adds/links the variation instead. Idempotent.
- `new_stock_apply`: an also_half new item is named "<X> Whole".
- `new_stock_wire`: calls the half maker; a failure is noted on the line and never undoes the whole.
- `delivery_count_answer` gains optional `p_setup_note`, `p_also_half` (old 5-argument calls still work);
  `delivery_count_new_stock` and `delivery_retail_answer` carry them onto the set-up line (`staff_note`, `also_half`).
- **Bug fix:** the vendor lookup in `new_stock_wire` read `vendor_id` at the top level, but the Square mirror stores
  full vendor-info objects, so every new item got "no Square vendor found" and no cost in Square. Fixed in both functions.
- Rollback: `fn_backup_restore(fn, 'pre-setup-note-half-2026-12-06')` for new_stock_apply, new_stock_wire,
  delivery_count_new_stock, delivery_count_answer, delivery_retail_answer; `'pre-vendor-lookup-fix-2026-12-06'` for the
  vendor fix; then drop the 7-argument delivery_count_answer and new_stock_make_half.

## Waiting for Josh's yes (page + Edge v35)
- Count job "None of these — it's a new product": note box and halves tick; answered rows show them.
- Photo deliveries: halves tick per line (notes already existed). Retail waiting lines "new product": halves tick.
- Edge forwards `setup_note` / `also_half` (new product only) and keeps `also_half` on photo lines. MANIFEST rewritten.
- Tests: 417 pass (`test/setup-note-halves-ui.test.mjs`, `test/setup-note-halves-edge.test.mjs` added).

## First use
Papaya (Harvey's 707335, line 82): Papaya Whole / Red and Papaya Half / Red in Square, both variable price,
Harvey's cost $4.00 / $2.00 linked. Whole still needs a price; the half then needs half of it (not automatic yet).
