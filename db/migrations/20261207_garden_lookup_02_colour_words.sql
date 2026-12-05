-- garden_lookup_02_colour_words — colour words for the Garden lookup (5 Dec 2026).
-- APPLIED 5 Dec 2026 on Josh's yes (he kept the guessed words as drafted; the page shows them in brackets next to the
-- supplier's colour name, e.g. "Atlantic Moss (green)"). Data only: rows in garden_lookup_settings, kind colour_word.
-- Needs 20261207_garden_lookup. Refuses if any colour word is already loaded.
-- Rollback: delete from garden_lookup_settings where kind = 'colour_word';
do $guard$ begin
  if to_regclass('public.garden_lookup_settings') is null then raise exception 'garden_lookup_02 refused: apply 20261207_garden_lookup first'; end if;
  if exists (select 1 from public.garden_lookup_settings where kind = 'colour_word') then raise exception 'garden_lookup_02 refused: colour words already loaded'; end if;
end $guard$;
-- Supplier colour name (lower case) -> plain words. Search also reads item and variation names and SKUs.
insert into public.garden_lookup_settings (kind, key, value, note) values
  ('colour_word', 'antique', 'brown terracotta', null),
  ('colour_word', 'assorted', 'mixed', null),
  ('colour_word', 'atlantic moss', 'green', null),
  ('colour_word', 'beige', 'cream tan', null),
  ('colour_word', 'black', 'black', null),
  ('colour_word', 'blue', 'blue', null),
  ('colour_word', 'cascade green', 'green', null),
  ('colour_word', 'clay', 'terracotta brown orange', null),
  ('colour_word', 'cream', 'white', null),
  ('colour_word', 'fireworks blue', 'blue speckled', null),
  ('colour_word', 'fireworks green', 'green speckled', null),
  ('colour_word', 'fireworks yellow', 'yellow speckled', null),
  ('colour_word', 'forest green', 'green dark', null),
  ('colour_word', 'green', 'green', null),
  ('colour_word', 'matt black', 'black', null),
  ('colour_word', 'mirror', 'silver', null),
  ('colour_word', 'red', 'red', null),
  ('colour_word', 'relic charcoal', 'grey gray black dark', null),
  ('colour_word', 'relic grey', 'grey gray', null),
  ('colour_word', 'relic red', 'red rust', null),
  ('colour_word', 'rose', 'pink', null),
  ('colour_word', 'sand', 'beige cream tan', null),
  ('colour_word', 'white', 'white', null),
  ('colour_word', 'yellow bubble', 'yellow', null);

