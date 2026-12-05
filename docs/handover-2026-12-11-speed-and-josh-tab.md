# Speed fixes and Josh tab tidy — 5 Dec 2026 (file dated 11 Dec)

Public repo: technical outcomes only. From the 5 Dec navigation and speed review (fixes 1, 2, 6 and 9, which Josh chose).
Nothing orders, emails, posts or changes Square, stock, prices or invoices.

## What changes
1. **Retail lines list ~3x faster (SQL, `db/migrations/20261211_retail_lines_faster.sql`).** `delivery_retail_lines_list`
   (GET /retail-lines, loaded on Today and Deliveries) ran the per-line check on every `ingest_unmatched` row (1,767)
   before the 30-day / 48-hour filter. The cheap filter now runs first in a materialized CTE. Same output: md5 of the
   live cards identical in a read-only transaction (5 Dec); 1,344 ms -> 467 ms in the database. Body only; guard refuses
   unless the live body is the 5 Dec one; post-check confirms the new body. Rollback restores the old body byte for byte.
2. **Preflight cache (Edge v33, index.ts only).** `Access-Control-Max-Age: 7200` on every reply, so browsers stop
   repeating the CORS permission check before each request (Chrome caps at 2 h, Safari at 10 min). No migration needed.
3. **Supplier claims moved up on Deliveries (page).** Was under the full Recent deliveries list (~5,300 px down on 5 Dec);
   now directly under the New delivery buttons. Still on This shift and the Josh tab. Claims pilot unchanged.
4. **Josh tab (page).** The four approved buttons each show a count: Price decisions (open hold/no-price/box-size jobs),
   Café lines (open lines), Orders due today (suppliers on today's board whose cut-off hasn't passed, or with no cut-off),
   Supplier claims (claims not closed). Shift notes history and Garden: can't find it move to a smaller "More" row.
   On a device whose owner key was already confirmed this session the buttons draw at once; otherwise the old wait on
   /deliveries stays, and no owner route is called before the server confirms the owner key. Price decisions reuses a
   /deliveries read from the last 30 s instead of loading it again.

## Release order (each needs Josh's yes)
1. Apply the SQL (any time; same output, page and Edge don't depend on it).
2. Deploy Edge delivery-app v33 from this branch (`supabase functions deploy delivery-app --no-verify-jwt --use-api`),
   then `node scripts/check-edge.mjs --live '<GET /health body>'`.
3. Merge (GitHub Pages publishes the page).
Rollback: `db/rollback/20261211_retail_lines_faster_rollback.sql`; redeploy Edge v32 from main 331aaab; revert the merge.

## Evidence (local, synthetic data unless noted)
- Node: `node --experimental-strip-types --test test/*.test.mjs` 401/401 (4 new tests in `test/tidy-screens.test.mjs`).
- Chromium smokes: staff 15/15, pilots 10/10, ordering 11/11 (mock now answers /claims), notes 12/12, garden 11/11.
- SQL: equivalence and timing checked live read-only; migration, guard re-run refusal, grants kept and rollback checked on
  a local PostgreSQL 16.
- `node scripts/check-edge.mjs` ok (MANIFEST and SOURCE_SHA rewritten).

## Not covered
A physical iPad / iPhone. Fixes 3–5, 7, 8 from the review (region test, background jobs, photo sizes, one Today list,
wording) were not chosen.
