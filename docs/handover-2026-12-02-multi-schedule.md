# One card per schedule (suppliers with two order runs): handover, 2 Dec 2026

Public repo: technical outcomes only.

**Why.** A supplier can run two separate orders (for example a produce form and a dairy/dry form with different cut-offs). The calendar showed only the first schedule and "Orders due today" merged them into one card, hiding the later cut-off.

**What changed**
- Migration `db/migrations/20261202_ordering_multi_schedule.sql` (applied 2 Dec 2026, ~19:25 Melbourne; rollback `db/rollback/20261202_ordering_multi_schedule_rollback.sql`).
  - `supplier_schedules.line_categories text[]`: stock categories whose lines belong to that schedule; null = everything else.
  - `order_due_today`: one row per due schedule, plus `schedule_label`. `supplier` is still the supplier name, so requests, the Edge and Copy order are unchanged. Suggested lines for a category owned by a schedule that isn't due that day wait for its day; staff requests are always shown.
  - `order_schedule_list`: one entry per schedule, with `schedule_label`, `save_as`, `line_categories`.
  - `order_schedule_upsert`: when given a schedule's own label, edits that schedule.
  - Grants unchanged (service_role only). `delivery_app_selfcheck()` ok after apply.
- Page: cards, calendar rows, editor title and Copy order use the schedule label; quantities are kept per schedule; a calendar save sends `save_as`.
- No Edge change.

**Tests**
- Rolled-back DB test: `cat db/tests/ordering_multi_schedule_before.sql db/migrations/20261202_ordering_multi_schedule.sql db/tests/ordering_multi_schedule_rollback_test.sql` as one query: 12/12 on live data before apply, including "other suppliers: same cards on every day of the next week".
- `node --test test/*.test.mjs`: 227/227 (one new UI test).

**Still to check on the iPad:** the two cards on a Wednesday and editing each schedule in the calendar.
