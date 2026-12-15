# Running low · storeroom check

Select a listed Grocer product in Stock → Running low. The device makes a single optional read after selection, outside autocomplete. A high Square total can include stock on display. It does not prove anything is in the storeroom.

- Found enough returns to the list with no request or stock change.
- Still low or unsure keeps the existing quantity and note. Tap a name to report it. A short note includes the Square total where it fits within the existing 300-character limit. A full staff note takes priority.
- A missing, slow or unreliable count leaves the regular name buttons available. A request already on the list keeps its original behaviour. Customer enquiries and unlisted products are unaffected.

The trial threshold is the largest of three units, seven days of recent sales and a quarter of the last 28 days of sales, rounded up. Restrict to active, uniquely mapped, unit-counted pantry, confectionery, household, pet and personal care products. Exclude recent invoice bookings, unresolved count or pack issues, pending mapping checks, short shelf lives and stale or failed synchronisation. Read the selected Square location and variation directly. The 2.2 second device timeout deliberately favours letting staff report a shortage.

## Release notes

Requires the separately installed Square count guard. Stage the service-only SQL, then the Edge code, then the page. Check authenticated device reads and staff submissions on staging. Never apply the other draft ordering migration as part of this feature. Regenerate the build identifier and Edge manifest when combining with another branch. To revert, restore the prior page and Edge before using the rollback SQL.
