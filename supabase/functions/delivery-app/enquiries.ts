// Customer enquiries (v39, 7 Dec 2026), on the Stock tab. A customer wants an item we stock ("stocked": a picked stock
// item, optional quantity; it also goes on Running low) or something new to try and find ("source": words). Customer
// name, phone and notes are optional. Staff and owner (device key or owner key):
//   GET  /enquiries                    open ones (open, on order, arrived) and those finished in the last 14 days
//   POST /enquiries                    add (op_id required; a retry with the same op_id replays it)
//   POST /enquiries/:id/status {by, status}   any staff member or Josh: open | on_order | arrived | done | cant_get
//   POST /enquiries/:id/remove {by}           added by mistake: the person who added it, or Josh
// Pure routing/validation with an injected rpc (test/enquiries-edge.test.mjs). The database functions
// (db/migrations/20261217_customer_enquiries.sql) are the authority on every rule and return {http, body}.
// A failed or lost write is "uncertain" (503) and safe to repeat. Customer phone numbers are personal: this module never
// logs a request or reply, and the database clears a number 30 days after the enquiry is finished or removed.
// Nothing here orders, emails a supplier, contacts a customer or changes Square, stock, prices or invoices.
export type RpcErr = { code?: string; message?: string } | null;
export type Rpc = (fn: string, args: Record<string, unknown>) => Promise<{ data: any; error: RpcErr }>;
type Out = { status: number; body: unknown };

export const ENQ_ROUTE = /^\/enquiries(?:\/(\d{1,12})\/(status|remove))?$/;
export const ENQ_KINDS = ["stocked", "source"];
export const ENQ_STEPS = ["open", "on_order", "arrived", "done", "cant_get"];
export const ENQ_UNCERTAIN = { ok: false, code: "uncertain", retry: true,
  error: "The app couldn't confirm whether this was saved. Tap your name again — it won't be saved twice." };
const UUID = /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i;
const PHONE = /^[0-9 +()-]{6,24}$/;

async function call(rpc: Rpc, fn: string, args: Record<string, unknown>): Promise<{ data: any; error: RpcErr }> {
  try { return await rpc(fn, args); } catch (e) { return { data: null, error: { message: String((e as Error)?.message ?? e) } }; }
}
const invalid = (error: string): Out => ({ status: 400, body: { ok: false, code: "invalid", error } });
const isObj = (b: unknown): b is Record<string, unknown> => !!b && typeof b === "object" && !Array.isArray(b);
const str = (v: unknown, max: number) => (typeof v === "string" ? v.slice(0, max) : null);
const num = (v: unknown) => (typeof v === "number" && Number.isFinite(v) ? v : null);
const opt = (v: unknown) => (typeof v === "string" && v.trim() ? v.trim() : null);

// allowlisted enquiry
export function shapeEnquiry(e: any) {
  return {
    id: num(e?.id), kind: e?.kind === "stocked" ? "stocked" : "source", stock_item_id: num(e?.stock_item_id),
    item: str(e?.item, 200), department: str(e?.department, 40), qty: str(e?.qty, 20),
    customer_name: str(e?.customer_name, 60), customer_phone: str(e?.customer_phone, 24), note: str(e?.note, 300),
    status: ENQ_STEPS.includes(e?.status) ? e.status : "open", created_by: str(e?.created_by, 40), created_at: str(e?.created_at, 40),
    status_by: str(e?.status_by, 40), status_at: str(e?.status_at, 40),
    running_low: ["open", "on_order", "received", "cancelled"].includes(e?.running_low) ? e.running_low : null,
  };
}
function shapeReply(data: any): Out {
  const status = Number(data?.http);
  const http = [200, 400, 403, 404, 409].includes(status) ? status : 500;
  const b = isObj(data?.body) ? data.body : { error: "unexpected reply" };
  const body: Record<string, unknown> = { ok: b.ok === true };
  for (const k of ["code", "error", "removed_by"]) if (typeof b[k] === "string") body[k] = (b[k] as string).slice(0, 300);
  for (const k of ["replayed", "already", "already_removed"]) if (b[k] === true) body[k] = true;
  if (b.running_low === "added" || b.running_low === "already_listed") body.running_low = b.running_low;
  if (isObj(b.enquiry)) body.enquiry = shapeEnquiry(b.enquiry);
  return { status: http, body };
}

export async function enquiryRoute(rpc: Rpc, method: string, path: string, readBody: () => Promise<unknown>,
                                   staff: () => Promise<string[]>, owner: boolean): Promise<Out | null> {
  const m = path.match(ENQ_ROUTE);
  if (!m) return null;
  if (!m[1] && method === "GET") {
    const { data, error } = await call(rpc, "customer_enquiries_list", {});
    if (error || !isObj(data)) return { status: 500, body: { error: "Couldn't load the customer enquiries." } };
    const list = (v: unknown) => (Array.isArray(v) ? v.filter(isObj).map(shapeEnquiry) : []);
    return { status: 200, body: { ok: true, owner, staff: await staff(), open: list(data.open), finished: list(data.finished) } };
  }
  if (method !== "POST") return { status: 405, body: { error: m[1] ? "POST only" : "GET or POST only" } };
  const b = await readBody().catch(() => null);
  if (!isObj(b)) return invalid("Bad request.");
  let by = typeof b.by === "string" ? b.by.trim().slice(0, 40) : "";
  if (!by && owner) by = "Josh";
  if (!(by === "Josh" && owner) && !(await staff()).includes(by)) return invalid("Pick your name first.");

  if (m[1]) {
    const id = Number(m[1]);
    if (m[2] === "remove") {
      const { data, error } = await call(rpc, "customer_enquiry_remove", { p_id: id, p_by: by, p_owner: owner === true });
      if (error) return { status: 503, body: ENQ_UNCERTAIN };
      return shapeReply(data);
    }
    if (typeof b.status !== "string" || !ENQ_STEPS.includes(b.status)) return invalid("Unknown step.");
    const { data, error } = await call(rpc, "customer_enquiry_set_status", { p_id: id, p_status: b.status, p_by: by, p_owner: owner === true });
    if (error) return { status: 503, body: ENQ_UNCERTAIN };
    return shapeReply(data);
  }

  // POST /enquiries: add
  const op = typeof b.op_id === "string" && UUID.test(b.op_id) ? b.op_id.toLowerCase() : null;
  if (!op) return invalid("Missing op_id.");
  if (JSON.stringify(b).length > 3000) return invalid("Too much text.");
  if (typeof b.kind !== "string" || !ENQ_KINDS.includes(b.kind)) return invalid("Pick Order an item we stock, or Find something new.");
  const body: Record<string, unknown> = { kind: b.kind };
  if (b.kind === "stocked") {
    if (!(Number.isSafeInteger(b.stock_item_id) && (b.stock_item_id as number) > 0)) return invalid("Search and tap the item.");
    body.stock_item_id = b.stock_item_id;
  } else {
    const t = opt(b.item_text);
    if (!t) return invalid("Type what the customer is after.");
    if (t.length > 120) return invalid("Keep what they're after to 120 characters.");
    body.item_text = t;
  }
  const qty = opt(b.qty), name = opt(b.customer_name), phone = opt(b.customer_phone), note = opt(b.note);
  if (qty && qty.length > 20) return invalid("Keep the quantity short, like 2 or 1 box.");
  if (name && name.length > 60) return invalid("Keep the name to 60 characters.");
  if (phone && !(PHONE.test(phone) && phone.replace(/\D/g, "").length >= 6 && phone.replace(/\D/g, "").length <= 15)) return invalid("Check the phone number (numbers only).");
  if (note && note.length > 300) return invalid("Keep the notes to 300 characters.");
  if (qty) body.qty = qty;
  if (name) body.customer_name = name;
  if (phone) body.customer_phone = phone;
  if (note) body.note = note;
  const { data, error } = await call(rpc, "customer_enquiry_add", { p_op_id: op, p_body: body, p_by: by, p_owner: owner === true });
  if (error) return { status: 503, body: ENQ_UNCERTAIN };
  return shapeReply(data);
}
