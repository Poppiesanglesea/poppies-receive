# Poppie's Anglesea — Receive delivery

Staff page for the shop iPad. The page holds no keys or data; the iPad is set up once with a device link, and everything else sits on the Poppie's back end (Supabase function `delivery-app`).

- **New delivery:** photograph the invoice or docket, check the lines, and send new products for set-up in Square.
- **Deliveries to finish** (added 26 Nov 2026): jobs from booked Harvey's and Biodynamic Grocer invoices. Staff tick shelf tags once changed, and count boxes the invoice gives no count for. Josh approves or keeps held prices from his own device.
- **Shelf prices** (added 26 Nov 2026): a price list of retail produce (Fruit and Vegetables that are linked to an active Grocer produce stock item with a sale or delivery in the last 4 weeks, including halves and quarters), with a filter box, for when a shelf tag is missing. Read-only copy of Square, refreshed when it is more than 10 minutes old; it never changes a price.
- **Recent deliveries** (26 Nov 2026): every retail delivery (Grocer, Gift Store, Garden), emailed invoices and app photos together. Last 14 days shown in full with department buttons; older months folded by month (last 6 months), loaded when tapped.

- **Supplier ordering v1** (live 30 Nov 2026, suggest-only): a **Running low** button for staff (scan or type, tap, tap your name); Josh's **Orders due today** board (cut-off countdowns, suggestions plus staff requests, copy a plain-text order) and **Supplier calendar** editor. Nothing is ordered, emailed or changed in Square. See `docs/handover-2026-11-30-ordering-v1.md`.

- **Café lines** (4 Dec 2026, Josh only): café invoice lines waiting for a match, booked from Josh's phone (`owner-cafe-lines` function). See `docs/handover-2026-12-04-cafe-lines.md`.

- **Staff pilots** (live 4 Dec 2026): **This shift** handover tile (built from live counts, labels and Running low; nothing to type); **short/damaged claims** against a real invoice line (pilot 5–18 Dec; open claims stay after). See `docs/handover-2026-12-05-shift-claims-bread.md`. The Dench bread order helper shipped with it was removed on Josh's request (`docs/handover-2026-12-04-remove-bread-helper.md`).

- **Josh-only row tidy-up** (4 Dec 2026): Home shows four Josh-only buttons: price decisions, café lines, orders due today, supplier claims. *Products waiting for a price* now opens from inside Price decisions; *Supplier calendar* from the bottom of Orders due today. No back-end change. Inside the screens: **Price decisions** shows a new item already in Square as one line with its cost, with **Keep all N new prices** per delivery (keep never changes Square); **Orders due today** folds lines with no suggestion into *No suggestion — check these*, and lists suppliers with nothing on them in one line under the cards.

- **Bottom tab bar** (5 Dec 2026, page only): Home is split into tabs — **Today** (This shift, deliveries to finish, unsent photos), **Deliveries** (new delivery, recent deliveries, supplier claims), **Find** (Shelf prices with Produce / Garden chips; Garden coming soon), **Stock** (Running low) and **Josh** (owner key only: price decisions, café lines, orders due today, supplier claims). Back returns to the tab a screen was opened from; idle return goes to Today; photo capture and the line check hide the bar. See `docs/handover-2026-12-05-tab-layout.md`.

Tests: `node --experimental-strip-types --test test/*.test.mjs` (Node 22+; the auth test imports the Edge `auth.ts` directly)
