# Bottom tab bar (Part 1) — 5 Dec 2026

Public repo: technical outcomes only. **Page only** (`index.html`): no Edge, SQL, config or wording change to any existing screen except the two noted below. Nothing orders, emails, posts or changes Square, stock, prices or invoices.

## What changes
The long scrolling Home page is replaced by a bottom tab bar (left to right):
- **Today** (opens first): This shift tile, Deliveries to finish, retail deliveries waiting on staff, and the unsent-photos note.
- **Deliveries:** New delivery (department picker, as before), Recent deliveries (department buttons, as before), and a Supplier claims button for staff.
- **Find:** Shelf prices under a department chip row: **Produce** (the existing Shelf prices list), **Garden** ("Coming soon" placeholder), **Gift Store** (defined but hidden). The last chip is remembered per device (`localStorage` key `pd_find`; unknown or hidden values fall back to Produce).
- **Stock:** Running low.
- **Josh:** price decisions, café lines, orders due today, supplier claims. Shown only after the server reports `owner: true` (from `/deliveries` or `/recent`), the same flag that gated the old Josh-only row. If a device without it opens the tab, it is sent to Today and no owner route is called.

Department is never a top-level tab; it stays a chip/filter inside screens.

## How it works
- `homeScreen()` now opens the **current tab** (`TAB`), so every existing Back / Done returns to the tab the screen was opened from. Its leave logic (line-check confirm, unsent-photo draft) is unchanged and runs before any tab opens.
- Tab views: `todayTab()`, `deliveriesTab()`, `findTab()` (→ `pricesScreen()` or the Garden placeholder), `lowScreen()`, `joshTab()`. Existing screen functions are unchanged apart from the points below.
- Tab bar is visible on every screen except photo capture (`photoScreen`) and the line check (`linesScreen`). There the header **Home** button returns (hidden elsewhere) and goes to Today through `homeScreen()`, so the "Leave this delivery without sending it?" confirm still applies. Both screens keep their own Back / Cancel.
- 15-minute idle return goes to **Today** (still skipped while a line check is open).
- Touch targets: tabs are at least 56px high; plain line icons with text labels; existing colours and fonts.

## Small behaviour changes (checked with Josh, 5 Dec)
1. Shelf prices and Running low no longer show their own Back button (they are tab roots). Error views keep theirs.
2. Leaving unsent photos now lands on Today, where the Resume / Discard note is.
3. Unsent-photos note: "check Recent deliveries below" → "check Recent deliveries under Deliveries".
4. Count set-up guidance: "Recent deliveries on Home" → "Recent deliveries on Deliveries" (Josh approved).
5. Staff can open Supplier claims from Deliveries (still also from This shift).
6. `loadRetail()` also loads on the Deliveries tab (no #retail box) so the "Review waiting lines" buttons in Recent deliveries keep working.

## Deployment
Page only: GitHub Pages serves `index.html` from main, so merging is the release. No SQL, no Edge deploy, no secrets. Works with the Edge version currently live.
**Rollback:** revert the merge commit (page only).

## Evidence (local, synthetic data)
- Node: `node --experimental-strip-types --test test/*.test.mjs` 304/304. New tab tests in `test/tidy-screens.test.mjs`: opens on Today; each tab's content; Find chips, Garden placeholder, Gift Store hidden, chip remembered; Stock; Josh tab hidden without the owner flag (and redirect to Today with no owner call); Josh tab shown with the four buttons; Back returns to the opening tab; photo capture / line check hide the bar; unsent photos go to Today; idle return to Today and not during a line check. Older tests moved to the new entry points (`goTab("deliveries")`, `goTab("josh")`).
- Chromium smokes (820×1180, touch; every request answered in-page): `scripts/smoke-staff.mjs` 15/15 (new tab-bar step: ≥44px targets, no Josh tab for staff, Find chips and memory), `scripts/smoke-pilots.mjs` 9/9, `scripts/smoke-ordering.mjs` 11/11. No request reached a production service.
- Screenshots of every tab at 1180×820 (owner and staff) and before/after pictures of the behaviour changes were reviewed by Josh in the project thread.

## Not covered
A physical iPad in Safari; Part 2 (not started, by request).
