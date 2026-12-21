# Data review picks 2, 4, 5, 7 (21 Dec 2026, Claude)

Josh asked whether he is using his Supabase data as well as he could. Of the ranked list he picked:

| Pick | What it does | Where |
|---|---|---|
| 2 Labour current | Nightly Deputy sync (6:20 am) also writes every fully approved day into `labour_daily`, which all labour reports read. Was a weekly load (last covered 13 Dec). A day with any unapproved timesheet is left alone. | `db/migrations/20270118_labour_live_deputy.sql` |
| 4 Café margin review | 1st to 7th of each month, Josh tab > Needs your attention > Café margins: dishes over their food-cost target in the last 28 days (`reporting.item_margin_28d`, ex GST, 5+ sold), biggest dollar shortfall first, with the price that would hit target. Cost at 2x target or more says "Check the recipe cost first". Review only, no price changes. | `owner_attention().cafe` (20270120) |
| 5 Cost up, shelf not | Retail items (Grocer, Gift Store, Garden; not produce or meat) whose preferred supplier pack cost rose 5%+ (at most 3x) in the last 90 days, with no shelf price change since and no pricing-engine proposal (pending proposals are already counted under Price decisions). | `owner_attention().costs` (20270120) |
| 7 Forecast trim | `snapshot_forecast` stops saving Garden and Gift Store item forecasts (they miss by ~90-100%) and their 86,212 rows are deleted. Saves ~3,300 rows a day of ~17,800. | `db/migrations/20270119_forecast_trim_garden_gift.sql` |

Live read-only checks on 21 Dec: labour 14-20 Dec are all approved and would fill on the first run (2 Nov-13 Dec already match the weekly load exactly). Cost section: 8 items (Koala Eco +25%, Switch creatine +25%, three General Wholefoods pastas +18%, ...). Café review: 18 dishes over target; Egg & Bacon Roll ~$437 short in 28 days, Mediterranean Toastie ~$253 (flagged: check the recipe cost).

Release order (each needs Josh's yes): SQL 20270118, 20270119, 20270120 -> Edge delivery-app v53 from the Mac (`supabase functions deploy delivery-app --no-verify-jwt --use-api --project-ref xcolpextsojdtbfscvse`, then `node scripts/check-edge.mjs --live`) -> merge (Pages). A v52.1 Edge with the new SQL is fine (it ignores the extra keys); the new page with the old Edge shows the two new rows as "Couldn't check", so merge last.

Rollback: the three files in `db/rollback/` (owner attention last, after Edge goes back to v52.1). Forecast rows deleted by 20270119 only come back from a database backup.

Not done (Josh didn't pick them): weekly iPhone brief (1), rosters vs hourly trade (3), markup gaps by category (6). Bigger forecast saving still open: Grocer item snapshots are ~12,000 rows a day.
