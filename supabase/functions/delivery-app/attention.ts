// v51 (17 Dec 2026, Claude): owner attention summary, read only.
//   GET /owner/attention  owner key only -> owner_attention() (migration 20270108_owner_attention).
// Five sections: claims, pricing, overdue, automations, unusual. Each is {state: ok | attention | unavailable, count, items}.
// "unavailable" means the source could not be read: the page must never show it as all clear.
// The owner check is made here as well as by index.ts, before any database call.
import type { Rpc } from "./recent.ts";

type Out = { status: number; body: unknown };
export const ATTENTION_ROUTE = "/owner/attention";
export const ATTENTION_SECTIONS = ["claims", "pricing", "overdue", "automations", "unusual"] as const;

const num = (v: unknown) => { const n = Number(v); return v !== null && v !== "" && v !== undefined && Number.isFinite(n) ? n : null; };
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
  const state = s?.state === "ok" || s?.state === "attention" ? s.state : "unavailable";
  if (state === "unavailable") return { state, count: null, items: [] };
  const out: Record<string, unknown> = {
    state, count: num(s?.count) ?? 0, items: (Array.isArray(s?.items) ? s.items : []).slice(0, 5).map(item),
  };
  if ("engine_pending_over_3_days" in (s ?? {})) out.engine_pending_over_3_days = num(s.engine_pending_over_3_days) ?? 0;
  if ("sales_checked" in (s ?? {})) out.sales_checked = s.sales_checked === true;
  return out;
}

export async function attentionRoute(rpc: Rpc, method: string, path: string, owner: boolean): Promise<Out | null> {
  if (path !== ATTENTION_ROUTE) return null;
  if (!owner) return { status: 403, body: { error: "owner only" } };
  if (method !== "GET") return { status: 405, body: { error: "GET only" } };
  let r: { data: any; error: any };
  try { r = await rpc("owner_attention", {}); }
  catch { return { status: 503, body: { error: "Couldn't check what needs attention. Try again." } }; }
  if (r.error || !r.data || r.data.ok !== true) {
    const missing = r.error?.code === "PGRST202";
    return { status: 503, body: { error: missing ? "Attention summary isn't set up yet." : "Couldn't check what needs attention. Try again." } };
  }
  const body: Record<string, unknown> = { ok: true, as_of: str(r.data.as_of, 40) };
  for (const k of ATTENTION_SECTIONS) body[k] = shapeSection(r.data[k]);
  return { status: 200, body };
}
