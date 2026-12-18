// Deno smoke for delivery-app v53 error log: real supabase-js + Deno AsyncLocalStorage against a mock PostgREST.
//   cd supabase/functions/delivery-app && deno run -A --no-check ../../../scripts/smoke-errorlog-deno.ts "file://$PWD/index.ts"
// Expect: /recent-deliveries 500 with staff wording, its row carrying the database error; /today 200 with a failed part
// logged; /client-errors 200 (401 without key); a background set-up hand-off logged. Ports 54400 and 8000 must be free.
// Smoke: real supabase-js + Deno AsyncLocalStorage, mock PostgREST on :54400, delivery-app on :8000.
const KEY = "a".repeat(48);
const logged: unknown[] = [];
Deno.serve({ port: 54400, onListen() {} }, async (req) => {
  const u = new URL(req.url);
  if (u.pathname === "/rest/v1/app_config") return Response.json(u.searchParams.get("key") === "eq.delivery_device_key" || u.searchParams.get("key") === "eq.delivery_owner_key" ? { value: KEY } : { value: "" });
  if (u.pathname === "/rest/v1/rpc/log_app_error") { logged.push(await req.json()); return Response.json("logged"); }
  if (u.pathname === "/rest/v1/rpc/delivery_recent_list") return Response.json({ code: "XX000", message: 'disk full on "Fern Smith"', details: "secret", hint: null }, { status: 400 });
  if (u.pathname === "/rest/v1/rpc/delivery_tasks_list") return Response.json({ code: "57014", message: "canceling statement due to statement timeout" }, { status: 500 });
  if (u.pathname.startsWith("/rest/v1/rpc/")) return Response.json({});
  if (u.pathname.startsWith("/rest/v1/")) return Response.json([]);
  if (u.pathname === "/functions/v1/new-stock-setup") return new Response("{}", { status: 503 });
  return new Response("nf", { status: 404 });
});
Deno.env.set("SUPABASE_URL", "http://localhost:54400");
Deno.env.set("SUPABASE_SERVICE_ROLE_KEY", "service");
const pend: Promise<unknown>[] = [];
(globalThis as any).EdgeRuntime = { waitUntil: (p: Promise<unknown>) => pend.push(p) };
await import(Deno.args[0]);
await new Promise((r) => setTimeout(r, 300));
const H = { "x-device-key": KEY };
const B = "http://localhost:8000/functions/v1/delivery-app";
const out: Record<string, unknown> = {};
let r = await fetch(B + "/recent-deliveries", { headers: H }); out.recent = [r.status, await r.json()];
r = await fetch(B + "/today?skip=/retail-lines", { headers: H }); const t = await r.json(); out.today = [r.status, t.parts?.["/deliveries"]?.status];
r = await fetch(B + "/client-errors", { method: "POST", headers: { ...H, "content-type": "application/json" }, body: JSON.stringify({ errors: [{ kind: "page", message: "TypeError: Load failed", route: "Today" }] }) }); out.client = [r.status, await r.json()];
r = await fetch(B + "/client-errors", { method: "POST", headers: { "content-type": "application/json" }, body: "{}" }); out.client_nokey = r.status; await r.body?.cancel();
r = await fetch(B + "/recent", { headers: H }); out.recentPhotos = r.status; await r.body?.cancel();
await new Promise((res) => setTimeout(res, 500)); await Promise.allSettled(pend); await new Promise((res) => setTimeout(res, 300));
out.logged = logged;
console.log(JSON.stringify(out, null, 1));
Deno.exit(0);
