// owner-tag-price — Poppie's Anglesea "New stock" app, 2 Dec 2026.
// One route, owner key only (Josh's phone; the shop iPad has only the device key and is refused):
//   POST /tasks/:id/custom-price  { price }  -> delivery_tag_custom_price (produce tag jobs only).
//   POST /parts/:op/custom-price  { price }  -> delivery_tag_part_custom_price (v2, 17 Dec 2026: one half/quarter tag).
// The price replaces the tag job's worked-out price; the register still changes only when staff confirm the tag.
// Kept separate from delivery-app so that live staff API is not redeployed for this. Same auth rules (auth.ts copy).
import { createClient } from "jsr:@supabase/supabase-js@2";
import { ConfigUnavailable, makeCfg, whoFromHeaders } from "./auth.ts";

export const BUILD = "owner-tag-price v2 2026-12-17 half tag price";
const SB = createClient(Deno.env.get("SUPABASE_URL")!, Deno.env.get("SUPABASE_SERVICE_ROLE_KEY")!);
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
  const path = new URL(req.url).pathname.replace(/^.*\/owner-tag-price/, "") || "/";
  try {
    if (req.method === "GET" && path === "/health") return json({ ok: true, build: BUILD });
    const w = await whoFromHeaders(req.headers, cfg);
    if (!w.owner) return json({ error: "Only Josh's phone can set a custom price." }, 403);
    const m = path.match(/^\/(tasks|parts)\/(\d+)\/custom-price$/);
    if (req.method !== "POST" || !m) return json({ error: "not found" }, 404);
    const b = await req.json().catch(() => ({}));
    const price = typeof b.price === "string" && !b.price.trim() ? NaN : Number(b.price);
    if (!(price > 0 && price < 10000)) return json({ error: "Enter a price above 0." }, 400);
    const p_price = Math.round(price * 100) / 100;
    const { data, error } = m[1] === "parts"
      ? await SB.rpc("delivery_tag_part_custom_price", { p_op_id: Number(m[2]), p_price, p_by: "Josh" })
      : await SB.rpc("delivery_tag_custom_price", { p_task_id: Number(m[2]), p_price, p_by: "Josh" });
    if (error) return json({ error: "Couldn't save. Try again." }, 500);
    return json(data, data?.ok ? 200 : 400);
  } catch (e) {
    if (e instanceof ConfigUnavailable) return json({ error: "The app can't reach its settings right now. Wait a moment and try again.", retry: true }, 503);
    return json({ error: "Couldn't save. Try again." }, 500);
  }
});
