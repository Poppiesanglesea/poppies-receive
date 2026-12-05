# Use soon: note text optional — 5 Dec 2026

Public repo: technical outcomes only. Branch `claude/use-soon-optional-text` from main `0b150d2`.
Live at the time: 20261208 applied, Edge v31.
Nothing here orders, emails a supplier, posts to a ledger, or changes Square, stock, prices or invoices.

## What changes
Josh (5 Dec): "it won't let me proceed without entering something into the notes section, which there may not need
anything if the item and date are entered".

**Use soon:**
- The note text is optional. The form shows **Note (optional)**.
- The use-by date and the item are still required, checked in the page, the Edge and the database.
- Blank text (spaces, or only no-break and zero-width characters) is stored as `''`.

**Heads-up and Unfinished job:** text is still required ("Type the note first."). The 280-character cap is unchanged
for every kind.

**Display:** a Use soon note with no text shows its item as the main line on Today, on the Done/Pin screen, on the
photo screen and in history. The qty and use-by line follows.

## Where
- **Page** `index.html`:
  - `noteSave` requires text only for the other kinds;
  - new `noteTitle(n)` fallback;
  - label change.
- **Edge** `notes.ts`, build **v32**: blank text becomes `''` for Use soon, and is refused for the other kinds
  before the database.
- **Database** `db/migrations/20261209_shift_notes_use_soon_optional_text.sql` (sha-256 `8e59858f2c0a1f9269667743aecadbca1cea8bc088f5703bceabc7af04ecdd22`):
  - `shift_notes_body_check` is replaced by
    `body = btrim(body) and length(body) <= 280 and (length(body) >= 1 or kind = 'use_soon')`. It is looser, so
    every existing row passes.
  - `shift_note_add` is replaced. Same signature and replies; only the blank-text rule changes. Non-blank text is
    normalised exactly as before, so stored op_ids still replay.
  - The guard refuses unless 20261208 is applied and `shift_note_add` md5 is `77d0657aab7d666ba9c901f22ba80c3b`
    (checked live 5 Dec: matches; 0 notes).

## Release (Codex), in order
1. **SQL.** Apply the migration as `shift_notes_use_soon_optional_text`.
   - Post-check: `pg_get_constraintdef` of `shift_notes_body_check` shows the new check.
   - A rolled-back test add of a Use soon note with an item and empty text answers 200.
   - A Heads-up with empty text answers 400.
2. **Edge.** Deploy `delivery-app` **v32**: the 10 files in MANIFEST.json; only `notes.ts` and `index.ts`
   changed. Then run `node scripts/check-edge.mjs --live '<GET /health body>'`.
3. **Merge.**

Each step is safe on its own:
- After the SQL alone, v31 and the old page behave as today.
- With Edge v32 before the SQL, an empty-text Use soon gets the database's "Type the note first." (400).

**Rollback:**
- Page: revert the merge.
- Edge: redeploy v31 from `0b150d2`.
- SQL: `db/rollback/20261209_shift_notes_use_soon_optional_text_rollback.sql` (sha-256 `70b1f19123365776be6f5d0317ffc47c36c6b616e12a45e86949646d5e277e39`).
  - It puts back the 20261208 `shift_note_add` byte for byte, and the old check.
  - It **refuses while any note has no text**, because the old check would fail on it. Give those notes text first,
    or leave the migration applied.

## Evidence (local, synthetic)
- **SQL:** `db/tests/run_use_soon_optional_text_local.sh` on PostgreSQL 16. ALL OK.
  - `use_soon_optional_text_test.sql` 23/23 (rolled back):
    - empty, null, blank and invisible text for Use soon;
    - item and use-by still required;
    - 281 characters refused;
    - other kinds refused;
    - replay and op_conflict;
    - list, Done and history;
    - table check on direct writes.
  - Runner checks:
    - md5 and check equal live before apply;
    - applies over existing notes;
    - privileges;
    - re-run refused;
    - refused without 20261208;
    - rollback refused while a note has no text;
    - rollback restores md5 and check;
    - re-apply.
- **Node:** 397/397. New: `use-soon-optional-text-edge` 3 and `-ui` 4. Four older tests now use a Heads-up for the
  blank-text check.
- **`check-edge`:** ok.
- **Smokes:**
  - `smoke-notes` 12/12, with a new step: Use soon with item and date and no text saves, and Today shows the item.
  - `smoke-staff` 15/15, `smoke-pilots` 10/10, `smoke-ordering` 11/11, `smoke-garden` 11/11.
