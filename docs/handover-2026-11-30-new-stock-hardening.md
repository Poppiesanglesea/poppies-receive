# New-stock setup: deployed repair reconciled to source

The mapped-product repair was applied directly to Supabase by Claude on 30 November 2026. This record captures a sanitized copy of the deployed `new-stock-setup` v4 source and the six exact applied migration records; it does not apply them again. The source manifest records hashes and `verify_jwt=false`; the function authenticates its existing hook header itself.

## Repair

The previous Edge pre-check called an invoker lookup whose underlying table was unavailable to `service_role`. Its error was treated as no match. The repair adds a restricted SECURITY DEFINER premap RPC, guards mapped products in the apply function, fixes the lookup's execution context and grants, checks database transport errors in Edge, and expands the existing self-check. No new scheduler is part of this work.

`db/history/20261130_new_stock_hardening/migrations.json` is immutable audit evidence, not a deployment script. It includes a superseded intermediate migration that created a backup function with default execution privileges. A later migration revoked them. **Never replay that intermediate migration on its own.** A fresh install needs a separately reviewed consolidated migration and its existing schema prerequisites.

## Independent verification

- Retrieved v4 directly from Supabase and recorded its source SHA-256 in the manifest.
- Retrieved all six statements from migration history, retaining original versions and names.
- Live `delivery_app_selfcheck()` returned `ok=true`.
- Live role readback: `new_stock_premap`, `new_stock_apply` and `match_product_map` are SECURITY DEFINER and executable by service_role, not anon/authenticated. The backup is executable by none of those roles.
- In a rolled-back transaction as service_role, premap of a nonexistent synthetic receipt returned the expected `no such receipt`, and an impossible synthetic mapping returned zero matches without a permission error. No business fixture or stock write was needed.
- Nine independent synthetic Node checks against the captured v4 source passed: auth rejection, method rejection, read-only selfcheck, premap failure, receipt-read failure, already-mapped bypass, fixture exclusion, sweep read failure, and per-receipt sweep isolation. Run `node --test test/new-stock-setup-edge.test.mjs`.
- A credential-free POST to the deployed endpoint was refused with HTTP 401. This confirms rejection, not the authenticated path.
- `node scripts/check-new-stock-capture.mjs` verifies the source and each exact historical statement against the capture manifest.
- Security advisors contain existing search-path warnings and no-policy informational findings. This is not a claim that the whole project is free of advisory findings.

## Rollback constraints

Do not copy the earlier chat's suggestion to re-grant public execution. Preserve the revoked backup grants and server-only lookup grants during any recovery. Restoring an old definition alone does not prove the privilege state is safe.

The deployed v4 requires `new_stock_premap`; never remove that RPC while v4 serves requests. Keep the expanded self-check and the repaired lookup permissions unless a separately reviewed replacement supplies equivalent checks. The ordering-v1 rollback deliberately refuses self-check drift; do not silently bypass that guard by restoring an older self-check just to make another rollback proceed.

The existing pre/post backups are recovery evidence. Before any restore, compare the current definition to the expected post-repair backup, inspect later migrations, and plan Edge/SQL order together. No rollback was executed by this reconciliation.

## Remaining live acceptance

The restricted-role database check is not an authenticated HTTP end-to-end run. No post-v4 setup run was present in `engine_runs` when inspected. The existing hook secret is not available through this session's approved configuration sources. Use an existing authorized caller to invoke the read-only `{"selfcheck":true}` action, then observe the next real submitted docket through premap, apply/wire and receipt summary. Do not create a fake production product or replay a real invoice just to obtain a green check.

The invoice-reader's informational error handling and a mapping-conflict decision UI remain separately identified follow-ups. A mapping conflict requires a mapping decision, not a price. This capture does not change stock, prices, Square products, invoice state or schedules.

## Evidence reconciliation

All six SQL files supplied by Claude match the independently retrieved statements byte for byte. The independently captured Edge source differs from Claude’s private evidence only by one trailing blank line. Both hashes are recorded. The public source replaces two supplier-name examples (prompt example and selfcheck input); it is not byte-identical to production and has not been redeployed. Private originals and the unverified v3 recovery copy remain outside this public repository. Do not treat the v3 copy as an independently verified rollback.

The independent full Node suite passed 221 tests before sanitization. Deno is unavailable in this environment, so native Deno type-checking remains open. Claude’s SQL evidence uses live fixtures and is not republished or rerun. Its public SQL template was not executed as supplied. The confident unmapped creation and real Square wiring paths still require acceptance evidence; mocked boundary tests do not prove them.

The nine boundary checks also pass on the sanitized public source. They require a Node version providing `node:module.stripTypeScriptTypes` (Node 22.13+). The full suite passed 223 tests after these additions.
