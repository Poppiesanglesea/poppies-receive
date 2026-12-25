// xero-api v17: the rotating Xero refresh token must never be lost to a database hiccup. Synthetic, no network.
import { readFileSync } from 'node:fs';
import { stripTypeScriptTypes } from 'node:module';
import vm from 'node:vm';
import assert from 'node:assert/strict';
import { test } from 'node:test';

const source = stripTypeScriptTypes(readFileSync(new URL('../supabase/functions/xero-api/index.ts', import.meta.url), 'utf8').replace(/^import .*createClient.*;$/m, ''));
const past = '2026-01-01T00:00:00Z', future = '2099-01-01T00:00:00Z';
function app({ expires = past, onToken } = {}) {
  let handler, n = 0;
  const db = { row: { id: 1, tenant_id: 'T', access_token: 'A0', refresh_token: 'R0', access_expires_at: expires } };
  const f = { read: 0, probe: 0, save: 0, lostReply: 0 }, used = [], sent = [];
  const outage = { data: null, error: { message: 'outage' } };
  const sb = {
    rpc: async () => ({ data: true, error: null }),
    from(table) {
      let body = null; const where = {};
      const run = () => {
        if (table !== 'xero_oauth') return { data: null, error: null };
        if (!body) return f.read > 0 ? (f.read--, outage) : { data: db.row && { ...db.row }, error: null };
        const k = 'refresh_token' in body ? 'save' : 'probe';
        if (f[k] > 0) { f[k]--; return outage; }
        if (where.refresh_token && where.refresh_token !== db.row.refresh_token) return { data: [], error: null };
        Object.assign(db.row, body);
        if (k === 'save' && f.lostReply > 0) { f.lostReply--; return outage; }
        return { data: [{ id: 1 }], error: null };
      };
      const q = { then: (ok, no) => Promise.resolve().then(run).then(ok, no) };
      for (const m of ['select', 'maybeSingle', 'insert']) q[m] = () => q;
      q.eq = (k, v) => { where[k] = v; return q; };
      q.update = (b) => { body = b; return q; };
      return q;
    },
  };
  const ctx = vm.createContext({ createClient: () => sb, console: { error() {} }, setTimeout: (g) => setTimeout(g, 0), URL, URLSearchParams, Response, Request, Headers, Date, Uint8Array, btoa,
    Deno: { env: { get: () => 'x' }, serve: (h) => { handler = h; } },
    fetch: async (u, o) => {
      if (String(u).includes('identity.xero.com')) {
        const rt = o.body.get('refresh_token'); used.push(rt);
        const r = onToken?.(rt, db); if (r) return r;
        n++; return Response.json({ access_token: 'A' + n, refresh_token: 'R' + n, expires_in: 1800 });
      }
      sent.push(o.headers.Authorization); return Response.json({ ok: 1 });
    } });
  vm.runInContext(source, ctx);
  const get = async () => { const r = await handler(new Request('https://x.invalid/xero-api', { method: 'POST', headers: { 'x-proxy-key': 'k' }, body: '{"path":"api.xro/2.0/Organisation"}' })); return { status: r.status, body: await r.json() }; };
  return { db, f, used, sent, get };
}
test('a current token is used without refreshing', async () => {
  const a = app({ expires: future }); assert.equal((await a.get()).status, 200); assert.deepEqual([a.used, a.sent], [[], ['Bearer A0']]);
});
test('an old token is refreshed and saved', async () => {
  const a = app(); assert.equal((await a.get()).status, 200); assert.deepEqual([a.used, a.db.row.refresh_token, a.sent], [['R0'], 'R1', ['Bearer A1']]);
});
test('a database that refuses writes: the token is not spent', async () => {
  const a = app(); a.f.probe = 1; assert.equal((await a.get()).status, 502); assert.deepEqual([a.used, a.db.row.refresh_token], [[], 'R0']);
  assert.equal((await a.get()).status, 200); assert.equal(a.db.row.refresh_token, 'R1');
});
test('the new token is saved after failed tries', async () => {
  const a = app(); a.f.save = 4; await a.get(); assert.equal(a.db.row.refresh_token, 'R1');
});
test('a save that never works is kept and saved by the next call, without spending the old token again', async () => {
  const a = app(); a.f.save = 5; assert.equal((await a.get()).status, 200); assert.equal(a.db.row.refresh_token, 'R0');
  assert.equal((await a.get()).status, 200); assert.deepEqual([a.db.row.refresh_token, a.used], ['R1', ['R0']]);
});
test('a save whose reply was lost still counts as saved', async () => {
  const a = app(); a.f.lostReply = 1; await a.get(); await a.get(); assert.deepEqual([a.db.row.refresh_token, a.used], ['R1', ['R0']]);
});
test('calls arriving together refresh once', async () => {
  const a = app(); const r = await Promise.all([a.get(), a.get(), a.get()]); assert.ok(r.every((x) => x.status === 200)); assert.deepEqual(a.used, ['R0']);
});
test('another copy refreshed first: its saved token is used', async () => {
  const a = app({ onToken: (rt, db) => { Object.assign(db.row, { access_token: 'B1', refresh_token: 'RB', access_expires_at: future }); return Response.json({ error: 'invalid_grant' }, { status: 400 }); } });
  assert.equal((await a.get()).status, 200); assert.deepEqual([a.sent, a.db.row.refresh_token], [['Bearer B1'], 'RB']);
});
test('a newer saved token (a reconnect) is never overwritten', async () => {
  const a = app({ onToken: (rt, db) => { Object.assign(db.row, { access_token: 'NEW', refresh_token: 'RNEW', access_expires_at: future }); } });
  await a.get(); assert.equal(a.db.row.refresh_token, 'RNEW');
});
test('an unreadable database is not reported as "not connected"; a missing connection still is', async () => {
  const a = app(); a.f.read = 2; const r = await a.get(); assert.equal(r.status, 502); assert.doesNotMatch(r.body.error, /not connected/);
  a.db.row = null; assert.match((await a.get()).body.error, /not connected/);
});
