// Staff pilots (v27): Today's Labels to print / Done today (was This shift), short/damaged claims (Dench bread helper removed in v28). Synthetic data; fake DOM, fetch and clock.
import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { test } from 'node:test';
import vm from 'node:vm';

const script = readFileSync(new URL('../index.html', import.meta.url), 'utf8').match(/<script>([\s\S]*?)<\/script>/)[1];
const flush = async () => { for (let i = 0; i < 6; i++) await new Promise(r => setImmediate(r)); };
const IN_PILOT = '2026-12-06T00:00:00Z', AFTER = '2026-12-19T02:00:00Z';

function page(routes, { owner = false, now = IN_PILOT } = {}) {
  const elements = new Map(), calls = [], clip = [];
  const el = id => { if (!elements.has(id)) elements.set(id, { value: '', innerHTML: '', textContent: '', checked: false, disabled: false, dataset: {} }); return elements.get(id); };
  const T = new Date(now).getTime();
  class FakeDate extends Date { constructor(...a) { super(...(a.length ? a : [T])); } static now() { return T; } }
  const ctx = vm.createContext({
    location: { hash: '', pathname: '/' }, history: { replaceState() {} },
    localStorage: { getItem: k => (k === 'pd_key' ? 'd'.repeat(48) : owner && k === 'pd_owner' ? 'e'.repeat(48) : null), setItem() {} },
    window: { scrollTo() {} }, navigator: { clipboard: { writeText: async t => { clip.push(t); } } },
    document: { getElementById: el, querySelector: () => null, addEventListener() {}, createElement: () => ({ style: {} }), head: { appendChild() {} }, body: { appendChild() {} } },
    setTimeout: () => 0, clearTimeout() {}, setInterval: () => 0, clearInterval() {}, Intl, Date: FakeDate, Math, JSON, Promise,
    crypto: { randomUUID: () => 'op-' + Math.random().toString(36).slice(2) },
    fetch: async (url, opts = {}) => {
      const path = url.replace(/^https:\/\/[^/]+\/functions\/v1\/[^/]+/, ''), body = opts.body ? JSON.parse(opts.body) : null;
      calls.push({ path, method: opts.method || 'GET', body });
      const r = await routes(path, body, calls);
      if (r === 'offline') throw new TypeError('Failed to fetch');
      return { ok: r[0] >= 200 && r[0] < 300, status: r[0], json: async () => r[1] };
    },
  });
  const run = s => vm.runInContext(s, ctx);
  run(script);
  return { run, el, calls, clip, app: () => el('app').innerHTML, posts: () => calls.filter(c => c.method === 'POST') };
}
const DEFAULT = [200, { owner: false, items: [], cards: [], recent: [], months: [], staff: [] }];

// ---------- This shift
const SHIFT = { today: '2026-12-06', now: '2026-12-06T00:00:00Z', owner: false,
  counts_open: [{ task_id: 1, source_id: 'syn-1', supplier: 'Fresh Test', invoice_date: '2026-12-05', description: 'Kale bunch' }],
  counts_done: [{ task_id: 2, supplier: 'Fresh Test', description: 'Leeks', count: 12, status: 'done', by: 'Fern', at: '2026-12-05T22:00:00Z' },
                { task_id: 3, supplier: 'Fresh Test', description: 'New thing', count: 3, status: 'escalated', setup: 'automatic', by: 'Rach', at: '2026-12-05T22:30:00Z' }],
  tags_open: [{ task_id: 4, source_id: 'syn-1', supplier: 'Fresh Test', name: 'Apples' }], tags_done_today: 2,
  labels_ready: [{ receipt_id: 'r-1', kind: 'photo', supplier: 'Gift Test', department: 'Gift Store', at: '2026-12-05T21:00:00Z' }],
  low_on_order: [{ id: 7, name: 'Milk Test', supplier: 'Dairy Test', requested_by: 'Fern', status: 'on_order' }],
  low_open: [{ id: 8, name: 'Oats Test', requested_by: 'Rach', status: 'open' }],
  low_arrived_today: [{ id: 9, name: 'Rice Test', status: 'received' }],
  claims_open: [{ id: 5, supplier: 'Fresh Test', description: 'Pears', kind: 'short', qty_affected: 1, status: 'reported' }] };

test('Today: no "This shift" button; claims on Deliveries for staff and on the Josh tab for the owner; no bread order button for anyone', async () => {
  const s = page(async p => p === '/recent' ? [200, { owner: false, items: [] }] : DEFAULT);
  await s.run('homeScreen()'); await flush();
  assert.doesNotMatch(s.app(), /This shift|shiftScreen/);
  assert.equal(s.run('typeof shiftScreen'), 'undefined');
  await s.run('goTab("deliveries")'); await flush();
  assert.match(s.app(), /onclick="claimsScreen\(\)">Supplier claims/);
  assert.doesNotMatch(s.app(), /bread/i);
  const o = page(async p => p === '/recent' ? [200, { owner: true, items: [] }] : p === '/deliveries' ? [200, { owner: true, staff: [], cards: [] }] : p.startsWith('/owner-cafe') ? [200, []] : DEFAULT, { owner: true });
  await o.run('goTab("josh")'); await flush();
  assert.doesNotMatch(o.el('own-needs').innerHTML, /bread/i);
  assert.equal(o.run('typeof breadScreen'), 'undefined');
  assert.match(o.el('own-needs').innerHTML, /claimsScreen\(\)">supplier claims/);
});

test('Today: Labels to print and Done today come from /shift after Today is drawn; nothing to type, writes nothing', async () => {
  const a = page(async p => p === '/shift' ? [200, SHIFT] : DEFAULT);
  await a.run('homeScreen()');
  assert.match(a.app(), /Notes for next shift/, 'Today is drawn before /shift answers');
  await flush();
  const l = a.el('labels').innerHTML, d = a.el('donetoday').innerHTML;
  assert.match(l, /Labels to print <span class="muted">\(1\)[\s\S]*In Square — print the label[\s\S]*itemsScreen\(&quot;r-1&quot;\)/);
  assert.match(d, /<details class="ndone" id="done-details"><summary>Done today: 2 counts, 2 shelf tags, 1 arrived from Running low<\/summary>/);
  assert.doesNotMatch(d, /<details[^>]* open/, 'collapsed');
  assert.match(d, /Leeks: 12 counted by Fern/);
  assert.match(d, /New thing: 3 counted by Rach at [^<]* — new product, being set up automatically/);
  assert.match(d, /2 shelf tags changed/);
  assert.match(d, /Rice Test arrived/);
  for (const h of [a.app(), l, d]) assert.doesNotMatch(h, /<input|<textarea|Kale bunch|Change tag|Oats Test|Milk Test|Pears/, 'counts, tags, Running low and claims stay where they already are');
  assert.equal(a.posts().length, 0);
});
test('Today: empty day hides Labels to print; a failed /shift leaves the rest of Today', async () => {
  const empty = { ...SHIFT, counts_open: [], counts_done: [], tags_open: [], tags_done_today: 0, labels_ready: [], low_on_order: [], low_open: [], low_arrived_today: [], claims_open: [] };
  const a = page(async p => p === '/shift' ? [200, empty] : DEFAULT);
  await a.run('homeScreen()'); await flush();
  assert.equal(a.el('labels').innerHTML, '');
  assert.equal(a.el('donetoday').innerHTML, '');
  const b = page(async p => p === '/shift' ? [500, { error: 'x' }] : DEFAULT);
  await b.run('homeScreen()'); await flush();
  assert.match(b.el('donetoday').innerHTML, /Couldn&#39;t load labels and Done today[\s\S]*loadShiftBits\(\)">Try again/);
  assert.match(b.app(), /Notes for next shift/);
});
test('Today: /shift answering after leaving Today draws nothing', async () => {
  let release; const gate = new Promise(r => { release = r; });
  const a = page(async p => p === '/shift' ? (await gate, [200, SHIFT]) : DEFAULT);
  await a.run('homeScreen()'); await a.run('goTab("stock")'); release(); await flush();
  assert.equal(a.el('labels').innerHTML, '');
});

// ---------- claims
const INV = { source_id: 'syn-1', supplier: 'Fresh Test', invoice_number: 'F1', invoice_date: '2026-12-05', open_jobs: 0, owner: false,
  lines: [{ line_no: 1, description: 'Apples 10kg', qty: 4, unit: 'box', status: 'booked' }, { line_no: 2, description: 'Nothing', qty: 0, status: 'booked' }] };
const CLAIM = { id: 5, source_id: 'syn-1', line_no: 1, supplier: 'Fresh Test', invoice_number: 'F1', invoice_date: '2026-12-05', description: 'Apples 10kg',
  unit: 'box', invoiced_qty: 4, kind: 'short', qty_received: 3, qty_affected: 1, reported_by: 'Fern', status: 'reported', events: [{ action: 'report', note: 'box missing', by: 'Fern', at: '2026-12-06T00:00:00Z' }] };
function claimPage(onPost, opt = {}) {
  const state = { claims: opt.claims || [] };
  const a = page(async (p, b, calls) => {
    if (p === '/recent-deliveries/syn-1') return [200, { ...INV, owner: !!opt.owner }];
    if (p === '/claims' && !b) return [200, { owner: !!opt.owner, staff: ['Fern', 'Rach'], pilot: { open: opt.now !== AFTER }, claims: state.claims }];
    if (p.startsWith('/claims')) return onPost(p, b, state, calls);
    return DEFAULT;
  }, opt);
  return { ...a, state };
}
async function openForm(a) { await a.run("invoiceScreen('syn-1')"); await flush(); a.run("claimForm('syn-1', 1)"); await flush(); }
const fill = (a, rec, aff, note = '') => { a.el('cf-rec').value = rec; a.el('cf-aff').value = aff; a.el('cf-note').value = note; };

test('claims: the line button shows only during the pilot and only on lines with a quantity', async () => {
  const a = claimPage(() => [500, {}]);
  await a.run("invoiceScreen('syn-1')"); await flush();
  assert.equal((a.app().match(/Short\/damaged<\/button>/g) || []).length, 1);
  assert.match(a.app(), /claimForm\(&quot;syn-1&quot;, 1\)/);
  const late = claimPage(() => [500, {}], { now: AFTER });
  await late.run("invoiceScreen('syn-1')"); await flush();
  assert.doesNotMatch(late.app(), /Short\/damaged/);
});
test('claims: form checks kind, quantities and name before sending; short fills in the missing count', async () => {
  const a = claimPage(() => [500, {}]);
  await openForm(a);
  assert.match(a.app(), /Apples 10kg — invoiced <b>4 box/);
  assert.match(a.app(), /doesn't change stock, the invoice or Square/);
  a.run('claimSave()');
  assert.match(a.el('cf-msg').innerHTML, /Tap Short or Damaged first/);
  a.run("claimKind('short')"); fill(a, '4', '1'); a.run('claimSave()');
  assert.match(a.el('cf-msg').innerHTML, /Short means fewer than 4 arrived/);
  a.el('cf-aff').value = ''; a.el('cf-rec').value = '1'; a.run('claimAuto()');
  assert.equal(a.el('cf-aff').value, '3', 'missing = invoiced - arrived');
  a.el('cf-aff').value = '4'; a.run('claimSave()');
  assert.match(a.el('cf-msg').innerHTML, /Missing can be 1 to 3/);
  a.el('cf-aff').value = '3'; a.run('claimSave()');
  assert.match(a.el('cf-msg').innerHTML, /Tap your name first/);
  a.run("claimKind('damaged')"); fill(a, '4', '5'); a.run("claimBy('Fern')"); a.run('claimSave()');
  assert.match(a.el('cf-msg').innerHTML, /Damaged can be 1 to 4 \(no more than arrived\)/);
  assert.equal(a.posts().length, 0);
});
test('claims: an uncertain save keeps the answers and re-sends the same op_id; success opens the claims list', async () => {
  let n = 0;
  const a = claimPage((p, b, state) => { n++; if (n === 1) return [503, { ok: false, code: 'uncertain' }]; state.claims = [CLAIM]; return [200, { ok: true, claim: CLAIM }]; });
  await openForm(a);
  a.run("claimKind('short')"); a.run("claimBy('Fern')"); fill(a, '3', '1', 'box missing');
  await a.run('claimSave()'); await flush();
  assert.match(a.el('cf-msg').innerHTML, /couldn&#39;t confirm whether this was saved[\s\S]*won&#39;t be saved twice/);
  assert.equal(a.el('cf-rec').value, '3');
  await a.run('claimSave()'); await flush();
  const posts = a.posts();
  assert.equal(posts.length, 2);
  assert.equal(posts[0].body.op_id, posts[1].body.op_id, 'same op_id on retry');
  assert.deepEqual({ ...posts[1].body, op_id: 'x' }, { source_id: 'syn-1', line_no: 1, kind: 'short', qty_received: 3, qty_affected: 1, note: 'box missing', by: 'Fern', op_id: 'x' });
  assert.match(a.app(), /Saved\. Short 1 × Apples 10kg is reported for Josh/);
  assert.match(a.app(), /Short: 1 missing — 3 of 4 box arrived/);
  assert.match(a.app(), /box missing <span class="muted">— Fern, Sun, 6 Dec/, 'note dated by the Melbourne day (00:00 UTC = 11 am Sun)');
});
test('claims: already reported goes to the existing claim; a refusal shows the server message', async () => {
  const a = claimPage((p, b, state) => { state.claims = [CLAIM]; return [409, { ok: false, code: 'already_reported', error: 'This line is already reported as short.' }]; });
  await openForm(a);
  a.run("claimKind('short')"); a.run("claimBy('Rach')"); fill(a, '3', '1');
  await a.run('claimSave()'); await flush();
  assert.match(a.app(), /This line is already reported as short/);
  const b = claimPage(() => [409, { ok: false, code: 'pilot_closed', error: 'Short and damaged claims can be reported from 5 to 18 December.' }]);
  await openForm(b);
  b.run("claimKind('short')"); b.run("claimBy('Rach')"); fill(b, '3', '1');
  await b.run('claimSave()'); await flush();
  assert.match(b.el('cf-msg').innerHTML, /from 5 to 18 December/);
});
test('claims list: staff see no cost and no status buttons; notes need a name; owner sees value and must give evidence to close', async () => {
  const withCost = { ...CLAIM, affected_value_ex_gst: 30 };
  const s = claimPage((p, b) => [200, { ok: true, claim: { ...CLAIM, events: [...CLAIM.events, { action: 'note', note: b.note, by: b.by, at: '2026-12-06T01:00:00Z' }] } }], { claims: [CLAIM] });
  await s.run('claimsScreen()'); await flush();
  assert.doesNotMatch(s.app(), /ex GST|Close|Credit received|Replacement due/);
  assert.match(s.app(), /Trial 5–18 December/);
  s.el('cn-5').value = 'photo taken';
  s.run("claimAct(5, 'note')");
  assert.match(s.el('cm-5').innerHTML, /Who's adding this\?/);
  await s.run("CLAIM_BY(5, 'Rach')"); await flush();
  assert.equal(s.posts()[0].body.by, 'Rach');
  assert.match(s.app(), /Note added[\s\S]*photo taken/);
  const o = claimPage((p, b) => [200, { ok: true, claim: { ...withCost, status: b.action } }], { claims: [withCost], owner: true });
  await o.run('claimsScreen()'); await flush();
  assert.match(o.app(), /\$30\.00 ex GST \(only you see this; nothing is posted\)/);
  o.el('cn-5').value = '';
  o.run("claimAct(5, 'closed')");
  assert.match(o.el('cm-5').innerHTML, /Type the evidence first/);
  assert.equal(o.posts().length, 0);
  await o.run("claimAct(5, 'replacement_due')"); await flush();
  assert.deepEqual([o.posts()[0].body.action, o.posts()[0].body.by], ['replacement_due', 'Josh']);
  assert.match(o.app(), /Claim marked replacement due/);
});
test('claims list after the pilot: reporting closed message, open claims still there', async () => {
  const a = claimPage(() => [500, {}], { claims: [CLAIM], now: AFTER });
  await a.run('claimsScreen()'); await flush();
  assert.match(a.app(), /Reporting was open 5–18 December\. Open claims stay here until Josh closes them/);
  assert.match(a.app(), /Apples 10kg/);
});

// ---------- claim photos (5 Dec 2026)
test('claim photo: optional photo on the form, sent with the report; a new photo is a new op; Remove photo clears it', async () => {
  const a = claimPage((p, b, state) => { state.claims = [{ ...CLAIM, kind: 'damaged', has_photo: true, photo_url: 'https://signed.example/claims/a.jpg?t=1' }];
    return [200, { ok: true, claim: CLAIM }]; });
  await openForm(a);
  a.run("claimKind('damaged')");
  assert.match(a.app(), /Photo of the damage <span class="muted">\(optional, helps Josh claim it\)/);
  assert.match(a.app(), /Add photo<input type="file" accept="image\/\*" capture="environment"/);
  a.run("CLAIMF.photo = 'data:image/jpeg;base64,/9j/AAAA'; drawClaimForm(true)");
  assert.match(a.app(), /Remove photo/);
  a.run("claimBy('Fern')"); fill(a, '4', '1', 'cracked');
  await a.run('claimSave()'); await flush();
  const p = a.posts()[0].body;
  assert.equal(p.photo, 'data:image/jpeg;base64,/9j/AAAA');
  assert.equal(p.kind, 'damaged');
  assert.match(a.app(), /Saved\. Damaged 1 × Apples 10kg is reported for Josh\. Photo attached\./);
  assert.match(a.app(), /<img class="nthumb" src="https:\/\/signed\.example\/claims\/a\.jpg\?t=1"/);
  a.run('claimPhoto(5)');
  assert.match(a.app(), /<h2>Damaged: Apples 10kg<\/h2>[\s\S]*<img src="https:\/\/signed\.example\/claims\/a\.jpg\?t=1"/);
  assert.match(a.app(), /Back to claims/);
});
test('claim photo: no photo sends no photo field; photo_failed shows its own message', async () => {
  const a = claimPage(() => [503, { ok: false, code: 'photo_failed', retry: true, error: "The photo didn't upload. Tap Save claim again, or remove the photo." }]);
  await openForm(a);
  a.run("claimKind('short')");
  assert.match(a.app(), /Photo <span class="muted">\(optional, e\.g\. the docket\)/);
  a.run("claimBy('Fern')"); fill(a, '3', '1');
  await a.run('claimSave()'); await flush();
  assert.ok(!('photo' in a.posts()[0].body));
  a.run("CLAIMF.photo = 'data:image/jpeg;base64,/9j/BBBB'");
  await a.run('claimSave()'); await flush();
  assert.notEqual(a.posts()[0].body.op_id, a.posts()[1].body.op_id, 'adding a photo makes it a new report');
  assert.match(a.el('cf-msg').innerHTML, /The photo didn&#39;t upload/);
});
test('claim photo: a photo that could not be signed says "photo not loaded"', async () => {
  const a = claimPage(() => [500, {}], { claims: [{ ...CLAIM, has_photo: true, photo_url: null }] });
  await a.run('claimsScreen()'); await flush();
  assert.match(a.app(), /photo not loaded/);
  assert.doesNotMatch(a.app(), /nthumb/);
});

test('Shared printed check leaves the queue only on confirmation, with undo and stale-save recovery',async()=>{
  let rev=0;
  const item={receipt_id:"ee2b8e4c-233f-40bb-822a-827ef8ef982e",kind:"count",description:"Soap <A>"};
  const a=page(async(p,b)=>{
    if(p==="/shift/label"){
      if(b.revision!==rev)return [409,{}];
      assert.equal(b.receipt_id,item.receipt_id);
      assert.equal(b.printed,rev===0);
      rev++;return [200,{ok:true}];
    }
    if(p==="/shift")return [200,{labels_ready:rev===1?[]:[{...item,revision:rev}],labels_printed:rev===1?[{...item,revision:rev}]:[]}];
    return DEFAULT;
  });
  await a.run("homeScreen()");await flush();
  assert.match(a.el("labels").innerHTML,/Soap &lt;A&gt;[\s\S]*Mark printed/);
  const save=(on,v)=>a.run("saveLabel('"+item.receipt_id+"',"+on+","+v+",{})");
  await save(true,0);
  assert.doesNotMatch(a.el("labels").innerHTML,/Labels to print/);
  assert.match(a.el("labels").innerHTML,/Printed labels[\s\S]*Undo/);
  await save(false,1);
  await save(true,0);
  assert.match(a.el("print-result").innerHTML,/Refresh Today/);
  assert.match(a.el("labels").innerHTML,/Labels to print/);
  assert.equal(rev,2);
});
test('Grocer use-by reviews follow Melbourne calendar days without writing prices',async()=>{
  const a=page(async()=>DEFAULT);
  const hint=(d,dept="Grocer")=>a.run('dateAction({kind:"use_soon",department:"'+dept+'",use_by:melDate('+d+')})');
  assert.equal(hint(4),"");
  assert.match(hint(3),/Check stock/);
  assert.match(hint(2),/Review markdown · 2 days/);
  assert.match(hint(1),/Review markdown · 1 day/);
  assert.doesNotMatch(hint(1,"Cafe"),/markdown/);
  assert.match(hint(0),/Use by today/);
  assert.match(hint(-1),/remove from sale/);
  assert.doesNotMatch(hint(-1),/Review markdown/);
  assert.equal(a.posts().length,0);
});

test('Labels to print v47: laid out like shelf tags, never a price or a print button next to a Don\'t print (15 Dec 2026)', async () => {
  const ok = (item, price, per = null, variation = null) => ({ state: 'ok', item, variation, price, per });
  const rows = [
    { receipt_id: 'a', kind: 'count', description: 'Lettuce', revision: 0, at: '2026-12-15T08:00:00Z', square: [ok('Cos Lettuce', 4.5, 'each', 'Baby (Organic)')] },
    { receipt_id: 'b', kind: 'count', description: 'Kale', revision: 0, square: [ok('Kale <b>', 12.9, 'per kg')] },
    { receipt_id: 'c', kind: 'count', description: 'Herbs', revision: 0, square: [{ state: 'no_price', item: 'Mixed Herbs', variation: null }] },
    { receipt_id: 'd', kind: 'count', description: 'Jam', revision: 0, square: [{ state: 'archived', item: 'Old Jam', variation: 'Large', price: 8 }] },
    { receipt_id: 'e', kind: 'count', description: 'Tea', revision: 0, square: [{ state: 'inactive', item: 'Gone Tea', variation: 'Tin' }] },
    { receipt_id: 'f', kind: 'count', description: 'Missing', revision: 0, square: [{ state: 'not_found' }] },
    { receipt_id: 'g', kind: 'count', description: 'Unlinked', revision: 0, square: [{ state: 'not_linked' }] },
    { receipt_id: 'h', kind: 'count', description: 'Empty', revision: 0, square: [] },
    { receipt_id: 'j', kind: 'photo', supplier: 'Gift Test', revision: 2, square: [1, 2, 3, 4].map(n => ok('Mug ' + n, 10 + n)).concat([{ state: 'archived', item: 'Mug 5' }]) },
    { receipt_id: 'k', kind: 'count', description: 'Odd', revision: 0, square: [{ state: 'ok', item: 'Zero', price: 0 }, { state: 'bogus', item: 'Q', price: 3 }] },
    { receipt_id: 's', kind: 'count', description: 'Honey', revision: 0, square: [{ state: 'stale', item: 'Old Sync Honey', variation: 'Jar', price: 11 }] },
    { receipt_id: 'm', kind: 'photo', supplier: 'All good', revision: 3, square: [1, 2, 3, 4, 5].map(n => ok('Cup ' + n, 5 + n)) },
  ];
  const printed = [{ ...rows[0], receipt_id: 'p', description: 'Printed lettuce', revision: 1, printed_at: '2026-12-15T09:30:00Z' },
    { ...rows[3], receipt_id: 'p2', description: 'Printed jam', revision: 4 }];
  const a = page(async p => p === '/shift' ? [200, { labels_ready: rows, labels_printed: printed }] : DEFAULT);
  await a.run('homeScreen()'); await flush();
  const l = a.el('labels').innerHTML;
  assert.match(l, /<h3 style="margin-top:0">Print these shelf labels<\/h3>/);
  assert.match(l, /<th>Product<\/th><th>Shelf price<\/th>/);
  assert.doesNotMatch(l, /In Square — print the label|Mark printed|Mark all printed/, 'new layout has one wording');
  const parts = l.split(/class="label-(?:group|done)"/);
  const row = key => { const r = parts.filter(x => x.includes('<b>' + key + '</b>') || x.includes('<h3>' + key + '</h3>')); assert.equal(r.length, 1, key); return r[0]; };
  const printable = (key, id, rev, label) => { const r = row(key);
    assert.match(r, new RegExp('saveLabel\\(&quot;' + id + '&quot;,true,' + rev + ',this\\)">' + label + '<'));
    assert.doesNotMatch(r, /Not ready|Don’t print/); return r; };
  const blocked = key => { const r = row(key);
    assert.doesNotMatch(r, /saveLabel|printed<\/button>/, key);
    assert.match(r, /Not ready to print\. Ask Josh to check the lines marked Don’t print\./, key);
    assert.match(r, /<span class="sq-warn">Don’t print<\/span>/, key); return r; };
  assert.match(printable('Lettuce', 'a', 0, 'Label printed'), /<td>Cos Lettuce — Baby \(Organic\)<\/td><td><b>\$4\.50<\/b> each<\/td>/);
  assert.match(printable('Kale', 'b', 0, 'Label printed'), /<td>Kale &lt;b&gt;<\/td><td><b>\$12\.90<\/b> per kg<\/td>/);
  assert.match(blocked('Herbs'), /Mixed Herbs<small class="sq-warn">No fixed price in Square\.<\/small>/);
  assert.match(blocked('Jam'), /Old Jam — Large<small class="sq-warn">Archived in Square\.<\/small>/);
  assert.match(blocked('Tea'), /Gone Tea — Tin<small class="sq-warn">No longer active in Square\.<\/small>/);
  assert.match(blocked('Missing'), /<td><span class="muted">Square item not found<\/span><\/td>/);
  assert.match(blocked('Unlinked'), /<td><span class="muted">Not linked to a Square item<\/span><\/td>/);
  assert.match(blocked('Empty'), /No Square item linked/);
  assert.match(blocked('Honey'), /Old Sync Honey — Jar<small class="sq-warn">Square details out of date\.<\/small>/);
  assert.doesNotMatch(row('Jam') + row('Honey'), /\$8|\$11/);
  const j = blocked('Gift Test');   // every line listed; one archived line blocks the group; View items kept
  assert.match(j, /Mug 4<\/td><td><b>\$14\.00<\/b><\/td>[\s\S]*Mug 5<small class="sq-warn">Archived/);
  assert.match(j, /itemsScreen\(&quot;j&quot;\)">View items/);
  assert.doesNotMatch(blocked('Odd'), /\$0\.00|\$3\.00/);
  const m = printable('All good', 'm', 3, 'All 5 labels printed');
  assert.match(m, /itemsScreen\(&quot;m&quot;\)">View items/);
  // Printed: ticked with when, Undo kept, even when a printed group now needs checking
  assert.match(row('Printed lettuce'), /✓ Labels printed · [^<]+<\/span>[\s\S]*saveLabel\(&quot;p&quot;,false,1,this\)">Undo/);
  assert.match(row('Printed jam'), /✓ Labels printed<\/span>[\s\S]*saveLabel\(&quot;p2&quot;,false,4,this\)">Undo/);
  assert.doesNotMatch(row('Printed jam'), /Not ready/);
  assert.equal(a.posts().length, 0);
});

test('Labels to print v47: older server without `square` keeps the old rows and wording', async () => {
  const rows = [{ receipt_id: 'i', kind: 'count', description: 'Old server', revision: 0 }, { receipt_id: 'o', kind: 'photo', supplier: 'Old photo', revision: 1 }];
  const a = page(async p => p === '/shift' ? [200, { labels_ready: rows, labels_printed: [{ receipt_id: 'q', kind: 'count', description: 'Old printed', revision: 2 }] }] : DEFAULT);
  await a.run('homeScreen()'); await flush();
  const l = a.el('labels').innerHTML;
  assert.match(l, /Print in Square under Items\. Once every label in a row is printed/);
  assert.doesNotMatch(l, /Print these shelf labels|label-table|Don’t print|sq-warn/);
  assert.match(l, /Old server<\/b><br><span class="muted">In Square — print the label[\s\S]*saveLabel\(&quot;i&quot;,true,0,this\)">Mark printed/);
  assert.match(l, /saveLabel\(&quot;o&quot;,true,1,this\)">Mark all printed/);
  assert.match(l, /Old printed[\s\S]*Marked printed[\s\S]*saveLabel\(&quot;q&quot;,false,2,this\)">Undo/);
});

test('Labels to print v47: a refused Mark printed (check_required) says why and keeps the row', async () => {
  const item = { receipt_id: 'r1', kind: 'count', description: 'Lettuce', revision: 0, square: [{ state: 'ok', item: 'Cos', price: 4, per: 'each' }] };
  const a = page(async (p, o) => p === '/shift/label' ? [409, { error: 'x', check_required: true }]
    : p === '/shift' ? [200, { labels_ready: [item], labels_printed: [] }] : DEFAULT);
  await a.run('homeScreen()'); await flush();
  assert.match(a.el('labels').innerHTML, /saveLabel\(&quot;r1&quot;,true,0,this\)">Label printed/);
  await a.run('saveLabel("r1",true,0,{})'); await flush();
  assert.deepEqual(a.posts().find(x => x.path === '/shift/label').body, { receipt_id: 'r1', printed: true, revision: 0 });
  assert.match(a.el('print-result').innerHTML, /need checking with Josh before printing/);
});

test('claims keep unsent notes through photos and saving another claim, then clear on a new visit',async()=>{
  const a=claimPage(()=>[200,{ok:true,claim:CLAIM}],{owner:true,claims:[{...CLAIM,photo_url:'fixture'}, {...CLAIM,id:6}]});
  await a.run('claimsScreen()');
  a.run('claimDraft(6,"credit <ref>");claimPhoto(5);drawClaims()');
  assert.match(a.app(),/value="credit &lt;ref&gt;"/);
  a.el('cn-5').value='checked';
  await a.run('claimAct(5,"note")');await flush();
  assert.match(a.app(),/value="credit &lt;ref&gt;"/);
  await a.run('claimsScreen()');
  assert.doesNotMatch(a.app(),/credit &lt;ref&gt;/);
});
test('editing a staff note invalidates the old name picker',async()=>{
  const a=claimPage(()=>[200,{ok:true,claim:CLAIM}],{claims:[CLAIM]});
  await a.run('claimsScreen()');
  a.el('cn-5').value='original';a.run('claimAct(5,"note")');
  a.el('cn-5').value='updated';a.run('claimDraft(5,"updated");CLAIM_BY(5,"Fern")');
  assert.equal(a.posts().length,0);
  await a.run('claimAct(5,"note");CLAIM_BY(5,"Rach")');await flush();
  assert.equal(a.posts()[0].body.note,'updated');
});
test('a late response cannot overwrite a reopened claims list or the current evidence',async()=>{
  let release;
  const a=claimPage(()=>new Promise(resolve=>{release=resolve}),{owner:true,claims:[CLAIM]});
  await a.run('claimsScreen()');
  a.el('cn-5').value='earlier';
  const save=a.run('claimAct(5,"note")'); await flush();
  a.state.claims=[{...CLAIM,status:'credit_received'}];
  await a.run('claimsScreen()');a.run('claimDraft(5,"new reference")');
  release([200,{ok:true,claim:CLAIM}]);await save;await flush();
  assert.equal(a.run('CLAIMS.claims[0].status'),'credit_received');
  assert.equal(a.run('CLAIMS.drafts[5]'),'new reference');
});
