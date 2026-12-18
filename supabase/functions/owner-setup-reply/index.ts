// owner-setup-reply — Poppie's Anglesea "New stock" app, 17 Dec 2026.
// Josh's own view only (owner key; the shop iPad has only the device key and is refused):
//   POST /lines/:id/reply    { note }  -> new-stock-setup re-plans that waiting line with his instruction (saves a plan only)
//   POST /lines/:id/confirm            -> confirms a plan that needs no price (already in Square, or not stock)
// Creating a new product still goes through delivery-app POST /owner/price. Separate so the live staff API is not redeployed.
import { createClient } from "jsr:@supabase/supabase-js@2";
import { ConfigUnavailable, makeCfg, whoFromHeaders } from "./auth.ts";

export const BUILD = "owner-setup-reply v1 2026-12-17";
const URL_BASE = Deno.env.get("SUPABASE_URL")!;
const SB = createClient(URL_BASE, Deno.env.get("SUPABASE_SERVICE_ROLE_KEY")!);
const HOOK_KEY = Deno.env.get("POPPIES_INVOICE_HOOK_KEY") ?? "";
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

Deno.serve(async (req) => {
  if (req.method === "OPTIONS") return new Response("ok", { headers: CORS });
  const path = new URL(req.url).pathname.replace(/^.*\/owner-setup-reply/, "") || "/";
  try {
    if (req.method === "GET" && path === "/health") return json({ ok: true, build: BUILD, hook: HOOK_KEY.length > 0 });
    const w = await whoFromHeaders(req.headers, cfg);
    if (!w.owner) return json({ error: "Only Josh's phone can do this." }, 403);
    const m = path.match(/^\/lines\/(\d+)\/(reply|confirm)$/);
    if (req.method !== "POST" || !m) return json({ error: "not found" }, 404);
    const b = await req.json().catch(() => ({}));
    const note = typeof b?.note === "string" ? b.note.trim() : "";
    if (m[2] === "reply" && (note.length < 3 || note.length > 600)) return json({ error: "Type what to change (up to 600 characters)." }, 400);
    const r = await fetch(`${URL_BASE}/functions/v1/new-stock-setup`, {
      method: "POST", headers: { "content-type": "application/json", "x-poppies-key": HOOK_KEY },
      body: JSON.stringify(m[2] === "reply" ? { line_id: Number(m[1]), josh_note: note } : { line_id: Number(m[1]), josh_ok: true }),
    });
    const body = await r.json().catch(() => null);
    // plain wording only: set-up's own 4xx messages are written for Josh, anything else is not
    if (!r.ok) return json({ error: r.status >= 400 && r.status < 500 && r.status !== 401 && body?.error ? body.error : "Couldn't do that. Try again in a minute." }, r.status === 401 ? 500 : r.status);
    return json(body ?? { ok: true });
  } catch (e) {
    if (e instanceof ConfigUnavailable) return json({ error: "The app can't reach its settings right now. Wait a moment and try again.", retry: true }, 503);
    return json({ error: "Couldn't do that. Try again in a minute." }, 500);
  }
});
