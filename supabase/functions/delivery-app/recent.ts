// Recent deliveries: one invoice's lines (v26, 30 Nov 2026). Read-only.
// GET /recent-deliveries/:source_id -> delivery_invoice_lines(source_id, owner). Staff and owner (device key or owner key).
// The reply is rebuilt here from an allowlist of fields: whatever the database returns, a staff reply never carries cost
// fields (unit_price_ex_gst, line_total_ex_gst, total_ex) and nobody gets raw invoice payloads or unlisted fields.
// Errors never include database messages. Pure routing with an injected rpc (test/recent-lines-edge.test.mjs).
export type RpcErr = { code?: string; message?: string } | null;
export type Rpc = (fn: string, args: Record<string, unknown>) => Promise<{ data: any; error: RpcErr }>;
type Out = { status: number; body: unknown };

// Source ids look like the ones the Deliveries screen already accepts (letters, digits, _ : . -), up to 120 characters,
// possibly percent-encoded in the path.
export const RECENT_LINES_ROUTE = /^\/recent-deliveries\/([A-Za-z0-9_:.%-]{1,360})$/;
const SOURCE_ID = /^[A-Za-z0-9_:.-]{1,120}$/;
const STATUSES = ["booked", "waiting", "not_booked"];

const str = (v: unknown, max: number) => (typeof v === "string" ? v.slice(0, max) : null);
const num = (v: unknown) => (typeof v === "number" && Number.isFinite(v) ? v : typeof v === "string" && v.trim() !== "" && Number.isFinite(Number(v)) ? Number(v) : null);
const date = (v: unknown) => (typeof v === "string" && /^\d{4}-\d{2}-\d{2}$/.test(v) ? v : null);

// Allowlisted shape. Costs only when owner.
export function shapeInvoice(data: any, owner: boolean) {
  const lines = (Array.isArray(data?.lines) ? data.lines : []).map((l: any) => {
    const status = STATUSES.includes(l?.status) ? l.status : "not_booked";
    const line: Record<string, unknown> = {
      line_no: num(l?.line_no), description: str(l?.description, 300), qty: num(l?.qty), unit: str(l?.unit, 40),
      department: str(l?.department, 40), sku: str(l?.sku, 60), status,
      stock_item_id: status === "booked" ? num(l?.stock_item_id) : null,
      stock_name: status === "booked" ? str(l?.stock_name, 200) : null,
    };
    if (owner) { line.unit_price_ex_gst = num(l?.unit_price_ex_gst); line.line_total_ex_gst = num(l?.line_total_ex_gst); }
    return line;
  });
  const out: Record<string, unknown> = {
    source_id: str(data?.source_id, 120), supplier: str(data?.supplier, 200), invoice_number: str(data?.invoice_number, 60),
    invoice_date: date(data?.invoice_date), open_jobs: num(data?.open_jobs) ?? 0, owner, lines,
  };
  if (owner) out.total_ex = num(data?.total_ex);
  return out;
}

export async function recentLinesRoute(rpc: Rpc, method: string, path: string, owner: boolean): Promise<Out | null> {
  const m = path.match(RECENT_LINES_ROUTE);
  if (!m) return null;
  if (method !== "GET") return { status: 405, body: { error: "GET only" } };
  let id: string;
  try { id = decodeURIComponent(m[1]); } catch { return { status: 400, body: { error: "bad delivery id" } }; }
  if (!SOURCE_ID.test(id)) return { status: 400, body: { error: "bad delivery id" } };
  let res: { data: any; error: RpcErr };
  try { res = await rpc("delivery_invoice_lines", { p_source_id: id, p_owner: owner === true }); }
  catch { return { status: 500, body: { error: "Couldn't load this delivery." } }; }
  if (res.error) return { status: 500, body: { error: "Couldn't load this delivery." } };
  if (res.data === null || res.data === undefined || typeof res.data !== "object" || Array.isArray(res.data)) {
    return { status: 404, body: { error: "This delivery has no retail lines." } };
  }
  return { status: 200, body: shapeInvoice(res.data, owner === true) };
}
