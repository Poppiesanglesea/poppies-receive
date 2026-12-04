// owner-cafe-lines — Poppie's Anglesea "New stock" app, 4 Dec 2026 (Josh: "Make a spot for cafe items in app ... just
// for my app, not the staff iPad"). Owner key only (Josh's phone; the shop iPad has only the device key and is refused).
// Routes (cafe.ts): GET /owner/cafe-lines, GET /owner/cafe-lines/:id/search?q=, POST /owner/cafe-lines/:id/preview|map|not-stock.
// Kept separate from delivery-app so that live staff API is not redeployed for this (same pattern as owner-tag-price).
// Same auth rules (auth.ts copy). Needs migration cafe_lines_owner_01.
import { createClient } from "jsr:@supabase/supabase-js@2";
import { ConfigUnavailable, makeCfg, whoFromHeaders } from "./auth.ts";
import { cafeOwnerRoute, type RpcErr } from "./cafe.ts";

export const BUILD = "owner-cafe-lines v2 2026-12-04 suggest";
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
  const path = new URL(req.url).pathname.replace(/^.*\/owner-cafe-lines/, "") || "/";
  try {
    if (req.method === "GET" && path === "/health") return json({ ok: true, build: BUILD });
    const w = await whoFromHeaders(req.headers, cfg);
    if (!w.owner) return json({ error: "Only Josh's phone can see café lines." }, 403);
    // deno-lint-ignore no-explicit-any
    const out = await cafeOwnerRoute((fn, args) => SB.rpc(fn, args) as unknown as Promise<{ data: any; error: RpcErr }>,
      req.method, path, new URL(req.url), () => req.json());
    if (!out) return json({ error: "not found" }, 404);
    return json(out.body, out.status);
  } catch (e) {
    if (e instanceof ConfigUnavailable) return json({ error: "The app can't reach its settings right now. Wait a moment and try again.", retry: true }, 503);
    return json({ error: "Something went wrong. Try again." }, 500);
  }
});
