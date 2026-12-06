# Today in one request, and a faster supplier list — 6 Dec 2026 (file dated 14 Dec)

Public repo: technical outcomes only. Josh asked for faster loading and chose both fixes (6 Dec).
Nothing orders, emails, posts or changes Square, stock, prices or invoices.

## Measured before (live, 6 Dec)
- Today made 5 requests at once (/notes, /deliveries, /retail-lines, /shift, /calendar). Warm, from Melbourne: 0.8–1.9 s
  until all were back; Edge p50 per request 0.5–1.5 s. In the database these take 2–15 ms (retail lines ~0.4 s), so most
  of the time is per-request overhead.
- New delivery's supplier list (GET /suppliers): 5.7 s in the database, p50 6.6 s at the Edge.
- Running delivery-app in Tokyo next to the database (`?forceFunctionRegion=ap-northeast-1`) was tested live: no gain
  (server time 424 vs 460 ms; same end to end). Not done.

## What changes
1. **SQL `db/migrations/20261214_supplier_list_faster.sql`.** `delivery_supplier_list` makes each supplier name
   canonical once instead of once per invoice row per supplier. Same rows and "usual" flags for Grocer, Garden, Gift
   Store and Cafe (md5, live, read-only). 5,698 ms -> 44 ms. Guarded on the live body's md5; rollback restores it.
2. **Edge v36 (index.ts only).** `GET /today?from=&to=` runs Today's five reads side by side through the same handler
   (same key check and answers) and returns `{ ok, parts: { "<path>": { status, body } } }`. One failing part doesn't
   sink the others. The handler is now a named function (`handle`) so it can call itself; nothing else changes.
3. **Page.** Today asks `/today` once. `api()` serves each of Today's reads from that reply; if `/today` is missing
   (older server) or fails, each part loads on its own as before. The reply is saved on the device (`pd_today`, per key,
   12 hours); on the next open Today is drawn from it at once with "Updating…", then redrawn from the fresh reply. Any
   POST drops the saved copy. Note photo links in a copy older than 50 minutes are left out (they expire after an hour).

## Release order (each needs Josh's yes)
1. SQL (any time).
2. Edge v36 from Josh's Mac clone (/Users/josh/poppies/poppies-receive-git, fetch and check out this PR's head),
   `node scripts/check-edge.mjs`, `supabase functions deploy delivery-app --no-verify-jwt --use-api --project-ref xcolpextsojdtbfscvse`.
   Compare the deployed files with the repo.
3. Merge (page). Deploying Edge first means the page never asks a server without /today.
Rollback: SQL rollback file; redeploy Edge v35 from main 9f5392a; revert the merge.

## Evidence
- Node tests 435/435, including `test/today-bundle-edge.test.mjs` (loads the real index.ts with stubbed Supabase:
  /today parts equal the separate routes, 401 runs no reads, one failing part) and 4 new Today tests in
  `test/tidy-screens.test.mjs` (one request; fallback; saved copy drawn then refreshed; POST drops it; old/other-key copy
  ignored).
- Smokes: notes 12/12, garden 11/11. staff (2), pilots (4) and ordering (1, a 404 for an unmocked route) fail the same
  way on main 9f5392a before this change; not touched here. Calendar smoke needs a local PostgreSQL setup; not run.
- SQL: migration, guard refusal on re-run and rollback checked on local PostgreSQL 16.
