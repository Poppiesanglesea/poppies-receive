# Grocer dry goods pilot

Owner only, under Josh → More → Dry goods preview. Read-only. Nothing is saved, ordered, emailed, posted to stock, or sent to Square. The parked ordering feature stays off. Owner-entered counts and schedule changes are for this view only. Changing tabs or reloading clears them.

## Scope

The 78 stock IDs were selected from shelf-stable ranges across four suppliers on 15 December 2026. Explicit IDs are deliberate because category alone includes chilled items. No produce, meat, dairy, weighed or recipe lines. Review storage requirements, any reclassified products, pack conversions and current prices before expanding the list. A supplier price with a pack size of one is not proof that single units can be ordered.

## Use

1. Check eight lines at a time, starting with non-positive balances and then shortest estimated cover. Use verified shelf plus back stock in sellable units. Include confirmed units due by the proposed delivery. Blank means unknown. An on-order flag is not a purchase order feed.
2. Check the supplier settings. Days until arrival and order cycle are editable scenarios. The page does not calculate next cut-offs, supplier closure dates, terms or available credit. Unconfirmed terms and thresholds are shown for checking. Totals cover this subset only, with no freight or automatic fill to minimum.
3. Review Draft top-ups and compare with the manual order. Review held lines under All products. No auto-send. The rate weights, three-day buffer, 90-day cost window and 56-day cover ceiling are trial assumptions. Stockouts, seasonality and days of missing sales data can bias rates.
4. Before using operationally, reconcile opening balances and outstanding orders, verify buying multiples, supplier calendars and account terms, and backtest against actual sales. For the first two to four weeks compare quantity differences, stockouts, overstock and time spent on checks. Automatic purchasing is outside this change.

## Release

Use the combined v44 build after the storeroom release. Verify the service role, staff denial and delivery-app source hashes before releasing the owner page. Never reapply the live count guard or batch fix. Revert the page and Edge before dropping the RPC with the rollback file. The SQL body can be checked as a standalone SELECT without installing the function. No supplier costs, live snapshots or device credentials belong in git.

## Review safeguards

Keep staff counts in one place. A Square physical count can be overwritten by an outbound sync. Until provenance and later sales are reconciled, use only a verified count for the preview. Do not import sync-generated physical counts as staff entries. The invoice warning covers the current Melbourne date and seven preceding dates. Older unreceived orders still need a check.

Incoming accepts an aggregate or a temporary list of references per item. Combine split lines from one order first. Open balances need an arrival date between today and the expected delivery inclusive. Blanks, duplicates, invalid quantities or dates, and conflicting input methods hold the line. This list does not persist or fetch purchase orders.

School holidays can be modelled at 75–150% of normal consumption for the flagged days. The default is neutral. Public holidays flag possible closures without increasing demand. Missing calendar days use normal demand and show a warning.

The 28-day comparison rebuilds an opening ledger using only entries recorded and effective before the window, with the same sales weights and a fixed 31-day target including buffer. It compares estimated need in single units with later delivery ledger entries. Current pilot membership is used retrospectively. Opening stock may reflect unreceived invoices, current mappings may have changed and an invoice does not establish order or receipt date. This is a diagnostic, not a measured saving. No supplier-specific private terms in source.

## Square physical counts

The live database guard runs during the existing half-hourly order poll and before direct inventory pushes. It imports identified staff physical counts at their original time on active Grocer scan items with a unique sync mapping, a single-unit conversion and no perishable flag. Produce is excluded. Full stocktakes include shelf and back stock. A push from the inventory sync never becomes a fresh staff count. Later transactions apply on top of the count. No new staff count screen is required.

The ledger uses the latest absolute stocktake, then strictly later movements. Historical comparisons use the same rule with a separate cutoff for records available then. Invoices may be booked before arrival. Reconcile in-transit stock separately if a physical count falls between invoice and delivery.

Owner database checks after a poll

- Inspect checked_at, through_at and last_error in square_count_guard.state. An unavailable or incomplete history suspends the outbound push. The previous checkpoint remains in place for retry, with 15 minutes of overlap.
- Inspect square_count_guard.events for outcomes beginning with review. Those variations are withheld from outbound sync. Check mapping, timing and whether the count was a complete physical count. A newer eligible staff count can clear a hold.
- If the poll or writer is ever replaced, preserve both calls to square_count_guard.pull() and the unresolved-event filter. Keep these functions postgres-only. During recovery, suspend inventory pushes while leaving sales polling active. Retain event IDs and ledger history.

## Owner review and Square counts

The preview depends on the live Square count guard. The fixed, parameterless function uses qualified database names and a restricted search path because the service role cannot read the underlying inventory tables directly. Only service_role can call it through the API. The owner gate must remain in place at the Edge. Run `db/tests/grocer_shadow_access.sql` in staging after installing this RPC to verify execution and role isolation before release.

The preview uses a Square balance only if the latest staff event matches the current ledger anchor, the last poll and guard checks succeeded within 45 minutes, the count is at most seven days old and there are no later non-sale movements, late delivery entries or unresolved count conflicts. It subtracts subsequent sales. An active order or delivery flag prevents prefill. Incoming quantities can remain unknown only when checked stock covers the whole target and there are no other holds. Supplier confirmation can fill empty, unflagged lines with zero and is reversible.

The priority list directs physical checks to Square. It omits already entered balances, recent invoices, standing or open orders and flagged delivery issues. A missing or non-positive ledger with recent sales warrants a check even without a delivery estimate. A positive balance below a known target also warrants a check. The four-digit barcode suffix is a visual aid only.

Cycle estimates use the median interval across at least four distinct invoice dates over 105 days. Payment timing is shown as observed only when both latest distinct invoices have the same interval. Unit-priced lines use a carton estimate only when positive booked lines for that item and supplier agree on an explicit carton marking and the quantities divide evenly. Mixed evidence holds positive top-ups. No automatic substitution, spending or supplier communication.

### Weekly sales check

The owner can compare six consecutive seven-day periods ending yesterday in Melbourne. The supplier filter changes the sample. Each weeks entry contains the start date, days since first known activity, prior 7/28/56 days sold and the following seven days sold. Only activity recorded before the local start of each period informs that forecast. Late sales still count towards the observed result.

Each eligible item and week gets equal weight. Compare the mean absolute unit error of the trial rate against prior 28-day sales divided by four. Held sales remain visible separately. The sample uses today's pilot catalogue. Stockouts can suppress recorded sales and past edits may have changed the ledger. This comparison cannot establish historical order needs or justify automatic purchasing.

### Supplier drafts and forecast sensitivity

Private estimates in grocer_trial.profiles expire after 90 days. Confirmed schedule settings take precedence. Recheck actual order and receipt dates, thresholds and trading terms with suppliers. No estimates are copied into the real order settings. The basket lists only positive recommendations and shows the quantity calculation, retail units, estimated cost and holds. The subtotal excludes freight.

The weekly comparison scores a lower demand scenario at 80% over three complete weeks. This is an exploratory comparison on known history. In forward planning the optional reduction applies only to ordinary weekdays and weekends. Public holidays and missing dates stay neutral. School holidays have their own control. The normal forecast remains the default. Use the earlier warning for low cover even when trying lower demand.

### Six-week forward comparison

Freeze on Tuesdays for six Wednesday–Tuesday weeks starting 16 December 2026. First capture on installation, then the scheduled attempt at 20.15 and retry at 21.15 Melbourne time. Each uses complete days through the preceding Monday. Never backfill a missed forecast. The job removes itself on the first Tuesday after the last capture. The only writes are private trial records. Counts and supplier orders are untouched.

Score from 6 am the following Wednesday. Use the same eligible lines for the trial rate and four-week average. Show excluded sales separately. Late sales can change the observed total. Hold scores when sync is unhealthy or any two-hour period lacks a successful poll. Empty shelves can still suppress sales. Next by sales gives up to five additional Square checks after the priority items.
