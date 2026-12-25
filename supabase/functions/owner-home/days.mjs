// COPIED from poppies-kitchen src/days.mjs (branch claude/project-thread-tlkxye, c9c7c2f), without its file checker. Don't edit here.
// The owner page must work out a day exactly as the kitchen iPads do. test/owner-home-edge.test.mjs compares the two copies when both repos are present.
// What is coming on a given day, and how sure we are. Pure functions: no clock, no database.
export const WEEK = ["Mon", "Tue", "Wed", "Thu", "Fri", "Sat", "Sun"];
export const FRESH_DAYS = 28;   // a proposal, not a rule: set "fresh_days" in the schedule file to change it. A usual order nobody has checked for longer is "check", not "expected"

const DAY = 86400000;
const num = (d) => Date.parse(d + "T00:00:00Z") / DAY;         // whole days, so daylight saving can't shift a date
export const addDays = (d, n) => new Date((num(d) + n) * DAY).toISOString().slice(0, 10);
export const daysBetween = (a, b) => num(b) - num(a);
export const weekday = (d) => WEEK[(new Date(num(d) * DAY).getUTCDay() + 6) % 7];
export const isDate = (s) => typeof s === "string" && /^\d{4}-\d{2}-\d{2}$/.test(s) && !Number.isNaN(Date.parse(s + "T00:00:00Z"))
  && new Date(s + "T00:00:00Z").toISOString().slice(0, 10) === s;
const MEL = new Intl.DateTimeFormat("en-CA", { timeZone: "Australia/Melbourne", year: "numeric", month: "2-digit", day: "2-digit" });
export const melbourneDate = (at) => MEL.format(at);

export function occurs(rule, date) {
  if (date < rule.start || (rule.end && date > rule.end) || !rule.days.includes(weekday(date))) return false;
  // fortnightly counts from the Monday of the week the order started
  const monday = (d) => addDays(d, -WEEK.indexOf(weekday(d)));
  return (daysBetween(monday(rule.start), monday(date)) / 7) % (rule.every_weeks ?? 1) === 0;
}
const covers = (c, date) => date >= c.from && date <= c.to;

function changes(usual, lines) {
  const before = new Map((usual ?? []).map(l => [l.item, l]));
  const out = lines.map(l => {
    const b = before.get(l.item); before.delete(l.item);
    return !usual ? l : !b ? { ...l, extra: true } : b.qty !== l.qty ? { ...l, usual_qty: b.qty } : l;
  });
  return { lines: out, dropped: [...before.values()].map(l => l.item) };
}

// Puts orders read from supplier emails over the loaded file. For one supplier and day the newest email wins; amounts are never added together.
// Where the emails, or the email and the file, can't both be right, the day turns to check and says why.
export function withMail(doc, orders) {
  if (!orders.length) return doc;
  const days = new Map(), dated = [...doc.dated];
  for (const o of orders) { const k = o.supplier + "|" + o.date; days.set(k, [...(days.get(k) ?? []), o]); }
  const same = (a, b) => a?.length === b.length && b.every(l => a.some(x => x.item === l.item && x.qty === l.qty));
  for (const all of days.values()) {
    const m = all.sort((a, b) => a.sent_at - b.sent_at || (a.id < b.id ? -1 : 1)).at(-1), numbers = [...new Set(all.map(o => o.order_no).filter(Boolean))];
    const i = dated.findIndex(d => d.supplier === m.supplier && d.date === m.date), file = dated[i], sent = melbourneDate(new Date(m.sent_at));
    const newer = !file || (file.as_of ? m.sent_at > Date.parse(file.as_of) : sent > file.checked_on);
    const unclear = file && !file.as_of && sent === file.checked_on && !same(file.lines, m.lines);
    const conflict = numbers.length > 1 ? `There are ${numbers.length} orders for this day (${numbers.join(", ")}). This is the newest. They aren't added together, so check which one is right.`
      : file?.kind === "cancelled" && (newer || unclear) ? "This day was cancelled, but there's also an order email for it."
      : unclear ? "An order email from the same day doesn't match what was typed in." : null;
    if (!newer && !conflict) continue;
    const row = { supplier: m.supplier, date: m.date, kind: "order", confirmed: conflict ? "none" : m.confirmed, lines: m.lines, checked_on: sent,
      source: `${m.confirmed === "all" ? "Order confirmation" : "Order"} email${m.order_no ? " " + m.order_no : ""}, read automatically (Gmail ${m.id})`, ...(conflict ? { conflict } : {}) };
    if (file) dated[i] = row; else dated.push(row);
  }
  return { ...doc, dated };
}

// status, about the DAY:   confirmed (the supplier has confirmed this date) | expected (usual or placed order, not confirmed)
//                          check (can't tell) | not_coming (cancelled, or the supplier says no deliveries)
// amounts, about the QTYs: confirmed (by the supplier, for this date) | ordered (what we asked for) | usual | history | unknown
// A pattern seen only in past invoices (basis: "history") is never better than check. Nobody has told us it's a standing order.
// They are kept apart on purpose: a supplier confirming a date says nothing about how much is coming.
export function dayView(doc, date, today) {
  const closed = (who) => doc.closures.find(c => c.who === who && covers(c, date));
  const us = closed("us"), holiday = closed("all");
  const deliveries = [];
  const names = new Set([...doc.standing, ...doc.dated].map(x => x.supplier));
  for (const supplier of names) {
    const dated = doc.dated.find(d => d.supplier === supplier && d.date === date);
    const usual = doc.standing.find(r => r.supplier === supplier && occurs(r, date));
    if (!dated && !usual) continue;
    const shut = closed(supplier);
    const from = dated ?? usual;
    const history = usual?.basis === "history";
    const row = (status, why, src = from) => deliveries.push({ supplier, status, why, source: src.source, checked_on: src.checked_on ?? null,
      ...(history ? { history } : {}),
      ...(status === "not_coming" ? { amounts: null, lines: [], dropped: [] } : amounts) });
    const amounts = dated?.lines ? { amounts: dated.confirmed === "all" ? "confirmed" : "ordered", ...changes(usual?.lines, dated.lines) }
      : usual ? { amounts: history ? "history" : "usual", ...changes(null, usual.lines) } : { amounts: "unknown", lines: [], dropped: [] };
    const sure = dated?.kind === "order" && dated.confirmed !== "none";   // the supplier has confirmed at least the day

    if (dated?.conflict) row("check", dated.conflict);
    else if (dated?.kind === "cancelled") row("not_coming", dated.note || "Cancelled for this day.");
    else if (sure && shut?.deliveries === "none") row("check", `This day was confirmed, but ${supplier} also says no deliveries this day.`);
    else if (sure && us) row("check", "This day was confirmed, but we're closed this day.");
    else if (sure) row("confirmed", dated.note || (usual ? "" : "Extra order, not one of the usual days."));
    else if (shut?.deliveries === "none") row("not_coming", shut.note || "No deliveries this day.", shut);
    else if (us) row("check", "We're closed, and there's no cancellation on file. It may still come.");
    else if (!dated && history) row("check", `${shut?.note ? shut.note + " " : ""}Past invoices only. There's no booking or standing order on file for this day.`);
    else if (shut?.deliveries === "unknown") row("check", shut.note || "This supplier hasn't confirmed this day.", shut);
    else if (holiday && shut?.deliveries !== "normal") row("check", `${holiday.note || "Public holiday"}. The supplier hasn't confirmed this day.`);
    else if (dated) row("expected", dated.note || "We placed this order. The supplier hasn't confirmed the day.");
    else if (daysBetween(usual.checked_on, today) > (doc.fresh_days ?? FRESH_DAYS)) row("check", `Usual order, but nobody has checked it for ${daysBetween(usual.checked_on, today)} days.`);
    else row("expected", shut?.note || "Usual order. Not confirmed for this date.", shut ?? usual);
  }
  const rank = { check: 0, confirmed: 1, expected: 2, not_coming: 3 };
  deliveries.sort((a, b) => rank[a.status] - rank[b.status] || a.supplier.localeCompare(b.supplier));
  return { date, closed: us ? us.note || "We're closed." : null, holiday: holiday?.note ?? null, deliveries };
}

