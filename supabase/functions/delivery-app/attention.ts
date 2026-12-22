// v51 (17 Dec 2026, Claude): owner attention summary, read only.
//   GET /owner/attention  owner key only -> owner_attention() (migration 20270108_owner_attention).
// Five sections: claims, pricing, overdue, automations, unusual. Each is {state: ok | attention | unavailable, count, items}.
// v53 (21 Dec 2026, Claude): two more from migration 20270120: costs (supplier cost up, shelf price not changed) and
// cafe (monthly café margin review, 1st-7th of the month; "ok" with next_review the rest of the month).
// "unavailable" means the source could not be read: the page must never show it as all clear.
// The owner check is made here as well as by index.ts, before any database call.
import type { Rpc } from "./recent.ts";

type Out = { status: number; body: unknown };
export const ATTENTION_ROUTE = "/owner/attention";
export const ATTENTION_SECTIONS = ["claims", "pricing", "overdue", "automations", "unusual", "costs", "cafe"] as const;

// Only real numbers count: Number(null) is 0, which would turn a missing count into "all clear".
const num = (v: unknown) => typeof v === "number" && Number.isFinite(v) ? v
  : typeof v === "string" && v.trim() !== "" && Number.isFinite(Number(v)) ? Number(v) : null;
const str = (v: unknown, max: number) => typeof v === "string" ? v.slice(0, max) : null;

function item(x: any) {
  const out: Record<string, unknown> = {
    what: str(x?.what, 80), detail: str(x?.detail, 140), supplier: str(x?.supplier, 80), kind: str(x?.kind, 20), age_days: num(x?.age_days),
  };
  // Drill-through ids only where the page has a screen for them (an overdue staff job's delivery).
  if (typeof x?.source_id === "string" && num(x?.id) !== null) { out.source_id = x.source_id.slice(0, 120); out.id = num(x.id); }
  return out;
}

export function shapeSection(s: any) {
  let state = s?.state === "ok" || s?.state === "attention" ? s.state : "unavailable";
  const count = num(s?.count), items = Array.isArray(s?.items) ? s.items : null;
  // "ok" must say exactly 0 with an empty list; anything else malformed is "unavailable", never clear.
  if (state === "ok" && (count !== 0 || items === null || items.length > 0)) state = "unavailable";
  if (state === "unavailable") return { state, count: null, items: [] };
  const out: Record<string, unknown> = {
    state, count: count !== null && count >= 0 ? Math.round(count) : null, items: (items ?? []).slice(0, 5).map(item),
  };
  if ("engine_pending_over_3_days" in (s ?? {})) {
    const e = num(s.engine_pending_over_3_days);
    if (e === null) return { state: "unavailable", count: null, items: [] };   // half a pricing answer is not an answer
    if (e > 0 && state === "ok") { out.state = "attention"; }
    out.engine_pending_over_3_days = e;
  }
  if ("sales_checked" in (s ?? {})) out.sales_checked = s.sales_checked === true;
  if (typeof s?.next_review === "string" && /^\d{4}-\d{2}-\d{2}$/.test(s.next_review)) out.next_review = s.next_review;
  return out;
}

export async function attentionRoute(rpc: Rpc, method: string, path: string, owner: boolean): Promise<Out | null> {
  if (path !== ATTENTION_ROUTE) return null;
  if (!owner) return { status: 403, body: { error: "owner only" } };
  if (method !== "GET") return { status: 405, body: { error: "GET only" } };
  let r: { data: any; error: any };
  try { r = await rpc("owner_attention", {}); }
  catch { return { status: 503, body: { error: "Couldn't check what needs attention. Try again." } }; }
  if (r.error || !r.data || typeof r.data !== "object" || r.data.ok !== true) {
    const missing = r.error?.code === "PGRST202";
    return { status: 503, body: { error: missing ? "Attention summary isn't set up yet." : "Couldn't check what needs attention. Try again." } };
  }
  const body: Record<string, unknown> = { ok: true, as_of: str(r.data.as_of, 40) };
  for (const k of ATTENTION_SECTIONS) body[k] = shapeSection(r.data[k]);
  return { status: 200, body };
}
