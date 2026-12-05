// Use soon item rule (v31, 5 Dec 2026), Edge side. The database (20261208_shift_notes_use_soon_item) is the authority:
// db/tests/use_soon_item_test.sql covers item_required / item_stale, legacy replays and the trigger. These check that the
// Edge cleans blank words, never uploads a photo for a Use soon add with no item, still lets a legacy retry reach the
// database, passes the database's code through, and leaves the other note types alone.
import assert from 'node:assert/strict';
import { test } from 'node:test';
import { noteRoute, isBlank } from '../supabase/functions/delivery-app/notes.ts';

const OP = '6f1d2c3b-4a59-4e6f-8a7b-9c0d1e2f3a4b';
const JPEG = 'data:image/jpeg;base64,' + Buffer.from([0xff, 0xd8, 0xff, 0xe0, 1, 2, 3, 4]).toString('base64');
const staff = async () => ['Fern', 'Rach'];
function stub(reply) {
  const calls = [], uploads = [];
  const rpc = async (fn, args) => { calls.push({ fn, args }); return typeof reply === 'function' ? reply(fn, args) : reply; };
  const store = { upload: async (path) => { uploads.push(path); return { error: null }; }, sign: async (p) => Object.fromEntries(p.map(x => [x, 'https://s/' + x])) };
  return { rpc, store, calls, uploads };
}
const go = (s, body) => noteRoute(s.rpc, s.store, 'POST', '/notes', async () => body, staff, false);
const USE = { op_id: OP, by: 'Fern', kind: 'use_soon', body: 'Open ricotta', use_by: '2026-12-06' };
const refused = (code, error) => ({ data: { http: 400, body: { ok: false, code, error } }, error: null });
const ok = { data: { http: 200, body: { ok: true, note: { id: 1, kind: 'use_soon', body: 'Open ricotta', item: 'Sourdough' } } }, error: null };

test('isBlank: spaces, no-break, zero-width and BOM are blank; words are not', () => {
  for (const v of [undefined, null, 7, '', '   ', '\t\n', ' ', '​ ‍', '﻿', '　⁠']) assert.equal(isBlank(v), true, JSON.stringify(v));
  for (const v of ['a', ' Jam ', ' Jam', '½']) assert.equal(isBlank(v), false, v);
});

test('Use soon with no item: reaches the database (for a legacy retry) with no photo upload; item_required passed through', async () => {
  const s = stub(refused('item_required', 'Pick the item: search and tap it, or tap Not listed? to use the words you typed.'));
  const r = await go(s, { ...USE, photo: JPEG });
  assert.equal(r.status, 400);
  assert.equal(r.body.code, 'item_required');
  assert.match(r.body.error, /Not listed\?/);
  assert.equal(s.uploads.length, 0, 'no photo uploaded for a note that the database will refuse');
  assert.equal(s.calls.length, 1);
  assert.equal(s.calls[0].args.p_stock_item_id, null);
  assert.equal(s.calls[0].args.p_item_text, null);
  assert.equal(s.calls[0].args.p_photo_path, `notes/${OP}.jpg`, 'same photo path as the original, so a legacy replay matches');
});

test('Use soon with blank typed words is treated as no item', async () => {
  for (const blank of ['   ', ' ​', '﻿\t']) {
    const s = stub(refused('item_required', 'Pick the item'));
    const r = await go(s, { ...USE, item_text: blank, photo: JPEG });
    assert.equal(r.body.code, 'item_required');
    assert.equal(s.calls[0].args.p_item_text, null, JSON.stringify(blank));
    assert.equal(s.uploads.length, 0);
  }
});

test('legacy retry: the database replays the stored no-item note and the Edge returns it', async () => {
  const s = stub({ data: { http: 200, body: { ok: true, replayed: true, note: { id: 4, kind: 'use_soon', body: 'Open ricotta', item: null, photo_path: `notes/${OP}.jpg` } } }, error: null });
  const r = await go(s, { ...USE, photo: JPEG });
  assert.equal(r.status, 200);
  assert.equal(r.body.replayed, true);
  assert.equal(r.body.note.item, null);
  assert.equal(r.body.note.photo_url, `https://s/notes/${OP}.jpg`);
});

test('Not listed words: trimmed, sent, photo uploaded first', async () => {
  const s = stub(ok);
  const r = await go(s, { ...USE, item_text: '  Sourdough  ', photo: JPEG });
  assert.equal(r.status, 200);
  assert.equal(s.calls[0].args.p_item_text, 'Sourdough');
  assert.deepEqual(s.uploads, [`notes/${OP}.jpg`]);
});

test('picked item: sent as stock_item_id; a stale pick comes back as item_stale', async () => {
  const s = stub(refused('item_stale', 'That item is no longer in the list. Search again, or tap Not listed? to type it.'));
  const r = await go(s, { ...USE, stock_item_id: 42, photo: JPEG });
  assert.equal(s.calls[0].args.p_stock_item_id, 42);
  assert.equal(s.uploads.length, 1, 'photo uploads before a picked-item add (the item can only be checked by the database)');
  assert.equal(r.status, 400);
  assert.equal(r.body.code, 'item_stale');
});

test('note text of invisible characters refused before the database (Heads-up; Use soon text is optional since v32)', async () => {
  const s = stub(ok);
  const r = await go(s, { op_id: OP, by: 'Fern', kind: 'heads_up', body: '​  ' });
  assert.equal(r.status, 400);
  assert.equal(r.body.error, 'Type the note first.');
  assert.equal(s.calls.length, 0);
});

test('other note types unchanged: no item needed; blank typed item ignored; real item still refused', async () => {
  for (const kind of ['heads_up', 'unfinished']) {
    const s = stub({ data: { http: 200, body: { ok: true, note: { id: 2, kind, body: 'x' } } }, error: null });
    const r = await go(s, { op_id: OP, by: 'Fern', kind, body: 'Courier Monday', item_text: ' ', photo: JPEG });
    assert.equal(r.status, 200, kind);
    assert.equal(s.uploads.length, 1);
    assert.equal(s.calls[0].args.p_item_text, null);
    const bad = await go(stub(ok), { op_id: OP, by: 'Fern', kind, body: 'x', item_text: 'Milk' });
    assert.match(bad.body.error, /only for Use soon/);
  }
});
