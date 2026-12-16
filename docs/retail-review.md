# Private retail review

Owner or authorised operator only. Run db/reports/retail_review.sql as a single read-only query against the existing receiving database. Save the returned array as JSON outside the repository. No migrations, client keys, web endpoints or changes to Square. Never commit exports. No scheduler.

Use Python 3.9+ with openpyxl. Run python3 scripts/test_retail_review.py then python3 scripts/retail_review.py current.json new.xlsx [prior.xlsx] on the Melbourne export date. Use a new filename. Keep the previous workbook separately. Optional draft text goes in the draft property on each row. Treat all copy as unverified. No credentials or external downloads required by the generator.

The query selects up to six parents per department across allowed families. It uses positive booked invoice lines with a unique map or three distinct qualifying paid orders in the last 90 Melbourne dates. Discounted orders and orders marked with returns do not count. The register can be shared across retail departments. The parent category drives grouping. Names and SKU collisions, unavailable metadata, excluded terms and stale sync can suppress candidates. Empty results require investigation. Some seasonal goods and generic buttons can still slip through. A recent receipt or sale is not proof of availability.

Review the highlighted cells. Check the exact variation, current shelf, description, and permission for any imagery. An internal media lead only means a garden lookup record exists. No public URLs or image bytes are exported. Shortlist has no external effect. Decisions carry over for returning IDs with unchanged name, family, department, media flag and variation count from the supplied prior workbook. Changes within a variant or photo set can still require review. Absent items drop out and no long-term exclusion list is maintained. Never use decisions to auto-publish.

Tests cover offline validation. Before any integration, rerun the SQL, check stale-sync returns zero rows, check example parents against source and confirm no data reaches the public site. To retire, stop running the report.
