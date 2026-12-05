// Use soon text optional (v32, 5 Dec 2026), Edge side. The database (20261209_shift_notes_use_soon_optional_text) is
// the authority; db/tests/use_soon_optional_text_test.sql covers it. These check the Edge sends '' for a blank Use soon
// text and still refuses blank text on the other kinds before the database.
import assert from 'node:assert/strict';
import { test } from 'node:test';
import { noteRoute } from '../supabase/functions/delivery-app/notes.ts';

const OP = '6f1d2c3b-4a59-4e6f-8a7b-9c0d1e2f3a4b';
const staff = async () => ['Fern', 'Rach'];
function stub() {
  const calls = [];
  const rpc = async (fn, args) => { calls.push({ fn, args }); return { data: { http: 200, body: { ok: true, note: { id: 1, kind: args.p_kind, body: args.p_body, item: 'Ricotta 1kg' } } }, error: null }; };
  return { rpc, store: { upload: async () => ({ error: null }), sign: async () => ({}) }, calls };
}
const go = (s, body) => noteRoute(s.rpc, s.store, 'POST', '/notes', async () => body, staff, false);
const USE = { op_id: OP, by: 'Fern', kind: 'use_soon', use_by: '2026-12-06', stock_item_id: 9 };

test('Use soon with no text, empty text, spaces or invisible characters: sent as empty text', async () => {
  for (const body of [undefined, null, '', '   ', ' ​']) {
    const s = stub();
    const r = await go(s, { ...USE, body });
    assert.equal(r.status, 200, JSON.stringify(body));
    assert.equal(s.calls[0].args.p_body, '');
    assert.equal(r.body.note.body, '');
  }
});

test('Use soon text, when given, is trimmed and sent; the 280 cap still applies', async () => {
  const s = stub();
  await go(s, { ...USE, body: '  top shelf  ' });
  assert.equal(s.calls[0].args.p_body, 'top shelf');
  const t = stub();
  const r = await go(t, { ...USE, body: 'x'.repeat(281) });
  assert.equal(r.status, 400);
  assert.equal(t.calls.length, 0);
});

test('Heads-up and Unfinished job still need text', async () => {
  for (const kind of ['heads_up', 'unfinished']) for (const body of [undefined, '', '  ', '​']) {
    const s = stub();
    const r = await go(s, { op_id: OP, by: 'Fern', kind, body });
    assert.equal(r.status, 400, kind);
    assert.equal(r.body.error, 'Type the note first.');
    assert.equal(s.calls.length, 0);
  }
});
