// invoice-reader pure helpers (no Deno / Supabase imports, so tests can run them under plain Node).
// v10, 12 Dec 2026 (Josh: "repair and harden then test", Blue Pumpkin 266635 held): see deriveUnitPrices.

// v9: freight-type descriptions. v10 adds "carriage", "handling" and a line that starts with "Delivery".
export const FREIGHT_RE =
  /freight|shipping|delivery (charge|fee|cost)|^\s*delivery\b|postage|courier|carriage|handling|fuel levy|surcharge/i;

export const num = (v: unknown) => (v === null || v === undefined || v === "" ? null : Number(v));

// deno-lint-ignore no-explicit-any
export function lineSum(x: any) {
  let s = 0;
  for (const l of x.lines ?? []) {
    const lt = num(l.line_total);
    if (lt !== null) s += lt;
    else if (num(l.qty) !== null && num(l.unit_price) !== null) s += Number(l.qty) * Number(l.unit_price);
  }
  return Math.round(s * 100) / 100;
}

// v11 (22 Dec 2026): with no printed subtotal the lines are checked against the printed total instead: they must add to
// the total, or to the total less the printed GST. Before this, an invoice with no subtotal was never checked at all.
// An invoice that prints neither keeps the old answer (ok, "no printed subtotal").
// deno-lint-ignore no-explicit-any
export function totalsOk(x: any) {
  const near = (d: number, base: number) => Math.abs(d) <= Math.max(1, Math.abs(base) * 0.01);
  const sub = num(x.totals?.subtotal);
  if (sub === null) {
    const total = num(x.totals?.total), gst = num(x.totals?.gst);
    if (total === null || Number.isNaN(total)) return { ok: true, diff: null as number | null, note: "no printed subtotal" as string | null };
    const sum = lineSum(x), exGst = gst === null || Number.isNaN(gst) ? total : total - gst;
    const diffs = [sum - exGst, sum - total].map((d) => Math.round(d * 100) / 100);
    const diff = Math.abs(diffs[0]) <= Math.abs(diffs[1]) ? diffs[0] : diffs[1];
    return { ok: near(diff, total), diff, note: "no printed subtotal; checked against the printed total" };
  }
  const diff = Math.round((lineSum(x) - sub) * 100) / 100;
  return { ok: near(diff, sub), diff, note: null };
}

// What the lines were compared with, in words, for the re-read prompt and the hold reason.
// deno-lint-ignore no-explicit-any
export const printedBasis = (x: any) => num(x.totals?.subtotal) !== null ? `printed subtotal ${x.totals.subtotal}`
  : `printed total ${x.totals?.total} (GST ${x.totals?.gst ?? "not printed"}, no subtotal printed)`;

// v11: the model's answer was cut off (or refused): the tool input may be missing lines, so it must never be booked.
export function cutOff(stopReason: unknown): string | null {
  if (stopReason === "max_tokens" || stopReason === "model_context_window_exceeded") return "invoice reading was cut off before the end (too many lines for one read)";
  if (stopReason === "refusal") return "the model declined to read this file";
  return null;
}

export type Derived = { line: number; d: string; qty: number; line_total: number; unit_price: number };

// v8: derive a unit price from the printed line value when the invoice prints none.
// v9: freight-type lines with no quantity but a printed value book as qty 1 at that value.
// v10: the v9 rule only fired when the model left unit_price null. On 9-10 Dec five invoices (Blue Pumpkin 266635,
// Feel Good Food 358914 + 358918, Cherry Tree 160166, PFD lx286396) were held because the model ALSO filled
// unit_price for the freight line ($0 shipping, $3.95 fuel levy). Now a freight-type line with no quantity books as
// qty 1 at its printed value, taken from line_total, or from unit_price when no line value was read. If both are
// present and disagree by more than 1 cent the line is left alone (still held), because we can't tell which is right.
// Same guard as v8/v9: only when the lines already add to the printed subtotal, and never on statements.
// deno-lint-ignore no-explicit-any
export function deriveUnitPrices(x: any, tcOk: boolean): Derived[] {
  const derived: Derived[] = [];
  if (!tcOk || x.kind === "statement") return derived;
  // deno-lint-ignore no-explicit-any
  (x.lines ?? []).forEach((l: any, i: number) => {
    const q = num(l.qty), lt = num(l.line_total), up0 = num(l.unit_price);
    if (q === null || Number.isNaN(q)) {
      if (!FREIGHT_RE.test(String(l.description ?? ""))) return;
      const ltOk = lt !== null && !Number.isNaN(lt), upOk = up0 !== null && !Number.isNaN(up0);
      if (!ltOk && !upOk) return;
      if (ltOk && upOk && Math.abs((lt as number) - (up0 as number)) > 0.01) return;
      const v = ltOk ? (lt as number) : (up0 as number);
      l.qty = 1; l.unit_price = v;
      derived.push({ line: i + 1, d: l.description, qty: 1, line_total: v, unit_price: v });
      return;
    }
    if (up0 !== null) return;
    if (q === 0) {
      if (lt === null || lt === 0) { l.unit_price = 0; derived.push({ line: i + 1, d: l.description, qty: 0, line_total: 0, unit_price: 0 }); }
      return;
    }
    if (lt === null || Number.isNaN(lt) || (lt !== 0 && Math.sign(lt) !== Math.sign(q))) return;
    const up = Math.round((Math.abs(lt) / Math.abs(q)) * 10000) / 10000;
    l.unit_price = up;
    derived.push({ line: i + 1, d: l.description, qty: q, line_total: lt, unit_price: up });
  });
  return derived;
}
