# Variable weight • 30 December 2026

Draft for review. No release or live item changes. Keep the current 10-cut scanner and separate Bannockburn rule until tested.

## Owner workflow

Open Josh → More → Variable weight on the Grocer page. The list flags price, stock, mapping and SKU issues when opened or refreshed. Retail prices in this view come from the configured rates. The Square comparison uses the synced catalogue.

1. Use Product set-up for a new stock record. This first release converts an existing single, active Cherry Tree pack variation mapped to a kilogram stock item with a 1,000 g supplier mapping. A missing SKU can match a unique invoice code. Duplicate or archived matches, sold-out overrides, multiple vendor records and mismatched rates require review.
2. Add a product. Enter the original 29 code, grams, dollars/kg and original price or select one cropped label for Claude. Review what the photo reader returned. No photo is stored by this feature. Discounts stay separate.
3. Compare the proposed item with the actual label and invoice. Confirm all stock uses the same price/kg. Pause sales of that cut during the change. The owner confirmation is required before the existing Square variation and its vendor record change.
4. Trial the generated code, verify the original pack price, another Cherry Tree cut, Bannockburn and a normal grocery item. Clear the cart without charging. Only then scan Save, reconnect and retest. Confirm each successful scan in the list.
5. If the trial fails, reconnect to restore saved scanner settings. Keep the new product on hold. A scanner reset does not undo a Square change. A pending operation can re-read the variation and finish from the saved operation. Escalate a persistent conflict for manual comparison before any further changes.

## Checks and release

Run Node 24+ with `node --test test/variable-weight*.test.mjs`. Pipe `node test/variable-weight-sql.mjs` to `psql -X -v ON_ERROR_STOP=1` in a disposable local database. The fixture uses temporary tables, fake Square and rollback. Do not run the production migration as a test. Validate the live definition fingerprint and cron role visibility before release. The branch adds ten Cherry Tree codes and preserves Bannockburn on its own header. The encoder caps the combined profile at 14 Cherry Tree products. Only the original ten-rule format has hardware evidence. Verify 11 and the larger 12–14 symbol size before relying on them.

Use an isolated Square Sandbox and non-production database with corresponding sandbox units, vendor and variation IDs for integration and reversal. Verify that the vendor record and variation can be submitted together, current-unit cost, sibling preservation, location availability, rejection and timeout behaviour. Check the catalogue and SKU cache are current, the photo model is available, and the owner auth endpoint rejects staff keys. The edge function uses the existing project owner-key helper and Claude credentials. Deploy with the same gateway settings as owner-setup-reply. Verify on phone and iPad with actual photos and test the first gram deduction after an authorised sale. Never sell a label whose till total differs. The 435 g traditional beef sausages and 273 g thigh samples can calculate a cent high. Review these on the register.

Apply the migration transactionally before the edge function and page release. Keep the previous client available. Reverting the page does not revert SQL or sales. Disable writes first. Preserve weight_changes and the registry while weighted items remain in use. For an uncertain write, compare the saved before_state and payload against the current variation, vendor, stock mapping and scanner profile. Never replay a stale snapshot or overwrite a later edit. Reversing a conversion requires a fresh version check, owner review of both objects, rechecking the old price and units, and restoring the previously saved scanner profile. Do not reverse genuine stock movements.
