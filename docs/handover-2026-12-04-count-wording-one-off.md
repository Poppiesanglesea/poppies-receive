# Count jobs: per-kg/per-bunch wording and one-off Sundry lines — 4 Dec 2026

Trigger: Josh answered "Sundry Fruit Sundry" (5 bunch) with 5 in the per-box field, which saved a standing map
Sundry → Natives at 5 per bunch and replayed three older Sundry lines; Beans 0.5 kg looked like it "defaulted to 1 kg".
Data repaired the same afternoon (Project doc `claude/delivery_sundry_beans_fix_2026-12-04.md`).

## App (index.html)
- Per-kg lines: "Charged per kg — the invoice says 0.5 kg came. Nothing to weigh: leave this at 1." (box filled with 1
  for a kg product). A kg line matched to a counted product asks how many make up 1 kg.
- Per-bunch/each/head/cob/punnet lines: "The invoice says 5 bunches came. How many in each bunch? Usually 1." and 1 is
  filled when the product is counted in the same unit. "EA" (Biodynamic sacks/boxes) and lines with a printed weight keep
  the box question.
- Sundry/Misc/Assorted/Various lines show "this match is for this delivery only".
- Done rows say "per bunch"/"per kg" instead of always "per box".
- Tests: 4 new in `test/invoice-weight.test.mjs`; full suite 245/245.

## Database
`db/migrations/20261204_count_one_off_lines.sql` — applied. See db/README.md.

## Next check
Next Harvey's Sundry line on the iPad: answer it, confirm no `supplier_product_map` row with "sundry" remains and only
that line resolved.
