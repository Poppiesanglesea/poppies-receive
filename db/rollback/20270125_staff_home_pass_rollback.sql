-- Undo 20270125_staff_home_pass. Devices using the staff Home lose the shop app; the setup-link keys keep working.
drop function if exists public.staff_shop_pass(text);
