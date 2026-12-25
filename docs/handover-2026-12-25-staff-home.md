# Staff Home passes (25 Dec 2026, Claude)

**Released for the one-iPad pilot by Codex, 25 Dec.** PR 114 merged at 4:29 pm (`4bc7cde`), after the SQL and `delivery-app` v56 (Supabase version 59) went live. The main handover, with tradeoffs, rollout and what isn't tested, is `docs/handover-2026-12-25-staff-home.md` in the private `poppies-kitchen` repo.

Josh's direction: one staff Home for Grocer, Café, Kitchen, and Garden and Gift, on one install per iPad. This page stays the shop app and is opened from Home. Opened directly, it works as it does today.

- **Page:** when the device belongs to Home (`staff_home` in localStorage, which holds no secret), it asks `/poppies-kitchen-ipad/pass.js` for a pass, keeps it in sessionStorage, and ignores `pd_key` and `pd_owner`. A 401 gets one new pass and one retry. Home, top left, asks before losing unsent photos, a form or a delivery check, and waits for a save on its way. Count drafts are kept, by device.
- **`#area=garden`:** title "Garden and Gift", Find opens on Garden, Recent deliveries on both departments. The lists are still the whole shop's.
- **Edge `delivery-app` v56:** `staff-pass.ts` runs only when neither existing key matched. Staff access only. Good answers kept 20 s. A failed lookup is a 503. A missing SQL function is a 401, as today.
- **SQL `20270125_staff_home_pass`:** one yes/no function, service_role only. Needs the kitchen repo's `db/004_home.sql` first.

**Don't deploy `delivery-app` from PRs 110, 111 or 112 as they stand.** Their builds (v53 to v55) have no `staff-pass.ts`, so every iPad using Home would lose the shop app. Bring in main first. Expect conflicts in `README.md`, `index.ts` and `MANIFEST.json`. Keep both sides, set a build number above v56, then run `node scripts/check-edge.mjs --write`.

Checked from the live system after release: all 18 `delivery-app` files match this repo, and all 9 `kitchen-app` files (Supabase version 4) match `poppies-kitchen` `b43d5b5`. Only `service_role` can run `staff_shop_pass`, and a made-up pass is refused. Before the release, live matched main `49d374b` in all 17 files. On local PostgreSQL, the shop SQL refuses to run before `004_home.sql`, then applies, undoes and applies again cleanly.

Not tried by Claude: the live pages, or a real iPad.

Undo: revert the page, redeploy the previous Edge build, then `db/rollback/20270125_staff_home_pass_rollback.sql`.

Tests: `test/staff-pass.test.mjs` here, and `npm run test:home` in `poppies-kitchen`, which drives this page as two iPads.

## Browser checks, 25 Dec

`smoke-ordering` had failed on main since v51. The page asks for `/owner/attention` and the live server has it, but the check's stand-in server didn't, so it answered 404. It now has an answer, checks that the panel shows it, and names any request it has no answer for. Console errors are as strict as before.

| Check | Result |
|---|---|
| Unit tests, `check-edge` | 753 of 753, ok |
| `smoke-ordering`, `smoke-staff`, `smoke-garden` | 9 of 9, 15 of 15, 11 of 11 |
| `smoke-enquiries`, `smoke-remove` | 8 of 8, 7 of 7 |
| `npm run test:home` in `poppies-kitchen`, on PostgreSQL | 17 of 17 |
| `smoke-calendar` | 13 of 14, same failure before this work |
| `smoke-pilots`, `smoke-notes` | 4 of 10, 4 of 12, same failures before this work |

All three look for things the app no longer has. Calendar wants the old Remove note button, which `smoke-remove` checks is gone. Pilots and notes want screens such as This shift. They need updating or retiring separately.
