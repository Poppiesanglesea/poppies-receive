# Staff Home passes (25 Dec 2026, Claude)

**Review only. SQL, Edge and page are all staged, none live.** PR 114. The main handover, with tradeoffs, rollout and what isn't tested, is `docs/handover-2026-12-25-staff-home.md` in the private `poppies-kitchen` repo.

Josh's direction: one staff Home for Grocer, Café, Kitchen, and Garden and Gift, on one install per iPad. This page stays the shop app and is opened from Home. Opened directly, it works as it does today.

- **Page:** when the device belongs to Home (`staff_home` in localStorage, which holds no secret), it asks `/poppies-kitchen-ipad/pass.js` for a pass, keeps it in sessionStorage, and ignores `pd_key` and `pd_owner`. A 401 gets one new pass and one retry. Home, top left, asks before losing unsent photos, a form or a delivery check, and waits for a save on its way. Count drafts are kept, by device.
- **`#area=garden`:** title "Garden and Gift", Find opens on Garden, Recent deliveries on both departments. The lists are still the whole shop's.
- **Edge `delivery-app` v56:** `staff-pass.ts` runs only when neither existing key matched. Staff access only. Good answers kept 20 s. A failed lookup is a 503. A missing SQL function is a 401, as today.
- **SQL `20270125_staff_home_pass`:** one yes/no function, service_role only. Needs the kitchen repo's `db/004_home.sql` first.

Release: kitchen SQL and server, this SQL, Edge, check `/health` and an existing iPad, then merge. PRs 110, 111 and 112 also change `delivery-app/index.ts`, so whichever goes second needs updating and `node scripts/check-edge.mjs --write` again.

Undo: revert the page, redeploy the previous Edge build, then `db/rollback/20270125_staff_home_pass_rollback.sql`.

Tests: `test/staff-pass.test.mjs` here, and `npm run test:home` in `poppies-kitchen`, which drives this page as two iPads.
