# Guided shifts: Claude's independent assessment and proposed split with Codex (14 Dec 2026)

Public repo: technical findings only. Nothing in this document has been built, deployed or applied.
Base: `main` ff74f32 (PR 74 merged). Written before Codex pushed `codex/guided-shifts`; Codex then opened PR 75
(head 5303fc4, page-only, all nine items in a first form). Claude's review of 5303fc4 is a comment on PR 75. The split
below was revised after that review.

## Goal (from Josh)
Less work for Josh, more independent staff, and an app a new casual can use without training. Square-like simplicity,
Reminders-like polish, retail-system function. Keep the sage green / white / neutral palette, the Coming up calendar
preview and the everyday shortcuts.

## Settled rules any change must keep
- `ORDER_GUIDE_ENABLED` stays false: no order estimates, schedules, suggestions, expected-delivery hints or drafts.
- Prices: ask Josh before any price change. No automatic discounts. Use-by reminders prompt; they never change prices.
- Today (Josh, 12 Dec + 14 Dec): green full-width "Deliveries to finish" bar at the top; Coming up preview;
  [Open calendar][Low stock] under Coming up; [Add a note][Add use-by date] under Notes. Receive delivery stays on
  the Deliveries tab only.
- Tabs: Today / Deliveries / Find / Stock / Josh. Department is a chip, never a tab. Today loads in one `/today` call.
- Owner routes are never called before the owner key is confirmed. Staff key never sees owner data.
- Labels: print in Square, then Mark printed; Undo under Printed labels.
- Supplier claims pilot runs to 18 Dec; don't redesign claims before Josh decides.
- No merge, SQL migration or Edge deploy without Josh's yes; one editor per branch; Codex and Claude agree before release.

## What the live data says (read-only, 14 Dec ~9:45 pm Melbourne)
| Measure (last 30 days unless stated) | Value |
|---|---|
| Delivery jobs open now | 31 (14 shelf tags, 11 holds, 6 counts) |
| Open jobs older than 3 days | 20; oldest count 18 days, oldest tag 10 days |
| Shelf-tag jobs finished | 69, of which **34 by Josh** (49%) |
| Average time a tag job stays open | ~6 h for the fastest staff member, 49–94 h for others, ~14 h for Josh |
| Count jobs finished | 35: 23 closed by the system, 9 by Josh, 3 by staff |
| Use-soon notes | 19 added, 14 done, 0 removed; 1 use-by note past its date and not done |
| Photo receipts sent by staff | 9 (2 ended "waiting on Josh") |
| Owner inbox rows | 10+ (held invoices, bill gaps, earlier requests, unmatched lines) |

**Reading:** the biggest single source of Josh's app work is shelf tags, then counts and holds. Staff do finish
work when it is in front of them, but jobs age for days. Any "daily progress" display has to deal with this backlog,
or it will start every shift at "0 of 31" and be ignored.

## The nine improvements, assessed

| # | Improvement | What exists now | Verdict | Main risk to manage |
|---|---|---|---|---|
| 1 | Daily task progress + priority | Green bar (count of jobs), Done today line, notes | **Do, high value** | Old backlog makes progress meaningless. Split "today's" from "carried over", and age old jobs to Josh (see A1). |
| 2 | Guided delivery completion | Delivery screen lists sections; "Done for now" returns to Today/Deliveries | **Do, high value** | Auto-advance must never skip a job silently or submit for staff. "Next job" after save, with a visible "Skip for now". |
| 3 | Confirmed vs suggested vs estimated | PR 74: range match "Looks like…", sibling "12 per carton" hint | **Do as labelling only** | Build on PR 74. An estimate must never book stock without a staff tap. Three badges, one meaning each. |
| 4 | Markdown / use-by workflow with completion | Use-soon notes with 3/2/1/day reminders, Done, Stock gone | **Do, careful** | Staff can record "moved to front / marked down asked / sold out"; any price cut goes to Josh as a request. No discount automation. |
| 5 | Resume interrupted work | Count answers kept in memory only; photo draft kept; notes, claims, enquiries, calendar forms lost on tab tap or reload | **Do, high value, low risk** | Save drafts on the device (localStorage, per key), clear on confirmed save. Memory-only drafts are lost when iOS reloads a home-screen app after switching to Square/camera. |
| 6 | Ask Josh with context and photo | An "Ask Josh" on retail lines was removed 5 Dec because it was never used | **Do differently** | One "Ask Josh" sheet reachable from any job, pre-filled with the item/delivery/line and an optional photo, landing in the owner inbox. Not a form per screen. Measure use after 2 weeks. |
| 7 | Automatic handover, no re-entry | Shift notes (heads-up, unfinished), delivery jobs persist | **Do, mostly derivation** | Derive the handover from open jobs, open notes and today's done log; staff only add what the app can't know. Avoid a second notes system. |
| 8 | Product history by barcode | Scanner exists for retail lines only (ZXing from unpkg at run time); Find = price search | **Do** | New read-only route: last deliveries, cost, shelf price history, stock, recent sales, open jobs. Bundle the scanner script so scanning works when the CDN is slow. |
| 9 | Consolidated owner inbox on iPhone | Owner inbox (`grocer_owner_inbox`) + 4 count buttons + More row; never tested at phone width | **Do, high value** | One prioritised list with one action per row. Add automation failures (engine runs, crons, new-stock setup) which aren't there today. One owner call, not six. |

## Additional pain points found (not in the brief)
- **A1. Ageing jobs have no owner.** 20 of 31 open jobs are over 3 days old. Proposal: after 2 days a staff job shows
  "carried over"; after 4 days it also appears in Josh's inbox with "Can't do it? Tell Josh why" for staff. Needs
  Josh's numbers.
- **A2. Holds are Josh's work but sit in staff lists.** 11 open holds. Staff progress should count only what staff can do.
- **A3. Shelf tags are half Josh's work.** The tag job needs a clear printable step for staff (Square print → Mark
  printed already exists for labels). Worth a guided "print and place" flow and a check of why tags wait days.
- **A4. Nothing is ever tested on a real iPhone or iPad.** Every handover says so. A 10-minute on-device acceptance
  pass should be part of release for this rebuild.
- **A5. Offline.** `api()` reports "No connection" and screens keep answers, but drafts are not persisted and there is
  no safe retry for some writes. Recommend: persisted drafts + idempotent writes (`op_id`, already used by notes and
  counts) rather than an offline write queue, which would risk duplicates and stale stock.
- **A6. Two "to finish" lists** (Deliveries to finish and Retail deliveries to finish) still compete on Today.
- **A7. Wording leftovers:** "Try Home again", "Done today" twice on Today, "this iPad" on Josh's iPhone.
- **A8. Small tap targets:** note Done/Remove and chips are 36 px; target 44 px.
- **A9. Single 356 KB `index.html`.** Two assistants restyling and restructuring the same file in parallel will
  conflict. This drives the split below.

## Proposed split (revised after PR 75; for Codex to accept or amend, then Josh to confirm)
Principle: Codex owns `index.html`'s look and staff/owner flows on `codex/guided-shifts` (PR 75). Claude works where
it won't touch the same lines: server routes, SQL, tests and one self-contained page module, on
`claude/project-thread-brl00c`, rebased onto Codex's branch. Page wiring of Claude's back ends is either done by
Codex, or by Claude in a small commit on top of Codex's head after saying so on PR 75.

**Codex (`codex/guided-shifts`, PR 75)**
- Visual system and all screen layout, including the iPhone shelf-tag table (button clipped today).
- Today progress merged into the green bar; guided delivery; suggestion/estimate badges; markdown UI; owner inbox UI.
- Fixes from Claude's review of 5303fc4.

**Claude (`claude/project-thread-brl00c`)**
1. **Drafts kept on the device** (5): `draftSave/draftLoad/draftClear` in localStorage per device key, for count
   answers, note, claim, enquiry, use-by and calendar forms; cleared only after a confirmed save; 12-hour expiry.
   Replaces memory-only `COUNT_DRAFT` and `sessionStorage` resume.
2. **Ask Josh back end** (6): owner-only close and a reply from Josh, enforced in SQL (`shift_note_done` refuses an
   Ask note for staff), an explicit `ask` flag instead of the "Ask Josh: " text prefix, and an inbox row kind `ask`.
   Migration + Edge; needs Josh's yes to release.
3. **Product history route** (8): one `GET /product-history?stock_item_id=` (or barcode), 90 days of booked lines,
   shelf price changes, open jobs; costs only with the owner key, filtered server-side. Replaces 1 + 4 calls a tap.
4. **One owner call** (9): `/owner/inbox` returning the queues and counts the Josh tab now gets from 6 calls, plus
   automation failures (engine runs, cron, new-stock set-up).
5. **Carried-over rule** (7, A1): SQL that marks jobs carried over after N days and lists them for Josh after M days,
   once Josh sets N and M.
6. **Test harness**: Node Playwright smokes at 820×1180 and 390×844 with interruptions (tab tap, reload, 15-minute
   idle), double taps, stale replies, lost connection, 44 px and no-sideways-scroll checks, run on both branches.
7. Review of each Codex push; findings as PR comments.

**Shared rules**
- Before either of us touches a file area outside this split, say so in the PR first.
- Contracts between page and server are written down in `docs/guided-shifts/` before building.
- One combined release, staged: SQL → Edge (from Josh's Mac) → merge, each with Josh's yes, then on-device check.
- Anything that isn't tested with realistic data stays behind a flag and off in production.

## Open questions for Josh
1. Ageing rule (A1): after how many days should an unfinished staff job reach your inbox? Suggest 2 days "carried
   over", 4 days to you.
2. Should holds (A2) leave the staff lists entirely?
3. Markdown (4): may staff record "asked Josh to mark down" with a suggested price, for you to approve in the inbox?
