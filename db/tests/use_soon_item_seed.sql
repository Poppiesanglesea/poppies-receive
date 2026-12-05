-- Seed for use_soon_item_test.sql: runs AFTER 20261207_shift_notes and BEFORE 20261208_shift_notes_use_soon_item, so
-- these are "legacy" notes saved under the old rule (Use soon with no item). Synthetic rows only.
insert into stock_items (name, department) values ('USI Milk 2L', 'Cafe'), ('USI Archived Jam', 'Grocer'), ('USI Inactive Tea', 'Grocer'),
  ('USI Soon Archived Cream', 'Cafe');
update stock_items set archived = true where name = 'USI Archived Jam';
update stock_items set is_active = false where name = 'USI Inactive Tea';
select shift_note_add('00000000-0000-4000-8000-00000000011a', 'use_soon', null, 'Legacy: open ricotta', date '2026-12-06',
  null, null, null, 'notes/00000000-0000-4000-8000-00000000011a.jpg', 'Local A', false, '2026-12-05 14:40+11');
select shift_note_add('00000000-0000-4000-8000-00000000011b', 'heads_up', null, 'Legacy heads-up', null,
  null, null, null, null, 'Local B', false, '2026-12-05 14:40+11');
