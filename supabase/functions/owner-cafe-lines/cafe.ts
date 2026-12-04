// Café waiting lines, owner key only (owner-cafe-lines v1, 4 Dec 2026, Josh: "Make a spot for cafe items in app ... just for my app,
// not the staff iPad"). Staff never reach these routes: index.ts refuses anything without the owner key first.
// GET  /owner/cafe-lines                       list (read-only)
// GET  /owner/cafe-lines/suggest?ids=1,2,3     suggested café items for one invoice's lines (read-only, max 40)
// GET  /owner/cafe-lines/:id/search?q=         café stock items (read-only)
// POST /owner/cafe-lines/:id/preview           {stock_item_id, count_per_invoice_unit, match_text?} -> dry run + warnings
// POST /owner/cafe-lines/:id/map               {op_id, stock_item_id, count_per_invoice_unit, match_text?} -> books
// POST /owner/cafe-lines/:id/not-stock         {op_id, reason, ignore_future?}
// The database functions (cafe_lines_owner_01) are the only writers and the authority on every check. A transport error
// does not prove nothing was saved, so it is reported as "uncertain"; re-sending the same op_id replays the stored result.
export type RpcErr = { code?: string; message?: string } | null;
// deno-lint-ignore no-explicit-any
export type Rpc = (fn: string, args: Record<string, unknown>) => Promise<{ data: any; error: RpcErr }>;
type Out = { status: number; body: unknown };

const UUID = /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i;
export const CAFE_ROUTE = /^\/owner\/cafe-lines(?:\/(\d{1,12})\/(search|preview|map|not-stock)|\/(suggest))?$/;
export const CAFE_UNCERTAIN = { ok: false, code: "uncertain", retry: true,
  error: "The app couldn't confirm whether this was saved. Tap it again — it won't be booked twice." };

// deno-lint-ignore no-explicit-any
async function call(rpc: Rpc, fn: string, args: Record<string, unknown>): Promise<{ data: any; error: RpcErr }> {
  try { return await rpc(fn, args); } catch (e) { return { data: null, error: { message: String((e as Error)?.message ?? e) } }; }
}

function mapBody(b: Record<string, unknown>): { body: Record<string, unknown> | null; error: string | null } {
  const item = b.stock_item_id;
  if (!(Number.isSafeInteger(item) && (item as number) > 0)) return { body: null, error: "Pick the item." };
  const n = typeof b.count_per_invoice_unit === "string" ? Number(b.count_per_invoice_unit) : b.count_per_invoice_unit;
  if (typeof n !== "number" || !Number.isFinite(n) || n <= 0 || n > 100000) return { body: null, error: "Enter how much is in one invoice unit." };
  const mt = typeof b.match_text === "string" ? b.match_text.trim().slice(0, 200) : "";
  return { body: { stock_item_id: item, count_per_invoice_unit: Math.round(n * 10000) / 10000, ...(mt ? { match_text: mt } : {}) }, error: null };
}

export async function cafeOwnerRoute(rpc: Rpc, method: string, path: string, url: URL, readBody: () => Promise<unknown>): Promise<Out | null> {
  const m = path.match(CAFE_ROUTE);
  if (!m) return null;
  if (m[3] === "suggest") {
    if (method !== "GET") return { status: 405, body: { error: "GET only" } };
    const ids = (url.searchParams.get("ids") ?? "").split(",").map((x) => Number(x)).filter((x) => Number.isSafeInteger(x) && x > 0).slice(0, 40);
    if (!ids.length) return { status: 200, body: {} };
    const { data, error } = await call(rpc, "delivery_cafe_suggest", { p_ids: ids });
    if (error) return { status: 500, body: { error: "Couldn't load suggestions." } };
    return { status: 200, body: data && typeof data === "object" && !Array.isArray(data) ? data : {} };
  }
  if (!m[1]) {
    if (method !== "GET") return { status: 405, body: { error: "GET only" } };
    const { data, error } = await call(rpc, "delivery_cafe_lines_list", {});
    if (error) return { status: 500, body: { error: "Couldn't load café lines." } };
    return { status: 200, body: { cards: data?.cards ?? [] } };
  }
  const id = Number(m[1]);
  if (m[2] === "search") {
    if (method !== "GET") return { status: 405, body: { error: "GET only" } };
    const { data, error } = await call(rpc, "delivery_cafe_search", { p_unmatched_id: id, p_q: (url.searchParams.get("q") ?? "").slice(0, 60) });
    if (error) return { status: 500, body: { error: "Search isn't working right now." } };
    if (data === null || data === undefined) return { status: 404, body: { ok: false, code: "not_found", error: "This line is no longer waiting." } };
    return { status: 200, body: Array.isArray(data) ? data : [] };
  }
  if (method !== "POST") return { status: 405, body: { error: "POST only" } };
  const raw = await readBody().catch(() => null);
  if (!raw || typeof raw !== "object" || Array.isArray(raw)) return { status: 400, body: { ok: false, code: "invalid", error: "Bad request." } };
  const b = raw as Record<string, unknown>;
  if (JSON.stringify(b).length > 4000) return { status: 400, body: { ok: false, code: "invalid", error: "Too much text." } };

  if (m[2] === "preview") {
    const p = mapBody(b);
    if (p.error) return { status: 400, body: { ok: false, code: "invalid", error: p.error } };
    const { data, error } = await call(rpc, "delivery_cafe_preview", { p_unmatched_id: id, p_body: p.body });
    if (error) return { status: 500, body: { ok: false, error: "Couldn't check that. Try again." } };
    return { status: data?.ok ? 200 : data?.code === "not_found" ? 404 : 400, body: data };
  }

  const op = typeof b.op_id === "string" && UUID.test(b.op_id) ? b.op_id.toLowerCase() : null;
  if (!op) return { status: 400, body: { ok: false, code: "invalid", error: "Missing op_id." } };
  let action: string, body: Record<string, unknown>;
  if (m[2] === "map") {
    const p = mapBody(b);
    if (p.error) return { status: 400, body: { ok: false, code: "invalid", error: p.error } };
    action = "map"; body = p.body!;
  } else {
    const reason = typeof b.reason === "string" ? b.reason.trim().slice(0, 200) : "";
    if (!reason) return { status: 400, body: { ok: false, code: "invalid", error: "Say why it isn't stock (e.g. freight, service)." } };
    action = "not_stock"; body = { reason, ignore_future: b.ignore_future === true };
  }
  const { data, error } = await call(rpc, "delivery_cafe_answer", { p_unmatched_id: id, p_action: action, p_body: body, p_op_id: op, p_by: "Josh" });
  if (error) return { status: 503, body: CAFE_UNCERTAIN };
  return { status: data?.ok ? 200 : data?.code === "not_found" ? 404 : 400, body: data };
}
