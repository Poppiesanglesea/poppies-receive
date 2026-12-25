// Made-up answers for Poppie's Owner: a stand-in for the database, in memory. Used by the offline demo and the browser tests.
// Every name, supplier and amount here is invented. The real SQL is tested in db/tests/owner_home_test.mjs.
export function ownerFixtures(clock = () => new Date()) {
  const DAY = 86400000, iso = (ms) => new Date(clock().getTime() - ms).toISOString(), H = 3600000;
  const mel = (n = 0) => new Intl.DateTimeFormat('en-CA', { timeZone: 'Australia/Melbourne' }).format(new Date(clock().getTime() + n * DAY));
  const add = (d, n) => new Date(Date.parse(d + 'T00:00:00Z') + n * DAY).toISOString().slice(0, 10), T = mel();
  const WEEK = ['Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat', 'Sun'], wd = (d) => WEEK[(new Date(d + 'T00:00:00Z').getUTCDay() + 6) % 7];
  const L = (item, qty, unit, area) => ({ item, qty, unit, area });
  const croissants = [L('Croissant', 10, 'each', 'Café'), L('Almond croissant', 4, 'each', 'Café')];
  const doc = { fresh_days: 28, staff: ['Alex', 'Bee', 'Casey'], suppliers: ['Harbour Bread', 'Gumtree Dairy', 'Blue Gate Pastry', 'Ridge Meats', 'Corner Produce', 'Baker'],
    standing: [
      { supplier: 'Harbour Bread', days: [wd(T), wd(add(T, 2)), wd(add(T, 5))], start: add(T, -60), lines: [L('Sourdough loaf', 6, 'loaves', 'Kitchen'), L('Burger buns', 24, 'each', 'Kitchen'), L('Retail rye', 2, 'loaves', 'Shop')], source: 'Demo', checked_on: add(T, -4) },
      { supplier: 'Gumtree Dairy', days: [wd(T), wd(add(T, 3))], start: add(T, -60), lines: [L('Full cream milk 2 L', 12, 'bottles', 'Café'), L('Butter', 2, 'kg', 'Kitchen')], source: 'Demo', checked_on: add(T, -7) },
      { supplier: 'Blue Gate Pastry', days: [wd(add(T, 1)), wd(add(T, 2))], start: add(T, -60), lines: croissants, source: 'Demo: past invoices only', basis: 'history' },
      { supplier: 'Ridge Meats', days: [wd(add(T, 4))], start: add(T, -60), every_weeks: 2, lines: [L('Bacon', 5, 'kg', 'Kitchen')], source: 'Demo', checked_on: add(T, -40) }],
    dated: [{ supplier: 'Gumtree Dairy', date: add(T, 3), kind: 'cancelled', source: 'Demo', checked_on: add(T, -1), note: 'Cancelled. The dairy is closed that day.' }],
    closures: [{ who: 'us', from: add(T, 7), to: add(T, 7), note: 'Closed for the day', source: 'Demo', checked_on: add(T, -9) }],
    not_known: [{ supplier: 'Corner Produce', why: 'Ordered as needed, by phone.' }] };
  const mail = [
    { id: 'd0000001', sent_at: iso(50 * H), supplier: 'Harbour Bread', order_no: 'HB-101', date: add(T, 2), confirmed: 'all', lines: [L('Sourdough loaf', 6, 'loaves', 'Kitchen'), L('Burger buns', 24, 'each', 'Kitchen')] },
    { id: 'd0000002', sent_at: iso(5 * H), supplier: 'Harbour Bread', order_no: 'HB-101', date: add(T, 2), confirmed: 'all', lines: [L('Sourdough loaf', 9, 'loaves', 'Kitchen'), L('Burger buns', 24, 'each', 'Kitchen'), L('Rye loaf', 2, 'loaves', null)] },
    { id: 'd0000003', sent_at: iso(30 * H), supplier: 'Blue Gate Pastry', order_no: 'BG-7', date: add(T, 1), confirmed: 'none', lines: croissants },
    { id: 'd0000004', sent_at: iso(3 * H), supplier: 'Blue Gate Pastry', order_no: 'BG-9', date: add(T, 1), confirmed: 'none', lines: [L('Croissant', 16, 'each', 'Café')] }];
  const review = [{ id: 'e0000001', sent_at: iso(7 * H), supplier: 'Gumtree Dairy', subject: 'Holiday delivery times', reason: 'This looks like a change to delivery days. The app couldn’t tell which ones.' },
    { id: 'e0000002', sent_at: iso(29 * H), supplier: null, subject: 'Your account', reason: 'The sender isn’t a listed supplier.' }];
  const req = (id, name, department, supplier, qty_hint, ago, status = 'open', note = null) => ({ id, stock_item_id: null, name, department, supplier, qty_hint, note, requested_by: ['Fern', 'Rach', 'Sam'][id % 3], requested_at: iso(ago), status, expected_day: null });
  const shop = [req(41, 'Lemons', 'Grocer', 'Corner Produce', '1 tray', 4 * H, 'open', 'Nearly out'), req(42, 'Rolled oats 1 kg', 'Grocer', 'Synthetic Dry Goods', '6', 26 * H), req(43, 'Terracotta pot 20 cm', 'Garden', 'Clay Works', null, 50 * H), req(44, 'Gift wrap', 'Gift Store', null, '2 rolls', 70 * H, 'on_order')];
  const kitchen = [{ id: 1, version: 2, item: 'Lemon', qty: '2 kg', note: null, area: 'Kitchen', supplier: 'Corner Produce', status: 'open', requested_by: 'Alex', requested_at: iso(3 * H), also: [{ by: 'Bee', at: iso(2 * H), qty: '1 kg', note: 'for tarts', area: 'Kitchen', supplier: null }], changed_by: 'Bee', changed_at: iso(2 * H) },
    { id: 2, version: 1, item: 'Oat milk', qty: '1 carton', note: null, area: 'Café', supplier: 'Gumtree Dairy', status: 'open', requested_by: 'Casey', requested_at: iso(20 * H), also: [], changed_by: 'Casey', changed_at: iso(20 * H) },
    { id: 3, version: 2, item: 'Baking paper', qty: '2 rolls', note: null, area: null, supplier: null, status: 'ordered', requested_by: 'Alex', requested_at: iso(60 * H), also: [], changed_by: 'Alex', changed_at: iso(22 * H) }];
  const note = (id, kind, department, body, by, ago, more = {}) => ({ id, kind, department, body, item: null, qty: null, use_by: null, urgent: false, created_by: by, created_at: iso(ago), question: kind === 'unfinished' && body.startsWith('Ask Josh: '), photo: false, ...more });
  const notes = [note(61, 'unfinished', 'Grocer', 'Ask Josh: Can we put the bruised pears out at half price?', 'Fern', 5 * H), note(62, 'unfinished', 'Cafe', 'Ask Josh: Is the group of 14 on Sunday confirmed?', 'Rach', 23 * H),
    note(63, 'unfinished', 'Grocer', 'Coolroom door seal is loose. It needs a repair.', 'Sam', 26 * H, { photo: true }), note(64, 'heads_up', null, 'Side gate code changes on Monday.', 'Fern', 9 * H), note(65, 'use_soon', 'Grocer', '', 'Rach', 9 * H, { item: 'Greek yoghurt 1 kg', qty: 4, use_by: T, urgent: true })];
  const job = (id, body, department, weekdays, repeat = 'weekly') => ({ id, kind: 'reminder', department, supplier: null, body, repeat, weekdays, start_on: add(T, -30), end_on: null, created_by: 'Josh' });
  const dow = (d) => WEEK.indexOf(wd(d)) + 1, repeating = [job(71, 'Clean the coffee grinder', 'Cafe', [dow(T), dow(add(T, 3))]), job(72, 'Water the front pots', 'Garden', [dow(add(T, 1)), dow(add(T, 4))]), job(73, 'Check fridge temperatures', null, [1, 2, 3, 4, 5, 6, 7])];
  const waste = [['a', 'Sourdough loaf', 'Cafe', 3, 'units', 'Unsold', 'Alex', 4 * H], ['b', 'Strawberries', 'Grocer', 1.5, 'kg', 'Spoiled', 'Fern', 28 * H]].map(([k, item, department, qty, unit, reason, staff, ago]) => ({ op: k.repeat(8) + '-0000-4000-8000-000000000000', logged: iso(ago), item, department, qty, unit, reason, staff, note: '', square_status: 'Check needed', decision: null, moved: false }));
  const devices = [{ id: '10000000-0000-4000-8000-000000000001', name: 'Shop counter', opens: 'grocer', apps: ['shop', 'kitchen'], pin: true, paired_at: iso(9 * DAY), last_seen: iso(H / 6), locked: false, off: false, buyer_until: null }, { id: '10000000-0000-4000-8000-000000000002', name: 'Pass bench', opens: 'kitchen', apps: ['kitchen'], pin: true, paired_at: iso(9 * DAY), last_seen: iso(2 * H), locked: false, off: false, buyer_until: null }];
  let staff = ['Fern', 'Rach', 'Sam', 'Josh'], playlist = null; const ops = new Map(); let next = 90;
  const sched = (save_as, x = {}) => ({ supplier: save_as, save_as, orphan: false, has_schedule: !!Object.keys(x).length, order_days: null, cutoff_local: null, delivery_days: null, order_channel: null, order_target: null, standing_order: null, standing_order_note: null, departments: null, schedule_confirmed_on: null, ...x });
  const schedules = [sched('Baker South', { order_days: ['Mon'], delivery_days: ['Tue'], order_channel: 'phone' }), sched('Clay Works'), sched('Gumtree Dairy', { delivery_days: ['Mon'] }), sched('Synthetic Dry Goods', { order_days: ['Tue'], cutoff_local: '14:00', delivery_days: ['Thu'], order_channel: 'email', departments: ['Grocer'], schedule_confirmed_on: add(T, -12) })];
  const tag = (d) => JSON.stringify([d.name, d.opens, d.apps, d.locked, d.off]);

  const DEPTS = [['Cafe', 1800, .34, .66], ['Grocer', 1150, .16, .31], ['Gift & Garden', 520, .22, .52], ['Not allocated', 14, 0, 0]];
  const sale = (n, base) => Math.round(base * (1 + .28 * Math.sin(n * 2.4)) * (n >= 7 && n < 14 ? .94 : 1) * 100) / 100, sum = (from, count, base) => Math.round(Array.from({ length: count }, (_, i) => sale(from + i, base)).reduce((a, b) => a + b, 0) * 100) / 100;
  const performance = () => ({ today: T, sources: { square: iso(H / 4), summaries: iso(H / 2), deputy: iso(12 * H), xero: iso(H) },
    sales: { to: add(T, -1), periods: [7, 28].map((n) => ({ days: n, from: add(T, -n), to: add(T, -1), traded: n, before_from: add(T, -2 * n), before_to: add(T, -n - 1), before_traded: n === 28 ? 27 : n, departments: DEPTS.map(([department, b]) => ({ department, now: sum(0, n, b), before: sum(n, n, b) })) })),
      daily: Array.from({ length: 14 }, (_, i) => ({ date: add(T, i - 14), sales: i === 5 ? null : DEPTS.reduce((s, [, b]) => s + sale(13 - i, b), 0) })) },
    labour: { to: add(T, -5), from: add(T, -11), before_from: add(T, -18), before_to: add(T, -12), days: 7, before_days: 7, missing: 0, before_missing: 0, sales: sum(4, 7, 3484), before_sales: sum(11, 7, 3484),
      departments: DEPTS.slice(0, 3).map(([department, b, l]) => ({ department, hours: Math.round(b * l / 4.6), cost: Math.round(sum(4, 7, b) * l), before_cost: Math.round(sum(11, 7, b) * l * 1.04), sales: sum(4, 7, b), before_sales: sum(11, 7, b) })) },
    margin: { from: add(T, -11), to: add(T, -5), before_from: add(T, -18), before_to: add(T, -12), departments: DEPTS.slice(0, 3).map(([department, b, , m]) => ({ department, sales: b * 7, costed: b * 5.6, cost: b * 5.6 * (1 - m), before_sales: b * 7, before_costed: b * 5.4, before_cost: b * 5.4 * (1 - m + .01) })) },
    spend: { from: add(T, -27), to: T, before_from: add(T, -55), before_to: add(T, -28), future: { days: 1, amount: 640 }, departments: DEPTS.slice(0, 3).map(([department, b, , m]) => ({ department, now: Math.round(b * 28 * (1 - m)), before: Math.round(b * 26 * (1 - m)) })) } });
  const shift = (name, area, from, hours, approved = true, back = 1) => { const start = Date.parse(add(T, -back) + 'T00:00:00+11:00') + from * H; return { name, area, department: { Retail: 'Grocer', 'Gifts/Garden': 'Gift & Garden' }[area] ?? 'Cafe', start: new Date(start).toISOString(), end: new Date(start + (hours + .5) * H).toISOString(), hours, approved }; };
  const J = (x) => JSON.parse(JSON.stringify(x)), open = (l) => l.filter((x) => x.status === 'open' || x.status === 'on_order' || x.status === 'ordered');
  const count = (n, since) => ({ count: n, ...(since ? { since } : {}) });
  const READ = {
    decisions: () => ({ questions: count(notes.filter((n) => n.question).length, iso(23 * H)), prices: count(3, iso(40 * H)), setup: count(1, iso(9 * H)), square: count(2), cafe: count(5), aged: { count: 4, days: 4 }, email: count(review.length, iso(29 * H)), waste: count(waste.filter((w) => !w.decision).length, iso(28 * H)), enquiries: count(0) }),
    requests: () => ({ shop: open(shop), kitchen: open(kitchen) }),
    deliveries: () => ({ schedule: { id: 1, loaded_at: iso(26 * H), doc }, mail, mail_ok_at: iso(H / 2), shop: schedules.filter((s) => s.delivery_days).map((s) => ({ supplier: s.save_as, days: s.delivery_days, departments: s.departments, confirmed_on: s.schedule_confirmed_on })) }),
    email: () => ({ ok_at: iso(H / 2), last: { at: iso(H / 2), ok: true }, review, orders: [...mail].sort((a, b) => b.sent_at < a.sent_at ? -1 : 1) }),
    today: () => ({ today: T, notes, waste, jobs: Array.from({ length: 7 }, (_, i) => add(T, i)).flatMap((d) => repeating.filter((r) => r.weekdays.includes(dow(d))).map((r) => ({ ...r, day: d, state: 'open', marked_by: null }))) }),
    team: () => ({ synced_at: iso(12 * H), last_run: { at: iso(12 * H), ok: true }, covers_to: add(T, -1), approved_to: add(T, -2), unfinished: [{ date: add(T, -1), count: 1 }],
      days: [{ date: add(T, -1), shifts: [shift('Alex', 'Kitchen', 6, 7.5), shift('Bee', 'Cafe', 7, 7.5), shift('Fern', 'Retail', 8, 8, false), shift('Rach', 'Gifts/Garden', 9, 5)] }, { date: add(T, -2), shifts: [shift('Casey', 'Cafe', 7, 6, true, 2), shift('Sam', 'Retail', 9, 8, true, 2)] }] }),
    performance, settings: () => ({ devices: devices.map((d) => ({ ...d, tag: tag(d) })), staff, kitchen_staff: doc.staff, repeating, schedules, playlist }) };

  const ok = { http: 200, body: { ok: true } }, no = (http, code, error) => ({ http, body: { ok: false, code, error } }), changed = no(409, 'changed', 'This changed since you opened it. Nothing was saved. Check what it says now and try again.');
  const drop = (l, x) => { l.splice(l.indexOf(x), 1); return ok; }, by = (l, id) => l.find((x) => x.id === id);
  const ACT = {
    shop_request(b) { const r = by(shop, b.id); if (r?.status !== b.expect) return changed; r.status = b.to; return ok; },
    kitchen_request(b) { const r = by(kitchen, b.id); if (r?.version !== b.version) return changed; Object.assign(r, { version: r.version + 1, status: { ordered: 'ordered', undo: 'open', remove: 'removed' }[b.do], changed_by: 'Josh', changed_at: iso(0) }); return ok; },
    question(b) { const n = by(notes, b.id); if (n?.body !== b.expect) return changed; drop(notes, n); if (b.answer) notes.push(note(next++, 'heads_up', n.department, `Josh to ${n.created_by}: ${b.answer} (You asked: ${n.body.slice(10)})`, 'Josh', 0)); return ok; },
    note_done(b) { const n = by(notes, b.id); return n ? drop(notes, n) : changed; }, mail_seen(b) { const m = by(review, b.id); return m ? drop(review, m) : changed; },
    waste(b) { const w = waste.find((x) => x.op === b.op); if (!w || w.decision) return changed; w.decision = b.decision; return ok; },
    job_add(b) { repeating.push({ ...job(next++, b.body, b.department, b.weekdays, b.repeat), start_on: b.start, end_on: b.end }); return ok; }, job_stop(b) { const j = by(repeating, b.id); return j ? drop(repeating, j) : changed; },
    schedule(b) { const s = schedules.find((x) => x.save_as === b.supplier); if (!s || Object.keys(b.expect).some((k) => JSON.stringify(s[k]) !== JSON.stringify(b.expect[k]))) return changed; Object.assign(s, b.set, { has_schedule: true }); return ok; },
    device(b) { const d = by(devices, b.id); if (!d || tag(d) !== b.tag) return changed; if (b.do === 'save') Object.assign(d, { name: b.name, apps: b.apps, opens: b.opens }); else Object.assign(d, b.do === 'lock' ? { locked: true } : { off: true }, { buyer_until: null }); return ok; },
    staff(b) { if (JSON.stringify(staff) !== JSON.stringify(b.expect)) return changed; staff = b.do === 'add' ? [...staff, b.name] : staff.filter((n) => n !== b.name); return ok; },
    playlist(b) { if (playlist !== b.expect) return changed; playlist = b.name; return ok; } };
  return async (fn, args) => {
    const name = fn.replace('owner_home_', '');
    if (name !== 'act') return { data: J(READ[name]()), error: null };
    const was = ops.get(args.p_op); if (was) return { data: was, error: null };
    const r = J(ACT[args.p_action](J(args.p_body))); if (r.http === 200) ops.set(args.p_op, r);
    return { data: r, error: null };
  };
}
