# Grocer dry goods pilot

Owner only, under Josh → More → Dry goods preview. Read-only. Nothing is saved, ordered, emailed, posted to stock, or sent to Square. The parked ordering feature stays off. Owner-entered counts and schedule changes are for this view only. Changing tabs or reloading clears them.

## Scope

The 78 stock IDs were selected from shelf-stable ranges across four suppliers on 15 December 2026. Explicit IDs are deliberate because category alone includes chilled items. No produce, meat, dairy, weighed or recipe lines. Review storage requirements, any reclassified products, pack conversions and current prices before expanding the list. A supplier price with a pack size of one is not proof that single units can be ordered.

## Use

1. Check eight lines at a time, starting with non-positive balances and then shortest estimated cover. Count shelf plus back stock in sellable units. Include confirmed units due by the proposed delivery. Blank means unknown. An on-order flag is not a purchase order feed.
2. Check the supplier settings. Days until arrival and order cycle are editable scenarios. The page does not calculate next cut-offs, holidays, terms or available credit. Unconfirmed terms and thresholds are shown for checking. Totals cover this subset only, with no freight or automatic fill to minimum.
3. Review Draft top-ups and compare with the manual order. Review held lines under All products. No auto-send. The rate weights, three-day buffer, 90-day cost window and 56-day cover ceiling are trial assumptions. Stockouts, seasonality and days of missing sales data can bias rates.
4. Before using operationally, reconcile opening balances and outstanding orders, verify buying multiples, supplier calendars and account terms, and backtest against actual sales. For the first two to four weeks compare quantity differences, stockouts, overstock and time spent on checks. Automatic purchasing is outside this change.

## Release

Staged only. Apply the additive SQL in a test project, test the service role and staff denial, verify delivery-app source hashes, then test the owner screen with v43. Revert the page and Edge before dropping the RPC with the rollback file. The SQL body can be checked as a standalone SELECT without installing the function. No supplier costs, live snapshots or device credentials belong in git.
