// Calendar (v35, 6 Dec 2026). Use-by dates (Use soon notes), delivery/order notes and reminders (one day, every week or
// every 2 weeks) and the suppliers that usually deliver each weekday (ordering schedules; read only).
// Staff and owner (device key or owner key):
//   GET  /calendar?from=YYYY-MM-DD&to=YYYY-MM-DD   (up to 42 days; 40 days back to about a year ahead)
//   POST /calendar                  add a note (op_id required; a retry with the same op_id replays it)
//   POST /calendar/:id/done         {by, day}   tick one day off (today or up to 7 days back)
//   POST /calendar/:id/skip         {by, day}   skip one day of a repeating note (today or later)
//   POST /calendar/:id/stop         {by}        stop the note from today (the person who added it, or Josh)
//   POST /calendar/:id/remove       {by}        remove a note added by mistake, from every day (the adder or Josh; v38)
// Pure routing/validation with an injected rpc (test/calendar-edge.test.mjs). The database functions
// (db/migrations/20261213_calendar_notes.sql) are the authority on every rule and return {http, body}; the checks here
// only stop malformed requests. A failed or lost write is "uncertain" (503) and safe to repeat. Use-by notes come back
// without photo links (the calendar shows no photos; Today still does).
// Nothing here orders, emails a supplier or changes Square, stock, prices or invoices.
export type RpcErr = { code?: string; message?: string } | null;
export type Rpc = (fn: string, args: Record<string, unknown>) => Promise<{ data: any; error: RpcErr }>;
type Out = { status: number; body: unknown };

export const CAL_ROUTE = /^\/calendar(?:\/(\d{1,12})\/(done|skip|stop|remove))?$/;
export const CAL_KINDS = ["delivery", "reminder"];
export const CAL_REPEATS = ["once", "weekly", "fortnightly"];
export const CAL_DEPTS = ["Cafe", "Grocer", "Gift Store", "Garden"];
const WEEKDAYS = ["Mon", "Tue", "Wed", "Thu", "Fri", "Sat", "Sun"];
export const CAL_MAX = 280;
export const CAL_UNCERTAIN = { ok: false, code: "uncertain", retry: true,
  error: "The app couldn't confirm whether this was saved. Tap your name again — it won't be saved twice." };
const UUID = /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i;
const DATE = /^\d{4}-\d{2}-\d{2}$/;
const INVISIBLE = /[\s᠎​-‍⁠﻿]/g;
const isBlank = (v: unknown) => typeof v !== "string" || v.replace(INVISIBLE, "") === "";
const isDate = (v: unknown): v is string => typeof v === "string" && DATE.test(v) && !Number.isNaN(Date.parse(v + "T00:00:00Z"))
  && new Date(v + "T00:00:00Z").toISOString().slice(0, 10) === v;

async function call(rpc: Rpc, fn: string, args: Record<string, unknown>): Promise<{ data: any; error: RpcErr }> {
  try { return await rpc(fn, args); } catch (e) { return { data: null, error: { message: String((e as Error)?.message ?? e) } }; }
}
const invalid = (error: string): Out => ({ status: 400, body: { ok: false, code: "invalid", error } });
const isObj = (b: unknown): b is Record<string, unknown> => !!b && typeof b === "object" && !Array.isArray(b);
const str = (v: unknown, max: number) => (typeof v === "string" ? v.slice(0, max) : null);
const num = (v: unknown) => (typeof v === "number" && Number.isFinite(v) ? v : typeof v === "string" && v.trim() !== "" && Number.isFinite(Number(v)) ? Number(v) : null);
const arr = (v: unknown) => (Array.isArray(v) ? v : []);
const date = (v: unknown) => (typeof v === "string" && DATE.test(v.slice(0, 10)) ? v.slice(0, 10) : null);
const names = (v: unknown) => arr(v).filter((x): x is string => typeof x === "string").map((x) => x.slice(0, 80)).slice(0, 200);

// allowlisted calendar note (one day of it)
export function shapeCalNote(n: any) {
  return {
    id: num(n?.id), day: date(n?.day), kind: CAL_KINDS.includes(n?.kind) ? n.kind : "reminder",
    department: CAL_DEPTS.includes(n?.department) ? n.department : null, supplier: str(n?.supplier, 80), body: str(n?.body, CAL_MAX),
    repeat: CAL_REPEATS.includes(n?.repeat) ? n.repeat : "once",
    weekdays: arr(n?.weekdays).filter((d) => Number.isInteger(d) && d >= 1 && d <= 7),
    start_on: date(n?.start_on), end_on: date(n?.end_on), created_by: str(n?.created_by, 40), created_at: str(n?.created_at, 40),
    stopped: n?.stopped === true, state: ["open", "done", "skipped", "missed"].includes(n?.state) ? n.state : "open",
    marked_by: str(n?.marked_by, 40), marked_at: str(n?.marked_at, 40),
  };
}
// allowlisted Use soon note for the calendar (no photo, no storage path)
export function shapeUseBy(n: any) {
  return {
    id: num(n?.id), kind: "use_soon", department: CAL_DEPTS.includes(n?.department) ? n.department : null, body: str(n?.body, CAL_MAX),
    use_by: date(n?.use_by), item: str(n?.item, 200), qty: num(n?.qty), created_by: str(n?.created_by, 40),
    created_at: str(n?.created_at, 40), done_by: str(n?.done_by, 40), done_at: str(n?.done_at, 40), urgent: n?.urgent === true,
    state: ["open", "done_today", "done", "expired"].includes(n?.state) ? n.state : "open",
  };
}
// allowlisted Heads-up / Unfinished job note for the calendar, on the Melbourne day it was added (no photo, no storage path)
export function shapeShift(n: any) {
  return {
    id: num(n?.id), kind: n?.kind === "unfinished" ? "unfinished" : "heads_up", day: date(n?.day),
    department: CAL_DEPTS.includes(n?.department) ? n.department : null, body: str(n?.body, CAL_MAX),
    created_by: str(n?.created_by, 40), created_at: str(n?.created_at, 40), done_by: str(n?.done_by, 40), done_at: str(n?.done_at, 40),
    pinned: n?.pinned === true, state: ["open", "done_today", "done", "expired"].includes(n?.state) ? n.state : "open",
  };
}
function shapeReply(data: any): Out {
  const status = Number(data?.http);
  const http = [200, 400, 403, 404, 409].includes(status) ? status : 500;
  const b = isObj(data?.body) ? data.body : { error: "unexpected reply" };
  const body: Record<string, unknown> = { ok: b.ok === true };
  for (const k of ["code", "error", "stopped_by", "removed_by"]) if (typeof b[k] === "string") body[k] = (b[k] as string).slice(0, 300);
  for (const k of ["replayed", "already_marked", "already_stopped", "already_removed"]) if (b[k] === true) body[k] = true;
  if (isObj(b.note)) body.note = shapeCalNote(b.note);
  return { status: http, body };
}

export async function calendarRoute(rpc: Rpc, method: string, path: string, query: URLSearchParams, readBody: () => Promise<unknown>,
                                    staff: () => Promise<string[]>, owner: boolean): Promise<Out | null> {
  const m = path.match(CAL_ROUTE);
  if (!m) return null;
  if (!m[1] && method === "GET") {
    const from = query.get("from"), to = query.get("to");
    if (!isDate(from) || !isDate(to)) return invalid("Pick the dates.");
    const { data, error } = await call(rpc, "calendar_range", { p_from: from, p_to: to });
    if (error || !isObj(data) || !isObj(data.body)) return { status: 500, body: { error: "Couldn't load the calendar." } };
    if (Number(data.http) !== 200) return { status: 400, body: { ok: false, code: "invalid", error: str(data.body.error, 300) || "Pick other dates." } };
    const b = data.body, deliveries: Record<string, string[]> = {};
    if (isObj(b.deliveries)) for (const d of WEEKDAYS) if (Array.isArray(b.deliveries[d])) deliveries[d] = names(b.deliveries[d]);
    return { status: 200, body: { ok: true, owner, staff: await staff(), today: date(b.today), from: date(b.from), to: date(b.to),
      use_by: arr(b.use_by).map(shapeUseBy), notes: arr(b.notes).map(shapeCalNote),
      shift: arr(b.shift).filter((n) => isObj(n) && (n.kind === "heads_up" || n.kind === "unfinished")).map(shapeShift), deliveries, suppliers: names(b.suppliers) } };
  }
  if (method !== "POST") return { status: 405, body: { error: m[1] ? "POST only" : "GET or POST only" } };
  const b = await readBody().catch(() => null);
  if (!isObj(b)) return invalid("Bad request.");
  let by = typeof b.by === "string" ? b.by.trim().slice(0, 40) : "";
  if (!by && owner) by = "Josh";
  if (!(by === "Josh" && owner) && !(await staff()).includes(by)) return invalid("Pick your name first.");

  if (m[1]) {   // POST /calendar/:id/done | skip | stop | remove
    const id = Number(m[1]);
    if (m[2] === "stop" || m[2] === "remove") {
      const { data, error } = await call(rpc, m[2] === "stop" ? "calendar_note_stop" : "calendar_note_remove", { p_id: id, p_by: by, p_owner: owner === true });
      if (error) return { status: 503, body: CAL_UNCERTAIN };
      return shapeReply(data);
    }
    if (!isDate(b.day)) return invalid("Which day?");
    const { data, error } = await call(rpc, "calendar_note_mark", { p_id: id, p_day: b.day, p_action: m[2] === "done" ? "done" : "skipped",
      p_by: by, p_owner: owner === true });
    if (error) return { status: 503, body: CAL_UNCERTAIN };
    return shapeReply(data);
  }

  // POST /calendar: add
  const op = typeof b.op_id === "string" && UUID.test(b.op_id) ? b.op_id.toLowerCase() : null;
  if (!op) return invalid("Missing op_id.");
  if (typeof b.kind !== "string" || !CAL_KINDS.includes(b.kind)) return invalid("Pick Delivery or order note, or Other reminder.");
  const dept = b.department == null || b.department === "" ? null : b.department;
  if (dept !== null && !CAL_DEPTS.includes(dept as string)) return invalid("Unknown department.");
  const sup = isBlank(b.supplier) ? null : (b.supplier as string).trim();
  if (sup !== null && sup.length > 80) return invalid("Pick the supplier from the list.");
  const text = isBlank(b.body) ? "" : (b.body as string).trim();
  if (!text) return invalid("Type the note first.");
  if ([...text].length > CAL_MAX) return invalid(`Keep the note to ${CAL_MAX} characters.`);
  if (typeof b.repeat !== "string" || !CAL_REPEATS.includes(b.repeat)) return invalid("Pick One day, Every week or Every 2 weeks.");
  if (!isDate(b.start)) return invalid("Pick the date.");
  let days: number[] | null = null, end: string | null = null;
  if (b.repeat === "once") {
    if ((b.weekdays != null && arr(b.weekdays).length) || (b.end != null && b.end !== "")) return invalid("A one-day note has no weekdays or end date.");
  } else {
    days = arr(b.weekdays) as number[];
    if (!days.length || days.length > 7 || !days.every((d) => Number.isInteger(d) && d >= 1 && d <= 7)) return invalid("Pick the day or days of the week.");
    if (b.end != null && b.end !== "") {
      if (!isDate(b.end)) return invalid("Pick the end date again.");
      end = b.end;
    }
  }
  const { data, error } = await call(rpc, "calendar_note_add", { p_op_id: op, p_kind: b.kind, p_department: dept, p_supplier: sup,
    p_body: text, p_repeat: b.repeat, p_weekdays: days, p_start: b.start, p_end: end, p_by: by, p_owner: owner === true });
  if (error) return { status: 503, body: CAL_UNCERTAIN };
  return shapeReply(data);
}
