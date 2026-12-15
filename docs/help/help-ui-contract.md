# Staff Help chat: UI contract (v49 draft, 15 Dec 2026)

## One-iPad release

The first authenticated staff iPad browser or Home Screen installation to load the updated app after the verification phase gets the single slot for 336 hours. A separate browser on the same iPad counts as a different installation. Keep the same app icon and website storage. An owner device can view the report without activating staff Help. The iPad signal is browser detection, not a hardware identity.

The page uses a random local installation UUID. POST /help/access with installation and mode ipad registers it. The service-only help_access function locks the single row and rejects other installations and expired leases. The check phase permits only a one-hour, session-scoped release check. The move to ipad invalidates the check session. Switching phase to off stops server access. Existing installations can hide Help with #help=off and restore with #help=on within the same lease. Clearing storage does not free the slot. The daily cap defaults to 60 questions.

## Endpoints (delivery-app v49)

### POST /help  (device key; owner key optional and ignored for look-ups)
Request:
```json
{ "installation": "<local UUID>", "chat_id": "<uuid, new per conversation>",
  "messages": [{"role":"user","text":"..."}, {"role":"assistant","text":"..."}, {"role":"user","text":"..."}],
  "screen": "Stock · Wastage",          // optional, <= 60 chars, plain words
  "last_message": "Not confirmed yet..." // optional, <= 300 chars: a fixed staff workflow hint
}
```
- 1-12 messages, alternating, starting and ending with `user`. User text <= 800 chars, assistant <= 2000.
- The server keeps no conversation state: the page sends the visible history each time.

Replies:
| HTTP | body | page should |
| --- | --- | --- |
| 200 | `{ok:true, answer, offer_josh, summary, used, cap}` | show `answer` (plain text, may contain `**bold**`); if `offer_josh`, show Send to Josh with `summary` (<= 200 chars, may be null: fall back to the question) |
| 400 | `{ok:false, code:"invalid", error}` | show `error`; usually start a new question |
| 429 | `{ok:false, code:"help_cap", error, used, cap}` | show `error`, offer Ask Josh |
| 503 | `{ok:false, code:"help_off" \| "help_unavailable", error}` | show `error`, offer Ask Josh, keep the typed question |
| 502 | `{ok:false, code:"help_unavailable", error}` | same as 503 (model call failed; the question still counted against the cap) |
| 401 | standard | the app's normal not-set-up path |

### POST /help/escalated  (device key)
`{chat_id}` -> `{ok:true, marked:n}`; 503 `{code:"uncertain", retry:true}` if the write was lost (safe to repeat).
Call ONLY after the Ask Josh note that started from Help has saved (`/notes` returned ok). This is what the owner
report counts as a confirmed escalation.

### GET /owner/help-report[?days=1..14]  (owner key; 403 for staff)
Counts only, never question or answer text:
`{days, questions, chats, cost_usd, offered_josh, escalated, unresolved, outcomes:[{outcome,n}],
  topics:[{topic, questions, offered_josh, escalated}], by_day:[{day, questions}]}`
- topics: labels, wastage, claims, garden, enquiries, calendar, notes, stock, deliveries, prices, setup, other
  (keyword match on screen + question + look-ups; not the model).
- unresolved = chats where Help offered Send to Josh (or refused/failed) and no Ask Josh question was then saved.
- Chats are kept 14 days, then deleted.

## Page behaviour

The header button opens Help over the task. The first script provides quickGuides(), which renders local instructions without fetching anything. Navigation rechecks the view and the form state at the moment of tapping. The second script owns the panel, chat requests and the report.

- The current question and chat stay in page memory. Close keeps them. New question, a confirmed handover, a reload or 10 minutes without chat activity clears them. Ignore replies from an earlier session.
- Only send a known screen label and a short app-defined status. Never copy arbitrary headings, note text, customer details or owner screen content into the request. Keep recent turns in pairs.
- When a wastage save is pending or uncertain, use local recovery instructions without asking the model. Use Retry save only for the original entry when available.
- Send to Josh waits for a clean landing page. The editable summary and source screen share a 280-character limit with the Ask Josh prefix. Everyone on Today can see the note. The page calls the reporting endpoint only after the normal note save succeeds.
- On an enabled owner device, Josh → More → Help report shows counts and estimated cost. No raw conversation text appears in this view. See [the pilot checklist](help-pilot.md).

## Rules the server enforces (not the page)
- Look-ups are GETs through the app's own handler with the device key only (staff view); `/owner*` and `/help*` are
  refused. Tools: today_overview, find_shelf_price, find_stock_item, product_history, storeroom_count,
  recent_deliveries, delivery_lines, calendar (<= 62 days), running_low_requests, customer_enquiries,
  suggest_send_to_josh (returns a summary only).
- <= 8 look-ups and <= 4 model calls per question; each look-up result cut to 12,000 chars with staff names, customer
  contact details and photo/signed links removed.
- Model `claude-haiku-5-5`, effort low, guide cached. Every question logged by `help_log` (14 days).
