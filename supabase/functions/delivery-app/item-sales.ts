// v50 (17 Dec 2026, Claude): item sales for one product, read only.
//   GET /owner/item-sales/:stock_item_id  owner key only -> units AND money (cents) from item_sales(id, true).
// The staff, units-only look-up Josh approved for after the 29 Dec Help pilot review will call item_sales(id, false);
// shapeItemSales(…, false) also drops every money key and the estimate, so a staff caller can never pass them through.
// Needs migration 20270105_item_sales (before it, this route answers 503 "Item sales aren't set up yet").
// The rpc adapter is awaited directly: the Supabase query builder is thenable but has no .catch().
// v51 (17 Dec 2026, Claude): migration 20270107 adds coverage (last good Square poll, not fetch time), history notes,
//   weekly average and change, "no data" weeks (units null, never 0), discontinued sizes, and an advisory estimate.
//   Against the v1 SQL the new keys are simply absent and the page says coverage is unknown.
import type { Rpc } from "./recent.ts";

type Out = { status: number; body: unknown };
export const ITEM_SALES_ROUTE = /^\/owner\/item-sales\/(\d{1,12})$/;

// Only real numbers (or numeric strings) count. null, "", true, NaN and missing stay null: Number(null) would be 0.
const num = (v: unknown) => {
  if (typeof v === "number") return Number.isFinite(v) ? v : null;
  if (typeof v === "string" && v.trim() !== "") { const n = Number(v); return Number.isFinite(n) ? n : null; }
  return null;
};
const cnt = (v: unknown) => { const n = num(v); return n === null ? null : Math.round(n); };   // missing stays missing
const int = (v: unknown) => cnt(v) ?? 0;   // only for counts whose absence really means none (history notes)
const str = (v: unknown, max: number) => typeof v === "string" ? v.slice(0, max) : null;
const day = (v: unknown) => typeof v === "string" && /^\d{4}-\d{2}-\d{2}$/.test(v) ? v : null;

const bool = (v: unknown) => v === true;
const REASONS = new Set(["purchase_only", "stock_unreliable", "units_unknown", "history_short", "coverage_not_ok",
  "no_recent_sales", "supplier_unknown", "schedule_unconfirmed", "manual_fresh", "relinked_sizes", "lead_time_unknown",
  "category_unknown", "estimate_unchecked"]);

function fig(f: any, money: boolean) {
  // A week before the first Square sale on record is "no data": units stay null so the page never shows a false 0.
  if (f?.no_data === true) return { from: day(f?.from), to: day(f?.to), units: null, no_data: true };
  // A missing or malformed period is "missing", never 0 units or $0.
  if (!f || typeof f !== "object" || num(f.units) === null) {
    const out: Record<string, unknown> = { from: day(f?.from), to: day(f?.to), units: null, missing: true };
    if (money) Object.assign(out, { orders: null, gross_cents: null, discount_cents: null, net_cents: null, gst_cents: null });
    return out;
  }
  const out: Record<string, unknown> = { from: day(f.from), to: day(f.to), units: num(f.units) };
  if (f && "partial_history" in f) out.partial_history = bool(f.partial_history);
  if (money) {
    out.orders = cnt(f.orders);
    out.gross_cents = cnt(f.gross_cents); out.discount_cents = cnt(f.discount_cents);
    out.net_cents = cnt(f.net_cents); out.gst_cents = cnt(f.gst_cents);
  }
  return out;
}

export function shapeItemSales(d: any, money: boolean) {
  const base = { stock_item_id: num(d?.stock_item_id), name: str(d?.name, 200), linked: d?.linked === true, money };
  if (!base.linked) return { ok: true, ...base };
  const list = (v: unknown) => Array.isArray(v) ? v : [];
  const cov = ["ok", "stale", "unknown"].includes(d?.coverage) ? d.coverage : "unknown";
  const h = d?.history;
  const out: Record<string, unknown> = {
    ok: true, ...base,
    today: day(d?.today), data_to: str(d?.covered_to ?? d?.data_to, 40), coverage: cov,
    today_included: cov !== "unknown" && bool(d?.today_included), data_from: day(d?.data_from),
    variations: cnt(d?.variations), refunds_included: false,
    history: h && typeof h === "object" ? {
      live_sizes: int(h.live_sizes), discontinued_included: int(h.discontinued_included),
      relinked_excluded: int(h.relinked_excluded), incomplete: bool(h.incomplete),
    } : null,
    last_7: fig(d?.last_7, money), last_28: fig(d?.last_28, money),
    product_first_sale: day(d?.product_first_sale), comparison_available: d?.comparison_available === true,
    avg_weekly_units: num(d?.avg_weekly_units),
    // A comparison is only passed on when the SQL says both 4-week periods are this product's real history.
    prev_avg_weekly_units: d?.comparison_available === true ? num(d?.prev_avg_weekly_units) : null,
    change_pct: d?.comparison_available === true && num(d?.prev_avg_weekly_units) !== null ? num(d?.change_pct) : null,
    weeks: list(d?.weeks).slice(0, 8).map((w) => fig(w, money)),
    by_size: list(d?.by_size).slice(0, 20).map((s: any) => ({ size: str(s?.size, 80), discontinued: bool(s?.discontinued), ...fig(s, money) })),
  };
  if (money) out.estimate = shapeEstimate(d?.estimate);
  return out;
}

// Advisory only: it never orders, changes stock or prices. Numbers are kept only when the SQL gave no reason against them.
function shapeEstimate(e: any) {
  if (!e || typeof e !== "object") return null;
  // A reason this build doesn't know (or a malformed list) still blocks the numbers: it becomes "estimate_unchecked".
  const raw = Array.isArray(e.reasons) ? e.reasons : null;
  const reasons = raw === null ? ["estimate_unchecked"]
    : [...new Set(raw.map((r: unknown) => typeof r === "string" && REASONS.has(r) ? r : "estimate_unchecked"))].slice(0, 12) as string[];
  const daysOk = e.days_left_available === true && num(e.days_left) !== null && num(e.daily_units) !== null && num(e.on_hand) !== null;
  const orderOk = daysOk && e.order_available === true && reasons.length === 0 && num(e.suggested_qty) !== null
    && day(e.next_delivery) !== null && day(e.covers_to) !== null;
  return {
    advisory: true, reasons, days_left_available: daysOk, order_available: orderOk,
    unit: str(e.unit, 30), on_hand: num(e.on_hand), daily_units: daysOk ? num(e.daily_units) : null,
    days_left: daysOk ? num(e.days_left) : null, supplier: str(e.supplier, 120),
    next_delivery: orderOk ? day(e.next_delivery) : null, covers_to: orderOk ? day(e.covers_to) : null,
    suggested_qty: orderOk ? num(e.suggested_qty) : null,
  };
}

export async function itemSalesRoute(rpc: Rpc, method: string, path: string, owner: boolean): Promise<Out | null> {
  const m = path.match(ITEM_SALES_ROUTE);
  if (!m) return null;
  if (!owner) return { status: 403, body: { error: "owner only" } };
  if (method !== "GET") return { status: 405, body: { error: "GET only" } };
  let r: { data: any; error: any };
  try { r = await rpc("item_sales", { p_stock_item_id: Number(m[1]), p_money: true }); }
  catch { return { status: 503, body: { error: "Couldn't load item sales. Try again." } }; }
  if (r.error) {
    const missing = r.error?.code === "PGRST202" || /item_sales/.test(String(r.error?.message ?? "")) && /not find|does not exist/i.test(String(r.error?.message ?? ""));
    return { status: 503, body: { error: missing ? "Item sales aren't set up yet." : "Couldn't load item sales. Try again." } };
  }
  const d = r.data;
  if (!d || d.ok !== true) {
    if (d?.reason === "not_found") return { status: 404, body: { error: "No such product." } };
    return { status: 503, body: { error: "Couldn't load item sales. Try again." } };
  }
  return { status: 200, body: shapeItemSales(d, true) };
}
