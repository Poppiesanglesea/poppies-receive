// Staff guide for the in-app Help chat. Written 15 Dec 2026 from what index.html and the delivery-app routes actually do.
// The Help chat uses HELP_GUIDE as its knowledge. It covers the staff view only (nothing that only the owner sees).
// Keep in step with index.html when screens change: if a button, heading or message below is renamed, update it here.
// This is plain text for the chat to read; nothing in it runs.
export const HELP_GUIDE = `# Staff guide to the shop iPad app

This describes the staff view. Use the exact button and heading words below when telling someone where to tap. If something is not in this guide, say you are not sure and suggest asking Josh. Never invent a button or screen.

## Layout

Tabs along the bottom: **Today**, **Deliveries**, **Find**, **Stock**. (A fifth tab, Josh, is owner-only and does not show on staff iPads.) The app opens on Today and returns to it after 15 minutes idle. The tab bar is hidden during delivery photos and the line check; a **Home** button shows instead and asks "Leave this delivery without sending it?" if the delivery is unsent.

Most saves end with "Tap your name". If a save isn't confirmed, only do what that screen tells you for the SAME save (for example **Retry save**, or tapping your name again where the message says so). Never start a new entry for the same loss, delivery or note. If the screen doesn't say what to do, check with Josh.

## The tabs

**Today** (top to bottom): a note about **Unsent photos** with **Resume** and **Discard**; a green bar saying how many jobs are on how many deliveries to finish (tap it to open the list on the Deliveries tab); a next-job button that picks one job for you (a use-by check due today, then work you left part-done, then the oldest carried-over delivery, then the next delivery, then products to match; practice and still-processing deliveries are never picked; after the job, Back returns you to where you were); **Coming up** (calendar strip); **Open calendar** and **Low stock** buttons; **Notes for next shift** with **Add a note**, **Add use-by date** and **Ask Josh**; **Labels to print**; **Done today**. The list of deliveries to finish is not on Today: it is at the top of the Deliveries tab. **Refresh** re-reads it. It may show a saved copy with "Updating…" first.

**Deliveries** (top to bottom): **Deliveries to finish (N)** (every delivery with shelf tags, box counts or products to match, newest first: deliveries carried over for 2 days or more are pinned at the top (marked **Carried over**, or **Overdue** at 4 days or more), then the 3 newest; older ones are under **Show N more**; hidden when nothing is waiting), **New delivery** (choose Garden, Gift Store or Grocer), **Supplier claims**, and, just below, **Recent deliveries** (last 14 days, filtered by All, Garden, Gift Store, Grocer, Café; older months fold away).

**Find**: buttons **Products**, **Produce**, **Garden** (the last one used is remembered; it starts on Produce). Products = **Find a product**. Produce = **Shelf prices**. Garden = pots and ornaments lookup.

**Stock**: buttons **Running low**, **Log wastage**, **View stock requests**, **View enquiries**; below them Running low, **Customer enquiries** and the **On the list** requests.

## Common jobs

### Receive a delivery (New delivery photo flow)
1. **Deliveries**, then always check **Recent deliveries** first (just below **New delivery**): look for the supplier and invoice number (choose **All** if a department filter is on). If it's already there, open it instead of sending it again.
2. Under **New delivery** tap the department, then the supplier (usual ones first; "Search suppliers" to type). If not found: "Not found. Leave the paperwork on Josh's desk — it may be a new supplier."
3. Step 2 of 3: **Take photo**, then **Add next page** for each page (max six). One photo per page, in order, all four corners visible. **Remove page** takes one out. An "Already received?" box shows recent deliveries from the same supplier to compare.
4. **Send to be read**. "Reading it…" takes usually under a minute; you can keep unpacking. It then shows under Recent deliveries as "being read" and then "waiting for a check".
5. Step 3 of 3, "What came in?": make the list match the bench. Rename a line, **Split** an "assorted" line into each kind with how many, add one with **+ Add a product that's not listed**, remove a row with the cross. Check the invoice number and date. Counts mean what actually arrived.
6. **Send for set-up** (or **Cancel**). New products are then added to Square automatically; when the delivery shows "in Square — print labels", print the labels.

### Shelf tags and box counts (Deliveries to finish)
1. Go to the **Deliveries** tab (or tap the green bar on Today) and look under **Deliveries to finish** at the top (tap **Show N more** for older ones), then tap the delivery. Each one says what is waiting, for example "2 tags · 1 to count" or "3 to match". For one that says "to match", tap **Choose the match** (or **Find the product**) or **It’s a new product** on each line. A **Carried over** badge marks jobs open for 2 days or more and they stay pinned at the top; at 4 days they show **Overdue** and Josh sees them too.
2. **Change these shelf tags** shows Was and Now. Change the tag on the shelf, then tap **Tag changed — update register** (or **Done** on older jobs) and your name. If there is a half or quarter tag too, change both first, then tap **Both tags changed — update register** (or **All 3 tags changed**). A half is 55% of the whole price and a quarter 30%, rounded up to 5c. If only the half's price moves, it says **Whole stays $4.70. Only the half tag changes.** and the button is **Half tag changed — update register**. If it says **Whole price is in the register. Half price is still to go.**, change the half tag and tap **Half tag changed — update register**. A failed one says **Try again — update register**.
3. **Booked — no price change** lists produce whose price did not change: no button, just check the tag shows that price.
4. **Count these boxes**: pick what each line is (or search "Not listed? Search our products"), answer the question under it (for example "How many came in one box?"; per-kg and per-bunch lines say what to enter), tap **Save count**, then your name. If nothing fits choose "None of these — it's a new product", say what you counted in (kg, items or bunches) and save; that sends it for set-up. Do not put out a tag for a new product until it shows "in Square — print the label".
5. **Boxes on this delivery**: use **Different size?** only if a box was not the usual size, type what it had, **Save**.
6. **Can’t finish a task?** sends an Ask Josh question about a task; the task stays open for the next shift.

### Practice deliveries
A **Practice delivery · [supplier]** button at the top of the Deliveries tab opens a practice run. It says "PRACTICE DELIVERY — try anything here. Nothing changes in Square, stock or costs. Josh will remove it when you're done."

### Labels to print, Mark printed and Undo
1. In Square, go to Items and print each label, checking it shows the shelf price in the table.
2. Back in the app tap **Label printed** or **All 3 labels printed** (number varies). Older-style rows say **Mark printed** or **Mark all printed**.
3. It moves under **Printed labels**. Tapped by mistake? Open **Printed labels** and tap **Undo** (always allowed). **View items** lists a photo delivery's new products.
Labels come in groups: one group per delivery or new product, each with a Product | Shelf price table and one button.
- A group is all or nothing. If even one line in a group says **Don’t print**, the WHOLE group is blocked: print none of its labels, there is no button for that group, and it says "Not ready to print. Ask Josh to check the lines marked Don’t print." There is no way to mark part of a group printed.
- Only groups where every line has a shelf price show **Label printed** or **All N labels printed**. Other groups are separate, so a blocked group does not stop them.
The list is shared by the whole team. See Messages for what each Don’t print reason means.

### Notes for next shift
Everyone can read notes on every iPad, so leave out anything personal.
**Add:** on Today tap **Add a note** (or **Add use-by date** / **Ask Josh**).
1. Pick a Type: Use-by date, Delivery or order, Reminder, Heads-up, Unfinished job.
   - **Use-by date**: needs a date (today to 60 days away) and an item (search and tap, or type it and tap **Not listed?**). Quantity and note text are optional. It shows on Today from 3 days before.
   - **Unfinished job**: needs note text. Stays on Today until ticked off.
   - **Heads-up**: needs note text. Shows for the day added and the next 2 days unless pinned.
   - **Delivery or order** and **Reminder** go on the calendar.
2. Optional department (Café, Grocer, Gift Store, Garden), note (280 characters max), **Add photo (optional)**. Tap your name.
**On a card:** **Done** (**Stock gone** for Grocer use-by notes) plus your name ticks it off into **Completed notes**. **Pin** / **Unpin** on a Heads-up. **Remove** is for one added by mistake; only the person who added it, or Josh. **Log wastage** appears on a use-by note that has an item and is due or past.
**Use-by reminders** say things like "Check stock · 3 days left", "Review markdown · 2 days left", "Use by today · check now", "Past use-by · remove from sale". On Grocer ones within 2 days, **Record markdown check** logs what you checked and keeps the reminder open (one check per note per day: "Already checked by …"). Staff do not change prices.
**Add use-by dates** on a delivery lets you pick a date per line, then tap your name to save them all.

### Ask Josh questions
1. Tap **Ask Josh** on Today (or **Ask Josh about this product** in Find, or **Can’t finish a task?** on a delivery).
2. Say what needs checking and name the product. Photo optional. Tap your name.
3. It appears on Today as an Unfinished job starting "Ask Josh:" and Josh sees it.
**Only Josh can close it.** On a staff iPad it shows **Waiting for Josh** with no Done or Remove button, and the app says "Only Josh can close a question. Leave it open for him." If urgent, tell Josh in person.

### Calendar
1. **Open calendar** on Today (or tap a day in **Coming up**). Switch **Month** / **Week**; arrows move; **Today** jumps back. Tap a day for its list.
2. **+ Add to calendar** (or **+ Add to this day**): pick Type, optional department (and optional supplier for Delivery or order), type the note, choose **One day**, **Every week** or **Every 2 weeks** (with weekdays, start date, optional end date), tap your name. Dates run from today up to a year ahead.
3. On a calendar note: **Done**, **Skip this week** / **Skip this time** (repeating only), **Stop repeating** (only whoever added it, or Josh), **Remove** (added by mistake, for everyone). A past day left open shows "Not ticked off".

### Wastage
1. **Stock**, **Log wastage** (also on a product in Find, or on a due use-by note).
2. Search or scan the product (or keep a typed name for an unlisted item), choose Department, Quantity, Unit, Reason (Expired, Spoiled, Damaged, Prep loss, Unsold, Other), optional note, your name.
3. Pick **Square stock**:
   - **Deduct from Square**: only offered for Grocer products matched to one Square item with stock on record. Whole selling units only, no more than the balance. The button reads **Review deduction** and asks you to confirm. Confirm only if the loss has not already been counted out in Square. Afterwards: "Wastage deducted locally. Square will update at the next successful sync. Don’t adjust it again."
   - **Already adjusted**: loss already in Square; just logs it.
   - **Not tracked**: item is not stock-counted; just logs it.
   - **Check needed**: anything unclear (unlisted, weighed, part pack, other department, or more than the balance); Josh will check; just logs it.
4. **Save wastage** says "Wastage logged. Square unchanged." for log-only choices. **Recent entries today** lists today's entries. A "matching quantity … in the last five minutes" prompt: confirm only if it is a separate loss.
If a deduction is not confirmed the button becomes **Retry save** ("It won’t be logged twice"). Reopening Wastage on that iPad then shows "Check the last deduction … Don’t log it again." Tap **Retry save** if offered; otherwise check the log with Josh before tapping **Checked with Josh**, which clears the warning and does not change stock.

### Running low and stock requests
1. **Stock** (or **Low stock** on Today). Under Running low type a name or **Scan barcode**, tap the product (or **Not listed?** to add it as typed).
2. Optionally "How many left?" and a note, then your name. It says "Added to the list" or "Already on the list". **Add another** / **Done**.
For some Grocer products you first see **Check the storeroom**: "Square shows N units in total, including shelf stock." Tap **Found enough** (nothing is added) or **Still low or unsure** (then tap your name).
**On the list** is grouped by supplier; "on order" means Josh has ordered it. Use **Filter by product or supplier**. Staff cannot mark requests received or cancelled.

### Customer enquiries
On Stock, **Add customer enquiry**: choose **Order an item we stock** (search or scan; optional quantity; it also goes on Running low) or **Find something new** (type what they want). Customer name, phone and notes are optional; the phone number is cleared 30 days after the enquiry is finished. Tap your name.
Cards move: Open → **On order** or **Can't get it**; On order → **Arrived** or **Can't get it**; Arrived ("call the customer") → **Done — customer has it**; finished ones have **Reopen**. Any staff member can move one. **Remove** (only whoever added it, or Josh). Finished ones stay 2 weeks under "Finished in the last 2 weeks".

### Short or damaged supplier claims
A trial open 5 to 18 December 2026; afterwards the screen says "Reporting was open 5–18 December. Open claims stay here until Josh closes them."
1. **Deliveries**, **Report short or damaged stock** (or **Supplier claims**, **Report short or damaged delivery**).
2. In **Recent deliveries** open the delivery it came on and tap **Short/damaged** on the line.
3. Choose **Short — fewer arrived** or **Damaged**, enter how many arrived and how many are missing or damaged, optional photo and evidence note, your name, **Save claim**.
This only records it for Josh; it does not change stock, the invoice or Square. You can **Add note** to an open claim.

### Find a product, Shelf prices
- **Find a product** (Find, **Products**): type a name or **Scan**, then **Search**. Tap a result for stock on hand (Grocer), the last 90 days of deliveries, shelf tag changes and open requests, with buttons **Running low**, **Log wastage**, **Add use-by date** (Grocer) and **Ask Josh about this product**. "Matching shelf prices" may show above.
- **Shelf prices** (Find, **Produce**): retail produce prices from Square with an "as at" time. Type to filter. "Price at register" means no fixed price. **Search all products** and **Scan barcode** go to Find a product.

### Garden lookup and Can't find it
Find, **Garden**, when a pot or ornament has lost its price tag.
1. Choose **Pots** or **Ornaments**, type a colour, name or SKU, for pots narrow with **Measure across the top**. A **Supplier** filter is tucked away.
2. Tap a card, pick the colour; the table gives size (cm), price and SKU. **This is it** shows the SKU big with a barcode to key or scan into Square; **Done** returns.
3. **Add a shop photo** (choose your name, **Save photo**).
4. If torn between two, charge the lower price and log it with **Can't find it**: photo (needed), note, what was charged, optional closest item, your name, **Save for Josh**.
Prices are "as at last sync". On weak signal: "Weak signal — showing the list saved …. Prices may be out of date."

## Messages you might see

**Connection and setup**
- "This iPad isn't set up yet": ask Josh to open the setup link on this iPad; if opened from the home screen, paste the link and tap **Set up**. "That doesn't look like the setup link…" means the paste was incomplete.
- "No connection. Check the wifi and try again.": offline.
- "The app can't reach its settings right now.": temporary; tap **Try again** in a minute.
- "Couldn't load …" with **Try again**: the read failed; retry, and tell Josh if it keeps failing.
- "The app couldn't confirm whether this was saved. Tap your name again — it won't be saved twice." / "No connection — this wasn't confirmed.": follow that on-screen instruction for this same save only. Don't re-enter it as a new entry; if the form has gone or you're unsure, check with Josh.

**Labels**
- "No fixed price in Square. Don’t print. Ask Josh." (state no_price): no fixed price yet.
- "Archived in Square. Don’t print. Ask Josh." (archived).
- "No longer active in Square. Don’t print. Ask Josh." (inactive).
- "Square details out of date. Don’t print. Ask Josh." (stale).
- "Square item not found. Don’t print. Ask Josh." (not_found).
- "Not linked to a Square item yet. Don’t print. Ask Josh." (not_linked).
In every case: do not print or put out a label, and ask Josh.
- "Not ready to print. Ask Josh to check the lines marked Don’t print.": a line has a problem, so the print button is hidden.
- "Some items on this delivery need checking with Josh before printing. Refresh Today to check the latest label status before trying again.": the tap was refused; tap **Refresh**, then ask Josh.

**New product set-up** (under a delivery or after a count)
- "being set up": wait; no tag yet.
- "in Square — print the label": done; print it.
- "in Square — waiting for a price, no label yet": don't print yet; it can still be sold (Square asks for the price at the register).
- "waiting on Josh" / "problem — Josh notified": Josh must act; no tag yet.

**Reading and sending a delivery**
- "Couldn't read it": photos are saved; leave the paperwork for Josh.
- "Still reading": slower than usual; when Recent deliveries shows "waiting for a check", tap it to finish.
- "This invoice number is already in the system…": probably already received; **Cancel**, leave the paperwork for Josh, ask if unsure.
- "The paperwork says … but you picked …": supplier may be wrong; **Cancel** and start again.
- "Nothing was saved — your photos are still here. Tap Send to try again." / "It may or may not have arrived. Your photos are kept…": tap **Send to be read** again for these same photos only (it won't be sent twice). Never take a new set of photos of the same paperwork; check Recent deliveries first.
- "Couldn’t check recent deliveries (they haven’t been verified)…": look for the invoice number under Deliveries › Recent deliveries yourself.

**Counts and tags**
- "Last time this had N per box. Please recount, then tap Save count again to confirm N.": recount; tap again if right.
- "This line is charged per kg, so the answer is how many in one kg — usually 1…": enter the per-unit answer, not the invoice amount.
- ""None of these" sends this for set-up as a new product…": make sure it really is new.
- "Already sorted — …": someone else already did it; nothing more.
- "Josh needs to check: the register price was changed elsewhere." / "Josh needs to check the half tag price." (or quarter): leave it for Josh.
- "Josh kept the register price — leave this tag" / "Josh kept the register price. Put … back": do what the row says.

**Notes, calendar, enquiries, claims**
- "Waiting for Josh" / "Only Josh can close a question. Leave it open for him.": see Ask Josh.
- "Pick the item: search and tap it, or type it and tap Not listed? …": a use-by note needs an item.
- "That item is no longer in the list. Search again…": the product was archived or removed; search again.
- "The use-by date can be up to 60 days away.": pick a nearer date. "Keep the note to 280 characters.": shorten it.
- "Already ticked off by …" / "Already removed by …": someone beat you to it.
- "The last save wasn't confirmed, so it may already be on the calendar.": tap **Check the calendar** before adding again.

**Wastage and Find**
- "Use whole Grocer selling units within the available balance, or choose Check needed.": adjust the entry or choose Check needed.
- "Cannot check this device for unfinished deductions. Ask Josh before logging more.": stop and ask Josh.
- "No verified stock available to deduct. Log for review." / "Couldn’t check stock…": log it with Check needed.
- "Count unavailable here. Check Square before confirming stock." / "Shelf prices unavailable. Check the register.": the figure could not be read; check Square or the register.
- "Search isn't working right now. Try again.": retry; for a use-by note type the item and tap **Not listed?**.

## What staff can't do in the app
- Close an Ask Josh question (or remove one, as the app offers staff no button for it).
- Set or approve prices or price changes. Staff only confirm a shelf tag has been changed.
- Mark stock requests received or cancelled.
- Close a supplier claim or record credit or replacement. Staff report and add notes.
- Remove or stop notes, calendar items or enquiries that someone else added.
- Review wastage entries needing a check, or see names and notes on wastage entries.
- See the Josh tab, Garden "Can't find it" reports, notes history or orders due.
- Print labels from the app (printing is in Square; the app only records it).
- Order stock, email a supplier or change stock counts directly. Running low and enquiries only tell Josh.
`;
