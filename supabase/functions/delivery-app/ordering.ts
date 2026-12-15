// Supplier ordering v1 (v25, 30 Nov 2026). Suggest-only: nothing here places an order, emails a supplier or changes Square.
// Staff (device key):  POST /order-requests, GET /order-requests, GET /order-items/search?q=
// Owner (owner key):   GET /owner/due-today[?date=YYYY-MM-DD], POST /owner/order-requests/:id/status,
//                      GET /owner/supplier-schedules, POST /owner/supplier-schedules
// Pure routing/validation with an injected rpc (tested in test/ordering-edge.test.mjs). The database functions
// (db/migrations/20261130_ordering_v1_01.sql) are the authority on every check; this layer rejects malformed requests
// early and maps their {http, body} replies. A failed or lost write is reported as "uncertain" (503): the client re-sends
// the same op_id and the database replays the stored answer instead of acting twice. Schedule saves set fields to
// given values, so re-sending the same save is safe without an op_id.
export type RpcErr = { code?: string; message?: string } | null;
export type Rpc = (fn: string, args: Record<string, unknown>) => Promise<{ data: any; error: RpcErr }>;
type Out = { status: number; body: unknown };

const UUID = /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i;
const DATE = /^\d{4}-\d{2}-\d{2}$/;
export const ORDER_ROUTE = /^\/(wastage|order-requests|order-items\/search|order-items\/storeroom)$/;
export const ORDER_OWNER_ROUTE = /^\/owner\/(due-today|supplier-schedules|order-requests\/(\d{1,12})\/status)$/;
export const ORDER_UNCERTAIN = { ok: false, code: "uncertain", retry: true,
  error: "The app couldn't confirm whether this was saved. Tap again — it won't be saved twice." };
const STATUSES = ["open", "on_order", "received", "cancelled"];
const SCHEDULE_FIELDS = ["order_days", "cutoff_local", "delivery_days", "order_channel", "order_target", "standing_order",
  "standing_order_note", "departments", "schedule_confirmed_on"];

async function call(rpc: Rpc, fn: string, args: Record<string, unknown>): Promise<{ data: any; error: RpcErr }> {
  try { return await rpc(fn, args); } catch (e) { return { data: null, error: { message: String((e as Error)?.message ?? e) } }; }
}
const mapped = (data: any): Out => {
  const status = Number(data?.http);
  return { status: [200, 400, 404, 409].includes(status) ? status : 500, body: data?.body ?? { error: "unexpected reply" } };
};
const invalid = (error: string): Out => ({ status: 400, body: { ok: false, code: "invalid", error } });
const isObj = (b: unknown): b is Record<string, unknown> => !!b && typeof b === "object" && !Array.isArray(b);
const opOf = (b: Record<string, unknown>) => typeof b.op_id === "string" && UUID.test(b.op_id) ? b.op_id.toLowerCase() : null;
// a real calendar date (2026-02-30 is refused), not just the shape
export function validDate(s: string): boolean {
  if (!DATE.test(s)) return false;
  const d = new Date(s + "T00:00:00Z");
  return !Number.isNaN(d.getTime()) && d.toISOString().slice(0, 10) === s;
}
const str = (v: unknown, max: number) => v == null ? "" : String(v).trim().slice(0, max);

export async function orderRoute(rpc: Rpc, method: string, path: string, url: URL, readBody: () => Promise<unknown>,
                                 staff: () => Promise<string[]>, owner: boolean): Promise<Out | null> {
  const m = path.match(ORDER_ROUTE);
  if (!m) return null;
  if (m[1] === "wastage") {
    const failed = { status:503, body:{error:"Couldn’t load wastage. Try again."} };
    if(method==="GET"){
      if(url.searchParams.has("item")){
        const ids=url.searchParams.getAll("item");
        if(ids.length!==1||!/^\d{1,12}$/.test(ids[0])) return invalid("Select a product.");
        const {data,error}=await call(rpc,"staff_waste_target",{p_item:Number(ids[0])});
        return error?failed:{status:200,body:{target:data}};
      }
      const {data,error}=await call(rpc,"staff_waste_list",{p_owner:owner});
      if(error||!Array.isArray(data)) return failed;
      return {status:200,body:{entries:data,owner,staff:await staff()}};
    }
    if(method!=="POST") return {status:405,body:{error:"GET or POST only"}};
    const b=await readBody().catch(()=>null);
    if(!isObj(b)||typeof b.op!=="string"||!UUID.test(b.op)) return invalid("Invalid log reference.");
    if("decision" in b){
      if(!owner) return {status:403,body:{error:"Owner only"}};
      if(b.decision!=="Void"&&b.decision!=="Checked") return invalid("Invalid review.");
      const {data,error}=await call(rpc,"staff_waste_review",{p_op:b.op,p_decision:b.decision});
      if(error) return {status:503,body:ORDER_UNCERTAIN};
      return data===true?{status:200,body:{saved:true}}:{status:409,body:{error:"Already reviewed or missing. Reload the log."}};
    }
    if(typeof b.staff!=="string"||!(await staff()).includes(b.staff)) return invalid("Choose a staff name.");
    if(typeof b.item!=="string"||!b.item.trim()||b.item.length>200||
      (b.item_id!=null&&(!Number.isSafeInteger(b.item_id)||Number(b.item_id)<=0))||
      typeof b.qty!=="string"||!/^\d{1,5}(\.\d{1,3})?$/.test(b.qty)||Number(b.qty)<=0||
      typeof b.note!=="string"||b.note.length>240||typeof b.separate!=="boolean"||
      !["department","unit","reason","square_status"].every(k=>typeof b[k]==="string"&&String(b[k]).length<=30))
      return invalid("Check the product, quantity and unit.");
    if(b.square_status==="Deduct from Square"&&(!b.item_id||b.department!=="Grocer"||
      b.unit!=="units"||!Number.isInteger(Number(b.qty))||typeof b.variation!=="string"||
      typeof b.selling_unit!=="string"||b.confirmed!==true)) return invalid("Confirm the product and whole units to deduct.");
    const {data,error}=await call(rpc,"staff_waste_log",{p_entry:b});
    if(error||!isObj(data)) return {status:503,body:ORDER_UNCERTAIN};
    if(data.duplicate===true) return {status:409,body:{duplicate:true}};
    if(typeof data.error==="string") return invalid(data.error);
    return data.saved===true?{status:200,body:{saved:true}}:{status:503,body:ORDER_UNCERTAIN};
  }
  if (m[1] === "order-items/storeroom") {
    if (method !== "GET") return { status: 405, body: { error: "GET only" } };
    const ids = url.searchParams.getAll("id");
    if (ids.length !== 1 || !/^[1-9][0-9]{0,11}$/.test(ids[0])) return invalid("Pick the product.");
    const id = Number(ids[0]);
    const { data, error } = await call(rpc, "grocer_storeroom_hint", { p_stock_item_id: id });
    // Optional prompt. Never pass raw Square replies or internal errors to staff.
    const units = !error && Number.isInteger(data) && data >= 3 && data <= 9999 ? data : null;
    return { status: 200, body: { stock_item_id: id, units } };
  }
  if (m[1] === "order-items/search") {
    if (method !== "GET") return { status: 405, body: { error: "GET only" } };
    const q = (url.searchParams.get("q") ?? "").trim().slice(0, 60);
    if (q.length < 2) return { status: 200, body: [] };
    const { data, error } = await call(rpc, "order_item_search", { p_q: q });
    if (error) return { status: 500, body: { error: "Search isn't working right now." } };
    return { status: 200, body: Array.isArray(data) ? data : [] };
  }
  if (method === "GET") {
    const { data, error } = await call(rpc, "order_request_list_open", {});
    if (error) return { status: 500, body: { error: "Couldn't load the running-low list." } };
    return { status: 200, body: { owner, staff: await staff(), requests: Array.isArray(data) ? data : [] } };
  }
  if (method !== "POST") return { status: 405, body: { error: "GET or POST only" } };
  const b = await readBody().catch(() => null);
  if (!isObj(b)) return invalid("Bad request.");
  const op = opOf(b);
  if (!op) return invalid("Missing op_id.");
  const by = str(b.by, 40);
  if (!(await staff()).includes(by)) return invalid("Pick your name first.");
  if (JSON.stringify(b).length > 4000) return invalid("Too much text.");
  const item = b.stock_item_id;
  const text = str(b.free_text, 200);
  if (item != null && !(Number.isSafeInteger(item) && (item as number) > 0)) return invalid("Pick the product.");
  if (item == null && !text) return invalid("Pick the product, or type what is running low.");
  if (item != null && text) return invalid("Pick the product or type it, not both.");
  const body: Record<string, unknown> = {};
  if (item != null) body.stock_item_id = item; else body.free_text = text;
  for (const k of ["qty_hint", "note", "department", "supplier"]) if (b[k] != null && String(b[k]).trim()) body[k] = String(b[k]).trim();
  const { data, error } = await call(rpc, "order_request_add", { p_body: body, p_op_id: op, p_by: by });
  if (error) return { status: 503, body: ORDER_UNCERTAIN };
  return mapped(data);
}

// Melbourne calendar date of an instant (the board's "today" when no date is given)
export function melbourneDate(at: Date): string {
  return new Intl.DateTimeFormat("en-CA", { timeZone: "Australia/Melbourne", year: "numeric", month: "2-digit", day: "2-digit" }).format(at);
}

export async function orderOwnerRoute(rpc: Rpc, method: string, path: string, url: URL, readBody: () => Promise<unknown>,
                                      owner: boolean, now: () => Date = () => new Date()): Promise<Out | null> {
  const m = path.match(ORDER_OWNER_ROUTE);
  if (!m) return null;
  // index.ts already refuses /owner/* without the owner key; checked again here so this module is safe on its own.
  if (!owner) return { status: 403, body: { error: "owner only" } };
  if (m[1] === "due-today") {
    if (method !== "GET") return { status: 405, body: { error: "GET only" } };
    const raw = url.searchParams.get("date");
    if (raw !== null && !validDate(raw)) return { status: 400, body: { error: "bad date" } };
    const date = raw ?? melbourneDate(now());
    const [due, open] = await Promise.all([call(rpc, "order_due_today", { p_date: date }), call(rpc, "order_request_list_open", {})]);
    if (due.error || open.error) return { status: 500, body: { error: "Couldn't load today's orders." } };
    const suppliers = Array.isArray(due.data) ? due.data : [];
    const listed = new Set(suppliers.map((s: { supplier?: string }) => s.supplier));
    // Staff requests for suppliers not ordering that day (or with no known supplier) are still shown to Josh.
    const unscheduled = (Array.isArray(open.data) ? open.data : []).filter((r: { supplier?: string | null }) => !r.supplier || !listed.has(r.supplier));
    return { status: 200, body: { date, suppliers, unscheduled } };
  }
  if (m[1] === "supplier-schedules") {
    if (method === "GET") {
      const { data, error } = await call(rpc, "order_schedule_list", {});
      if (error) return { status: 500, body: { error: "Couldn't load the supplier calendar." } };
      return { status: 200, body: Array.isArray(data) ? data : [] };
    }
    if (method !== "POST") return { status: 405, body: { error: "GET or POST only" } };
    const b = await readBody().catch(() => null);
    if (!isObj(b)) return invalid("Bad request.");
    const supplier = str(b.supplier, 120);
    if (!supplier) return invalid("Pick the supplier.");
    if (JSON.stringify(b).length > 4000) return invalid("Too much text.");
    const fields: Record<string, unknown> = {};
    for (const [k, v] of Object.entries(b)) {
      if (k === "supplier") continue;
      if (!SCHEDULE_FIELDS.includes(k)) return invalid(`Unknown field ${k}.`);
      fields[k] = v;
    }
    if (!Object.keys(fields).length) return invalid("Nothing to save.");
    const { data, error } = await call(rpc, "order_schedule_upsert", { p_supplier: supplier, p_body: fields });
    if (error) return { status: 503, body: ORDER_UNCERTAIN };
    return mapped(data);
  }
  // /owner/order-requests/:id/status
  if (method !== "POST") return { status: 405, body: { error: "POST only" } };
  const b = await readBody().catch(() => null);
  if (!isObj(b)) return invalid("Bad request.");
  const op = opOf(b);
  if (!op) return invalid("Missing op_id.");
  if (typeof b.status !== "string" || !STATUSES.includes(b.status)) return invalid("Unknown status.");
  const { data, error } = await call(rpc, "order_request_set_status", { p_id: Number(m[2]), p_status: b.status, p_op_id: op, p_by: "Josh" });
  if (error) return { status: 503, body: ORDER_UNCERTAIN };
  return mapped(data);
}
