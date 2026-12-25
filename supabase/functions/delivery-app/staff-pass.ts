// Staff Home passes (25 Dec 2026). A device set up in the staff Home gets a short-lived pass instead of the shared staff
// key. The page sends it in the same x-device-key header. Pure, so it can be tested from the repo. Rules:
//  * The two existing keys are checked first and work exactly as before. This only runs when neither matched.
//  * A pass is staff access only. It can never make a request an owner request.
//  * The database decides (staff_shop_pass): it knows if the device is locked, turned off or not allowed in the shop.
//  * A lookup that fails is a 503, not a wrong key. If the function isn't there yet, no pass works (401 as today).
//  * A good answer is kept for 20 s, so a lock or turn-off can take that long to reach requests from another page.
import { ConfigUnavailable } from "./auth.ts";

type Who = { device: boolean; owner: boolean };
type Ask = (sha256: string) => PromiseLike<{ data: unknown; error: { code?: string } | null }>;
const PASS_RE = /^[0-9a-f]{48}$/;
const NOT_THERE = new Set(["PGRST202", "42883"]);

export function makeStaffPass(ask: Ask, opts: { ttlMs?: number; now?: () => number } = {}) {
  const ttl = opts.ttlMs ?? 20000, now = opts.now ?? (() => Date.now());
  const good = new Map<string, number>();
  return async function withPass(headers: { get(name: string): string | null }, w: Who): Promise<Who> {
    const given = headers.get("x-device-key") ?? "";
    if (w.device || !PASS_RE.test(given)) return w;
    const sha = [...new Uint8Array(await crypto.subtle.digest("SHA-256", new TextEncoder().encode(given)))].map((b) => b.toString(16).padStart(2, "0")).join("");
    const at = good.get(sha);
    if (at !== undefined && now() - at < ttl) return { device: true, owner: false };
    good.delete(sha);
    let r: Awaited<ReturnType<Ask>>;
    try { r = await ask(sha); } catch (e) { throw new ConfigUnavailable("staff_shop_pass", e); }
    if (r.error) {
      if (NOT_THERE.has(r.error.code ?? "")) return w;
      throw new ConfigUnavailable("staff_shop_pass", r.error);
    }
    if (r.data !== true) return w;
    if (good.size > 500) good.clear();
    good.set(sha, now());
    return { device: true, owner: false };
  };
}
