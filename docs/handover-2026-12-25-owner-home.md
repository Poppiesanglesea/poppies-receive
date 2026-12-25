# Poppie's Owner: handover, 25 December 2026

**Status: built and tested on made-up data. NOT LIVE.** Nothing has been deployed, applied, merged or published. The staff pilot, staff access and the existing Josh tab work as before.

A private page for Josh's iPhone and desktop, at `/owner/`. It uses the owner key Josh already has. There is no new password and no new kind of access.

## What it does

| Screen | Shows | Can change |
|---|---|---|
| Home | What needs Josh, each opening the right screen | |
| Requests | Grocer and Café/Kitchen lists together | On order, received, not needed, back on the list |
| Deliveries | The next 14 days by the kitchen app's own rules, plus shop supplier days | |
| Email | Order emails to look at, and what changed since the one before | Mark looked at |
| Today | Staff questions, unfinished jobs, waste, repeating jobs | Answer, mark done, check or void waste |
| Departments | Café and Kitchen, Grocer, Gift and Garden together | |
| Hours | Finished Deputy shifts | |
| Performance | Sales ex GST, labour estimate, stock spend ex GST, margins, and how fresh each source is | |
| Settings | Staff iPads, staff names, repeating jobs, shop supplier days, playlist choice | All of these |

Price decisions, new products, Square and café lines still open in the staff app's Josh screens. Links there (`/#josh=…`) work only after the server has confirmed the owner key, and never on a staff Home iPad.

## How access is protected

- `owner-home` checks the owner key on every request, before it reads or changes anything. Staff passes, device keys and buyer codes are refused.
- The page keeps business data in memory only. It is covered when hidden, and again if left open, until the server confirms access. A failed check stays covered, with Try again.
- If access is removed, the page clears everything, including half-typed forms.
- A device set up as a shared staff iPad is refused even if it holds an owner key.
- Each change asks for confirmation, is refused if someone else changed the item first, and is saved once even if the reply is lost.

## Evidence

| Check | Result |
|---|---|
| All unit tests, including 10 new ones for this function | 763 of 763 |
| Real SQL on a throwaway PostgreSQL, undo and re-apply | 12 of 12 |
| Real browser at 320, 390 and 1280 wide | 27 of 27 |
| All 12 kinds of change, from button to stored row in PostgreSQL | Pass |
| Existing staff app browser check | 15 of 15 |

The browser checks cover each panel failing alone, access removed, a form left open during a slow or offline recheck, five minutes idle, changed by someone else, lost replies, and unsafe text. The browser was Chromium.

Read-only against the live database: the counting queries behind Home took under a second together. The new functions themselves have not run there.

## Limits

- Not tried on a real iPhone or in Safari.
- Hours are finished shifts only. The data doesn't show who is on now, rosters or breaks, so the page says so. Deputy stays the record.
- The labour figure is an estimate from Deputy hours, not payroll.
- There is no maintenance log. Maintenance shows only where staff wrote it as an unfinished job.
- The kitchen's standing delivery schedule can be seen here but not edited.
- The playlist is a saved choice only. Sonos isn't connected.
- Only iPads set up through staff Home are listed.
- `days.mjs` and `match.js` are copied from the private kitchen repo at `c9c7c2f`. They hold rules, not data, but this repo is public. A test fails if the copies drift, when both repos are side by side.

## Release, each step on Josh's yes

1. Apply `db/migrations/20270126_owner_home.sql`. It stops by itself if the kitchen tables are missing.
2. Deploy `owner-home` with `--no-verify-jwt` (it does its own key check). Then check `/health` answers and `/who` without a key gives 403.
3. Merge. This publishes `/owner/`.
4. On the iPhone, open `/owner/`, paste the owner set-up link, then add it to the Home Screen. A Home Screen app may ask for the link again.

`delivery-app` doesn't change. Pull requests 110 to 112 are separate and are not needed.

**Undo:** revert the page, remove the `owner-home` function, then run `db/rollback/20270126_owner_home_rollback.sql`. Changes already made through the page stay, and the log of them is kept.

## Run it

```
node --experimental-strip-types scripts/owner-local.mjs          # prints a local address, made-up data
node scripts/owner-demo.mjs owner-demo.html                      # one offline file
node --experimental-strip-types scripts/smoke-owner.mjs          # browser checks (Playwright)
PGHOST=… PGPORT=… PGUSER=postgres db/tests/run_owner_home_local.sh   # throwaway PostgreSQL only; needs poppies-kitchen beside this repo
```
