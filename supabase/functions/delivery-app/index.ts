// delivery-app — Poppie's Anglesea "New stock" API. v15, 26 Nov 2026 (v8 25 Nov reviewed by Codex).
// Staff photograph the invoice/docket that comes with a delivery, correct/add/split lines, scan barcodes,
// and send them for automatic product set-up (new-stock-setup). The photo flow NEVER books invoices or stock.
// Exception (v9): a staff box count on the Deliveries screen maps an already-booked invoice line, which books that line's stock.
// Shop iPad: device key (app_config.delivery_device_key). Josh's price screen: owner key (delivery_owner_key).
// v6: server-side validation, same-receipt resubmit. v7: fixture receipts (is_fixture) hidden from Recent and Josh's list.
// v8: products created without a price (variable price, Josh prices them in Square) show "waiting for a price — don't print labels".
// v9 (26 Nov 2026): Deliveries screen. Jobs from booked Harvey's/Biodynamic Grocer invoices (delivery_tasks):
//   staff tick shelf tags, count boxes the invoice gives no count for (maps + books + reprices), Josh approves or keeps held prices.
// v10 (26 Nov 2026): staff report a box that wasn't the usual size (fixes that delivery's stock and cost only);
//   Josh decides whether it becomes the usual size (delivery_owner_decide routes box-size and price jobs).
// v11 (26 Nov 2026): GET /prices?q= — read-only shelf price lookup from live Square (delivery_price_search). Never writes.
// v12 (26 Nov 2026): GET /prices/all — full shelf price list (Grocer, Gift Store, Garden) from delivery_price_cache, refreshed in the background when >10 min old. Never writes to Square.
// v13 (26 Nov 2026): GET /recent-deliveries[?month=YYYY-MM] — all retail deliveries (invoices + app photos), last 14 days in full, older months folded (delivery_recent_list). Read-only.
// v15 (26 Nov 2026): config-read failures fail closed as 503 (never cached, never reported as an invalid device);
//   wrong/malformed keys stay 401 (auth.ts, tested in repo). Routes now surface DB errors instead of returning empty
//   success. GET /health reports BUILD and SOURCE_SHA (embedded by scripts/check-edge.mjs) for deploy verification.
// v17 (26 Nov 2026): photo receipts are reserved before upload with a payload fingerprint, never overwrite stored photos,
//   check every storage/row write, and re-dispatch a lost or failed reader hand-off from the stored PDF (receipts.ts).
//   Shelf-tag confirm uses delivery_tag_claim then delivery_tag_apply as two calls when the database has them
//   (staged pricing_03); before that it falls back to the single delivery_task_tick call.
// v19 (28 Nov 2026; the unmerged known-barcodes branch is "v18 2026-11-27"): retail waiting lines (retail.ts; contract docs/retail-lines-contract.md): GET /retail-lines,
//   GET /retail-lines/:id/search, POST /retail-lines/:id/(existing|new|josh). "new" hands the line to new-stock-setup.
//   Rev 2: browsing is read-only (no sweep, no requeue); POST /owner/retail-lines/:id/promote (owner key) approves a
//   product planned while set-up was in test mode. /recent lists only photo receipts (origin = 'photo').
// v20 (28 Nov 2026, review fixes): POST /owner/tasks/:id/decide refuses approve with a blank typed price ("") instead of
//   letting the database fall back to the worked-out price. A null/absent price (quick buttons, box sizes) is unchanged.
// v22 (28 Nov 2026, review fixes 3): POST /tasks/:id/search is no longer treated as a count; a blank/zero count and a
//   non-integer stock_item_id are refused (400) instead of being sent on; retail "existing" needs a whole stock_item_id.
// v21 (28 Nov 2026, review fixes 2): POST /receipts/:id/cancel only cancels a receipt that is not 'submitted' (checked in the
//   write, not just the read). GET /receipts/:id moves a receipt to ready/error only while it is still 'reading'.
// v16 (26 Nov 2026): POST /receipts accepts a client op_id (uuid) and uses it as the receipt id, so re-sending the same
//   photo set after an uncertain failure returns the existing receipt instead of creating a duplicate delivery.
import { createClient } from "jsr:@supabase/supabase-js@2";
import { PDFDocument } from "npm:pdf-lib@1.17.1";
import { ConfigUnavailable, makeCfg, whoFromHeaders } from "./auth.ts";
import { verifiedBarcodes, createReceipt, reconcileReceipt, type Deps, type Receipt } from "./receipts.ts";
import { confirmTag, type RpcErr } from "./tags.ts";
import { retailOwnerRoute, retailRoute } from "./retail.ts";
import { orderOwnerRoute, orderRoute } from "./ordering.ts";
import { productHistoryRoute, agedJobsRoute, recentLinesRoute } from "./recent.ts";
import { deliveryCards } from "./cards.ts";
import { CLAIMS_BUCKET, pilotRoute, type ClaimStore } from "./pilots.ts";
import { NOTES_BUCKET, noteRoute, type NoteStore } from "./notes.ts";
import { gardenRoute, type GardenStore } from "./garden.ts";
import { calendarRoute } from "./calendar.ts";
import { enquiryRoute } from "./enquiries.ts";
import { helpOwnerRoute, helpRoute } from "./help.ts";
import { itemSalesRoute } from "./item-sales.ts";
import { attentionRoute } from "./attention.ts";
import { AsyncLocalStorage } from "node:async_hooks";
import { dbErrorText, parseClientErrors, recordError, withErrorLog, type ErrCtx, type LogIO } from "./errorlog.ts";

// v23 (29 Nov 2026): "Match existing product" can pick a live Square product with no Supabase link yet:
//   GET /retail-lines/:id/search?square=1 -> delivery_retail_search_all; POST .../existing with square_variation_id
//   links it first (delivery_square_adopt, idempotent) and then runs the normal match. Without these the v22 behaviour is unchanged.
// v24 (30 Nov 2026): GET /owner/awaiting-retail (owner key) lists retail products booked in the last 60 days that have no
//   price in Square, or no Square link at all (view v_retail_awaiting_price). Read-only.
// v25 (30 Nov 2026): supplier ordering v1 (ordering.ts; suggest-only, never orders, emails or changes Square). Staff:
//   POST/GET /order-requests ("Running low"), GET /order-items/search. Owner: GET /owner/due-today[?date=],
//   POST /owner/order-requests/:id/status, GET/POST /owner/supplier-schedules. Needs migration ordering_v1_01 first.
// v26 (30 Nov 2026): GET /recent-deliveries/:source_id (recent.ts) lists one invoice's retail lines for the Recent
//   deliveries screen; costs only with the owner key (allowlisted reply). Needs migration delivery_invoice_lines first.
// v27 (5 Dec 2026): staff pilots (pilots.ts). GET /shift ("This shift" handover from live rows), GET/POST /claims and
//   POST /claims/:id (short/damaged claim against one invoice line; staff report and add notes, owner changes status and
//   closes with evidence; costs only with the owner key). Needs migration 20261205_shift_claims_bread first.
// v28 (4 Dec 2026): GET /owner/bread-helper (Dench bread order helper) removed at Josh's request; unknown owner path now.
//   Deploy before migrations/20261206_drop_bread_helper.sql, which drops bread_order_helper.
// v29 (5 Dec 2026): Notes for next shift (notes.ts). Device key: GET/POST /notes, POST /notes/:id/done, POST /notes/:id/pin;
//   owner key: GET /notes/history. Photos in the private bucket shift-note-photos (signed links only).
//   Needs migration 20261207_shift_notes first.
// v30 (5 Dec 2026): Garden lookup (garden.ts). GET /garden/catalogue (Garden > Pots / Ornaments from the Square mirror,
//   sizes and photos; cached ~10 min; photos as signed links from the private bucket garden-lookup), POST /garden/photo
//   (staff shop photo of one colour; owner {remove}), POST /garden/unmatched ("Can't find it"), owner GET /garden/unmatched
//   and POST /garden/unmatched/:id/done. Never calls Square. Needs migration 20261207_garden_lookup first.
// v31 (5 Dec 2026): a Use soon note needs its item (picked stock item, or "Not listed?" words that are not blank);
//   notes.ts only. Needs migration 20261208_shift_notes_use_soon_item first (deploying before it is harmless: the old
//   database still saves Use soon notes with no item).
// v32 (5 Dec 2026): a Use soon note's text is optional; notes.ts only. Needs migration
//   20261209_shift_notes_use_soon_optional_text first (before it, an empty-text Use soon is refused by the database).
// v33 (5 Dec 2026): Access-Control-Max-Age on every reply, so the iPad stops repeating the CORS preflight before each
//   request. index.ts only; no migration needed.
// v34 (5 Dec 2026): supplier claims take one optional photo (pilots.ts), stored in the private bucket claim-photos.
//   Needs migration 20261212_claim_photos first (the old Edge keeps working after that migration; this one needs it).
// v35 (6 Dec 2026): Calendar (calendar.ts). GET /calendar?from=&to= (use-by dates, delivery/order notes and reminders,
//   suppliers' usual delivery days), POST /calendar (add), POST /calendar/:id/done|skip|stop. Needs migration
//   20261213_calendar_notes first (before it, /calendar answers "Couldn't load the calendar." and Today still works).
// v36 (6 Dec 2026): GET /today?from=&to= returns Today's five reads (/notes, /deliveries, /retail-lines, /shift,
//   /calendar) in one reply, so the iPad makes one request instead of five. index.ts only; no migration needed.
// v37 (6 Dec 2026): GET /calendar also returns shift: Heads-up and Unfinished job notes on the Melbourne day they were added
//   (calendar.ts shapeShift; no photo). Needs migration 20261215_calendar_shift_notes for any to show (before it, shift is []).
// v38 (7 Dec 2026): Remove for notes and calendar items added by mistake: POST /notes/:id/remove and
// POST /calendar/:id/remove (the person who added it, or Josh). Needs migration 20261216_remove_notes.
// v39 (7 Dec 2026): Customer enquiries on the Stock tab (enquiries.ts). GET/POST /enquiries, POST /enquiries/:id/status
//   and /enquiries/:id/remove. Needs migration 20261217_customer_enquiries (before it, /enquiries answers "Couldn't load
//   the customer enquiries." and Running low still works).
// v42 (14 Dec 2026, guided shifts, Claude): GET /product-history/:stock_item_id (recent.ts), POST /notes/:id/check and
//   notes' checked_today (notes.ts). Staff can't close an "Ask Josh: " question. Needs migration 20261223_guided_shifts_server
//   (before it, /product-history answers 500 and /notes/:id/check 503; everything else unchanged).
// v47 (15 Dec 2026, Claude, port of #70): GET /shift labels carry `square` (Square name, shelf price and a state) from
//   migration 20261231_label_square_price (pilots.ts). Before it, labels show as before.
// v48: optional display-only barcode lookup for ready receipts. No change to submission.
// v49 (15 Dec 2026, Claude, DRAFT): staff Help chat (help.ts, help-guide.ts). POST /help, POST /help/escalated; owner
//   GET /owner/help-report (counts only). Read-only: Help looks things up through this handler with the device key alone.
//   Needs the ANTHROPIC_API_KEY secret (else 503 help_off) and migration 20270102_help_chat (else 503 help_unavailable).
// v49.3 (15 Dec 2026, Claude): Help guide no longer names the removed "Check recent deliveries first" button (page PR 91).
// v49.4 (16 Dec 2026, Claude): Help guide says Deliveries to finish is at the top of the Deliveries tab (page moved it off Today).
// v49.5 (16 Dec 2026, Claude): Help guide says Deliveries to finish is an always-open list (no drop-down).
// v49.6 (16 Dec 2026, Claude): Help guide: Deliveries to finish is newest first, 3 shown, older under "Show N more".
// v51 (17 Dec 2026, Claude): GET /owner/attention (attention.ts, owner only, needs migration 20270108_owner_attention);
//   item sales v2 keys (item-sales.ts, migration 20270107_item_sales_v2); Help guide: Today next job and carried-over work.
// v52 (17 Dec 2026, Claude): /today?skip=/retail-lines so the slow retail read no longer holds up Today's other parts.
// v53 (18 Dec 2026, Claude): staff app error log (errorlog.ts, needs migration 20270113_app_error_log). The whole handler,
//   its own nested calls included (/today parts, Help look-ups), logs every reply of 500+ and every exception with the
//   underlying database error (staff wording unchanged); failed background hand-offs to new-stock-setup are logged as
//   "background"; POST /client-errors takes page errors from the iPad (device key, <= 10 errors, <= 8 KB). Writes run
//   after the reply and never change it; before the migration they fail quietly (console.error only).
export const BUILD = "delivery-app v53 2026-12-18 staff app error log";
// v50 (17 Dec 2026, Claude): GET /owner/item-sales/:stock_item_id (item-sales.ts), owner only; needs migration 20270105_item_sales.
// SOURCE_SHA is written by scripts/check-edge.mjs --write: sha-256 of index.ts (with this one line removed), auth.ts, receipts.ts, tags.ts, retail.ts, ordering.ts, recent.ts, pilots.ts, notes.ts, garden.ts, calendar.ts and enquiries.ts.
export const SOURCE_SHA = { index: "6b50fb838241213e2beaaafbc7175acc0868949091c934d4c184e355975f9c91", auth: "1c3f2f3fbdcffb50d150df19e7aef3c67cc6292d9d8a09e37ccd235c63e52331", receipts: "807e2d3acd918688254723e2749637f8e9c405f2efc4f8ae05f1dab20003610f", tags: "0866c0de5065b546c54c8211853388e3316ec5fa4d297f70f12f30c2ed340c3d", retail: "9dd3633db76820233968076fa660bb55da7b8385ddce691f101a05f416e7f5aa", ordering: "3362de572b6bce1d7d363ce4c4e7ac4d70a8608c30e5092908cdc02c6dc3af8b", recent: "bfc4c9e635d17ed557d4f2d91374fbf664a08e75078635c59295d87c1cddd58b", pilots: "37b9ba204050322e41f9905fd9567cc6944a0b20d822ea9d76911a0910d1e5d4", notes: "8fb058654474a7f639af4ce4f30d4ff6f1fa0ff754cb69307c910034d3bf43f6", garden: "af0e5ad656fd3e2d7139a1c581fd60fc381d8e43c65282c6bf10e5abca49bcf3", calendar: "85dd31bf83b817e1a7dbdc9488b2033d53a9bf8853b602aee252ccb13d1280f9", enquiries: "858c48cd2c073ba07040147882cafe66a8830195754adc677e74746af73a8710", cards: "6623427e92ed215ca57f83192f59f7a652f140ced7456985af26765040219ac9", help: "fcd6cbfdf92c96d3ad0713f1ce463b1bb641b8074dc0babcf86a7eca806ddf72", help_guide: "12cc6d4933c0923b8531a2ed0f8f53258524ed953182f8a261027e33ad514ec6", item_sales: "18c6c610057377e6a12e9a71cfbae4cce56f2f5de0455f135e10760290cbc566", attention: "9046e7aab114e7df520b00bb7dd6d5f0ac7d7aebf500abd1cffce812b848c0d9", errorlog: "7b0489ad8f8d4d7bfb348a2ac1b33a6fd61f9f19df46b79056dfe2b962ee07d9" };

const URL_ = Deno.env.get("SUPABASE_URL")!;
// v53: each request runs in its own ErrCtx; a failed database/storage call notes its "code: message" there, so a reply
// that hides it behind staff wording ("Couldn't load this job.") is still logged with the real cause.
const ERR_CTX = new AsyncLocalStorage<ErrCtx>();
const trackedFetch: typeof fetch = async (input, init) => {
  const r = await fetch(input, init);
  if (!r.ok) {
    const c = ERR_CTX.getStore();
    if (c) { try { c.db = dbErrorText(r.status, await r.clone().text()); } catch { /* keep the reply */ } }
  }
  return r;
};
const SB = createClient(URL_, Deno.env.get("SUPABASE_SERVICE_ROLE_KEY")!, { global: { fetch: trackedFetch } });
const SB_LOG = createClient(URL_, Deno.env.get("SUPABASE_SERVICE_ROLE_KEY")!);   // the log write itself is never tracked
const LOG: LogIO = {
  write: async (e) => {
    const { error } = await SB_LOG.rpc("log_app_error", { p_source: e.source, p_route: e.route, p_status: e.status, p_message: e.message, p_build: e.build, p_count: e.count ?? 1 });
    if (error) throw new Error(`${error.code ?? ""} ${error.message ?? ""}`);
  },
  // deno-lint-ignore no-explicit-any
  later: (p) => (globalThis as any).EdgeRuntime.waitUntil(p),
  warn: (...a) => console.error(...a),
};
const HOOK_KEY = Deno.env.get("POPPIES_INVOICE_HOOK_KEY") ?? "";
const DEPTS = ["Garden", "Grocer", "Gift Store"];
const ANTHROPIC_KEY = Deno.env.get("ANTHROPIC_API_KEY") ?? "";
const melToday = () => new Intl.DateTimeFormat("en-CA", { timeZone: "Australia/Melbourne", year: "numeric", month: "2-digit", day: "2-digit" }).format(new Date());

const CORS = {
  "Access-Control-Allow-Origin": "*",
  "Access-Control-Allow-Headers": "content-type, x-device-key, x-owner-key",
  "Access-Control-Allow-Methods": "GET, POST, OPTIONS",
  // v33: browsers may reuse the permission check (preflight) instead of repeating it before every request
  // (Chrome caps this at 2 h, Safari at 10 min).
  "Access-Control-Max-Age": "7200",
};
const json = (b: unknown, s = 200) => new Response(JSON.stringify(b), { status: s, headers: { ...CORS, "Content-Type": "application/json" } });

const cfg = makeCfg(async (key) => {
  const { data, error } = await SB.from("app_config").select("value").eq("key", key).maybeSingle();
  return { value: data?.value ?? null, error };
});
const who = (req: Request) => whoFromHeaders(req.headers, cfg);
const unavailable = () => json({ error: "The app can't reach its settings right now. Wait a moment and try again.", retry: true }, 503);

function bytesToB64(u: Uint8Array) { let s = ""; for (let i = 0; i < u.length; i += 0x8000) s += String.fromCharCode(...u.subarray(i, i + 0x8000)); return btoa(s); }
const RCOLS = "id, source_id, supplier, department, status, photo_paths, confirmed_payload, hold_reason, created_at";
const hex = (b: ArrayBuffer) => [...new Uint8Array(b)].map((x) => x.toString(16).padStart(2, "0")).join("");
const DEPS: Deps = {
  getReceipt: async (id) => { const r = await SB.from("delivery_receipts").select(RCOLS).eq("id", id).maybeSingle(); return { data: r.data as Receipt | null, error: r.error }; },
  insertReceipt: async (row) => { const r = await SB.from("delivery_receipts").insert(row); return { error: r.error }; },
  updateReceipt: async (id, patch, cond) => {
    let q = SB.from("delivery_receipts").update(patch).eq("id", id).in("status", cond.statuses);
    if ("dispatchToken" in cond) {
      q = cond.dispatchToken == null ? q.is("confirmed_payload->upload->>dispatch_token", null) : q.eq("confirmed_payload->upload->>dispatch_token", cond.dispatchToken);
    }
    const r = await q.select(RCOLS);
    return { data: r.data as Receipt[] | null, error: r.error };
  },
  upload: async (path, bytes, contentType) => {
    const r = await SB.storage.from("delivery-photos").upload(path, bytes, { contentType, upsert: false });
    if (!r.error) return { error: null };
    const e = r.error as { message: string; statusCode?: string | number };
    return { error: { message: e.message }, exists: String(e.statusCode ?? "") === "409" || /already exists|duplicate/i.test(e.message) };
  },
  download: async (path) => {
    const r = await SB.storage.from("delivery-photos").download(path);
    return { data: r.data ? new Uint8Array(await r.data.arrayBuffer()) : null, error: r.error ? { message: r.error.message } : null };
  },
  queueRow: async (sourceId) => { const r = await SB.from("invoice_ingest_queue").select("source_id").eq("source_id", sourceId).maybeSingle(); return { data: r.data, error: r.error }; },
  buildPdf: async (pages) => {
    const pdf = await PDFDocument.create();
    for (const bytes of pages) {
      const img = await pdf.embedJpg(bytes);
      const page = pdf.addPage([img.width, img.height]);
      page.drawImage(img, { x: 0, y: 0, width: img.width, height: img.height });
    }
    return await pdf.save();
  },
  dispatch: async ({ source_id, supplier, department, pdf }) => {
    const r = await fetch(`${URL_}/functions/v1/invoice-reader`, {
      method: "POST",
      headers: { "content-type": "application/json", "x-poppies-key": HOOK_KEY },
      body: JSON.stringify({ drive_file_id: source_id, supplier_folder: supplier, business_unit_folder: department, file_name: "New stock app photo", pdf_base64: bytesToB64(pdf), received_at: new Date().toISOString() }),
    });
    return { ok: r.ok, status: r.status, body: await r.json().catch(() => ({})) };
  },
  now: () => new Date(),
  sha256: async (d) => hex(await crypto.subtle.digest("SHA-256", typeof d === "string" ? new TextEncoder().encode(d) : new Uint8Array(d))),
  uuid: () => crypto.randomUUID(),
};
const NOTE_STORE: NoteStore = {
  upload: async (path, bytes) => {
    const r = await SB.storage.from(NOTES_BUCKET).upload(path, bytes, { contentType: "image/jpeg", upsert: false });
    if (!r.error) return { error: null };
    const e = r.error as { message: string; statusCode?: string | number };
    return { error: { message: e.message }, exists: String(e.statusCode ?? "") === "409" || /already exists|duplicate/i.test(e.message) };
  },
  sign: async (paths) => {
    const { data, error } = await SB.storage.from(NOTES_BUCKET).createSignedUrls(paths, 3600);
    if (error || !data) return {};
    return Object.fromEntries(data.filter((x) => x.signedUrl && !x.error && x.path).map((x) => [x.path as string, x.signedUrl]));
  },
};
const CLAIM_STORE: ClaimStore = {   // private bucket claim-photos (v34): same upload/sign rules as notes
  upload: async (path, bytes) => {
    const r = await SB.storage.from(CLAIMS_BUCKET).upload(path, bytes, { contentType: "image/jpeg", upsert: false });
    if (!r.error) return { error: null };
    const e = r.error as { message: string; statusCode?: string | number };
    return { error: { message: e.message }, exists: String(e.statusCode ?? "") === "409" || /already exists|duplicate/i.test(e.message) };
  },
  sign: async (paths) => {
    const { data, error } = await SB.storage.from(CLAIMS_BUCKET).createSignedUrls(paths, 3600);
    if (error || !data) return {};
    return Object.fromEntries(data.filter((x) => x.signedUrl && !x.error && x.path).map((x) => [x.path as string, x.signedUrl]));
  },
};
const GARDEN_STORE: GardenStore = {
  upload: async (path, bytes, contentType) => {
    const r = await SB.storage.from("garden-lookup").upload(path, bytes, { contentType, upsert: false });
    if (!r.error) return { error: null };
    const e = r.error as { message: string; statusCode?: string | number };
    return { error: { message: e.message }, exists: String(e.statusCode ?? "") === "409" || /already exists|duplicate/i.test(e.message) };
  },
  sign: async (paths, seconds) => {
    const out: Record<string, string> = {};
    for (let i = 0; i < paths.length; i += 100) {
      const { data, error } = await SB.storage.from("garden-lookup").createSignedUrls(paths.slice(i, i + 100), seconds);
      if (error) throw error;
      for (const s of data ?? []) if (s.path && s.signedUrl) out[s.path] = s.signedUrl;
    }
    return out;
  },
};
function setup(body: unknown) {
  return fetch(`${URL_}/functions/v1/new-stock-setup`, { method: "POST", headers: { "content-type": "application/json", "x-poppies-key": HOOK_KEY }, body: JSON.stringify(body) });
}
// v53: a background hand-off to new-stock-setup that fails (or answers non-2xx) is logged as "background". The sweep
// still retries it; the staff reply never waits for it.
function setupLater(body: { receipt_id?: unknown; sweep?: boolean }) {
  const what = body.sweep ? "sweep" : "receipt";
  // deno-lint-ignore no-explicit-any
  (globalThis as any).EdgeRuntime.waitUntil(setup(body).then((r) => {
    if (!r.ok) recordError(LOG, { source: "background", route: "/new-stock-setup", status: r.status, message: `set-up hand-off (${what}) answered ${r.status}`, build: BUILD });
    return r.body?.cancel().catch(() => null);
  }).catch((e) => {
    recordError(LOG, { source: "background", route: "/new-stock-setup", status: null, message: `set-up hand-off (${what}) failed: ${(e as Error)?.message ?? e}`, build: BUILD });
  }));
}
let lastSweep = 0;
function sweepSoon() {
  if (Date.now() - lastSweep < 10 * 60000) return;
  lastSweep = Date.now();
  setupLater({ sweep: true });
}

// A staff box count: a positive number (number or numeric string). Blank, missing, zero or junk -> null.
export function parseCount(v: unknown): number | null {
  if (typeof v === "number") return Number.isFinite(v) && v > 0 && v <= 100000 ? v : null;
  if (typeof v !== "string" || !v.trim()) return null;
  const n = Number(v);
  return Number.isFinite(n) && n > 0 && n <= 100000 ? n : null;
}

export function validateLines(raw: unknown): [Record<string, unknown>[], string | null] {
  if (!Array.isArray(raw) || !raw.length) return [[], "No lines to send."];
  if (raw.length > 150) return [[], "Too many lines."];
  const num = (v: unknown) => v === "" || v == null ? null : Number(v);
  const out: Record<string, unknown>[] = [];
  for (const [i, l] of (raw as Record<string, unknown>[]).entries()) {
    const description = String(l.description ?? "").trim().slice(0, 200);
    const qty = num(l.qty);
    if (!description) return [[], `Row ${i + 1}: enter a product name or remove this row.`];
    if (qty === null || !Number.isFinite(qty) || qty <= 0 || qty > 100000) return [[], `Row ${i + 1}: enter the quantity that arrived.`];
    const source = l.source === "added" || l.source === "split" ? l.source : "invoice";
    const unit_price = num(l.unit_price);
    if (unit_price !== null && (!Number.isFinite(unit_price) || unit_price < 0)) return [[], `Row ${i + 1}: the cost isn't a valid number.`];
    out.push({
      description, qty, unit_price, source,
      invoice_description: l.invoice_description ? String(l.invoice_description).slice(0, 200) : null,
      sku: source === "split" ? null : (l.sku ? String(l.sku).slice(0, 60) : null),
      split_group: source === "split" && l.split_group ? String(l.split_group).slice(0, 20) : null,
      split_total: source === "split" ? num(l.split_total) : null,
      barcode: l.barcode ? String(l.barcode).replace(/\D/g, "").slice(0, 14) || null : null,
      unit: l.unit ? String(l.unit).slice(0, 30) : null,
      note: l.note ? String(l.note).slice(0, 300) : null,
    });
  }
  const groups: Record<string, Record<string, unknown>[]> = {};
  for (const l of out) if (l.source === "split") {
    if (!l.split_group) return [[], "A split row is missing its group. Start the split again."];
    (groups[l.split_group as string] ||= []).push(l);
  }
  for (const rows of Object.values(groups)) {
    if (rows.length < 2) return [[], `The split of "${rows[0].invoice_description}" has only one part.`];
    const total = rows[0].split_total as number | null;
    const sum = rows.reduce((a, r) => a + (r.qty as number), 0);
    if (total !== null && Math.abs(sum - total) > 1e-9) return [[], `The parts of "${rows[0].invoice_description}" add up to ${sum}, but the paperwork says ${total}.`];
  }
  return [out, null];
}

// Await the lazy Supabase RPC builder before handing it to Help's Promise error handlers.
const helpRpc = async (fn: string, args: Record<string, unknown>) => {
  const {data,error}=await SB.rpc(fn,args);
  return {data,error};
};
const handleRoutes = async (req: Request): Promise<Response> => {
  if (req.method === "OPTIONS") return new Response("ok", { headers: CORS });
  const path = new URL(req.url).pathname.replace(/^.*\/delivery-app/, "") || "/";
  try {
    if (req.method === "GET" && path === "/health") {
      return json({ ok: true, build: BUILD, source_sha: SOURCE_SHA });
    }
    const w = await who(req);
    if (!w.device) return json({ error: "This device isn't set up. Ask Josh for the setup link." }, 401);

    // v53: page errors from the iPad (device or owner key). Never logged itself; refuses more than 10 errors or 8 KB.
    if (path === "/client-errors") {
      if (req.method !== "POST") return json({ error: "POST only" }, 405);
      if (Number(req.headers.get("content-length") ?? 0) > 8192) return json({ error: "too large" }, 413);
      const out = parseClientErrors(await req.text());
      if ("error" in out) return json({ error: out.error }, out.status);
      for (const e of out.entries) recordError(LOG, e);
      return json({ ok: true, received: out.entries.length });
    }

    // v36: Today in one request. Runs the five reads Today needs side by side through this same handler (same key
    // check, same answers, nothing new), and returns each one's status and body. Read-only; the page falls back to
    // the separate requests if this route is missing or fails.
    if (req.method === "GET" && path === "/today") {
      const u = new URL(req.url), from = u.searchParams.get("from") ?? "", to = u.searchParams.get("to") ?? "";
      const base = req.url.replace(/\/today(\?.*)?$/, "");
      // v52: ?skip=/retail-lines leaves a part out so the slowest read (retail matching, ~0.9-1.7 s) no longer holds up
      // the others; the page then reads it on its own, side by side. Only these known parts can be skipped.
      const skip = new Set((u.searchParams.get("skip") ?? "").split(",").filter((p) => p === "/retail-lines" || p === "/deliveries"));
      const subs = ["/notes", "/deliveries", "/retail-lines", "/shift"].filter((p) => !skip.has(p));
      if (from && to) subs.push(`/calendar?from=${encodeURIComponent(from)}&to=${encodeURIComponent(to)}`);
      const parts = await Promise.all(subs.map(async (p) => {
        try {
          const r = await handle(new Request(base + p, { method: "GET", headers: req.headers }));
          return [p, { status: r.status, body: await r.json().catch(() => null) }];
        } catch (_e) {
          return [p, { status: 500, body: { error: "Couldn't load this part." } }];
        }
      }));
      return json({ ok: true, parts: Object.fromEntries(parts), skipped: [...skip] });
    }

    // ---- Staff Help chat (v49). Look-ups run through this same handler as GETs with the device key only (staff view).
    if (path === "/help" || path === "/help/escalated" || path === "/help/access") {
      if(req.method!=="POST") return json({error:"POST only"},405);
      const input=await req.json().catch(()=>null);
      const denied=()=>json({ok:false,code:"pilot",error:"Help is not active on this device."},403);
      const registering=path==="/help/access";
      const mode=registering ? input?.mode : "use";
      if(typeof input?.installation!=="string" || !/^[0-9a-f]{8}-[0-9a-f]{4}-4[0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$/i.test(input.installation)) return denied();
      if(registering && mode!=="check" && mode!=="ipad") return denied();
      if(mode==="ipad" && (w.owner || !/iPad|Macintosh/i.test(req.headers.get("user-agent")||""))) return denied();
      const access=await SB.rpc("help_access",{p_install:input.installation,p_mode:mode});
      if(access.error) return unavailable();
      if(access.data?.ok!==true) return denied();
      if(registering) return json({ok:true,until_ms:access.data.until_ms});
      const base = req.url.replace(/\/help(\/escalated)?(\?.*)?$/, "");
      // deno-lint-ignore no-explicit-any
      const rpc = helpRpc;
      const out = await helpRoute({
        rpc, keySet: !!ANTHROPIC_KEY, today: melToday,
        cap: async () => Number(await cfg("help_daily_cap")),
        read: async (p) => {
          if (!p.startsWith("/") || p.startsWith("/owner") || p.startsWith("/help")) return { status: 400, body: { error: "not allowed" } };
          const r = await handle(new Request(base + p, { method: "GET", headers: { "x-device-key": await cfg("delivery_device_key") } }));
          return { status: r.status, body: await r.json().catch(() => null) };
        },
        claude: async (body) => {
          const r = await fetch("https://api.anthropic.com/v1/messages", {
            method: "POST",
            headers: { "x-api-key": ANTHROPIC_KEY, "anthropic-version": "2023-06-01", "content-type": "application/json" },
            body: JSON.stringify(body),
          });
          return { ok: r.ok, status: r.status, body: await r.json().catch(() => null) };
        },
      }, req.method, path, async () => input);
      if (out) return json(out.body, out.status);
    }

    if (path.startsWith("/owner")) {
      if (!w.owner) return json({ error: "owner only" }, 403);
      if (req.method === "GET" && path === "/owner/dry-goods") {
        const { data, error } = await SB.rpc("grocer_shadow_v1");
        if (error || !Array.isArray(data?.items)) return json({ error: "Dry goods unavailable." }, 503);
        return json(data);
      }
      // Read only. Keep this behind the server's owner check, even on a staff device.
      // v49: Help report (counts only)
      // deno-lint-ignore no-explicit-any
      const hr = await helpOwnerRoute(helpRpc, req.method, path, new URL(req.url).searchParams);
      if (hr) return json(hr.body, hr.status);
      // v50: item sales for one product (units + money), owner only. Read only.
      const is = await itemSalesRoute((fn, args) => SB.rpc(fn, args) as unknown as Promise<{ data: any; error: RpcErr }>, req.method, path, w.owner);
      if (is) return json(is.body, is.status);
      // v51: owner attention summary. Read only.
      const at = await attentionRoute((fn, args) => SB.rpc(fn, args) as unknown as Promise<{ data: any; error: RpcErr }>, req.method, path, w.owner);
      if (at) return json(at.body, at.status);
      if (req.method === "GET" && path === "/owner/grocer-inbox") {
        const { data, error } = await SB.rpc("grocer_owner_inbox");
        if (error || !data || !Array.isArray(data.items)) return json({ error: "Could not check Grocer exceptions." }, 503);
        return json(data);
      }
      // Old staff jobs (v42): shelf-tag and count jobs still open after 4 days. Read only.
      const aj = await agedJobsRoute((fn, args) => SB.rpc(fn, args) as unknown as Promise<{ data: any; error: RpcErr }>, req.method, path, new URL(req.url).searchParams, w.owner);
      if (aj) return json(aj.body, aj.status);
      if (req.method === "GET" && path === "/owner/needs") {
        const { data, error } = await SB.from("new_stock_lines").select("id, input, decision, price, note, status, receipt_id, delivery_receipts!inner(supplier, department, created_at, is_fixture)").eq("delivery_receipts.is_fixture", false).in("status", ["needs_josh", "failed", "square_created"]).order("id", { ascending: false }).limit(100);
        if (error) return json({ error: "Couldn't load products waiting for a price." }, 500);
        return json(data ?? []);
      }
      if (req.method === "GET" && path === "/owner/awaiting") {
        const { data, error } = await SB.from("v_new_stock_awaiting_price").select("line_id, supplier, department, item, variation, sku, unit_cost_ex, days_waiting").order("applied_at").limit(200);
        if (error) return json({ error: "Couldn't load products waiting for a price." }, 500);
        return json(data ?? []);
      }
      if (req.method === "GET" && path === "/owner/awaiting-retail") {
        const { data, error } = await SB.from("v_retail_awaiting_price").select("stock_item_id, name, department, state, square_item, square_variation, supplier, last_cost_ex, last_unit, last_invoice_date, last_delivery, first_delivery").order("last_delivery", { ascending: false }).limit(300);
        if (error) return json({ error: "Couldn't load retail products waiting for a price." }, 500);
        return json(data ?? []);
      }
      if (req.method === "POST" && path === "/owner/price") {
        const b = await req.json();
        const price = Number(b.price);
        if (!(price > 0 && price < 10000)) return json({ error: "Enter a price above 0." }, 400);
        const r = await setup({ line_id: Number(b.line_id), josh_price: Math.round(price * 100) / 100 });
        return json(await r.json().catch(() => ({})), r.status);
      }
      const pm = path.match(/^\/owner\/price-ops\/(\d+)\/resolve$/);
      if (req.method === "POST" && pm) {
        // Josh settles a register price the tag confirm could not apply safely (changed elsewhere, or a smaller tag with
        // no recorded price): 'overwrite' with the price the register shows now, or 'skip' to leave the register as is.
        const b = await req.json().catch(() => ({}));
        const action = b.action === "overwrite" || b.action === "skip" ? b.action : null;
        const now = Number(b.register_now);
        if (!action) return json({ error: "Unknown action." }, 400);
        if (action === "overwrite" && !(Number.isFinite(now) && now >= 0 && now < 10000)) return json({ error: "Enter the price the register shows now." }, 400);
        // skip: the register price Josh read (if given) is what staff put the tag back to
        const cents = Number.isFinite(now) && b.register_now !== null && b.register_now !== "" && now >= 0 && now < 10000 ? Math.round(now * 100) : null;
        const { data, error } = await SB.rpc("price_op_resolve", { p_op_id: Number(pm[1]), p_action: action, p_expected_cents: cents, p_by: "Josh" });
        if (error) return json({ error: error.code === "PGRST202" ? "Not available yet." : "Couldn't save. Try again." }, error.code === "PGRST202" ? 404 : 500);
        return json(data, data?.ok ? 200 : 400);
      }
      // deno-lint-ignore no-explicit-any
      const ro = await retailOwnerRoute((fn, args) => SB.rpc(fn, args) as unknown as Promise<{ data: any; error: RpcErr }>, req.method, path, () => req.json());
      if (ro) {
        const b = ro.body as { receipt_id?: string; status?: string } | null;
        if (ro.status === 200 && b?.receipt_id && b.status === "setting_up") {
          setupLater({ receipt_id: b.receipt_id });
        }
        return json(ro.body, ro.status);
      }
      // deno-lint-ignore no-explicit-any
      const oo = await orderOwnerRoute((fn, args) => SB.rpc(fn, args) as unknown as Promise<{ data: any; error: RpcErr }>, req.method, path, new URL(req.url), () => req.json(), w.owner);
      if (oo) return json(oo.body, oo.status);
      const om = path.match(/^\/owner\/tasks\/(\d+)\/decide$/);
      if (req.method === "POST" && om) {
        const b = await req.json().catch(() => ({}));
        const decision = b.decision === "keep" ? "keep" : b.decision === "approve" ? "approve" : "";
        if (!decision) return json({ error: "approve or keep" }, 400);
        // A blank typed price is not "use the suggestion": only an absent/null price means that (quick buttons, box sizes).
        if (decision === "approve" && typeof b.price === "string" && !b.price.trim()) return json({ error: "Type the new price first." }, 400);
        const price = b.price === "" || b.price == null ? null : Number(b.price);
        if (price !== null && !(price > 0 && price < 10000)) return json({ error: "Enter a price above 0." }, 400);
        const { data, error } = await SB.rpc("delivery_owner_decide", { p_task_id: Number(om[1]), p_decision: decision, p_price: price, p_by: "Josh" });
        if (error) return json({ error: error.message }, 500);
        return json(data, data?.ok ? 200 : 400);
      }
      return json({ error: "not found" }, 404);
    }

    // ---- Retail waiting lines (v18)
    if (path.startsWith("/retail-lines")) {
      const staff = async () => (await cfg("delivery_staff_names")).split(",").map((n) => n.trim()).filter(Boolean);
      // deno-lint-ignore no-explicit-any
      const out = await retailRoute((fn, args) => SB.rpc(fn, args) as unknown as Promise<{ data: any; error: RpcErr }>,
        req.method, path, new URL(req.url), () => req.json(), staff, w.owner);
      if (out) {
        const b = out.body as { receipt_id?: string; status?: string } | null;
        if (out.status === 200 && b?.receipt_id && b.status === "setting_up") {
          setupLater({ receipt_id: b.receipt_id });  // the sweep retries a lost hand-off
        }
        return json(out.body, out.status);
      }
    }
    // ---- Supplier ordering v1 (v25): staff "Running low" list and product search
    if (path === "/wastage" || path.startsWith("/order-")) {
      const staff = async () => (await cfg("delivery_staff_names")).split(",").map((n) => n.trim()).filter(Boolean);
      // deno-lint-ignore no-explicit-any
      const out = await orderRoute((fn, args) => SB.rpc(fn, args) as unknown as Promise<{ data: any; error: RpcErr }>,
        req.method, path, new URL(req.url), () => req.json(), staff, w.owner);
      if (out) return json(out.body, out.status);
    }
    // ---- Staff pilots (v27): This shift, short/damaged claims
    if (path === "/shift" || path === "/shift/label" || path.startsWith("/claims")) {
      const staff = async () => (await cfg("delivery_staff_names")).split(",").map((n) => n.trim()).filter(Boolean);
      // deno-lint-ignore no-explicit-any
      const out = await pilotRoute((fn, args) => SB.rpc(fn, args) as unknown as Promise<{ data: any; error: RpcErr }>,
        req.method, path, () => req.json(), staff, w.owner, CLAIM_STORE);
      if (out) return json(out.body, out.status);
    }
    // ---- Garden lookup (v30): read-only to Square; photos in the private bucket garden-lookup
    if (path.startsWith("/garden/")) {
      const staff = async () => (await cfg("delivery_staff_names")).split(",").map((n) => n.trim()).filter(Boolean);
      // deno-lint-ignore no-explicit-any
      const out = await gardenRoute({ rpc: (fn, args) => SB.rpc(fn, args) as unknown as Promise<{ data: any; error: RpcErr }>,
        store: GARDEN_STORE, staff, now: () => Date.now() }, req.method, path, () => req.json(), w.owner);
      if (out) return json(out.body, out.status);
    }
    // ---- Notes for next shift (v29)
    if (path === "/notes" || path.startsWith("/notes/")) {
      const staff = async () => (await cfg("delivery_staff_names")).split(",").map((n) => n.trim()).filter(Boolean);
      // deno-lint-ignore no-explicit-any
      const out = await noteRoute((fn, args) => SB.rpc(fn, args) as unknown as Promise<{ data: any; error: RpcErr }>, NOTE_STORE,
        req.method, path, () => req.json(), staff, w.owner);
      if (out) return json(out.body, out.status);
    }
    // ---- Calendar (v35)
    if (path === "/calendar" || path.startsWith("/calendar/")) {
      const staff = async () => (await cfg("delivery_staff_names")).split(",").map((n) => n.trim()).filter(Boolean);
      // deno-lint-ignore no-explicit-any
      const out = await calendarRoute((fn, args) => SB.rpc(fn, args) as unknown as Promise<{ data: any; error: RpcErr }>,
        req.method, path, new URL(req.url).searchParams, () => req.json(), staff, w.owner);
      if (out) return json(out.body, out.status);
    }
    // ---- Customer enquiries (v39)
    if (path === "/enquiries" || path.startsWith("/enquiries/")) {
      const staff = async () => (await cfg("delivery_staff_names")).split(",").map((n) => n.trim()).filter(Boolean);
      // deno-lint-ignore no-explicit-any
      const out = await enquiryRoute((fn, args) => SB.rpc(fn, args) as unknown as Promise<{ data: any; error: RpcErr }>,
        req.method, path, () => req.json(), staff, w.owner);
      if (out) return json(out.body, out.status);
    }
    // ---- One invoice's lines (v26). Read-only; costs only for the owner key.
    // deno-lint-ignore no-explicit-any
    const rl = await recentLinesRoute((fn, args) => SB.rpc(fn, args) as unknown as Promise<{ data: any; error: RpcErr }>, req.method, path, w.owner);
    if (rl) return json(rl.body, rl.status);
    // ---- One product's deliveries and shelf-tag changes (v42). Read-only; costs only for the owner key.
    // deno-lint-ignore no-explicit-any
    const ph = await productHistoryRoute((fn, args) => SB.rpc(fn, args) as unknown as Promise<{ data: any; error: RpcErr }>, req.method, path, w.owner);
    if (ph) return json(ph.body, ph.status);
    // ---- Recent retail deliveries (v13): last 14 days + older months folded; ?month=YYYY-MM opens one month
    if (req.method === "GET" && path === "/recent-deliveries") {
      const mo = new URL(req.url).searchParams.get("month");
      if (mo !== null && !/^\d{4}-\d{2}$/.test(mo)) return json({ error: "bad month" }, 400);
      const { data, error } = await SB.rpc("delivery_recent_list", { p_month: mo });
      if (error) return json({ error: "Couldn't load deliveries right now." }, 500);
      return json(data ?? {});
    }
    // ---- Shelf prices (v12): full list from delivery_price_cache; refreshed in the background from Square when >10 min old
    if (req.method === "GET" && path === "/prices/all") {
      const { data, error } = await SB.from("delivery_price_cache").select("rows, checked_at").eq("id", 1).maybeSingle();
      if (error) return json({ error: "Price list isn't working right now." }, 500);
      const age = data ? Date.now() - new Date(data.checked_at).getTime() : Infinity;
      if (age > 10 * 60000) {
        // deno-lint-ignore no-explicit-any
        (globalThis as any).EdgeRuntime.waitUntil(SB.rpc("delivery_price_cache_refresh").then(() => null, () => null));
      }
      if (!data) return json({ ok: false, error: "The price list is being built. Try again in a minute." }, 503);
      return json({ ok: true, rows: data.rows, checked_at: data.checked_at, refreshing: age > 10 * 60000 });
    }
    // ---- Shelf prices (v11): read-only, live from Square
    if (req.method === "GET" && path === "/prices") {
      const q = (new URL(req.url).searchParams.get("q") ?? "").slice(0, 60);
      const { data, error } = await SB.rpc("delivery_price_search", { p_q: q });
      if (error) return json({ error: "Price lookup isn't working right now." }, 500);
      return json(data, data?.ok ? 200 : 400);
    }

    // ---- Deliveries (v9)
    if (req.method === "GET" && path === "/deliveries") {
      // v42: holds/noprice only with the owner key; age_days on open tag/count jobs (read side by side, never blocks).
      const [{ data, error }, ages] = await Promise.all([
        SB.rpc("delivery_tasks_list"),
        SB.rpc("delivery_open_job_ages").then((r: any) => (r.error || !r.data || typeof r.data !== "object" ? null : r.data), () => null),
      ]);
      if (error) return json({ error: error.message }, 500);
      const names = (await cfg("delivery_staff_names")).split(",").map((n) => n.trim()).filter(Boolean);
      return json({ owner: w.owner, staff: names, cards: deliveryCards(data ?? [], ages, w.owner) });
    }
    const bm = path.match(/^\/deliveries\/([A-Za-z0-9_:.-]{1,120})\/boxes\/(\d+)\/report$/);
    if (req.method === "POST" && bm) {
      const b = await req.json().catch(() => ({}));
      const by = String(b.by ?? "").trim().slice(0, 40);
      const names = (await cfg("delivery_staff_names")).split(",").map((n) => n.trim());
      if (!names.includes(by)) return json({ error: "Pick your name first." }, 400);
      const actual = Number(b.actual);
      if (!(actual > 0 && actual <= 1000)) return json({ error: "Enter what was in one box." }, 400);
      const { data, error } = await SB.rpc("delivery_box_report", { p_source_id: decodeURIComponent(bm[1]), p_line_id: Number(bm[2]), p_actual: actual, p_by: by });
      if (error) return json({ error: error.message }, 500);
      return json(data, data?.ok ? 200 : 400);
    }
    const tm = path.match(/^\/tasks\/(\d+)\/(tick|count|search)$/);
    if (tm) {
      const id = Number(tm[1]);
      if (req.method === "GET" && tm[2] === "search") {
        const q = new URL(req.url).searchParams.get("q") ?? "";
        const { data: t, error: tErr } = await SB.from("delivery_tasks").select("unmatched_id").eq("id", id).eq("kind", "count").maybeSingle();
        if (tErr) return json({ error: "Couldn't load this job." }, 500);
        if (!t) return json({ error: "not found" }, 404);
        const { data, error } = await SB.rpc("delivery_item_search", { p_unmatched_id: t.unmatched_id, p_q: q });
        if (error) return json({ error: error.message }, 500);
        return json(data ?? []);
      }
      if (req.method === "POST" && tm[2] !== "search") {   // v22: POST /search used to fall through to the count answer
        const b = await req.json().catch(() => ({}));
        const by = String(b.by ?? "").trim().slice(0, 40);
        const names = (await cfg("delivery_staff_names")).split(",").map((n) => n.trim());
        if (!names.includes(by)) return json({ error: "Pick your name first." }, 400);
        if (tm[2] === "tick") {
          const out = await confirmTag((fn, args) => SB.rpc(fn, args) as unknown as Promise<{ data: any; error: RpcErr }>, id, by);
          return json(out.body, out.status);
        }
        // v22: a blank or missing count is refused, not booked as 0 (Number("") and Number(null) are 0)
        const count = parseCount(b.count);
        if (count === null) return json({ error: "Enter how many came in one box." }, 400);
        const item = b.stock_item_id == null ? null : Number(b.stock_item_id);
        if (item !== null && !(Number.isSafeInteger(item) && item > 0)) return json({ error: "Pick what it is, or \"None of these\"." }, 400);
        const { data, error } = await SB.rpc("delivery_count_answer", {
          p_task_id: id, p_stock_item_id: item, p_count: count, p_by: by, p_note: b.note ? String(b.note).slice(0, 300) : null,
        });
        if (error) return json({ error: error.message }, 500);
        return json(data, data?.ok ? 200 : 400);
      }
    }

    if (req.method === "GET" && path === "/suppliers") {
      const dept = new URL(req.url).searchParams.get("department") ?? "";
      const { data, error } = await SB.rpc("delivery_supplier_list", { p_department: dept });
      if (error) return json({ error: error.message }, 500);
      const rows = (data ?? []) as { name: string; usual: boolean }[];
      return json({ usual: rows.filter((r) => r.usual).map((r) => r.name), others: rows.filter((r) => !r.usual).map((r) => r.name) });
    }

    if (req.method === "POST" && path === "/receipts") {
      const b = await req.json().catch(() => null);
      if (!b || typeof b !== "object") return json({ error: "supplier, department and 1 to 6 photos are needed" }, 400);
      const out = await createReceipt(DEPS, b as Record<string, unknown>);
      return json(out.body, out.status);
    }

    const m = path.match(/^\/receipts\/([0-9a-f-]{36})(\/submit|\/cancel|\/items)?$/);
    if (m) {
      const { data: rec, error: recErr } = await SB.from("delivery_receipts").select("*").eq("id", m[1]).maybeSingle();
      if (recErr) return json({ error: "Couldn't load this delivery." }, 500);
      if (!rec) return json({ error: "not found" }, 404);

      if (req.method === "GET" && !m[2]) {
        if (rec.status === "reading") {
          const { data: q } = await SB.from("invoice_ingest_queue").select("status, extraction, checks, hold_reason").eq("source_id", rec.source_id).maybeSingle();
          // Only move a receipt that is still 'reading' (v21): a slow poll must never flip a receipt that has meanwhile been
          // sent ('submitted') back to 'ready', which would allow a second send. If nothing matched, re-read the row.
          const patch = q && q.extraction && q.status !== "received"
            ? { status: "ready", extraction: { ...q.extraction, reader_holds: q.hold_reason, mapped: q.checks?.mapped ?? [], duplicate_of: q.checks?.duplicate_of ?? null } }
            : q && ["error", "skipped_not_stock"].includes(q.status) ? { status: "error", hold_reason: q.hold_reason } : null;
          if (patch) {
            const { data: moved, error: mvErr } = await SB.from("delivery_receipts").update(patch).eq("id", rec.id).eq("status", "reading").select("id");
            if (mvErr) return json({ error: "Couldn't load this delivery." }, 500);
            if (moved?.length) Object.assign(rec, patch);
            else {
              const { data: cur, error: curErr } = await SB.from("delivery_receipts").select("*").eq("id", rec.id).maybeSingle();
              if (curErr || !cur) return json({ error: "Couldn't load this delivery." }, 500);
              Object.assign(rec, cur);
            }
          } else if (!q) {
            Object.assign(rec, await reconcileReceipt(DEPS, rec as Receipt));   // lost reader hand-off: re-send the stored PDF
          }
        } else if (rec.status === "error") {
          Object.assign(rec, await reconcileReceipt(DEPS, rec as Receipt));     // failed reader hand-off: retry from the stored PDF
        }
        const verified = await verifiedBarcodes(rec, async args => {
          const { data, error } = await SB.rpc("delivery_line_verified", args);
          return error ? null : data;
        });
        return json({ id: rec.id, status: rec.status, supplier: rec.supplier, department: rec.department, verified, extraction: rec.extraction, setup_status: rec.setup_status, hold_reason: rec.hold_reason });
      }

      if (req.method === "GET" && m[2] === "/items") {
        const { data, error } = await SB.from("new_stock_lines").select("id, line_no, input, status, sku, result, note, awaiting_price").eq("receipt_id", rec.id).order("line_no");
        const { data: aw, error: awErr } = await SB.from("v_new_stock_awaiting_price").select("line_id").eq("receipt_id", rec.id);
        if (error || awErr) return json({ error: "Couldn't load this delivery's products." }, 500);
        const waiting = new Set((aw ?? []).map((a) => a.line_id));
        // price_state: "awaiting" = in Square with no price yet (don't print labels); "priced" = Josh has since priced it in Square
        const lines = (data ?? []).map(({ id, ...l }) => ({ ...l, price_state: l.awaiting_price ? (waiting.has(id) ? "awaiting" : "priced") : null }));
        const setup_status = rec.setup_status === "ready" && waiting.size ? "awaiting_price" : rec.setup_status;
        return json({ supplier: rec.supplier, department: rec.department, setup_status, lines });
      }

      if (req.method === "POST" && m[2] === "/cancel") {
        if (rec.status === "submitted") return json({ error: "already sent for set-up", status: "submitted" }, 409);
        // conditional (v21): a send that commits between the read above and this write must win over the cancel
        const { data: cx, error: cxErr } = await SB.from("delivery_receipts").update({ status: "cancelled" }).eq("id", rec.id).neq("status", "submitted").select("id");
        if (cxErr) return json({ error: "Couldn't cancel. Try again." }, 500);
        if (!cx?.length) return json({ error: "already sent for set-up", status: "submitted" }, 409);
        return json({ status: "cancelled" });
      }

      if (req.method === "POST" && m[2] === "/submit") {
        if (rec.status === "submitted") return json({ error: "already sent", status: "submitted" }, 409);
        if (rec.status !== "ready") return json({ error: `cannot send while ${rec.status}` }, 409);
        const b = await req.json();
        const [lines, err] = validateLines(b.lines);
        if (err) return json({ error: err }, 400);
        const { data: upd } = await SB.from("delivery_receipts").update({
          status: "submitted", submitted_lines: lines, submitted_at: new Date().toISOString(), setup_status: "pending",
          staff_edits: { invoice_number: String(b.invoice_number ?? "").trim() || null, invoice_date: b.invoice_date || null, read: (rec.extraction?.lines ?? []).length, sent: lines.length },
        }).eq("id", rec.id).eq("status", "ready").select("id");
        if (!upd?.length) return json({ error: "already sent", status: "submitted" }, 409);
        await SB.from("engine_runs").insert({ steps_ok: 1, steps_failed: 0, notes: `NEW-STOCK-APP submitted source=${rec.source_id} supplier=${rec.supplier} dept=${rec.department} lines=${lines.length}` });
        setupLater({ receipt_id: rec.id });
        return json({ status: "submitted" });
      }
    }

    if (req.method === "GET" && path === "/recent") {
      sweepSoon();
      const { data, error } = await SB.from("delivery_receipts").select("id, supplier, department, status, setup_status, created_at").eq("is_fixture", false).eq("origin", "photo").neq("status", "cancelled").order("created_at", { ascending: false }).limit(20);
      if (error) return json({ error: "Couldn't load recent deliveries." }, 500);
      const ids = (data ?? []).filter((r) => r.setup_status === "ready").map((r) => r.id);
      const { data: aw, error: awErr } = ids.length ? await SB.from("v_new_stock_awaiting_price").select("receipt_id").in("receipt_id", ids) : { data: [], error: null };
      if (awErr) return json({ error: "Couldn't load recent deliveries." }, 500);
      const waiting = new Set((aw ?? []).map((a) => a.receipt_id));
      const items = (data ?? []).map((r) => waiting.has(r.id) ? { ...r, setup_status: "awaiting_price" } : r);
      return json({ owner: w.owner, items });
    }
    return json({ error: "not found" }, 404);
  } catch (e) {
    if (e instanceof ConfigUnavailable) return unavailable();
    return json({ error: String((e as Error).message ?? e).slice(0, 300) }, 500);
  }
};
// v53: the wrapped handler is the one nested calls use too, so /today parts and Help look-ups are logged on their own.
const handle = withErrorLog(handleRoutes, LOG, BUILD, (fn) => { const c: ErrCtx = { db: null }; return ERR_CTX.run(c, () => fn(c)); });
Deno.serve(handle);
