# Wastage

Under Stock → Log wastage, scan or search and select the matching item. Check the selling unit. For example, a retail bag counts as one unit. Enter the number of selling units discarded, choose a reason and your name, then review the deduction.

**Deduct from Square** is offered for active, uniquely linked Grocer items with whole selling units, positive available stock and a healthy sync. Confirm only losses that have not already been counted out. The app records one negative waste movement together with the log entry. The existing half-hourly sync pushes the new balance to Square. The log reports when a successful inventory sync has run. This does not prove individual receipt. A later full stocktake replaces the earlier balance.

Use **Already adjusted** if the loss is already reflected in Square. Use **Not tracked** for items outside stock tracking. Use **Check needed** for ambiguous matches, a quantity above the recorded balance, unlisted products, weighed items, partial packs or other departments. These choices only log the loss. No guessing pack sizes, changing daily allowances or placing orders.

Staff see today's last 15 entries without names or notes. Retry an uncertain save on the same screen. Before re-entering after a reload check the recent list. Matching name, quantity and unit within five minutes prompt a duplicate check. Confirm only for a separate loss.

Josh → More → Wastage log shows pending checks and other entries from the last 28 days. Check daily allowances, recent counts and adjustments before correcting a discrepancy in Square. Mark checked closes a manual review. Void applies to log-only entries. For an incorrect stock deduction, recount in Square and verify the next sync.

Install the original restricted log migration once, then the Square deduction migration, Edge v45 and the page. Roll back the page and Edge first. Preserve audit records and roll forward after any live deduction. Run both SQL tests in transactions with rollback. Never call the production Square writer to test a loss.
