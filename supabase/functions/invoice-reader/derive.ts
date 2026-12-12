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

// deno-lint-ignore no-explicit-any
export function totalsOk(x: any) {
  const sub = num(x.totals?.subtotal);
  if (sub === null) return { ok: true, diff: null as number | null, note: "no printed subtotal" as string | null };
  const diff = Math.round((lineSum(x) - sub) * 100) / 100;
  return { ok: Math.abs(diff) <= Math.max(1, Math.abs(sub) * 0.01), diff, note: null };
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
