# Handover: Garden lookup (Find > Garden), 5 Dec 2026

Part 2 of the tab bar work. Staff use it to identify a pot or ornament whose price tag has gone and ring it up in Square.
Josh's brief (5 Dec, 12:32 pm Melbourne) is the spec. Read-only to Square throughout.

## Status

| Piece | State |
|---|---|
| SQL `20261207_garden_lookup.sql` | **Applied 5 Dec** on Josh's yes (migration `20261205125807 garden_lookup`) |
| SQL `20261207_garden_lookup_02_colour_words.sql` | **Applied 5 Dec** on Josh's yes (migration `20261205125848 garden_lookup_02_colour_words`) |
| Photo load (`scripts/garden-photo-load.mjs`) | Not yet run. Runs on Josh's Mac (this container can't reach supabase.co). Expected after: 77 product rows (77 tiles: 41 JPEG, 36 PNG by their bytes) and 50 colour rows from 24 colour files in `garden_lookup_media` |
| Edge `delivery-app` v30 (`garden.ts`) | In the repo, **not deployed**. Needs Josh's yes. Built on top of Notes for next shift (PR 36, v29, never deployed alone): v30 carries both, deployed once from this branch's head |
| Page (`index.html`) | In the repo, not merged. Merge PR 36 then this PR back to back, only after v30 is live, or Today shows "Couldn't load the notes" and the Garden chip "Couldn't load the Garden list" |

Deploy order: SQL (done, both pieces) → photo load (any time) → Edge v30 → merge PR 36, then this PR.

## What staff see

- **Find > Garden**: Pots | Ornaments (Pots first); search where every word must match across name, colour, colour words, pattern words and SKU; *Measure across the top* chips for pots (Any, under 16, 16–20, 21–25, 26–35, 36+ cm). A pot shows if any of its sizes is in the band; pots with no cm always show, marked *size not listed*. Supplier filter is collapsed. Grid is sorted by name: photo, name, colour count, cm range, price range.
- **Item**: big photo of the chosen colour (product photo plus "No photo of this colour yet" when there's none); colour chips with the guessed colour words in brackets (first two words, e.g. "Relic Charcoal (grey black)"; search uses all of them); size table with cm (Ø × height), price and the SKU in large monospace. Footer: "Prices as at last sync. Torn between two? Charge the lower price and log it with Can't find it."
- **This is it**: full-screen SKU with a Code 128 barcode, colour, size and price; tab bar hidden; Done goes back.
- **Add a shop photo**: camera, name, save. Saved against that variation and shown straight away. Only Josh sees Remove.
- **Can't find it** (grid and item): photo (needed), note, what was charged, closest item (prefilled from the item screen), name. Josh sees them on the Josh tab under *garden: can't find it*, newest first, with a Done tick; done ones stay 14 days.
- Weak signal: the catalogue is kept in localStorage (`pd_garden`) and photos in the Cache API (`garden-photos-v1`), so the screen still works with a saved list and says when it was saved.

## Data

- Reads `square_variation_identity` + `square_categories` (Garden > Pots, Garden > Ornaments), live and not archived. Not `delivery_price_cache`.
- `garden_lookup_settings`: 6 no-SKU duplicates excluded by item_id; *Pot Terracotta Aged Mixed 17cm* forced to Pots; 24 colour words.
- `garden_lookup_sizes`: 86 SKUs from Josh's list, each matched to exactly one live variation (83 with cm). Unknown sizes stay unknown: FEA0056, 32072-L, 32072-S.
- Not in Josh's list (show *size not listed*): Pot Colourful Flower (28846-L/M/S) and Pot Terracotta Aged Mixed 17cm (26934). The 17 cm in the name was not used.
- Photos: private bucket `garden-lookup`, served as signed links (24 h for the catalogue, 1 h for review photos). Paths: `product/<item_id>.<ext>`, `colour/<SKU stem>.<ext>` (PR2021-GR.jpg covers every PR2021-GR-* variation; 31648.jpg is Red, 31648-W.jpg White), `shop/<variation_id>/<op>.jpg`, `unmatched/<op>.<ext>`.

## Endpoints (delivery-app, same device-link auth)

`GET /garden/catalogue` (cached 10 min in the function), `POST /garden/photo` (shop photo; `{remove:id}` owner only), `POST /garden/unmatched`, owner-only `GET /garden/unmatched` and `POST /garden/unmatched/:id/done`. Writes replay on `op_id`; a lost reply says "Tap again — it won't be saved twice".

## Photo load (Josh's Mac)

Use the corrected loader (commit `4943145` or later on `claude/project-thread-5u6inq`, PR 37). It needs both
`scripts/garden-photo-load.mjs` and `scripts/garden-photo-plan.mjs`; an older copy without the plan file names objects by
filename and would store `PR2617-GY.png` (really a JPEG) with the wrong type.

```
cd ~/poppies/poppies-receive
git fetch origin claude/project-thread-5u6inq && git checkout claude/project-thread-5u6inq && git pull --ff-only
ls scripts/garden-photo-plan.mjs                     # must exist
export SUPABASE_URL=https://xcolpextsojdtbfscvse.supabase.co
export SUPABASE_SERVICE_ROLE_KEY=...   # from the Supabase CLI; never paste it into chat
node scripts/garden-photo-load.mjs ~/poppies/tiles-2026-12-05.json ~/poppies/garden-lookup-photos --dry-run
node scripts/garden-photo-load.mjs ~/poppies/tiles-2026-12-05.json ~/poppies/garden-lookup-photos
unset SUPABASE_SERVICE_ROLE_KEY
```
The tiles file (Square tile image URLs, read-only from the catalogue API) is in project files at
`garden-lookup/tiles-2026-12-05.json`; save it next to the photos folder first.

The dry run reads the live catalogue, downloads and checks every tile and reads every colour file, but uploads and records
nothing. Expected summary, dry run and real run alike: `tiles: 77`, `tiles_skipped: []`, `colour_files: 24`,
`colour_rows: 50`, `type_from_bytes: ["PR2617-GY.png is image/jpeg: stored as colour/PR2617-GY.jpg"]`,
`unmatched_stems: []`, `errors: []`. Anything else: stop before the real run. After the real run,
`select kind, count(*) from garden_lookup_media where removed_at is null group by 1` should give product 77, colour 50.

Re-runnable: same path replays. Skips `_work/` and `CL262010-ALL.jpg`. Image type and object suffix come from the bytes,
not the filename or Content-Type (`scripts/garden-photo-plan.mjs`, tested in `test/garden-photo-plan.test.mjs`);
non-images are refused. Local filenames are never changed. Photos never go into the repo.

## Tests

- SQL: `PGHOST=/tmp PGPORT=54329 PGUSER=postgres db/tests/run_garden_lookup_local.sh` → ALL OK (37 checks + re-run refusal, rollback, archive rollback, re-apply, size guard).
- Node: `test/garden-edge.test.mjs` (15), `test/garden-ui.test.mjs` (12); full suite green.
- Browser: `node --experimental-strip-types scripts/smoke-garden.mjs [shots] [fixture.json photo-dir]` (11 steps, all requests answered in-page). Screenshots for Josh's review: project files `garden-lookup/screens/`.

## Next (not started; Josh to choose)

Josh wants cm sizes and photos for new Garden stock filled in soon after an invoice lands. Options to put to him once Part 2 is live, e.g. a prompt for cm and a photo when a Garden delivery is received.
