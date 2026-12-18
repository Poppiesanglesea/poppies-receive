# Handover, 17 Dec 2026 (Melbourne): performance pass for Today, Deliveries, Back and the Josh tab

Requested by Josh (via Codex, 17 Dec 8:11 pm). Built by Claude on branch `claude/project-thread-i21khn`, base main 5340b1b
(#98 fully live: Edge v51, Pages 5340b1b). Nothing is merged, deployed or applied. No production reads or writes were
needed; every number below is **SIMULATED** (synthetic fixtures, modelled server delays, local Chromium).

## What was slow (measured first)
1. `/today` (Edge v36+) runs its five sub-reads with `Promise.all`, so the slowest one, retail matching
   (`delivery_retail_lines_list`, about 0.9 to 1.7 s live), held back notes, labels, the bar and the calendar.
   Codex's own run of the real v51 handler showed the same: 40 ms reads gave 42 ms; retail alone at 800 ms gave 802 ms.
2. Switching Today -> Deliveries read `/retail-lines` and `/deliveries` again (4 requests), and Back from a delivery did
   the same. The Josh tab read `/deliveries` again too.
3. Auth was not a problem: `auth.ts` already caches config for 60 s and shares the read in flight.

## What changed
1. **Edge v52** (`index.ts`, build "delivery-app v52 2026-12-17 today without waiting on retail"): `/today?skip=` may leave
   out `/retail-lines` and/or `/deliveries` (nothing else can be skipped); the reply lists `skipped`. Without `skip` the
   route is unchanged. 17 hashed files, `check-edge` clean.
2. **Page: Today never waits on retail.** The bundle is asked with `skip=/retail-lines` (plus `/deliveries` when a fresh
   shared read already has it) and retail is read beside it. Notes, the bar, labels and the calendar draw as soon as the
   bundle answers.
3. **Page: shared reads** for `/deliveries` and `/retail-lines` (`readShared`): one read on its way is shared and a good
   answer is reused for 20 s, per device key + owner key. Safety rules:
   - every write bumps `READ_GEN` before and after it lands (`api()`), which clears shared reads, the saved Today
     (`pd_today`) and the bundle handle; an answer from an older generation is never stored, saved or handed back (the
     caller reads again);
   - failures are never kept, so Try again always reads again; Refresh (`freshView`) always reads again;
   - each caller gets its own copy; owner and staff keys never share an entry.
4. **Page: saved Today under out-of-order replies** (Josh's two regressions on 5340b1b): `todayFetch` saves only from the
   newest bundle started (`TODAY_SEQ`) and only if no write happened since it started (`READ_GEN`). Retail joins the saved
   copy only from the same generation. A bundle part that arrives after a write is read again instead of drawn.
5. **Page: next job stays safe while reads land at different times.** `workState.waiting` lists notes, retail and
   deliveries; each answer or failure clears its entry. The next job shows when nothing it depends on is still out:
   a use-by check due now shows at once; a delivery job (resume, carried over, next delivery) shows without retail unless
   retail work was saved on this device today (a retail Resume could outrank it); a retail match waits for retail. Until
   then Today says "Finding your next job…" and `startShiftJob` refuses to act. A failed read still settles it, and the
   bar shows its error (never an all clear).

## Results (SIMULATED, median of 5 trials each; phone 375x740 and iPad 820x1180)
Delay model from the 5-6 Dec live timings: normal = 350 ms per request + DB time (retail 900, deliveries 450, recent
250-350, notes/shift/calendar 20); slow = 1100 ms + DB x2.5; +-10% jitter. "first" = first fresh notes or bar on Today;
"job" = next job final; "full" = last screen change; Deliveries/Back "list" = Deliveries to finish drawn.

| Scenario | Profile | Device | Baseline (5340b1b on v51) | New on v52 | New page on v51 |
|---|---|---|---|---|---|
| Today cold: first / job / full, requests | normal | phone | 1381 / 1381 / 1381 ms, 1 | 921 / 921 / 1330 ms, 2 | 1321 / 1321 / 1420 ms, 2 |
| | normal | iPad | 1302 / 1302 / 1302, 1 | 884 / 884 / 1289, 2 | 1364 / 1364 / 1410, 2 |
| | slow | phone | 3306 / 3306 / 3306, 1 | 2317 / 2317 / 3401, 2 | 3410 / 3410 / 3513, 2 |
| | slow | iPad | 3584 / 3584 / 3584, 1 | 2349 / 2349 / 3531, 2 | 3359 / 3359 / 3497, 2 |
| Today returning (saved copy): fresh first / full | normal | phone | 1262 / 1262, 1 | 810 / 1273, 2 | 1306 / 1310, 2 |
| | normal | iPad | 1309 / 1309, 1 | 813 / 1291, 2 | 1301 / 1317, 2 |
| | slow | phone | 3409 / 3409, 1 | 2302 / 3480, 2 | 3305 / 3332, 2 |
| | slow | iPad | 3331 / 3331, 1 | 2275 / 3378, 2 | 3474 / 3474, 2 |
| Today -> Deliveries: list / full, requests | normal | phone | 1355 / 1355, 4 | 64 / 777, 2 | 63 / 763, 2 |
| | normal | iPad | 1300 / 1300, 4 | 55 / 767, 2 | 56 / 755, 2 |
| | slow | phone | 3306 / 3306, 4 | 52 / 2062, 2 | 60 / 2009, 2 |
| | slow | iPad | 3474 / 3474, 4 | 53 / 2064, 2 | 53 / 2020, 2 |
| Back from a delivery: list, requests | normal | phone / iPad | 1205 / 1219 ms, 4 | under 10 ms, 2 | under 10 ms, 2 |
| | slow | phone / iPad | 3442 / 3410 ms, 4 | under 10 ms, 2 | under 10 ms, 2 |
| Josh tab after Today: full, requests | normal | phone / iPad | 1241 / 1276, 9 | 840 / 832, 8 | 835 / 838, 8 |
| | slow | phone / iPad | 3586 / 3518, 9 | 2468 / 2462, 8 | 2460 / 2456, 8 |

Every run ended on the same next job ("Carried over · Syn Dairy") and no other next job was ever shown first.
The remaining 2 requests on Deliveries/Back are `/recent` and `/recent-deliveries` (not changed).
Raw JSON: `scripts/perf/results/2026-12-17-*.SIMULATED.json`. Reproduce:
`node scripts/perf/bench.mjs --page index.html --edge v52 --trials 5 --out new.json` and, for the baseline,
`git show 5340b1b:index.html > /tmp/base.html && node scripts/perf/bench.mjs --page /tmp/base.html --edge v51 --trials 5`.

## Tradeoffs and limits
- **Simulated only.** Real iPads add rendering and radio time; the relative gains should hold, the absolute numbers will not.
- **Today full readiness is unchanged** (still bounded by retail). What improves is time to usable work: notes, the bar,
  labels and a delivery next job about 1 s sooner on slow links. Total Today requests go from 1 to 2, and a cold device
  also pays one extra CORS preflight for `/retail-lines` (cached 2 h afterwards).
- **20 s reuse:** work finished on another iPad within 20 s may still show here for up to 20 s. Any write on this device
  clears it, the server still checks every action, and Refresh reads again.
- **Release order: Edge v52, then merge.** The new page on today's v51 is correct (v51 ignores `skip`) and keeps the
  Deliveries/Back/Josh wins, but the bundle still waits on retail and v51 computes retail twice (more DB load).
- Not changed: `/recent` and `/recent-deliveries`, Find and Item sales (one request each, nothing repeated), payload sizes.
- Plain GETs outside the shared reads that overlap a write keep their old behaviour (each screen reloads after its save).

## Tests
- `node --test test/*.test.mjs`: 712/712. New `test/perf-reads.test.mjs` (20 tests): Josh's B-then-A and
  save-during-read cases, retail saved only from the same generation, slow and failing retail and bundle reads with retry,
  v51 and no-/today servers, next-job holds (deliveries loading, retail Resume saved today, retail-only, all reads failing),
  shared-read reuse, sharing, write invalidation, own copies, roles, failures not kept, Refresh, 20 s expiry, leaving Today
  mid-load, a write on Today mid-bundle, and a count draft kept across tab switches.
- `test/today-bundle-edge.test.mjs` fixture corrected (Codex's finding): stubs `shift_label_board` (not `shift_handover`),
  wraps `calendar_range` as `{http:200, body:{ok:true,…}}`, stubs `delivery_open_job_ages`, asserts every normal part is 200,
  and adds the slow-retail case (full bundle waits, `skip=/retail-lines` does not) and only-known-parts skipping.
- `node scripts/check-edge.mjs`: no errors, 17 files.

## Not done
No merge, deploy, SQL, production writes, Help pilot access or real transactions.

## 18 Dec follow-up (after the ChatGPT review of the merged #99)
Reproduced on main 34b905f with new tests (all four fail there and pass with the fix):
1. **Missed use-by checks**: if the notes failed to load, Today still offered a delivery or retail job, so a use-by check
   due today could be hidden behind it. Not new in #99 (5340b1b did the same), but #99 claimed the next job was safe.
   Fix: no next job while the use-by dates are unknown ("Couldn't check use-by dates, so no next job yet"); retail
   matching never shows while deliveries failed. A successful Try again lifts the hold.
2. **Retries that didn't read again** (caused by #99): Refresh on a delivery and the Try again / retry buttons could get
   back a shared read from the last 20 s. Fix: they now always read again (`freshReads()`).
3. **Hidden price decisions / stale deliveries** (caused by #99): a reused read set `DLV_AT` to "now", so Price decisions
   trusted a copy up to 50 s old. Fix: `DLV_AT` is when the server answered; reuse is limited to 20 s; a write or a
   retry clears it; a copy saved on the device never counts as recent.
Still by design: another iPad's change can take up to 20 s to show on a tab switch or Back; Refresh reads at once.
