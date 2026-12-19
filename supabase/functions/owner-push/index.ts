// owner-push — Poppie's Anglesea "New stock" app, 19 Dec 2026 (Claude, Josh's ask).
// Web Push alerts to Josh's iPhone (the home-screen app). Three kinds only, queued by the database
// (db/migrations/20270116_owner_push.sql): a new product waiting on his price, an Ask Josh question from staff,
// and an "alert" from the morning health check. Nothing else is pushed.
//   GET  /health                      -> { ok, build, ready }
//   GET  /key          (owner key)    -> { public_key }          VAPID public key for subscribing
//   GET  /status       (owner key)    -> { on, phones, last_sent }
//   POST /subscribe    (owner key)    { subscription: {endpoint, keys:{p256dh, auth}}, label }
//   POST /unsubscribe  (owner key)    { endpoint }
//   POST /test         (owner key)    queues a test alert and sends it now
//   POST /kinds        (owner key)    { kinds: [...] } which alerts Josh wants: new_product, ask_josh, health
//   POST /send         (x-poppies-push-key, from the database's 1-minute job) sends what is queued
// The shop iPad (device key only) is refused everything but /health. Separate so the live staff API is not redeployed.
import { createClient } from "jsr:@supabase/supabase-js@2";
import { ConfigUnavailable, makeCfg, whoFromHeaders } from "./auth.ts";
import { bytesToB64u, encryptPayload, pushEndpointOk, vapidAuth } from "./webpush.ts";

export const BUILD = "owner-push v1 2026-12-19";
const SB = createClient(Deno.env.get("SUPABASE_URL")!, Deno.env.get("SUPABASE_SERVICE_ROLE_KEY")!);
// Apple and Google want a contact in the VAPID token; the app's public address, no personal details.
const VAPID_SUB = "https://poppiesanglesea.github.io";
const CORS = {
  "Access-Control-Allow-Origin": "*",
  "Access-Control-Allow-Headers": "content-type, x-device-key, x-owner-key",
  "Access-Control-Allow-Methods": "GET, POST, OPTIONS",
};
const json = (b: unknown, s = 200) => new Response(JSON.stringify(b), { status: s, headers: { ...CORS, "Content-Type": "application/json" } });
const cfg = makeCfg(async (key) => {
  const { data, error } = await SB.from("app_config").select("value").eq("key", key).maybeSingle();
  return { value: data?.value ?? null, error };
});
// Keys live only in Vault (migration 20270116_owner_push). The VAPID pair is made here on first use, so no key is ever
// typed, pasted or set by hand.
let VAPID: { public: string; private: string } | null = null;
async function vapid() {
  if (VAPID) return VAPID;
  let { data, error } = await SB.rpc("owner_push_vapid", {});
  if (error) throw error;
  if (!data) {
    const kp = await crypto.subtle.generateKey({ name: "ECDSA", namedCurve: "P-256" }, true, ["sign", "verify"]) as CryptoKeyPair;
    const pub = bytesToB64u(new Uint8Array(await crypto.subtle.exportKey("raw", kp.publicKey)));
    const priv = (await crypto.subtle.exportKey("jwk", kp.privateKey)).d as string;
    ({ data, error } = await SB.rpc("owner_push_vapid", { p_new: { public: pub, private: priv } }));
    if (error) throw error;
  }
  if (typeof data?.public !== "string" || typeof data?.private !== "string") throw new Error("no VAPID key");
  return (VAPID = data);
}

const KINDS = ["new_product", "ask_josh", "health"];
type Sub = { id: number; endpoint: string; p256dh: string; auth: string };
type Msg = { id: number; kind: string; title: string; body: string; url: string | null; attempts: number };

// One message to one phone. "gone" = the phone unsubscribed or the app was removed (404/410): stop sending there.
async function pushOne(s: Sub, m: Msg): Promise<"ok" | "gone" | string> {
  const payload = new TextEncoder().encode(JSON.stringify({ title: m.title, body: m.body, url: m.url || "./", tag: `${m.kind}-${m.id}` }));
  const body = await encryptPayload(payload, s.p256dh, s.auth), v = await vapid();
  const r = await fetch(s.endpoint, {
    method: "POST",
    headers: { "Content-Type": "application/octet-stream", "Content-Encoding": "aes128gcm", TTL: "86400", Urgency: "high",
      Authorization: await vapidAuth(s.endpoint, v.public, v.private, VAPID_SUB) },
    body,
  });
  await r.body?.cancel().catch(() => {});
  if (r.status >= 200 && r.status < 300) return "ok";
  if (r.status === 404 || r.status === 410) return "gone";
  return `HTTP ${r.status}`;
}

// Sends every queued message (oldest first, at most 20 a run) to every active phone. A message is marked sent once
// at least one phone took it, or when no phone is set up (nothing to retry). Failures retry on the next run, 5 tries.
export async function sendQueued(only?: number) {
  let q = SB.from("owner_push_outbox").select("id, kind, title, body, url, attempts").is("sent_at", null).lt("attempts", 5).order("id").limit(20);
  if (only) q = q.eq("id", only);
  const { data: msgs, error } = await q;
  if (error) throw error;
  if (!msgs?.length) return { sent: 0, phones: 0 };
  const { data: subs, error: e2 } = await SB.from("owner_push_subscriptions").select("id, endpoint, p256dh, auth").is("disabled_at", null);
  if (e2) throw e2;
  let sent = 0;
  for (const m of msgs as Msg[]) {
    let ok = 0; const errs: string[] = [];
    for (const s of (subs ?? []) as Sub[]) {
      let res: string;
      try { res = await pushOne(s, m); } catch (e) { res = String((e as Error)?.message ?? e).slice(0, 120); }
      if (res === "ok") { ok++; await SB.from("owner_push_subscriptions").update({ last_ok_at: new Date().toISOString(), last_error: null }).eq("id", s.id); }
      else if (res === "gone") await SB.from("owner_push_subscriptions").update({ disabled_at: new Date().toISOString(), last_error: "gone" }).eq("id", s.id);
      else { errs.push(res); await SB.from("owner_push_subscriptions").update({ last_error: res }).eq("id", s.id); }
    }
    const done = ok > 0 || !(subs ?? []).length;
    await SB.from("owner_push_outbox").update({ attempts: m.attempts + 1, sent_at: done ? new Date().toISOString() : null, phones: ok,
      last_error: errs.length ? errs.join("; ").slice(0, 300) : (subs ?? []).length ? null : "no phone set up" }).eq("id", m.id);
    if (ok) sent++;
  }
  return { sent, phones: (subs ?? []).length };
}

Deno.serve(async (req) => {
  if (req.method === "OPTIONS") return new Response("ok", { headers: CORS });
  const path = new URL(req.url).pathname.replace(/^.*\/owner-push/, "") || "/";
  try {
    if (req.method === "GET" && path === "/health") return json({ ok: true, build: BUILD });
    if (req.method === "POST" && path === "/send") {
      const k = req.headers.get("x-poppies-push-key") ?? "";
      if (!/^[0-9a-f]{48}$/.test(k)) return json({ error: "forbidden" }, 403);
      const { data: ok, error } = await SB.rpc("owner_push_send_key_ok", { p_key: k });
      if (error) throw error;
      if (ok !== true) return json({ error: "forbidden" }, 403);
      return json(await sendQueued());
    }
    const w = await whoFromHeaders(req.headers, cfg);
    if (!w.owner) return json({ error: "Only Josh's phone can do this." }, 403);
    if (req.method === "GET" && path === "/key") return json({ public_key: (await vapid()).public });
    if (req.method === "GET" && path === "/status") {
      const [{ count }, last] = await Promise.all([
        SB.from("owner_push_subscriptions").select("id", { count: "exact", head: true }).is("disabled_at", null),
        SB.from("owner_push_outbox").select("sent_at").not("sent_at", "is", null).gt("phones", 0).order("sent_at", { ascending: false }).limit(1).maybeSingle(),
      ]);
      const sw = await SB.from("app_config").select("value").eq("key", "owner_push").maybeSingle();
      const kinds = await SB.from("app_config").select("value").eq("key", "owner_push_kinds").maybeSingle();
      return json({ on: sw.data?.value === "on", phones: count ?? 0, last_sent: last.data?.sent_at ?? null,
        kinds: String(kinds.data?.value ?? "").split(",").filter(k => KINDS.includes(k)) });
    }
    if (req.method !== "POST") return json({ error: "not found" }, 404);
    const b = await req.json().catch(() => ({}));
    if (path === "/subscribe") {
      const s = b?.subscription, k = s?.keys ?? {};
      const keyOk = (v: unknown, n: number) => typeof v === "string" && /^[A-Za-z0-9_-]+={0,2}$/.test(v) && v.length <= n;
      if (!pushEndpointOk(s?.endpoint) || !keyOk(k.p256dh, 100) || !keyOk(k.auth, 40)) return json({ error: "This phone's alert details weren't accepted." }, 400);
      const label = typeof b?.label === "string" ? b.label.slice(0, 40) : "iPhone";
      const { error } = await SB.from("owner_push_subscriptions").upsert({ endpoint: s.endpoint, p256dh: k.p256dh, auth: k.auth, label,
        disabled_at: null, last_error: null, updated_at: new Date().toISOString() }, { onConflict: "endpoint" });
      if (error) throw error;
      return json({ ok: true });
    }
    if (path === "/unsubscribe") {
      if (typeof b?.endpoint !== "string") return json({ error: "missing endpoint" }, 400);
      const { error } = await SB.from("owner_push_subscriptions").update({ disabled_at: new Date().toISOString(), last_error: "turned off" }).eq("endpoint", b.endpoint);
      if (error) throw error;
      return json({ ok: true });
    }
    if (path === "/kinds") {
      if (!Array.isArray(b?.kinds) || b.kinds.some((k: unknown) => !KINDS.includes(k as string))) return json({ error: "Unknown alert." }, 400);
      const value = KINDS.filter(k => b.kinds.includes(k)).join(",");
      const { error } = await SB.from("app_config").upsert({ key: "owner_push_kinds", value, updated_at: new Date().toISOString() }, { onConflict: "key" });
      if (error) throw error;
      return json({ ok: true, kinds: value ? value.split(",") : [] });
    }
    if (path === "/test") {
      const { data, error } = await SB.rpc("owner_push_enqueue", { p_kind: "test", p_key: `test:${Date.now()}`,
        p_title: "Poppie's alerts are on", p_body: "This is a test. Real alerts: new products waiting on your price, Ask Josh questions, and serious app problems.", p_url: "./" });
      if (error) throw error;
      const r = await sendQueued(Number(data));
      return r.sent ? json({ ok: true }) : json({ error: "The test didn't reach this phone. Turn alerts off and on again." }, 502);
    }
    return json({ error: "not found" }, 404);
  } catch (e) {
    if (e instanceof ConfigUnavailable) return json({ error: "The app can't reach its settings right now. Wait a moment and try again.", retry: true }, 503);
    console.error("owner-push", e);
    return json({ error: "Couldn't do that. Try again in a minute." }, 500);
  }
});
