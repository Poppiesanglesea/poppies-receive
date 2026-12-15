# Wastage

Under Stock → Log wastage, scan or search and select the matching item. Check the selling unit. For example, a retail bag counts as one unit. Enter the number of selling units discarded, choose a reason and your name, then review the deduction.

**Deduct from Square** is offered for active, uniquely linked Grocer items with whole selling units, positive available stock and a healthy sync. Confirm only losses that have not already been counted out. The app records one negative waste movement together with the log entry. The existing half-hourly sync pushes the new balance to Square. The log reports when a successful inventory sync has run. This does not prove individual receipt. A later full stocktake replaces the earlier balance.

Use **Already adjusted** if the loss is already reflected in Square. Use **Not tracked** for items outside stock tracking. Use **Check needed** for ambiguous matches, a quantity above the recorded balance, unlisted products, weighed items, partial packs or other departments. These choices only log the loss. No guessing pack sizes, changing daily allowances or placing orders.

Staff see today's last 15 entries without names or notes. Retry an uncertain save on the same screen. Before re-entering after a reload check the recent list. Matching name, quantity and unit within five minutes prompt a duplicate check. Confirm only for a separate loss.

Josh → More → Wastage log shows pending checks and other entries from the last 28 days. Check daily allowances, recent counts and adjustments before correcting a discrepancy in Square. Mark checked closes a manual review. Void applies to log-only entries. For an incorrect stock deduction, recount in Square and verify the next sync.

Install the original restricted log migration once, then the Square deduction migration, Edge v45 and the page. Roll back the page and Edge first. Preserve audit records and roll forward after any live deduction. Run both SQL tests in transactions with rollback. Never call the production Square writer to test a loss.

## Staff flow candidate, 15 December 2026

PR #81 adds recovery for confirmed Square deductions. An uncertain save leaves a warning on the device. Reopen Wastage in the same tab and tap Retry save. The app reuses the original operation and details. Reopening alone sends nothing. When the original tab is gone or the retry is over 12 hours old, check the log with Josh before clearing the warning. Clearing does not change stock. Do not enter the same loss on a different iPad. Separate devices still rely on the five-minute duplicate check. Clearing browser data removes local protection.

Only the operation ID, product, quantity, unit and time are stored in the persistent warning. The original request, including name and note, stays in session storage for retry. A successful save clears both. If the device cannot store recovery information, the app blocks the deduction. Log-only entries do not have cross-reload retry.

PR #84 separately passes a linked stock ID from open use-by notes. With v45, select the product from search. With v46, verify the suggested product, enter the amount discarded and confirm only if Square needs a deduction. The use-by reminder remains open.

Release checks for Josh and the reviewer

- Verify the current server hashes, review #84 and release only with approval. No new migration. Redeploy the previous v45 source if the lookup regresses.
- Review #81 and approve publishing separately. Keep Today calendar, check practice counts, confirm Back returns to the selected product and test invoice controls on a shop iPad and iPhone. Use synthetic data for failure tests.
- Before reverting a page, resolve any pending deduction warnings on each device. Revert the page merge without altering production stock or deleting log entries.
