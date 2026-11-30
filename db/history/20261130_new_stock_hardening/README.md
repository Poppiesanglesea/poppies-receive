# Applied migration evidence

These records were read directly from `supabase_migrations.schema_migrations` after deployment. `migrations.json` preserves each statement exactly; `manifest.json` records per-statement SHA-256 hashes and both captured and sanitized Edge source hashes.

This directory is intentionally outside `db/migrations`: it records a historical sequence, including a superseded insecure intermediate backup creation. It must not be replayed as a fresh install. See `docs/handover-2026-11-30-new-stock-hardening.md` for verification and recovery constraints.
