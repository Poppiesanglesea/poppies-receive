# Claim photos (5 Dec 2026)
Staff can add one optional photo when reporting a short or damaged invoice line; Josh (and staff) see it on the claim, tap to enlarge.
- DB: `db/migrations/20261212_claim_photos.sql` adds `supplier_claims.photo_path`, `claim_report(..., p_photo_path)`, `claim_json` photo_path, and the PRIVATE bucket `claim-photos` (JPEG, 2 MB, no storage policies). Rollback keeps column, bucket and photos. Tests: `db/tests/run_claim_photos_local.sh` (disposable Postgres; live claim_report/claim_json md5s checked before apply).
- Edge v34 (`pilots.ts`): uploads to `claims/<op_id>.jpg` before claim_report; replies carry 1-hour signed links only. Old Edge keeps working once the SQL is live, so release order is SQL, then Edge, then merge (page).
- Page: photo picker on the Short or damaged form, thumbnail on the claim card, full-size view.
- Known limits: one photo per report; a photo can't be added to an already-reported claim (a second report of the same line is refused as before and its photo is left unused in the private bucket).
