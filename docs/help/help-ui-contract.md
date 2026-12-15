# Staff Help chat: UI contract (v49 draft, 15 Dec 2026)

Owner of this draft: Claude (server, guide, base page panel, tests). Codex builds on top of the page panel:
contextual suggested questions, offline step-by-step answers, safe navigation, integration tests. Nothing here is
deployed or applied. Release = SQL 20270102_help_chat, then Edge v49 from the Mac, then merge, each on Josh's yes.

## Feature flag

- Page: the Help button shows only when `localStorage.pd_help === "on"`. Turn on per device by opening the app once
  with `#help=on` (or `#help=off` to hide). Same pattern as `#key=` setup; the hash is cleared after reading.
- Server: Help answers only when the Edge secret `ANTHROPIC_API_KEY` is set (it is already set for invoice-reader and
  new-stock-setup). Optional `app_config.help_daily_cap` (integer 0-1000, default 60). Cap 0 turns Help off for staff
  without a deploy (every question gets 429 help_cap).

## Endpoints (delivery-app v49)

### POST /help  (device key; owner key optional and ignored for look-ups)
Request:
```json
{ "chat_id": "<uuid, new per conversation>",
  "messages": [{"role":"user","text":"..."}, {"role":"assistant","text":"..."}, {"role":"user","text":"..."}],
  "screen": "Stock · Wastage",          // optional, <= 60 chars, plain words
  "last_message": "Not confirmed yet..." // optional, <= 300 chars: the latest warning/status visible on screen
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

## Page pieces (index.html, second `<script>` block at the end)

- `#help-btn` in the header (`.head-actions`), `#help-panel` overlay after `#tabs`. The panel never calls `$()`, so the
  screen underneath and any half-filled form are untouched.
- State `HELP = {chatId, msgs, pending, offer, summary, draft, at, screen}` in memory only. Reset on New question,
  after 10 minutes without use (checked on open, on send and when the iPad wakes), after a confirmed escalation, and on
  reload. Never written to localStorage, so the next person on a shared iPad starts clean.
- Functions Codex can call or wrap: `helpOpen()`, `helpClose()`, `helpReset(focus)`, `helpSend()` (reads `#help-q`),
  `helpDraw(errorText?)`, `helpToJosh()`, `helpEscalated(chatId)`, `helpScreenName()`, `helpLastMessage()`.
  To pre-fill a suggested question: set `document.getElementById("help-q").value` then call `helpSend()`.
- Send to Josh (`helpToJosh`): refuses while a note form is open or a Stock entry can't be left (`allowStockExit()`
  shows its own prompt), then opens the normal Ask Josh form via
  `noteForm({kind:"unfinished", ask:true, body: summary + " (from Help, on <screen>)", help: chatId})`.
  The total saved text including "Ask Josh: " stays <= 280 characters. No transcript is sent. The form shows
  "From Help: only the words below are sent, not the chat" above the existing "shared with staff on Today and listed in
  Josh's inbox" note. Nothing is saved until the person taps their name. On save, `noteSave` calls `helpEscalated`.
- A failed question is taken back off the history and left in the box, and Send to Josh is offered.

## Rules the server enforces (not the page)
- Look-ups are GETs through the app's own handler with the device key only (staff view); `/owner*` and `/help*` are
  refused. Tools: today_overview, find_shelf_price, find_stock_item, product_history, storeroom_count,
  recent_deliveries, delivery_lines, calendar (<= 62 days), running_low_requests, customer_enquiries,
  suggest_send_to_josh (returns a summary only).
- <= 8 look-ups and <= 4 model calls per question; each look-up result cut to 12,000 chars with staff names, customer
  contact details and photo/signed links removed.
- Model `claude-haiku-5-5`, effort low, guide cached. Every question logged by `help_log` (14 days).
