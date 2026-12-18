# Handover: staff app error log and watchdog check (18 Dec 2026, Claude)

**Status: DRAFT PR, nothing live.** Waiting for Josh's yes before any migration, deploy or merge.

## What it does
When the staff New stock app breaks, a record is kept for 90 days and the existing 5:30 pm watchdog sees it through
`engine_health()` (no prompt change, no new service, schedule, cron job or e-mail).

| Part | Change |
|---|---|
| `db/migrations/20270113_app_error_log.sql` | Table `app_error_log` (one row per distinct error per hour, `count` adds up, unique `(fingerprint, hour_at)`, index on `last_at`, RLS on with no policies, all revoked from public/anon/authenticated). `log_app_error()` (service_role only) cleans the message again, deletes rows over 90 days as it goes, takes at most 50 new page/network fingerprints an hour. Check 22 **Staff app errors** appended to the live `v_pipeline_health` (checks 1-21 untouched). "Staff app errors" added to `owner_attention()`'s automations list. Setting `app_config.app_error_alerts = 'off'`. |
| `delivery-app` v53 (`errorlog.ts`, `index.ts`) | Wraps `handle` itself, so `/today` parts and Help look-ups are logged on their own. Logs every reply of 500+ and every exception, with the real database error behind staff wording (tracked fetch + AsyncLocalStorage per request). Failed or non-2xx background hand-offs to `new-stock-setup` logged as `background`. `POST /client-errors` (device or owner key, max 10 errors, 8 KB). Writes run after the reply via `EdgeRuntime.waitUntil`; failures fall back to `console.error`. |
| `index.html` | Catches `error` and `unhandledrejection`, sends them to `/client-errors` with plain `fetch` (never through `api()`, so saved reads are untouched). Up to 10 held in `pd_errq` when sending fails, sent after the next good reply. "Load failed"/"Failed to fetch" marked `network`. Staff see no change. |

Health check 22 (last 24 h, `network` left out): ok under 3; warn 3+; alert when one error happens 5+ times or 15+ in all,
**but only when `app_error_alerts` = 'on'**. It starts off, so for now it is capped at warn (the detail then ends
"(alerts off until Josh switches them on)"). Warn shows on the Josh tab (owner attention) but does not e-mail.

Privacy: no bodies, headers, keys, query strings, page URLs, names, phones, Help text or photos. Routes keep only short
lower-case words (ids become `:id`). Messages are cleaned on the page, in the Edge function and in the database.

## Tests (18 Dec)
- Full suite 741/741 (`node --experimental-strip-types --test test/*.test.mjs`), incl. new `test/errorlog-edge.test.mjs` (9) and `test/errorlog-ui.test.mjs` (4).
- `node scripts/check-edge.mjs` ok. `deno check index.ts`: the same 3 type errors as main, none new.
- Real Deno + real supabase-js against a mock PostgREST: `scripts/smoke-errorlog-deno.ts`.
- Local PG 16: `db/tests/app_error_log_local.sql` (10 groups pass; re-run refused).
- Live, rolled back: `db/tests/build_app_error_log_live_test.py` builds a check that applies the migration, compares checks 1-21 before/after, times `engine_health()`, simulates an alert, checks privileges, then runs the rollback and checks both definitions are restored byte for byte, and always rolls back. See the PR for whether it has been run.

## Release (after Josh's yes, outside trading hours)
1. Migration `20270113_app_error_log.sql` (one transaction).
2. delivery-app v53 from the Mac (`supabase functions deploy delivery-app --no-verify-jwt --use-api --project-ref xcolpextsojdtbfscvse --yes`), then `check-edge --live`.
3. Merge (page goes live by Pages).
4. `/health` shows v53; send one harmless test error (`POST /client-errors` with message "release test"), confirm the row, delete it.
5. Open the app on a real iPad: behaves as before.

## Rollback
Redeploy delivery-app v52 and the previous page, then `db/rollback/20270113_app_error_log_rollback.sql` (restores the
view and `owner_attention()` from `function_backup` label `pre-app-error-log-2026-12-18`, drops the functions and table).
Manual copies: `db/rollback/20270113_app_error_log_view_before.sql` (md5 f0f8380c…), `..._owner_attention_before.sql` (md5 bcac6c41…).

## 7-day review
Seven days after release: look at the real counts (`select source, route, status, message, sum(count) from app_error_log group by 1,2,3,4 order by 5 desc`),
then ask Josh before `update app_config set value = 'on' where key = 'app_error_alerts'`.
