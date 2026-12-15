// Staff pilots (v27, 5 Dec 2026): "This shift" handover and short/damaged supplier claims.
// Staff (device key):  GET /shift, GET /claims, POST /claims, POST /claims/:id
// (v28, 4 Dec 2026: the owner Dench bread order helper was removed at Josh's request.)
// Pure routing/validation with an injected rpc (test/pilots-edge.test.mjs). The database functions
// (db/migrations/20261205_shift_claims_bread.sql) are the authority on every check and return {http, body}. A failed
// or lost write is reported as "uncertain" (503): the client re-sends the same op_id and the database replays the
// stored answer instead of acting twice. Replies are rebuilt from allowlists: a staff reply never carries a cost.
// v34 (5 Dec 2026): a report can carry one optional photo (JPEG data URL, up to 2 MB), for short or damaged. It is
// uploaded first to claims/<op_id>.jpg in the PRIVATE bucket claim-photos (so a retry finds it already there), then
// claim_report gets the path (db/migrations/20261212_claim_photos.sql checks it belongs to the op). Replies carry a
// short-lived signed link (photo_url), never the storage path; a missing link only hides the photo.
// Nothing here orders, emails a supplier, posts to a ledger or changes Square, stock or prices.
import { photoBytes, type NoteStore } from "./notes.ts";
export type ClaimStore = NoteStore;
export const CLAIMS_BUCKET = "claim-photos";
const PHOTO_PATH = /^claims\/[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}\.jpg$/;
export type RpcErr = { code?: string; message?: string } | null;
export type Rpc = (fn: string, args: Record<string, unknown>) => Promise<{ data: any; error: RpcErr }>;
type Out = { status: number; body: unknown };

const UUID = /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i;
const SOURCE_ID = /^[A-Za-z0-9_:.-]{1,120}$/;
export const PILOT_ROUTE = /^\/(shift|shift\/label|claims|claims\/(\d{1,12}))$/;
export const PILOT_UNCERTAIN = { ok: false, code: "uncertain", retry: true,
  error: "The app couldn't confirm whether this was saved. Tap again — it won't be saved twice." };
const ACTIONS = ["note", "replacement_due", "credit_received", "closed"];
const CLAIM_STATUSES = ["reported", "replacement_due", "credit_received", "closed"];

async function call(rpc: Rpc, fn: string, args: Record<string, unknown>): Promise<{ data: any; error: RpcErr }> {
  try { return await rpc(fn, args); } catch (e) { return { data: null, error: { message: String((e as Error)?.message ?? e) } }; }
}
const invalid = (error: string): Out => ({ status: 400, body: { ok: false, code: "invalid", error } });
const isObj = (b: unknown): b is Record<string, unknown> => !!b && typeof b === "object" && !Array.isArray(b);
const opOf = (b: Record<string, unknown>) => typeof b.op_id === "string" && UUID.test(b.op_id) ? b.op_id.toLowerCase() : null;
const str = (v: unknown, max: number) => (typeof v === "string" ? v.slice(0, max) : null);
const num = (v: unknown) => (typeof v === "number" && Number.isFinite(v) ? v : typeof v === "string" && v.trim() !== "" && Number.isFinite(Number(v)) ? Number(v) : null);
const arr = (v: unknown) => (Array.isArray(v) ? v : []);
// a quantity typed by staff: a finite number 0..1000 (decimals allowed for kg), given as a number or numeric string
export function parseQty(v: unknown): number | null {
  const n = typeof v === "number" ? v : typeof v === "string" && v.trim() !== "" ? Number(v) : NaN;
  return Number.isFinite(n) && n >= 0 && n <= 1000 ? n : null;
}

// ---- claims: allowlisted shape; costs only for the owner
export function shapeClaim(c: any, owner: boolean, links: Record<string, string> = {}) {
  const path = typeof c?.photo_path === "string" && PHOTO_PATH.test(c.photo_path) ? c.photo_path : "";
  const out: Record<string, unknown> = {
    id: num(c?.id), source_id: str(c?.source_id, 120), line_no: num(c?.line_no), supplier: str(c?.supplier, 200),
    invoice_number: str(c?.invoice_number, 60), invoice_date: str(c?.invoice_date, 10), department: str(c?.department, 40),
    description: str(c?.description, 300), unit: str(c?.unit, 40), invoiced_qty: num(c?.invoiced_qty),
    kind: c?.kind === "damaged" ? "damaged" : "short", qty_received: num(c?.qty_received), qty_affected: num(c?.qty_affected),
    report_note: str(c?.report_note, 300), reported_by: str(c?.reported_by, 40), reported_at: str(c?.reported_at, 40),
    status: CLAIM_STATUSES.includes(c?.status) ? c.status : "reported", closed_evidence: str(c?.closed_evidence, 300),
    closed_by: str(c?.closed_by, 40), closed_at: str(c?.closed_at, 40),
    has_photo: !!path, photo_url: path && links[path] ? links[path] : null,
    events: arr(c?.events).map((e: any) => ({ action: str(e?.action, 40), to_status: str(e?.to_status, 40), note: str(e?.note, 300),
      by: str(e?.by, 40), at: str(e?.at, 40) })),
  };
  if (owner) { out.unit_price_ex_gst = num(c?.unit_price_ex_gst); out.affected_value_ex_gst = num(c?.affected_value_ex_gst); }
  return out;
}
async function claimLinks(store: ClaimStore | undefined, claims: unknown[]): Promise<Record<string, string>> {
  const paths = [...new Set(claims.map((c: any) => c?.photo_path).filter((p): p is string => typeof p === "string" && PHOTO_PATH.test(p)))];
  if (!store || !paths.length) return {};
  try { return await store.sign(paths); } catch { return {}; }
}
async function shapeClaimReply(data: any, owner: boolean, store?: ClaimStore): Promise<Out> {
  const status = Number(data?.http);
  const http = [200, 400, 403, 404, 409].includes(status) ? status : 500;
  const b = isObj(data?.body) ? data.body : { error: "unexpected reply" };
  const body: Record<string, unknown> = { ok: b.ok === true };
  for (const k of ["code", "error"]) if (typeof b[k] === "string") body[k] = (b[k] as string).slice(0, 300);
  for (const k of ["replayed", "unchanged"]) if (b[k] === true) body[k] = true;
  if (isObj(b.claim)) body.claim = shapeClaim(b.claim, owner, await claimLinks(store, [b.claim]));
  return { status: http, body };
}

// ---- This shift: allowlisted; no costs exist in it, but nothing unlisted passes either
const pick = (o: any, keys: [string, number | "num" | "any"][]) =>
  Object.fromEntries(keys.map(([k, t]) => [k, t === "num" ? num(o?.[k]) : t === "any" ? (o?.[k] ?? null) : str(o?.[k], t as number)]));
const REQ: [string, number | "num" | "any"][] = [["id", "num"], ["name", 200], ["supplier", 200], ["department", 40], ["qty_hint", 60],
  ["note", 300], ["requested_by", 40], ["requested_at", 40], ["status", 20], ["closed_at", 40], ["closed_by", 40]];
// v47 (15 Dec 2026): each label carries its Square name and shelf price (db/migrations/20261231_label_square_price.sql).
// The database decides `state`; a price and unit pass only for "ok", so the page can't show a price staff shouldn't
// print. From a database without the migration the field is absent and the page shows the row as before.
const SQ_STATES = ["ok", "no_price", "archived", "inactive", "stale", "not_found", "not_linked"];
const squareLine = (x: any) => {
  const state = SQ_STATES.includes(x?.state) ? x.state : "not_found";
  if (state === "not_found" || state === "not_linked") return { state };
  const o: Record<string, unknown> = { state, item: str(x?.item, 200), variation: str(x?.variation, 200) };
  if (state === "ok") {
    const price = num(x?.price);
    if (price == null || !(price > 0)) return { state: "no_price", item: o.item, variation: o.variation };
    o.price = price; o.per = ["per kg", "each"].includes(x?.per) ? x.per : null;
  }
  return o;
};
const labelFields = (x: unknown) => {
  const o: Record<string, unknown> = pick(x, [["receipt_id", 60], ["kind", 10], ["supplier", 200], ["department", 40],
    ["at", 40], ["description", 300], ["revision","num"], ["printed_at", 40]]);
  const sq = (x as any)?.square;
  if (Array.isArray(sq)) o.square = sq.slice(0, 150).filter(isObj).map(squareLine);   // same 150 as the SQL, which sends problems first
  return o;
};
export function shapeShift(d: any) {
  return {
    today: str(d?.today, 10), since: str(d?.since, 40), now: str(d?.now, 40),
    counts_open: arr(d?.counts_open).map((x: any) => pick(x, [["task_id", "num"], ["source_id", 120], ["supplier", 200], ["invoice_date", 10], ["description", 300]])),
    counts_done: arr(d?.counts_done).map((x: any) => pick(x, [["task_id", "num"], ["supplier", 200], ["description", 300], ["count", "num"],
      ["status", 20], ["setup", 20], ["by", 40], ["at", 40]])),
    tags_open: arr(d?.tags_open).map((x: any) => pick(x, [["task_id", "num"], ["source_id", 120], ["supplier", 200], ["name", 200]])),
    tags_done_today: num(d?.tags_done_today) ?? 0,
    labels_ready: arr(d?.labels_ready).map(labelFields),
    labels_printed: arr(d?.labels_printed).map(labelFields),
    low_on_order: arr(d?.low_on_order).map((x: any) => pick(x, REQ)),
    low_open: arr(d?.low_open).map((x: any) => pick(x, REQ)),
    low_arrived_today: arr(d?.low_arrived_today).map((x: any) => pick(x, REQ)),
    claims_open: arr(d?.claims_open).map((x: any) => pick(x, [["id", "num"], ["supplier", 200], ["description", 300], ["kind", 10],
      ["qty_affected", "num"], ["status", 20]])),
  };
}

export async function pilotRoute(rpc: Rpc, method: string, path: string, readBody: () => Promise<unknown>,
                                 staff: () => Promise<string[]>, owner: boolean, store?: ClaimStore): Promise<Out | null> {
  const m = path.match(PILOT_ROUTE);
  if (!m) return null;
  if (m[1] === "shift/label") {
    if (method !== "POST") return { status: 405, body: { error: "POST only" } };
    const b = await readBody().catch(() => null);
    if (!isObj(b) || typeof b.receipt_id !== "string" || !UUID.test(b.receipt_id)
      || typeof b.printed !== "boolean" || typeof b.revision !== "number" || !Number.isSafeInteger(b.revision)
      || b.revision < 0 || b.revision >= 2147483647) return invalid("Refresh Today and check the label.");
    const { data, error } = await call(rpc, "shift_label_set", {
      p_receipt: b.receipt_id, p_printed: b.printed, p_revision: b.revision
    });
    if (error || !isObj(data)) return { status: 503, body: { error: "Refresh Today to check whether this saved." } };
    // v47: the database refuses to mark a receipt printed while any of its Square lines needs checking.
    if (data.ok !== true && data.reason === "check_required")
      return { status: 409, body: { error: "Some items on this delivery need checking with Josh before printing.", check_required: true } };
    if (data.ok !== true) return { status: 409, body: { error: "The label list changed. Refresh Today." } };
    return { status: 200, body: { ok: true } };
  }
  if (m[1] === "shift") {
    if (method !== "GET") return { status: 405, body: { error: "GET only" } };
    const { data, error } = await call(rpc, "shift_label_board", {});
    if (error || !isObj(data)) return { status: 500, body: { error: "Couldn't load this shift." } };
    return { status: 200, body: { ...shapeShift(data), owner } };
  }
  if (m[1] === "claims" && method === "GET") {
    const { data, error } = await call(rpc, "claim_list", { p_owner: owner === true });
    if (error || !isObj(data)) return { status: 500, body: { error: "Couldn't load the claims." } };
    const p = isObj(data.pilot) ? data.pilot : {};
    const claims = arr(data.claims), links = await claimLinks(store, claims);
    return { status: 200, body: { owner, staff: await staff(),
      pilot: { from: str(p.from, 10), to: str(p.to, 10), open: p.open === true },
      claims: claims.map((c: any) => shapeClaim(c, owner === true, links)) } };
  }
  if (method !== "POST") return { status: 405, body: { error: "GET or POST only" } };
  const b = await readBody().catch(() => null);
  if (!isObj(b)) return invalid("Bad request.");
  const { photo, ...rest } = b;   // the photo has its own size limit; everything else stays small
  if (JSON.stringify(rest).length > 4000) return invalid("Too much text.");
  const op = opOf(b);
  if (!op) return invalid("Missing op_id.");
  let by = typeof b.by === "string" ? b.by.trim().slice(0, 40) : "";
  if (!by && owner) by = "Josh";
  if (!(by === "Josh" && owner) && !(await staff()).includes(by)) return invalid("Pick your name first.");
  const note = typeof b.note === "string" ? b.note.trim().slice(0, 300) : "";
  if (m[1] === "claims") {
    const source = typeof b.source_id === "string" ? b.source_id : "";
    if (!SOURCE_ID.test(source)) return invalid("Pick the invoice line.");
    const line = b.line_no;
    if (!(Number.isSafeInteger(line) && (line as number) > 0)) return invalid("Pick the invoice line.");
    if (b.kind !== "short" && b.kind !== "damaged") return invalid("Pick short or damaged.");
    const received = parseQty(b.qty_received), affected = parseQty(b.qty_affected);
    if (received === null) return invalid("Enter how many arrived.");
    if (affected === null || affected <= 0) return invalid(b.kind === "short" ? "Enter how many are missing." : "Enter how many are damaged.");
    let photoPath: string | null = null;
    if (photo != null && photo !== "") {
      const bytes = photoBytes(photo);
      if (!bytes) return invalid("The photo couldn't be read. Take it again (JPEG, up to 2 MB).");
      if (!store) return { status: 503, body: { ok: false, code: "photo_failed", retry: true, error: "Photos can't be saved right now. Remove the photo, or try again." } };
      photoPath = `claims/${op}.jpg`;
      let up: { error: RpcErr; exists?: boolean };
      try { up = await store.upload(photoPath, bytes); } catch (e) { up = { error: { message: String(e) } }; }
      if (up.error && !up.exists) return { status: 503, body: { ok: false, code: "photo_failed", retry: true,
        error: "The photo didn't upload. Tap Save claim again, or remove the photo." } };
    }
    const args: Record<string, unknown> = { p_op_id: op, p_source_id: source, p_line_no: line, p_kind: b.kind,
      p_qty_received: received, p_qty_affected: affected, p_note: note || null, p_by: by, p_owner: owner === true };
    if (photoPath) args.p_photo_path = photoPath;
    const { data, error } = await call(rpc, "claim_report", args);
    if (error) return { status: 503, body: PILOT_UNCERTAIN };
    return shapeClaimReply(data, owner === true, store);
  }
  // POST /claims/:id
  if (typeof b.action !== "string" || !ACTIONS.includes(b.action)) return invalid("Unknown action.");
  if (b.action !== "note" && !owner) return { status: 403, body: { ok: false, code: "owner_only", error: "Only Josh can change a claim's status." } };
  if ((b.action === "note" || b.action === "closed") && !note) {
    return invalid(b.action === "closed" ? "Add the evidence first (credit note number, or the replacement's invoice/date)." : "Type the note first.");
  }
  const { data, error } = await call(rpc, "claim_update", { p_op_id: op, p_id: Number(m[2]), p_action: b.action, p_note: note || null,
    p_by: by, p_owner: owner === true });
  if (error) return { status: 503, body: PILOT_UNCERTAIN };
  return shapeClaimReply(data, owner === true, store);
}
