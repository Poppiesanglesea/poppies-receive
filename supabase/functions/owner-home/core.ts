// Everything owner-home does, with the database and the clock passed in, so it can be tested without either.
// GET  /who            is this still the owner?
// GET  /<panel>        one panel each, so one that fails leaves the rest standing
// POST /act            { op_id, action, body }: the only way to change anything (public.owner_home_act checks for stale screens)
import { ConfigUnavailable, whoFromHeaders } from "./auth.ts";
import { addDays, dayView, melbourneDate, withMail } from "./days.mjs";
import { compare, tally } from "./match.js";

export type RpcErr = { message?: string } | null;
// deno-lint-ignore no-explicit-any
type Any = any;
export type Rpc = (fn: string, args: Record<string, unknown>) => Promise<{ data: Any; error: RpcErr }>;
export type Out = { status: number; body: unknown };

export const PANELS = ["decisions", "requests", "deliveries", "email", "today", "team", "performance", "settings"];
export const ACTIONS = ["shop_request", "kitchen_request", "question", "note_done", "mail_seen", "job_add", "job_stop", "schedule", "device", "staff", "waste", "playlist"];
export const MAIL_STALE_MS = 3 * 3600_000;   // the kitchen app's own limit
const DAYS_AHEAD = 14;
const UUID = /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i;
const isObj = (b: unknown): b is Record<string, unknown> => !!b && typeof b === "object" && !Array.isArray(b);
const UNSURE = { ok: false, code: "uncertain", error: "No clear answer, so this may or may not have saved. Tap Try again. It can't save twice." };

class Failed extends Error {}

export async function handle(rpc: Rpc, cfg: (k: string) => Promise<string>, method: string, path: string, headers: { get(n: string): string | null },
                             readBody: () => Promise<unknown>, now: () => Date = () => new Date()): Promise<Out> {
  try {
    // The owner key is looked at first, and it is the only thing that counts. Any other header is ignored.
    const who = await whoFromHeaders({ get: (n) => n === "x-owner-key" ? headers.get(n) : null }, cfg);
    if (!who.owner) return { status: 403, body: { ok: false, code: "not_owner", error: "Only Josh's own devices can open this." } };
    if (path === "/who") return method === "GET" ? { status: 200, body: { ok: true, owner: true } } : { status: 405, body: { error: "GET only" } };
    if (path === "/act") return method === "POST" ? await act(rpc, readBody, now()) : { status: 405, body: { error: "POST only" } };
    const panel = path.slice(1);
    if (!PANELS.includes(panel)) return { status: 404, body: { error: "not found" } };
    if (method !== "GET") return { status: 405, body: { error: "GET only" } };
    return { status: 200, body: { ok: true, as_of: now().toISOString(), ...await READ[panel](rpc, now()) } };
  } catch (e) {
    if (e instanceof ConfigUnavailable) return { status: 503, body: { ok: false, code: "busy", error: "Can't check owner access right now. Wait a moment and try again." } };
    return { status: 503, body: { ok: false, code: "failed", error: "This part couldn't load." } };   // never the reason: it can hold data
  }
}

async function read(rpc: Rpc, panel: string, now: Date): Promise<Any> {
  const { data, error } = await rpc("owner_home_" + panel, { p_now: now.toISOString() });
  if (error || !isObj(data)) throw new Failed(panel);
  return data;
}

// The days ahead, worked out by the kitchen app's own code from the same schedule and emails.
export function daysAhead(raw: Any, now: Date, count = DAYS_AHEAD) {
  if (!raw.schedule) return null;
  const today = melbourneDate(now);
  const orders = raw.mail.map((m: Any) => ({ ...m, sent_at: Date.parse(m.sent_at) }));
  const doc = withMail(raw.schedule.doc, orders);
  return Array.from({ length: count }, (_, i) => {
    const day = dayView(doc, addDays(today, i), today);
    return { ...day, all: tally(day), kitchen: tally(day, "Kitchen"), cafe: tally(day, "Café") };
  });
}
const mailStale = (at: string | null, now: Date) => !at || now.getTime() - Date.parse(at) > MAIL_STALE_MS;
const same = (a: Any, b: Any) => a.length === b.length && a.every((l: Any) => b.some((x: Any) => x.item === l.item && x.qty === l.qty));

const READ: Record<string, (rpc: Rpc, now: Date) => Promise<Record<string, unknown>>> = {
  async decisions(rpc, now) {
    const [d, del] = await Promise.all([read(rpc, "decisions", now), read(rpc, "deliveries", now).catch(() => null)]);
    let days: Any = null, unread: Any = null;
    try {
      const view = del && daysAhead(del, now, 8);
      if (view) days = { count: view.reduce((n: number, v: Any) => n + v.all.check, 0), first: view.find((v: Any) => v.all.check)?.date ?? null };
      if (del) unread = { count: mailStale(del.mail_ok_at, now) ? 1 : 0, last: del.mail_ok_at };
    } catch { /* stays null: shown as couldn't check */ }
    return { counts: { ...d, days, unread } };
  },
  async requests(rpc, now) {
    const { shop, kitchen } = await read(rpc, "requests", now);
    // The same thing asked for on both lists is pointed out, never merged and never added up.
    const twin = (name: string, list: Any[]) => list.find((x) => compare(name, x) === "same") ?? null;
    const open = kitchen.filter((k: Any) => k.status === "open");
    return {
      shop: shop.map((s: Any) => ({ ...s, twin: twin(s.name ?? "", open.map((k: Any) => k.item)) })),
      kitchen: kitchen.map((k: Any) => ({ ...k, twin: k.status === "open" ? twin(k.item, shop.map((s: Any) => s.name ?? "")) : null })),
    };
  },
  async deliveries(rpc, now) {
    const raw = await read(rpc, "deliveries", now), doc = raw.schedule?.doc;
    const known: string[] = doc?.suppliers ?? [];
    return {
      today: melbourneDate(now), schedule: raw.schedule && { id: raw.schedule.id, loaded_at: raw.schedule.loaded_at },
      mail_ok_at: raw.mail_ok_at, mail_stale: mailStale(raw.mail_ok_at, now), days: daysAhead(raw, now),
      standing: (doc?.standing ?? []).map((r: Any) => ({ supplier: r.supplier, days: r.days, every_weeks: r.every_weeks ?? 1, start: r.start, end: r.end ?? null,
        basis: r.basis ?? null, checked_on: r.checked_on ?? null, lines: r.lines })),
      not_known: doc?.not_known ?? [],
      // The same supplier in both calendars is shown from the kitchen's, which has been checked. A name that is only alike
      // ("Baker" and "Baker South") could be someone else, so it stays, and says what it's like.
      shop: raw.shop.filter((s: Any) => !known.some((k) => compare(k, s.supplier) === "same"))
        .map((s: Any) => ({ ...s, like: known.filter((k) => compare(k, s.supplier) === "similar") })),
    };
  },
  async email(rpc, now) {
    const raw = await read(rpc, "email", now);
    const orders = raw.orders.map((o: Any) => {
      // the email this one replaced, if any: same supplier, same day, sent before
      const before = raw.orders.filter((p: Any) => p.id !== o.id && p.supplier === o.supplier && p.date === o.date && Date.parse(p.sent_at) < Date.parse(o.sent_at))[0];
      const newer = raw.orders.some((p: Any) => p.supplier === o.supplier && p.date === o.date && Date.parse(p.sent_at) > Date.parse(o.sent_at));
      const changed = before && !same(o.lines, before.lines) ? [
        ...o.lines.flatMap((l: Any) => { const b = before.lines.find((x: Any) => x.item === l.item); return !b ? [{ item: l.item, from: null, to: l.qty }] : b.qty !== l.qty ? [{ item: l.item, from: b.qty, to: l.qty }] : []; }),
        ...before.lines.filter((b: Any) => !o.lines.some((l: Any) => l.item === b.item)).map((b: Any) => ({ item: b.item, from: b.qty, to: null })),
      ] : null;
      return { ...o, replaced: newer, repeat: !!before && !changed, changed };
    });
    return { ok_at: raw.ok_at, last: raw.last, stale: mailStale(raw.ok_at, now), review: raw.review, orders };
  },
  today: (rpc, now) => read(rpc, "today", now),
  team: (rpc, now) => read(rpc, "team", now),
  performance: (rpc, now) => read(rpc, "performance", now),
  settings: (rpc, now) => read(rpc, "settings", now),
};

async function act(rpc: Rpc, readBody: () => Promise<unknown>, now: Date): Promise<Out> {
  const b = await readBody().catch(() => null);
  if (!isObj(b) || typeof b.op_id !== "string" || !UUID.test(b.op_id) || !ACTIONS.includes(String(b.action)) || !isObj(b.body) || JSON.stringify(b.body).length > 6000)
    return { status: 400, body: { ok: false, code: "invalid", error: "That can't be saved. Check the details and try again." } };
  let res: { data: Any; error: RpcErr };
  try { res = await rpc("owner_home_act", { p_op: b.op_id.toLowerCase(), p_action: b.action, p_body: b.body, p_now: now.toISOString() }); }
  catch { return { status: 503, body: UNSURE }; }
  const http = Number(res.data?.http);
  if (res.error || ![200, 400, 403, 404, 409].includes(http) || !isObj(res.data.body)) return { status: 503, body: UNSURE };
  // 403 here would look like lost access to the page, so a refused save is a 409
  return { status: http === 403 ? 409 : http, body: res.data.body };
}
