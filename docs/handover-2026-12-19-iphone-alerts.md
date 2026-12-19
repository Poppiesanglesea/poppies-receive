# iPhone alerts for Josh (19 Dec 2026, Claude)

Josh asked whether he could get notifications on his iPhone from the app. Agreed scope: three alerts only, nothing to staff.

| Alert | Fires when | Text |
|---|---|---|
| New product waiting on your price | a `new_stock_lines` row moves to `needs_josh` (not fixtures) | "Alfresco: Frog Rust Small and 1 more. Staff can't sell it until you answer." One alert per delivery per 10 minutes. |
| Question from (staff name) | a staff member saves an Ask Josh question (Today, a product, or from Help). Josh's own are skipped | the question text |
| App check found a problem | the 6:05 am health check (`nightly_close` -> `pipeline_health_log`) logged any check at `alert`, or logged nothing at all | the check names |

There is no 5:30 pm check in the database, so the health alert uses the existing 6:05 am run and never re-runs the slow `v_pipeline_health` view (it took over 60 s when tried on 19 Dec).

## How it works
- **Page** (`index.html`): Josh tab > More > **iPhone alerts** (owner key only). Turn on asks iPhone permission straight from the tap, registers `sw.js`, subscribes with the VAPID public key and saves the phone. One switch per alert (saved as he taps), Send a test, Turn off. Outside the home-screen app it explains Add to Home Screen (iOS 16.4+).
- **`sw.js`**: shows each push, opens the app on tap. No fetch handler and no cache, and only registered from Josh's screen, so staff iPads are unaffected.
- **Database** (`db/migrations/20270116_owner_push.sql`): `owner_push_subscriptions`, `owner_push_outbox` (RLS on, anon/authenticated revoked), two triggers that only queue (wrapped so a failure can never stop a set-up or a note), `owner_push_health()` at 19:15 and 20:15 UTC (acts only at 6 am Melbourne, either side of daylight saving), and a 1-minute job `owner_push_send_request()` that calls the Edge function only when something has waited 20 s. Sent rows are cleared after 30 days. Switch: `app_config.owner_push` = on/off. Josh's per-alert switches on the screen save to `app_config.owner_push_kinds`.
- **Edge `owner-push`** (new, verify_jwt off): `/key`, `/status`, `/kinds`, `/subscribe`, `/unsubscribe`, `/test` need the owner key; `/send` needs the Vault send key (checked by `owner_push_send_key_ok`). Web Push encryption and VAPID are written with WebCrypto (`webpush.ts`, no dependencies). Only Apple, Google, Mozilla and Microsoft push addresses are accepted. A phone that's gone (404/410) is switched off; other failures retry up to 5 times.

## Release
No keys to make or paste: the migration creates the send key in Vault, and owner-push makes its VAPID key pair on first use and keeps it in Vault (`owner_push_vapid`). Neither ever leaves Supabase.
1. Deploy Edge `owner-push` (verify_jwt off). `/health` answers ok.
2. Apply `20270116_owner_push.sql`.
3. Merge the PR (GitHub Pages).
4. Josh: open the app **from the home-screen icon** > Josh > More > iPhone alerts > Turn on alerts > Allow > Send a test. Untick any alert he doesn't want.

Undo: `db/rollback/20270116_owner_push_rollback.sql`, then delete the Edge function and vault secret. Quick off switch: `update app_config set value = 'off' where key = 'owner_push';`

## Tests
- `node --experimental-strip-types --test test/owner-push.test.mjs` (19): encryption decrypted the way a phone does, VAPID token verified, key checks, routes, page, service worker. Encryption was also checked once against the independent `http_ece` library.
- `db/tests/run_owner_push_local.sh` (35 checks, disposable PostgreSQL 16 with stubbed cron/net/vault).
- Not yet tried on a real iPhone or against Apple's push service.
