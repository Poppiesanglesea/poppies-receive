// Garden lookup (v30, 5 Dec 2026): pots and ornaments for the Find tab's Garden chip, for when the weather takes a
// price tag off. Read-only to Square: products, prices and SKUs come from the Square mirror through garden_catalogue()
// (db/migrations/20261207_garden_lookup.sql); nothing here calls Square.
// Device key:  GET /garden/catalogue (cached ~10 min), POST /garden/photo (shop photo of one colour),
//              POST /garden/unmatched ("Can't find it": photo required)
// Owner key:   GET /garden/unmatched (review list), POST /garden/unmatched/:id/done, POST /garden/photo {remove}
// Photos live in the private Storage bucket 'garden-lookup' and are only ever served as signed links.
// Pure routing/shaping with injected deps (test/garden-edge.test.mjs). A lost write is "uncertain" (503): the page
// re-sends the same op_id, the upload path is derived from it, and the database replays instead of saving twice.
export type RpcErr = { code?: string; message?: string } | null;
export type Rpc = (fn: string, args: Record<string, unknown>) => Promise<{ data: any; error: RpcErr }>;
export type GardenStore = {
  upload: (path: string, bytes: Uint8Array, contentType: string) => Promise<{ error: { message: string } | null; exists?: boolean }>;
  sign: (paths: string[], seconds: number) => Promise<Record<string, string>>;
};
export type GardenDeps = { rpc: Rpc; store: GardenStore; staff: () => Promise<string[]>; now: () => number };
type Out = { status: number; body: unknown };

export const GARDEN_ROUTE = /^\/garden\/(catalogue|photo|unmatched|unmatched\/(\d{1,12})\/done)$/;
export const GARDEN_CACHE_MS = 10 * 60000;
export const GARDEN_SIGN_SECONDS = 24 * 3600;
export const GARDEN_MAX_PHOTO = 3 * 1024 * 1024;
export const GARDEN_UNCERTAIN = { ok: false, code: "uncertain", retry: true,
  error: "The app couldn't confirm whether this was saved. Tap again — it won't be saved twice." };
const UUID = /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i;
const SQ_ID = /^[A-Z0-9]{1,64}$/;   // Square object ids

let cache: { at: number; body: Record<string, unknown> } | null = null;
export function gardenCacheClear() { cache = null; }

async function call(rpc: Rpc, fn: string, args: Record<string, unknown>): Promise<{ data: any; error: RpcErr }> {
  try { return await rpc(fn, args); } catch (e) { return { data: null, error: { message: String((e as Error)?.message ?? e) } }; }
}
const invalid = (error: string): Out => ({ status: 400, body: { ok: false, code: "invalid", error } });
const isObj = (b: unknown): b is Record<string, any> => !!b && typeof b === "object" && !Array.isArray(b);
const str = (v: unknown, max: number) => (typeof v === "string" ? v.slice(0, max) : null);
const num = (v: unknown) => (typeof v === "number" && Number.isFinite(v) ? v : typeof v === "string" && v.trim() !== "" && Number.isFinite(Number(v)) ? Number(v) : null);
const arr = (v: unknown) => (Array.isArray(v) ? v : []);

// ---- shaping: Square names -> supplier / product / colour / size
const SIZE_WORDS: Record<string, string> = { "extra large": "XL", "xl": "XL", "large": "L", "medium": "M", "small": "S" };
export const SIZE_ORDER = ["XL", "L", "M", "S"];
export const SIZE_LABEL: Record<string, string> = { XL: "XL", L: "Large", M: "Medium", S: "Small" };
const NO_COLOUR = new Set(["regular", "one size", ""]);
export function splitVariation(name: unknown): { colour: string | null; size: string | null } {
  const n = String(name ?? "").trim();
  const parts = n.split(/\s+-\s+/);
  const last = parts[parts.length - 1].toLowerCase();
  if (SIZE_WORDS[last]) {
    const colour = parts.slice(0, -1).join(" - ").trim();
    return { colour: colour && !NO_COLOUR.has(colour.toLowerCase()) ? colour : null, size: SIZE_WORDS[last] };
  }
  return { colour: NO_COLOUR.has(n.toLowerCase()) ? null : n, size: null };
}
export function splitItem(name: unknown): { supplier: string | null; name: string } {
  const n = String(name ?? "").trim();
  const m = n.match(/^(.+?)\s+-\s+(.+)$/);
  return m ? { supplier: m[1], name: m[2] } : { supplier: null, name: n };
}
const range = (xs: number[]) => (xs.length ? [Math.min(...xs), Math.max(...xs)] : null);

// The catalogue as products. urls maps storage paths to signed links (missing = no link; the page shows the name only).
export function shapeCatalogue(d: any, urls: Record<string, string>) {
  const words: Record<string, string> = isObj(d?.colour_words) ? d.colour_words : {};
  const media = arr(d?.media).filter((m: any) => isObj(m) && typeof m.storage_path === "string");
  const photo = (m: any) => ({ id: num(m.id), url: urls[m.storage_path] ?? null, kind: str(m.kind, 10), added_by: str(m.added_by, 40), added_at: str(m.added_at, 40) });
  const byItem = new Map<string, any>();
  for (const v of arr(d?.variations)) {
    if (!isObj(v) || typeof v.item_id !== "string" || typeof v.variation_id !== "string") continue;
    let p = byItem.get(v.item_id);
    if (!p) {
      const it = splitItem(v.item_name);
      p = { item_id: v.item_id, name: it.name, supplier: it.supplier, group: v.group === "Pots" ? "Pots" : "Ornaments", variations: [] as any[] };
      byItem.set(v.item_id, p);
    }
    const { colour, size } = splitVariation(v.variation_name);
    p.variations.push({ variation_id: v.variation_id, colour, size, sku: str(v.sku, 60), price: num(v.price),
      diameter_cm: num(v.diameter_cm), height_cm: num(v.height_cm) });
  }
  const products = [...byItem.values()].map((p) => {
    p.variations.sort((a: any, b: any) => (a.colour ?? "").localeCompare(b.colour ?? "") || rank(a.size) - rank(b.size) || (a.sku ?? "").localeCompare(b.sku ?? ""));
    const colours: any[] = [];
    for (const v of p.variations) {
      let c = colours.find((x) => x.name === v.colour);
      if (!c) { c = { name: v.colour, words: v.colour ? (words[v.colour.toLowerCase()] ?? null) : null, photo: null, shop: [] as any[] }; colours.push(c); }
      const mine = media.filter((m: any) => m.variation_id === v.variation_id);
      const col = mine.find((m: any) => m.kind === "colour");
      if (col && !c.photo) c.photo = photo(col);
      for (const s of mine.filter((m: any) => m.kind === "shop")) if (!c.shop.some((x: any) => x.id === num(s.id))) c.shop.push({ ...photo(s), variation_id: v.variation_id });
    }
    const prod = media.find((m: any) => m.item_id === p.item_id && m.kind === "product" && !m.variation_id);
    const cms = p.variations.map((v: any) => v.diameter_cm).filter((x: any) => x != null);
    const prices = p.variations.map((v: any) => v.price).filter((x: any) => x != null);
    return { ...p, photo: prod ? photo(prod) : null, colours, cm: range(cms), price: range(prices),
      size_not_listed: p.variations.some((v: any) => v.diameter_cm == null) };
  }).sort((a, b) => a.name.localeCompare(b.name) || (a.supplier ?? "").localeCompare(b.supplier ?? ""));
  return { synced_at: str(d?.synced_at, 40), products };
}
const rank = (s: string | null) => (s ? SIZE_ORDER.indexOf(s) : 9);

// ---- photos: base64 JPEG/PNG from the page (already shrunk there)
export function decodePhoto(b64: unknown): { bytes: Uint8Array; type: string; ext: string } | null {
  if (typeof b64 !== "string" || b64.length < 100 || b64.length > Math.ceil(GARDEN_MAX_PHOTO * 4 / 3) + 4) return null;
  const clean = b64.replace(/^data:image\/[a-z]+;base64,/, "");
  let bin: string;
  try { bin = atob(clean); } catch { return null; }
  const bytes = new Uint8Array(bin.length);
  for (let i = 0; i < bin.length; i++) bytes[i] = bin.charCodeAt(i);
  if (bytes.length > GARDEN_MAX_PHOTO) return null;
  if (bytes[0] === 0xff && bytes[1] === 0xd8 && bytes[2] === 0xff) return { bytes, type: "image/jpeg", ext: "jpg" };
  if (bytes[0] === 0x89 && bytes[1] === 0x50 && bytes[2] === 0x4e && bytes[3] === 0x47) return { bytes, type: "image/png", ext: "png" };
  return null;
}
async function put(store: GardenStore, path: string, photo: { bytes: Uint8Array; type: string }): Promise<boolean> {
  try {
    const r = await store.upload(path, photo.bytes, photo.type);
    return !r.error || r.exists === true;   // same op_id re-sent: the file is already there
  } catch { return false; }
}
function rpcReply(data: any): Out {
  const status = Number(data?.http);
  const http = [200, 400, 403, 404, 409].includes(status) ? status : 500;
  const b = isObj(data?.body) ? data.body : { error: "unexpected reply" };
  const body: Record<string, unknown> = { ok: b.ok === true };
  for (const k of ["code", "error"]) if (typeof b[k] === "string") body[k] = (b[k] as string).slice(0, 300);
  for (const k of ["replayed", "unchanged"]) if (b[k] === true) body[k] = true;
  if (num(b.id) != null) body.id = num(b.id);
  if (isObj(b.report)) body.report = shapeReport(b.report, {});
  return { status: http, body };
}
export function shapeReport(u: any, urls: Record<string, string>) {
  return { id: num(u?.id), photo_url: typeof u?.photo_path === "string" ? (urls[u.photo_path] ?? null) : null, note: str(u?.note, 300),
    charged: num(u?.charged), closest_variation_id: str(u?.closest_variation_id, 64), closest_name: str(u?.closest_name, 300),
    staff_name: str(u?.staff_name, 40), created_at: str(u?.created_at, 40), done_at: str(u?.done_at, 40), done_by: str(u?.done_by, 40) };
}

export async function gardenRoute(deps: GardenDeps, method: string, path: string, readBody: () => Promise<unknown>, owner: boolean): Promise<Out | null> {
  const m = path.match(GARDEN_ROUTE);
  if (!m) return null;
  const { rpc, store } = deps;
  if (m[1] === "catalogue") {
    if (method !== "GET") return { status: 405, body: { error: "GET only" } };
    const now = deps.now();
    if (!cache || now - cache.at > GARDEN_CACHE_MS) {
      const { data, error } = await call(rpc, "garden_catalogue", {});
      if (error || !isObj(data)) return { status: 500, body: { error: "Couldn't load the Garden list." } };
      const paths = [...new Set(arr(data.media).map((x: any) => x?.storage_path).filter((p: unknown) => typeof p === "string"))] as string[];
      let urls: Record<string, string> = {};
      try { urls = paths.length ? await store.sign(paths, GARDEN_SIGN_SECONDS) : {}; } catch { urls = {}; }
      cache = { at: now, body: shapeCatalogue(data, urls) };
    }
    return { status: 200, body: { ok: true, ...cache.body, staff: await deps.staff(), owner } };
  }
  if (m[1] === "unmatched" && method === "GET") {
    if (!owner) return { status: 403, body: { ok: false, code: "owner_only", error: "owner only" } };
    const { data, error } = await call(rpc, "garden_unmatched_list", {});
    if (error || !Array.isArray(data)) return { status: 500, body: { error: "Couldn't load the Can't find it list." } };
    const paths = data.map((u: any) => u?.photo_path).filter((p: unknown) => typeof p === "string") as string[];
    let urls: Record<string, string> = {};
    try { urls = paths.length ? await store.sign(paths, 3600) : {}; } catch { urls = {}; }
    return { status: 200, body: { ok: true, reports: data.map((u: any) => shapeReport(u, urls)) } };
  }
  if (method !== "POST") return { status: 405, body: { error: "GET or POST only" } };
  const b = await readBody().catch(() => null);
  if (!isObj(b)) return invalid("Bad request.");

  if (m[2]) {   // POST /garden/unmatched/:id/done
    if (!owner) return { status: 403, body: { ok: false, code: "owner_only", error: "Only Josh can tick these off." } };
    const { data, error } = await call(rpc, "garden_unmatched_done", { p_id: Number(m[2]), p_by: "Josh" });
    if (error) return { status: 503, body: GARDEN_UNCERTAIN };
    return rpcReply(data);
  }
  if (m[1] === "photo" && b.remove !== undefined) {
    if (!owner) return { status: 403, body: { ok: false, code: "owner_only", error: "Only Josh can remove a photo." } };
    if (!(Number.isSafeInteger(b.remove) && (b.remove as number) > 0)) return invalid("Pick the photo to remove.");
    const { data, error } = await call(rpc, "garden_media_remove", { p_id: b.remove, p_by: "Josh" });
    if (error) return { status: 503, body: GARDEN_UNCERTAIN };
    const out = rpcReply(data);
    if (out.status === 200) gardenCacheClear();
    return out;
  }
  const op = typeof b.op_id === "string" && UUID.test(b.op_id) ? b.op_id.toLowerCase() : null;
  if (!op) return invalid("Missing op_id.");
  let by = typeof b.by === "string" ? b.by.trim().slice(0, 40) : "";
  if (!by && owner) by = "Josh";
  if (!(by === "Josh" && owner) && !(await deps.staff()).includes(by)) return invalid("Pick your name first.");
  const photo = decodePhoto(b.image_base64);

  if (m[1] === "photo") {   // a shop photo of one colour (variation)
    const item = typeof b.item_id === "string" && SQ_ID.test(b.item_id) ? b.item_id : null;
    const variation = typeof b.variation_id === "string" && SQ_ID.test(b.variation_id) ? b.variation_id : null;
    if (!item || !variation) return invalid("Pick the colour first.");
    if (!photo) return invalid("Take the photo first (JPEG or PNG, up to 3 MB).");
    const p = `shop/${variation}/${op}.${photo.ext}`;
    if (!(await put(store, p, photo))) return { status: 503, body: GARDEN_UNCERTAIN };
    const { data, error } = await call(rpc, "garden_media_add", { p_item_id: item, p_variation_id: variation, p_kind: "shop", p_path: p,
      p_source: "shop photo", p_by: by });
    if (error) return { status: 503, body: GARDEN_UNCERTAIN };
    const out = rpcReply(data);
    if (out.status === 200) {
      gardenCacheClear();
      let url: string | null = null;
      try { url = (await store.sign([p], GARDEN_SIGN_SECONDS))[p] ?? null; } catch { url = null; }
      (out.body as Record<string, unknown>).photo = { id: (out.body as any).id ?? null, url, variation_id: variation, kind: "shop", added_by: by };
    }
    return out;
  }
  // POST /garden/unmatched
  if (!photo) return invalid("Take a photo of it first.");
  if (JSON.stringify({ ...b, image_base64: "" }).length > 2000) return invalid("Too much text.");
  const note = typeof b.note === "string" ? b.note.trim().slice(0, 300) : "";
  let charged: number | null = null;
  if (b.charged !== undefined && b.charged !== null && b.charged !== "") {
    charged = num(b.charged);
    if (charged === null || charged < 0 || charged >= 10000) return invalid("What was charged isn't a valid amount.");
    charged = Math.round(charged * 100) / 100;
  }
  const closest = b.closest_variation_id == null || b.closest_variation_id === "" ? null
    : typeof b.closest_variation_id === "string" && SQ_ID.test(b.closest_variation_id) ? b.closest_variation_id : undefined;
  if (closest === undefined) return invalid("Pick the closest item again.");
  const p = `unmatched/${op}.${photo.ext}`;
  if (!(await put(store, p, photo))) return { status: 503, body: GARDEN_UNCERTAIN };
  const { data, error } = await call(rpc, "garden_unmatched_add", { p_op_id: op, p_photo_path: p, p_note: note || null, p_charged: charged,
    p_closest: closest, p_staff: by });
  if (error) return { status: 503, body: GARDEN_UNCERTAIN };
  return rpcReply(data);
}
