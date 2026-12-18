// errorlog.ts (v53, 18 Dec 2026, Claude): a lasting record of staff app failures for the 5:30 pm watchdog.
// Every reply of 500 or above (and every exception) from the delivery-app handler, every failed background hand-off to
// new-stock-setup, and page errors sent by the iPad to POST /client-errors go to log_app_error() (table app_error_log,
// one row per distinct error per hour, kept 90 days; migration 20270113_app_error_log). 4xx replies are never logged.
// Rules:
//  * logging never slows down or changes a reply: the write runs after the reply (io.later = EdgeRuntime.waitUntil),
//    every failure is swallowed, and a failed write falls back to console.error with the cleaned entry only;
//  * nothing private is kept: no bodies, headers, keys, query strings or page URLs; ids in routes become :id;
//    messages are cleaned here (and again in the database) of links, keys, long numbers, e-mails and quoted values.
// I/O is injected so the module is tested without Supabase (test/errorlog-edge.test.mjs).

export type ErrorSource = "server" | "background" | "page" | "network";
export type ErrorEntry = { source: ErrorSource; route: string; status: number | null; message: string; build: string; count?: number };
export type LogIO = {
  write: (e: ErrorEntry) => Promise<unknown>;   // calls log_app_error; may throw or reject
  later: (p: Promise<unknown>) => void;           // keeps the write alive after the reply (EdgeRuntime.waitUntil)
  warn: (...a: unknown[]) => void;               // console.error fallback
};
export type ErrCtx = { db: string | null };      // the last database error seen while answering this request

export const MAX_CLIENT_BYTES = 8192;
export const MAX_CLIENT_ERRORS = 10;
const NETWORK = /load failed|failed to fetch|networkerror|network connection was lost|network request failed|the internet connection appears to be offline/i;

// A route with every id replaced: only short lower-case words (/receipts, /retail-lines, /submit) are kept.
export function normaliseRoute(path: unknown): string {
  const p = String(path ?? "").replace(/[?#].*$/s, "").replace(/^.*\/delivery-app(?=\/|$)/, "");
  const segs = p.split("/").filter(Boolean).slice(0, 6).map((s) => /^[a-z][a-z-]{0,30}$/.test(s) ? s : ":id");
  return "/" + segs.join("/");
}

// Remove anything that could be private from an error message; at most 300 characters.
export function cleanMessage(raw: unknown): string {
  let s = String(raw ?? "").slice(0, 4000);
  s = s.replace(/https?:\/\/\S+/gi, "<link>")
    .replace(/\?\S*=\S*/g, "")                                                        // query strings
    .replace(/[\w.%+-]+@[\w-]+(\.[\w-]+)+/g, "<email>")
    .replace(/\beyJ[\w-]+\.[\w-]+(\.[\w-]*)?/g, "<key>")                              // JWTs
    .replace(/\b[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}\b/gi, ":id")
    .replace(/\b(?=[\w-]*\d)(?=[\w-]*[A-Za-z])[\w-]{20,}/g, "<key>")                   // keys and tokens (letters and digits)
    .replace(/\+?\d[\d ()-]{6,}\d/g, "<number>")                                     // phone numbers, long ids
    .replace(/Key \(([^)]*)\)=\([^)]*\)/g, "Key ($1)=(…)")                            // Postgres "Key (col)=(value)"
    .replace(/"([^"]*)"/g, (m, v) => /^[a-z_][a-z0-9_.]*$/.test(v) ? m : '"…"')     // keep "table_name", hide values
    .replace(/(^|[^A-Za-z])'([^']*)'/g, (m, pre, v) => /^[a-z_$][\w$.]*$/.test(v) ? m : pre + "'…'")   // code names kept; an apostrophe (can't) is not a quote
    .replace(/\s+/g, " ").trim();
  return s.slice(0, 300) || "(no message)";
}

export function errorText(e: unknown): string {
  if (e && typeof e === "object") {
    const o = e as { name?: unknown; message?: unknown };
    const m = typeof o.message === "string" ? o.message : String(e);
    return o.name && o.name !== "Error" ? `${String(o.name)}: ${m}` : m;
  }
  return String(e);
}

// PostgREST / Storage error body -> "code: message" (never details or hint, which quote row values)
export function dbErrorText(status: number, body: string): string {
  try {
    const j = JSON.parse(body);
    const code = j?.code ?? j?.statusCode ?? j?.error ?? status;
    const msg = j?.message ?? j?.msg ?? j?.error_description ?? "";
    return cleanMessage(`${code}: ${msg}`);
  } catch {
    return cleanMessage(`HTTP ${status}`);
  }
}

// Fire and forget. Never throws, never awaits.
export function recordError(io: LogIO, e: ErrorEntry): void {
  try {
    const entry: ErrorEntry = {
      source: e.source,
      route: normaliseRoute(e.route),
      status: Number.isInteger(e.status) ? e.status : null,
      message: cleanMessage(e.message),
      build: String(e.build ?? "").slice(0, 80),
      count: Math.min(Math.max(Math.trunc(Number(e.count) || 1), 1), 100),
    };
    const p = Promise.resolve().then(() => io.write(entry)).catch((err) => {
      try { io.warn("app_error_log write failed", cleanMessage(errorText(err)), JSON.stringify(entry)); } catch { /* nothing */ }
    });
    try { io.later(p); } catch { /* the write still runs */ }
  } catch { /* logging must never break a reply */ }
}

// Wraps the whole request handler, including its own nested calls (/today runs its parts through it), so a failing
// part is logged even though /today itself answers 200. scope() runs one request with its own ErrCtx.
export function withErrorLog(
  inner: (req: Request) => Promise<Response>,
  io: LogIO,
  build: string,
  scope: <T>(fn: (ctx: ErrCtx) => Promise<T>) => Promise<T>,
): (req: Request) => Promise<Response> {
  return async (req: Request) => {
    let route = "/";
    try { route = normaliseRoute(new URL(req.url).pathname); } catch { /* keep "/" */ }
    if (req.method === "OPTIONS" || route === "/client-errors") return inner(req);   // never report the reporter
    let ctx: ErrCtx = { db: null };
    let res: Response;
    try {
      res = await scope((c) => { ctx = c; return inner(req); });
    } catch (e) {
      recordError(io, { source: "server", route, status: 500, message: ctx.db ?? errorText(e), build });
      throw e;
    }
    if (res.status >= 500) {
      try {
        const copy = res.clone(), db = ctx.db, status = res.status;
        const p = copy.json().then((b) => (b && typeof b.error === "string" ? b.error : ""), () => "").then((shown) => {
          recordError(io, { source: "server", route, status, message: db ?? (shown || `HTTP ${status}`), build });
        });
        io.later(p.catch(() => null));
      } catch { /* never let logging touch the reply */ }
    }
    return res;
  };
}

// POST /client-errors body: { errors: [{ kind: "page"|"network", message, route?, build?, count? }] }, at most
// MAX_CLIENT_ERRORS entries and MAX_CLIENT_BYTES bytes. Returns the entries to record, or an error reply.
export function parseClientErrors(text: string): { entries: ErrorEntry[] } | { status: number; error: string } {
  if (new TextEncoder().encode(text).length > MAX_CLIENT_BYTES) return { status: 413, error: "too large" };
  let b: unknown;
  try { b = JSON.parse(text); } catch { return { status: 400, error: "bad body" }; }
  const list = (b as { errors?: unknown })?.errors;
  if (!Array.isArray(list) || !list.length) return { status: 400, error: "no errors" };
  if (list.length > MAX_CLIENT_ERRORS) return { status: 413, error: "too many errors" };
  const entries: ErrorEntry[] = [];
  for (const x of list as Record<string, unknown>[]) {
    if (!x || typeof x !== "object") return { status: 400, error: "bad error" };
    const message = String(x.message ?? "");
    const source: ErrorSource = x.kind === "network" || NETWORK.test(message) ? "network" : "page";
    // the page sends the screen name (or the API path that failed), never its own address
    const route = typeof x.route === "string" && /^[\w /:.-]{0,80}$/.test(x.route) ? normaliseRoute("/" + x.route.trim().replace(/^\/+/, "").replace(/\s+/g, "-").toLowerCase()) : "/unknown";
    entries.push({ source, route, status: null, message, build: String(x.build ?? "page").slice(0, 80), count: Number(x.count) || 1 });
  }
  return { entries };
}
