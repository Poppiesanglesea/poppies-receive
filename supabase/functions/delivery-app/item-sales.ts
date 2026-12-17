// v50 (17 Dec 2026, Claude): item sales for one product, read only.
//   GET /owner/item-sales/:stock_item_id  owner key only -> units AND money (cents) from item_sales(id, true).
// The staff, units-only look-up Josh approved for after the 29 Dec Help pilot review will call item_sales(id, false);
// shapeItemSales(…, false) also drops every money key, so a staff caller can never pass money through.
// Needs migration 20270105_item_sales (before it, this route answers 503 "Item sales aren't set up yet").
// The rpc adapter is awaited directly: the Supabase query builder is thenable but has no .catch().
import type { Rpc } from "./recent.ts";

type Out = { status: number; body: unknown };
export const ITEM_SALES_ROUTE = /^\/owner\/item-sales\/(\d{1,12})$/;

const num = (v: unknown) => { const n = Number(v); return v !== null && v !== "" && Number.isFinite(n) ? n : null; };
const int = (v: unknown) => { const n = num(v); return n === null ? 0 : Math.round(n); };
const str = (v: unknown, max: number) => typeof v === "string" ? v.slice(0, max) : null;
const day = (v: unknown) => typeof v === "string" && /^\d{4}-\d{2}-\d{2}$/.test(v) ? v : null;

function fig(f: any, money: boolean) {
  const out: Record<string, unknown> = { from: day(f?.from), to: day(f?.to), units: num(f?.units) ?? 0 };
  if (money) {
    out.orders = int(f?.orders);
    out.gross_cents = int(f?.gross_cents); out.discount_cents = int(f?.discount_cents);
    out.net_cents = int(f?.net_cents); out.gst_cents = int(f?.gst_cents);
  }
  return out;
}

export function shapeItemSales(d: any, money: boolean) {
  const base = { stock_item_id: num(d?.stock_item_id), name: str(d?.name, 200), linked: d?.linked === true, money };
  if (!base.linked) return { ok: true, ...base };
  const list = (v: unknown) => Array.isArray(v) ? v : [];
  return {
    ok: true, ...base,
    today: day(d?.today), data_to: str(d?.data_to, 40), variations: int(d?.variations), refunds_included: false,
    last_7: fig(d?.last_7, money), last_28: fig(d?.last_28, money),
    weeks: list(d?.weeks).slice(0, 8).map((w) => fig(w, money)),
    by_size: list(d?.by_size).slice(0, 20).map((s: any) => ({ size: str(s?.size, 80), ...fig(s, money) })),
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
