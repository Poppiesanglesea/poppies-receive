#!/usr/bin/env node
// Poppie's Owner on this computer: the real page and the real Edge code (core.ts) with made-up data. No network, no keys, no live system.
//   node --experimental-strip-types scripts/owner-local.mjs [port]      then open the address it prints
//   OWNER_DB=<local database> …                                          uses the real SQL on a throwaway PostgreSQL instead (db/tests/owner_home_db.sh)
import http from 'node:http';
import { execFile } from 'node:child_process';
import { readFileSync, existsSync } from 'node:fs';
import { fileURLToPath } from 'node:url';
import { join, extname, normalize } from 'node:path';
import { handle } from '../supabase/functions/owner-home/core.ts';
import { ownerFixtures } from './owner-fixtures.mjs';
import { app as staffApp } from './mock-staff-server.mjs';

export const OWNER = 'e'.repeat(48), DEVICE = 'd'.repeat(48);
const root = fileURLToPath(new URL('..', import.meta.url));
export const psql = (db, sql) => new Promise((ok, no) => { const p = execFile('psql', ['-X', '-q', '-At', '-v', 'ON_ERROR_STOP=1', '-d', db, '-f', '-'], { maxBuffer: 1e8 }, (e, out, err) => e ? no(new Error(err)) : ok(out.trim())); p.stdin.end(sql); });
const lit = (v) => v == null ? 'null' : `'${String(typeof v === 'object' ? JSON.stringify(v) : v).replace(/'/g, "''")}'`;
export const dbRpc = (db) => async (fn, args) => { try { return { data: JSON.parse(await psql(db, `set role service_role; select public.${fn}(${Object.entries(args).map(([k, v]) => `${k} => ${lit(v)}`).join(', ')});`)), error: null }; } catch (e) { return { data: null, error: { message: e.message } }; } };
const TYPES = { '.html': 'text/html', '.png': 'image/png', '.webmanifest': 'application/manifest+json' };

// before(path, req) can answer instead: [status, body], or 'drop' to cut the connection, or 'lose' to do the work and then cut it
export async function serve({ port = 0, rpc = ownerFixtures(), before = async () => null } = {}) {
  const state = { owner: OWNER, log: [], before };
  const server = http.createServer(async (req, res) => {
    const url = new URL(req.url, 'http://x'), fn = url.pathname.match(/^\/functions\/v1\/owner-home(\/.*)$/);
    const send = (s, b, type = 'application/json') => { res.writeHead(s, { 'content-type': type, 'cache-control': 'no-store' }); res.end(type === 'application/json' ? JSON.stringify(b) : b); };
    if (fn) {
      let raw = ''; for await (const c of req) raw += c;
      state.log.push({ method: req.method, path: fn[1], headers: req.headers, body: raw ? JSON.parse(raw) : null });
      const early = await state.before(fn[1], req);
      if (early === 'drop') return req.socket.destroy();
      if (Array.isArray(early)) return send(...early);
      const out = await handle(rpc, async (k) => k === 'delivery_owner_key' ? state.owner : DEVICE, req.method, fn[1], new Headers(req.headers), async () => JSON.parse(raw));
      if (early === 'lose') return req.socket.destroy();
      return send(out.status, out.body);
    }
    const shop = url.pathname.match(/^\/functions\/v1\/[a-z-]+(\/.*)$/);          // the staff app's own server: made-up answers, for a staff device
    if (shop) { let raw = ''; for await (const c of req) raw += c; return send(...await staffApp(req.method, shop[1] + url.search, raw ? JSON.parse(raw) : null)); }
    let file = normalize(join(root, decodeURIComponent(url.pathname))); if (file.endsWith('/')) file += 'index.html';
    if (!file.startsWith(root) || !TYPES[extname(file)] || !existsSync(file)) return send(404, 'not found', 'text/plain');
    const type = TYPES[extname(file)];
    send(200, type === 'text/html' ? readFileSync(file, 'utf8').replaceAll('https://xcolpextsojdtbfscvse.supabase.co', `http://127.0.0.1:${server.address().port}`) : readFileSync(file), type);
  });
  await new Promise((r) => server.listen(port, '127.0.0.1', r));
  return Object.assign(state, { url: `http://127.0.0.1:${server.address().port}/owner/`, close: () => { server.closeAllConnections(); return new Promise((r) => server.close(r)); } });
}
if (process.argv[1] === fileURLToPath(import.meta.url)) {
  const s = await serve({ port: Number(process.argv[2] || 8790), ...(process.env.OWNER_DB ? { rpc: dbRpc(process.env.OWNER_DB) } : {}) });
  console.log(`Poppie's Owner with ${process.env.OWNER_DB ? 'the local database ' + process.env.OWNER_DB : 'made-up data'}: ${s.url}#owner=${OWNER}`);
}
