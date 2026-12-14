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

// v42 (14 Dec 2026, guided shifts): GET /product-history/:stock_item_id -> delivery_product_history(id, owner).
// One call instead of reading every recent invoice: booked deliveries of the item (last 90 days, max 30) and its
// shelf-tag changes (last 90 days, max 20). Rebuilt from an allowlist: costs only when owner; never hold/cost notes.
export const PRODUCT_HISTORY_ROUTE = /^\/product-history\/(\d{1,12})$/;
const TAG_STATUSES = ["open", "done", "kept", "superseded"];
export function shapeHistory(data: any, owner: boolean) {
  const deliveries = (Array.isArray(data?.deliveries) ? data.deliveries : []).slice(0, 30).map((d: any) => {
    const row: Record<string, unknown> = {
      source_id: str(d?.source_id, 120), supplier: str(d?.supplier, 200), invoice_number: str(d?.invoice_number, 60),
      invoice_date: date(d?.invoice_date), description: str(d?.description, 300), qty: num(d?.qty), unit: str(d?.unit, 40),
    };
    if (owner) { row.unit_price_ex_gst = num(d?.unit_price_ex_gst); row.line_total_ex_gst = num(d?.line_total_ex_gst); }
    return row;
  });
  const shelf_changes = (Array.isArray(data?.shelf_changes) ? data.shelf_changes : []).slice(0, 20).map((t: any) => ({
    at: str(t?.at, 40), old: num(t?.old), new: num(t?.new), per: str(t?.per, 40),
    status: TAG_STATUSES.includes(t?.status) ? t.status : "done", done_by: str(t?.done_by, 40), done_at: str(t?.done_at, 40),
  }));
  return { stock_item_id: num(data?.stock_item_id), name: str(data?.name, 200), department: str(data?.department, 40),
    since: date(data?.since), owner, deliveries, shelf_changes, open_jobs: num(data?.open_jobs) ?? 0 };
}
export async function productHistoryRoute(rpc: Rpc, method: string, path: string, owner: boolean): Promise<Out | null> {
  const m = path.match(PRODUCT_HISTORY_ROUTE);
  if (!m) return null;
  if (method !== "GET") return { status: 405, body: { error: "GET only" } };
  let res: { data: any; error: RpcErr };
  try { res = await rpc("delivery_product_history", { p_stock_item_id: Number(m[1]), p_owner: owner === true }); }
  catch { return { status: 500, body: { error: "Couldn't load this product's history." } }; }
  if (res.error) return { status: 500, body: { error: "Couldn't load this product's history." } };
  if (!res.data || typeof res.data !== "object" || Array.isArray(res.data)) return { status: 404, body: { error: "Product not found." } };
  return { status: 200, body: shapeHistory(res.data, owner === true) };
}

// Old staff jobs for Josh (v42, 14 Dec 2026). GET /owner/aged-jobs[?days=N] (owner key only; index.ts checks before
// calling) -> delivery_aged_jobs(days, now). Open shelf-tag and count jobs at least N Melbourne days old (default 4,
// allowed 0-30), oldest first. Price holds are never listed. No cost fields; errors never include database messages.
const KINDS = ["tag", "count"];
export function shapeAgedJobs(data: any) {
  const jobs = (Array.isArray(data?.jobs) ? data.jobs : []).filter((j: any) => KINDS.includes(j?.kind)).map((j: any) => ({
    id: num(j?.id), kind: j.kind, supplier: str(j?.supplier, 200), invoice_number: str(j?.invoice_number, 60),
    invoice_date: date(j?.invoice_date), source_id: str(j?.source_id, 120), stock_item_id: num(j?.stock_item_id),
    name: str(j?.name, 200), old: num(j?.old), new: num(j?.new), per: str(j?.per, 20), age_days: num(j?.age_days),
  }));
  return { days: num(data?.days) ?? 4, total: num(data?.total) ?? jobs.length, jobs };
}
export async function agedJobsRoute(rpc: Rpc, method: string, path: string, params: URLSearchParams, owner: boolean): Promise<Out | null> {
  if (path !== "/owner/aged-jobs") return null;
  if (!owner) return { status: 403, body: { error: "owner only" } };
  if (method !== "GET") return { status: 405, body: { error: "GET only" } };
  const raw = params.get("days");
  const days = raw === null || raw === "" ? 4 : Number(raw);
  if (!Number.isInteger(days) || days < 0 || days > 30) return { status: 400, body: { error: "days must be 0 to 30" } };
  const { data, error } = await rpc("delivery_aged_jobs", { p_days: days });
  if (error || !data) return { status: 503, body: { error: "Could not check old jobs." } };
  return { status: 200, body: shapeAgedJobs(data) };
}
