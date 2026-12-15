// Notes for next shift (v29, 5 Dec 2026). Shared by every iPad; one table (shift_notes), read and written only here.
// Staff (device key):  GET /notes, POST /notes, POST /notes/:id/done, POST /notes/:id/pin, POST /notes/:id/remove (v38)
// Owner (owner key):   GET /notes/history (done and expired notes, last 30 days)
// v42 (14 Dec 2026, guided shifts): POST /notes/:id/check {by, op_id, body?} records today's date/markdown check on a Use
// soon note (one per note per Melbourne day; a second iPad gets already_checked). Notes carry checked_today. Staff can't
// tick an "Ask Josh: " question Done (the database answers 403 owner_only); Josh can. Database: 20261223_guided_shifts_server.
// Pure routing/validation with injected rpc/storage (test/notes-edge.test.mjs). The database functions
// (db/migrations/20261207_shift_notes.sql) are the authority on every rule and return {http, body}; the checks here
// only stop malformed requests (and a photo upload) before they reach them. A failed or lost add is "uncertain" (503):
// the client re-sends the same op_id and the database replays the stored note instead of adding it twice. The photo is
// stored at notes/<op_id>.jpg in the private bucket shift-note-photos, so a retry finds it already there; replies carry
// short-lived signed links, never the storage path. Clearing (use-by, 2-day heads-ups) is worked out by the database
// from Melbourne dates on every read.
// v31 (5 Dec 2026): a Use soon note needs its item: a picked stock item or "Not listed?" words that are not blank
// (spaces, no-break and zero-width characters count as blank). The database (20261208_shift_notes_use_soon_item) is the
// authority and answers item_required / item_stale. A Use soon add with no item skips the photo upload and still goes
// to the database, so a retry of a note saved before this rule replays it; a new one is refused with nothing uploaded.
// v32 (5 Dec 2026): a Use soon note's text is optional (its item and use-by date say enough); blank text is sent as ''.
// Heads-ups and Unfinished jobs still need text. Database: 20261209_shift_notes_use_soon_optional_text.
// Nothing here orders, emails a supplier or changes Square, stock, prices or invoices.
export type RpcErr = { code?: string; message?: string } | null;
export type Rpc = (fn: string, args: Record<string, unknown>) => Promise<{ data: any; error: RpcErr }>;
export type NoteStore = {
  upload: (path: string, bytes: Uint8Array) => Promise<{ error: RpcErr; exists?: boolean }>;
  sign: (paths: string[]) => Promise<Record<string, string>>;   // path -> signed URL; missing paths are left out
};
type Out = { status: number; body: unknown };

export const NOTES_BUCKET = "shift-note-photos";
export const NOTE_ROUTE = /^\/notes(?:\/(history)|\/(\d{1,12})\/(done|pin|remove|check))?$/;
export const NOTE_KINDS = ["use_soon", "unfinished", "heads_up"];
export const NOTE_DEPTS = ["Cafe", "Grocer", "Gift Store", "Garden"];
export const NOTE_MAX = 280;
export const PHOTO_MAX_BYTES = 2 * 1024 * 1024;
export const NOTE_UNCERTAIN = { ok: false, code: "uncertain", retry: true,
  error: "The app couldn't confirm whether this note was saved. Tap your name again — it won't be saved twice." };
const UUID = /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i;
const DATE = /^\d{4}-\d{2}-\d{2}$/;
// blank = nothing but whitespace (JS \s covers no-break and other Unicode spaces) or zero-width characters
const INVISIBLE = /[\s\u180e\u200b-\u200d\u2060\ufeff]/g;
export const isBlank = (v: unknown) => typeof v !== "string" || v.replace(INVISIBLE, "") === "";

async function call(rpc: Rpc, fn: string, args: Record<string, unknown>): Promise<{ data: any; error: RpcErr }> {
  try { return await rpc(fn, args); } catch (e) { return { data: null, error: { message: String((e as Error)?.message ?? e) } }; }
}
const invalid = (error: string): Out => ({ status: 400, body: { ok: false, code: "invalid", error } });
const isObj = (b: unknown): b is Record<string, unknown> => !!b && typeof b === "object" && !Array.isArray(b);
const str = (v: unknown, max: number) => (typeof v === "string" ? v.slice(0, max) : null);
const num = (v: unknown) => (typeof v === "number" && Number.isFinite(v) ? v : typeof v === "string" && v.trim() !== "" && Number.isFinite(Number(v)) ? Number(v) : null);
const arr = (v: unknown) => (Array.isArray(v) ? v : []);

// a JPEG data URL (or bare base64) -> bytes; null when it isn't a JPEG within the size limit
export function photoBytes(v: unknown): Uint8Array | null {
  if (typeof v !== "string") return null;
  const m = v.match(/^(?:data:image\/jpeg;base64,)?([A-Za-z0-9+/]+={0,2})$/);
  if (!m || m[1].length > Math.ceil(PHOTO_MAX_BYTES / 3) * 4) return null;
  let bin: string;
  try { bin = atob(m[1]); } catch { return null; }
  if (bin.length < 4 || bin.length > PHOTO_MAX_BYTES) return null;
  const u = new Uint8Array(bin.length);
  for (let i = 0; i < bin.length; i++) u[i] = bin.charCodeAt(i);
  return u[0] === 0xff && u[1] === 0xd8 && u[2] === 0xff ? u : null;
}

// allowlisted note; the storage path becomes a signed link (or nothing)
export function shapeNote(n: any, links: Record<string, string>) {
  const path = typeof n?.photo_path === "string" ? n.photo_path : "";
  return {
    id: num(n?.id), kind: NOTE_KINDS.includes(n?.kind) ? n.kind : "heads_up",
    department: NOTE_DEPTS.includes(n?.department) ? n.department : null, body: str(n?.body, NOTE_MAX),
    // Only a linked open use-by note can start a fresh product lookup.
    ...(n?.kind === "use_soon" && n.state === "open" && Number.isSafeInteger(n.stock_item_id) && n.stock_item_id > 0
      ? { stock_item_id: n.stock_item_id } : {}),
    use_by: str(n?.use_by, 10), item: str(n?.item, 200), qty: num(n?.qty),
    has_photo: !!path, photo_url: path && links[path] ? links[path] : null,
    created_by: str(n?.created_by, 40), created_at: str(n?.created_at, 40), pinned: n?.pinned === true,
    done_by: str(n?.done_by, 40), done_at: str(n?.done_at, 40), urgent: n?.urgent === true,
    hide_from: str(n?.hide_from, 10), state: ["open", "done_today", "done", "expired", "removed"].includes(n?.state) ? n.state : "open",
    removed_by: str(n?.removed_by, 40), removed_at: str(n?.removed_at, 40),
    checked_today: isObj(n?.checked_today)   // v42: today's date/markdown check on a Use soon note, or null
      ? { by: str(n.checked_today.by, 40), at: str(n.checked_today.at, 40), text: str(n.checked_today.text, 200) } : null,
  };
}
async function linksFor(store: NoteStore, notes: unknown[]): Promise<Record<string, string>> {
  const paths = [...new Set(notes.map((n: any) => n?.photo_path).filter((p): p is string => typeof p === "string" && /^notes\/[0-9a-f-]{36}\.jpg$/.test(p)))];
  if (!paths.length) return {};
  try { return await store.sign(paths); } catch { return {}; }   // a missing link only hides the thumbnail
}
async function shapeReply(store: NoteStore, data: any): Promise<Out> {
  const status = Number(data?.http);
  const http = [200, 400, 403, 404, 409].includes(status) ? status : 500;
  const b = isObj(data?.body) ? data.body : { error: "unexpected reply" };
  const body: Record<string, unknown> = { ok: b.ok === true };
  for (const k of ["code", "error", "removed_by"]) if (typeof b[k] === "string") body[k] = (b[k] as string).slice(0, 300);
  for (const k of ["replayed", "unchanged", "already_done", "already_removed", "already_checked"]) if (b[k] === true) body[k] = true;
  if (isObj(b.note)) body.note = shapeNote(b.note, await linksFor(store, [b.note]));
  return { status: http, body };
}

export async function noteRoute(rpc: Rpc, store: NoteStore, method: string, path: string, readBody: () => Promise<unknown>,
                                staff: () => Promise<string[]>, owner: boolean): Promise<Out | null> {
  const m = path.match(NOTE_ROUTE);
  if (!m) return null;
  if (m[1] === "history") {
    if (method !== "GET") return { status: 405, body: { error: "GET only" } };
    if (!owner) return { status: 403, body: { ok: false, code: "owner_only", error: "owner only" } };
    const { data, error } = await call(rpc, "shift_notes_history", {});
    if (error || !isObj(data)) return { status: 500, body: { error: "Couldn't load the notes history." } };
    const notes = arr(data.notes), links = await linksFor(store, notes);
    return { status: 200, body: { today: str(data.today, 10), from: str(data.from, 10), notes: notes.map((n) => shapeNote(n, links)) } };
  }
  if (!m[2] && method === "GET") {
    const { data, error } = await call(rpc, "shift_notes_list", {});
    if (error || !isObj(data)) return { status: 500, body: { error: "Couldn't load the notes." } };
    const open = arr(data.open), done = arr(data.done_today), links = await linksFor(store, [...open, ...done]);
    return { status: 200, body: { owner, staff: await staff(), today: str(data.today, 10),
      open: open.map((n) => shapeNote(n, links)), done_today: done.map((n) => shapeNote(n, links)) } };
  }
  if (method !== "POST") return { status: 405, body: { error: m[2] ? "POST only" : "GET or POST only" } };
  const b = await readBody().catch(() => null);
  if (!isObj(b)) return invalid("Bad request.");
  let by = typeof b.by === "string" ? b.by.trim().slice(0, 40) : "";
  if (!by && owner) by = "Josh";
  if (!(by === "Josh" && owner) && !(await staff()).includes(by)) return invalid("Pick your name first.");

  if (m[2]) {   // POST /notes/:id/done | /notes/:id/pin | /notes/:id/remove | /notes/:id/check
    const id = Number(m[2]);
    if (m[3] === "check") {   // v42: one date/markdown check per Use soon note per day; a retry of the same op_id replays
      const op = typeof b.op_id === "string" && UUID.test(b.op_id) ? b.op_id.toLowerCase() : null;
      if (!op) return invalid("Missing op_id.");
      if (b.body != null && typeof b.body !== "string") return invalid("Bad note text.");
      const text = typeof b.body === "string" ? b.body.trim() : "";
      if ([...text].length > 200) return invalid("Keep it to 200 characters.");
      const { data, error } = await call(rpc, "shift_note_check", { p_id: id, p_by: by, p_body: text, p_op: op, p_owner: owner === true });
      if (error) return { status: 503, body: NOTE_UNCERTAIN };
      return shapeReply(store, data);
    }
    if (m[3] === "remove") {   // v38: the person who added it, or Josh (the database checks)
      const { data, error } = await call(rpc, "shift_note_remove", { p_id: id, p_by: by, p_owner: owner === true });
      if (error) return { status: 503, body: NOTE_UNCERTAIN };
      return shapeReply(store, data);
    }
    if (m[3] === "done") {
      const { data, error } = await call(rpc, "shift_note_done", { p_id: id, p_by: by, p_owner: owner === true });
      if (error) return { status: 503, body: NOTE_UNCERTAIN };
      return shapeReply(store, data);
    }
    if (typeof b.pinned !== "boolean") return invalid("Pin or unpin?");
    const { data, error } = await call(rpc, "shift_note_pin", { p_id: id, p_pinned: b.pinned, p_by: by, p_owner: owner === true });
    if (error) return { status: 503, body: NOTE_UNCERTAIN };
    return shapeReply(store, data);
  }

  // POST /notes: add
  const op = typeof b.op_id === "string" && UUID.test(b.op_id) ? b.op_id.toLowerCase() : null;
  if (!op) return invalid("Missing op_id.");
  if (typeof b.kind !== "string" || !NOTE_KINDS.includes(b.kind)) return invalid("Pick Use soon, Unfinished job or Heads-up.");
  const dept = b.department == null || b.department === "" ? null : b.department;
  if (dept !== null && !NOTE_DEPTS.includes(dept as string)) return invalid("Unknown department.");
  const raw = typeof b.body === "string" ? b.body.trim() : "";
  const text = isBlank(raw) ? "" : raw;
  if (!text && b.kind !== "use_soon") return invalid("Type the note first.");
  if ([...text].length > NOTE_MAX) return invalid(`Keep the note to ${NOTE_MAX} characters.`);
  let useBy: string | null = null, item: number | null = null, itemText: string | null = null, qty: number | null = null;
  if (b.kind === "use_soon") {
    if (typeof b.use_by !== "string" || !DATE.test(b.use_by) || Number.isNaN(Date.parse(b.use_by + "T00:00:00Z"))) return invalid("Pick the use-by date.");
    useBy = b.use_by;
    if (b.stock_item_id != null) {
      if (!(Number.isSafeInteger(b.stock_item_id) && (b.stock_item_id as number) > 0)) return invalid("Pick the item again.");
      item = b.stock_item_id as number;
    }
    if (!isBlank(b.item_text)) {
      itemText = (b.item_text as string).trim();
      if (itemText.length > 120) return invalid("The item name is too long.");
    }
    if (item !== null && itemText !== null) return invalid("Pick one item.");
    if (b.qty != null && b.qty !== "") {
      qty = num(b.qty);
      if (qty === null || !(qty > 0 && qty <= 1000)) return invalid("Quantity can be more than 0 and up to 1000.");
    }
  } else if ((b.use_by != null && b.use_by !== "") || b.stock_item_id != null || !isBlank(b.item_text)
             || (b.qty != null && b.qty !== "")) {
    return invalid("Use-by date, item and quantity are only for Use soon notes.");
  }
  // Use soon with no item: only a replay of a note saved before v31 can succeed, so nothing is uploaded first
  const noItem = b.kind === "use_soon" && item === null && itemText === null;
  let photoPath: string | null = null, bytes: Uint8Array | null = null;
  if (b.photo != null && b.photo !== "") {
    bytes = photoBytes(b.photo);
    if (!bytes) return invalid("The photo couldn't be read. Take it again (JPEG, up to 2 MB).");
    photoPath = `notes/${op}.jpg`;
  }
  if (photoPath && bytes && !noItem) {
    let up: { error: RpcErr; exists?: boolean };
    try { up = await store.upload(photoPath, bytes); } catch (e) { up = { error: { message: String(e) } }; }
    if (up.error && !up.exists) return { status: 503, body: { ok: false, code: "photo_failed", retry: true,
      error: "The photo didn't upload. Tap your name again, or remove the photo." } };
  }
  const { data, error } = await call(rpc, "shift_note_add", { p_op_id: op, p_kind: b.kind, p_department: dept, p_body: text,
    p_use_by: useBy, p_stock_item_id: item, p_item_text: itemText, p_qty: qty, p_photo_path: photoPath, p_by: by, p_owner: owner === true });
  if (error) return { status: 503, body: NOTE_UNCERTAIN };
  return shapeReply(store, data);
}
