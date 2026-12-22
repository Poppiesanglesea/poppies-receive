# Instructions for AI agents

These apply to every agent working in this repo (Claude, Codex or other).

## Read the history first

Before any task, including read-only ones:

1. Update from GitHub (`git fetch origin`), then read the last 20 commits on main: `git log origin/main -20 --stat`.
2. Read the newest `docs/handover-*.md`, plus any older one covering the area you are working on.
3. Check the open pull requests for work already under way in the same area. If there is some, stop and tell Josh before changing anything.

If you cannot do one of these steps, say so.

## Committed does not mean live

Commits, merged pull requests and files in `db/migrations` show what changed in the repo, not what is running. Some work is merged before it is released, and some is applied live before it is recorded here. Check the handover, then the live system, before saying something is or is not live.
