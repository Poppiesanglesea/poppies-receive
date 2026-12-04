// Staff pilots (v27, 5 Dec 2026): "This shift" handover, short/damaged supplier claims, owner bread order helper.
// Staff (device key):  GET /shift, GET /claims, POST /claims, POST /claims/:id
// Owner (owner key):   GET /owner/bread-helper?weekday=1..7[&weeks=n]
// Pure routing/validation with an injected rpc (test/pilots-edge.test.mjs). The database functions
// (db/migrations/20261205_shift_claims_bread.sql) are the authority on every check and return {http, body}. A failed
// or lost write is reported as "uncertain" (503): the client re-sends the same op_id and the database replays the
// stored answer instead of acting twice. Replies are rebuilt from allowlists: a staff reply never carries a cost.
// Nothing here orders, emails a supplier, posts to a ledger or changes Square, stock or prices.
export type RpcErr = { code?: string; message?: string } | null;
export type Rpc = (fn: string, args: Record<string, unknown>) => Promise<{ data: any; error: RpcErr }>;
type Out = { status: number; body: unknown };

const UUID = /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i;
const SOURCE_ID = /^[A-Za-z0-9_:.-]{1,120}$/;
export const PILOT_ROUTE = /^\/(shift|claims|claims\/(\d{1,12}))$/;
export const PILOT_OWNER_ROUTE = /^\/owner\/bread-helper$/;
export const PILOT_UNCERTAIN = { ok: false, code: "uncertain", retry: true,
  error: "The app couldn't confirm whether this was saved. Tap again — it won't be saved twice." };
export const BREAD_SUPPLIER = "Dench";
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
export function shapeClaim(c: any, owner: boolean) {
  const out: Record<string, unknown> = {
    id: num(c?.id), source_id: str(c?.source_id, 120), line_no: num(c?.line_no), supplier: str(c?.supplier, 200),
    invoice_number: str(c?.invoice_number, 60), invoice_date: str(c?.invoice_date, 10), department: str(c?.department, 40),
    description: str(c?.description, 300), unit: str(c?.unit, 40), invoiced_qty: num(c?.invoiced_qty),
    kind: c?.kind === "damaged" ? "damaged" : "short", qty_received: num(c?.qty_received), qty_affected: num(c?.qty_affected),
    report_note: str(c?.report_note, 300), reported_by: str(c?.reported_by, 40), reported_at: str(c?.reported_at, 40),
    status: CLAIM_STATUSES.includes(c?.status) ? c.status : "reported", closed_evidence: str(c?.closed_evidence, 300),
    closed_by: str(c?.closed_by, 40), closed_at: str(c?.closed_at, 40),
    events: arr(c?.events).map((e: any) => ({ action: str(e?.action, 40), to_status: str(e?.to_status, 40), note: str(e?.note, 300),
      by: str(e?.by, 40), at: str(e?.at, 40) })),
  };
  if (owner) { out.unit_price_ex_gst = num(c?.unit_price_ex_gst); out.affected_value_ex_gst = num(c?.affected_value_ex_gst); }
  return out;
}
function shapeClaimReply(data: any, owner: boolean): Out {
  const status = Number(data?.http);
  const http = [200, 400, 403, 404, 409].includes(status) ? status : 500;
  const b = isObj(data?.body) ? data.body : { error: "unexpected reply" };
  const body: Record<string, unknown> = { ok: b.ok === true };
  for (const k of ["code", "error"]) if (typeof b[k] === "string") body[k] = (b[k] as string).slice(0, 300);
  for (const k of ["replayed", "unchanged"]) if (b[k] === true) body[k] = true;
  if (isObj(b.claim)) body.claim = shapeClaim(b.claim, owner);
  return { status: http, body };
}

// ---- This shift: allowlisted; no costs exist in it, but nothing unlisted passes either
const pick = (o: any, keys: [string, number | "num" | "any"][]) =>
  Object.fromEntries(keys.map(([k, t]) => [k, t === "num" ? num(o?.[k]) : t === "any" ? (o?.[k] ?? null) : str(o?.[k], t as number)]));
const REQ: [string, number | "num" | "any"][] = [["id", "num"], ["name", 200], ["supplier", 200], ["department", 40], ["qty_hint", 60],
  ["note", 300], ["requested_by", 40], ["requested_at", 40], ["status", 20], ["closed_at", 40], ["closed_by", 40]];
export function shapeShift(d: any) {
  return {
    today: str(d?.today, 10), since: str(d?.since, 40), now: str(d?.now, 40),
    counts_open: arr(d?.counts_open).map((x: any) => pick(x, [["task_id", "num"], ["source_id", 120], ["supplier", 200], ["invoice_date", 10], ["description", 300]])),
    counts_done: arr(d?.counts_done).map((x: any) => pick(x, [["task_id", "num"], ["supplier", 200], ["description", 300], ["count", "num"],
      ["status", 20], ["setup", 20], ["by", 40], ["at", 40]])),
    tags_open: arr(d?.tags_open).map((x: any) => pick(x, [["task_id", "num"], ["source_id", 120], ["supplier", 200], ["name", 200]])),
    tags_done_today: num(d?.tags_done_today) ?? 0,
    labels_ready: arr(d?.labels_ready).map((x: any) => pick(x, [["receipt_id", 60], ["kind", 10], ["supplier", 200], ["department", 40],
      ["at", 40], ["description", 300]])),
    low_on_order: arr(d?.low_on_order).map((x: any) => pick(x, REQ)),
    low_open: arr(d?.low_open).map((x: any) => pick(x, REQ)),
    low_arrived_today: arr(d?.low_arrived_today).map((x: any) => pick(x, REQ)),
    claims_open: arr(d?.claims_open).map((x: any) => pick(x, [["id", "num"], ["supplier", 200], ["description", 300], ["kind", 10],
      ["qty_affected", "num"], ["status", 20]])),
  };
}

export async function pilotRoute(rpc: Rpc, method: string, path: string, readBody: () => Promise<unknown>,
                                 staff: () => Promise<string[]>, owner: boolean): Promise<Out | null> {
  const m = path.match(PILOT_ROUTE);
  if (!m) return null;
  if (m[1] === "shift") {
    if (method !== "GET") return { status: 405, body: { error: "GET only" } };
    const { data, error } = await call(rpc, "shift_handover", {});
    if (error || !isObj(data)) return { status: 500, body: { error: "Couldn't load this shift." } };
    return { status: 200, body: { ...shapeShift(data), owner } };
  }
  if (m[1] === "claims" && method === "GET") {
    const { data, error } = await call(rpc, "claim_list", { p_owner: owner === true });
    if (error || !isObj(data)) return { status: 500, body: { error: "Couldn't load the claims." } };
    const p = isObj(data.pilot) ? data.pilot : {};
    return { status: 200, body: { owner, staff: await staff(),
      pilot: { from: str(p.from, 10), to: str(p.to, 10), open: p.open === true },
      claims: arr(data.claims).map((c: any) => shapeClaim(c, owner === true)) } };
  }
  if (method !== "POST") return { status: 405, body: { error: "GET or POST only" } };
  const b = await readBody().catch(() => null);
  if (!isObj(b)) return invalid("Bad request.");
  if (JSON.stringify(b).length > 4000) return invalid("Too much text.");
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
    const { data, error } = await call(rpc, "claim_report", { p_op_id: op, p_source_id: source, p_line_no: line, p_kind: b.kind,
      p_qty_received: received, p_qty_affected: affected, p_note: note || null, p_by: by, p_owner: owner === true });
    if (error) return { status: 503, body: PILOT_UNCERTAIN };
    return shapeClaimReply(data, owner === true);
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
  return shapeClaimReply(data, owner === true);
}

// Melbourne calendar date of an instant
export function melbourneToday(at: Date): string {
  return new Intl.DateTimeFormat("en-CA", { timeZone: "Australia/Melbourne", year: "numeric", month: "2-digit", day: "2-digit" }).format(at);
}

export async function pilotOwnerRoute(rpc: Rpc, method: string, path: string, url: URL, owner: boolean,
                                      now: () => Date = () => new Date()): Promise<Out | null> {
  if (!PILOT_OWNER_ROUTE.test(path)) return null;
  if (!owner) return { status: 403, body: { error: "owner only" } };
  if (method !== "GET") return { status: 405, body: { error: "GET only" } };
  const wd = Number(url.searchParams.get("weekday"));
  if (!(Number.isInteger(wd) && wd >= 1 && wd <= 7)) return { status: 400, body: { error: "Pick a delivery day." } };
  const rawWeeks = url.searchParams.get("weeks");
  const weeks = rawWeeks === null ? 8 : Number(rawWeeks);
  if (!(Number.isInteger(weeks) && weeks >= 2 && weeks <= 26)) return { status: 400, body: { error: "weeks must be 2 to 26" } };
  const { data, error } = await call(rpc, "bread_order_helper", { p_supplier: BREAD_SUPPLIER, p_weekday: wd, p_today: melbourneToday(now()), p_weeks: weeks });
  if (error || !isObj(data)) return { status: 500, body: { error: "Couldn't load the bread history." } };
  return { status: 200, body: data };
}
