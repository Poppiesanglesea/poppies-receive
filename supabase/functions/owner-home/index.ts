// owner-home — "Poppie's Owner", Josh's private view of the whole business (Phase 2, 25 Dec 2026).
// Owner key only. A shop device key, a staff Home pass, a buyer code or a kitchen device key is refused before anything is read.
// Routes and shapes: core.ts. Kept apart from delivery-app so the live staff server isn't redeployed for this.
// Needs migration 20270126_owner_home. Deploy with --no-verify-jwt, like the other owner functions.
import { createClient } from "jsr:@supabase/supabase-js@2";
import { makeCfg } from "./auth.ts";
import { handle, type RpcErr } from "./core.ts";

export const BUILD = "owner-home v1 2026-12-25";
const SB = createClient(Deno.env.get("SUPABASE_URL")!, Deno.env.get("SUPABASE_SERVICE_ROLE_KEY")!);
const CORS = {
  "Access-Control-Allow-Origin": "*",
  "Access-Control-Allow-Headers": "content-type, x-owner-key",
  "Access-Control-Allow-Methods": "GET, POST, OPTIONS",
  "Access-Control-Max-Age": "600",
};
const cfg = makeCfg(async (key) => {
  const { data, error } = await SB.from("app_config").select("value").eq("key", key).maybeSingle();
  return { value: data?.value ?? null, error };
});

Deno.serve(async (req) => {
  if (req.method === "OPTIONS") return new Response("ok", { headers: CORS });
  const path = new URL(req.url).pathname.replace(/^.*\/owner-home/, "") || "/";
  const out = req.method === "GET" && path === "/health" ? { status: 200, body: { ok: true, build: BUILD } }
    // deno-lint-ignore no-explicit-any
    : await handle((fn, args) => SB.rpc(fn, args) as unknown as Promise<{ data: any; error: RpcErr }>, cfg, req.method, path, req.headers, () => req.json());
  return new Response(JSON.stringify(out.body), { status: out.status, headers: { ...CORS, "Content-Type": "application/json", "Cache-Control": "no-store" } });
});
