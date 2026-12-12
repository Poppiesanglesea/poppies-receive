// Run: node --experimental-strip-types supabase/functions/invoice-reader/derive.test.ts
// (or: deno test supabase/functions/invoice-reader/derive.test.ts)
// Fixtures are the real extractions of the invoices the reader held on 6-10 Dec 2026, trimmed to what matters.
import { deriveUnitPrices, num, totalsOk } from "./derive.ts";

let fails = 0;
function check(name: string, cond: boolean, extra?: unknown) {
  console.log(`${cond ? "PASS" : "FAIL"} ${name}${cond ? "" : " " + JSON.stringify(extra)}`);
  if (!cond) fails++;
}
// the same "no quantity / no unit price" hold rule processInvoice applies after deriveUnitPrices
// deno-lint-ignore no-explicit-any
function holdsAfter(x: any) {
  const tc = totalsOk(x);
  deriveUnitPrices(x, tc.ok);
  const h: string[] = [];
  // deno-lint-ignore no-explicit-any
  (x.lines ?? []).forEach((l: any, i: number) => {
    if (num(l.qty) === null) h.push(`line ${i + 1} "${l.description}": no quantity printed`);
    if (num(l.unit_price) === null) h.push(`line ${i + 1} "${l.description}": no unit price`);
  });
  return { h, x };
}
const L = (description: string, qty: number | null, unit_price: number | null, line_total: number | null) => ({ description, qty, unit_price, line_total });

// 1. Blue Pumpkin 266635 (10 Dec): $0 shipping, model filled both unit_price and line_total with 0
{
  const { h, x } = holdsAfter({ kind: "invoice", totals: { subtotal: 50.0 }, lines: [
    L("Almond Caramel Crunch Multipack 175g (CTN 4)", 4, 12.5, 50),
    L("Shipping Cost (Trinc Surfcoast (Pick Thursday))", null, 0, 0)] });
  check("Blue Pumpkin $0 shipping no longer holds", h.length === 0, h);
  check("Blue Pumpkin shipping booked as qty 1 @ $0", x.lines[1].qty === 1 && x.lines[1].unit_price === 0, x.lines[1]);
}
// 2. Feel Good Food 358914 (9 Dec), full extraction
{
  const { h } = holdsAfter({ kind: "invoice", totals: { gst: 9.04, total: 171.99, subtotal: 162.95 }, lines: [
    L("House of Goodness - Pork & Spring Onion Dumplings 285g x 8 (Carton) (Frozen)", 1, 72.6, 72.6),
    L("Mister Nosh - GF Apple & Rhubarb Crumble 400g x 8 (Carton) (Frozen)", 1, 90.35, 90.35),
    L("Shipping Cost (Thu)", null, 0, 0)] });
  check("Feel Good Food 358914 no longer holds", h.length === 0, h);
}
// 3. Cherry Tree 160166 (10 Dec): "Freight" $0
{
  const { h } = holdsAfter({ kind: "invoice", totals: { subtotal: 14.16 }, lines: [L("Beef Mince", 0.495, 28.61, 14.16), L("Freight", null, 0, 0)] });
  check("Cherry Tree Freight no longer holds", h.length === 0, h);
}
// 4. PFD lx286396 (8 Dec): fuel levy $3.95 in both fields
{
  const { h, x } = holdsAfter({ kind: "invoice", totals: { subtotal: 998.15 }, lines: [L("5L(2) VANILLA ICE CREAM", 14, 19, 266), L("Other lines", 1, 728.2, 728.2), L("Fuel Levy (GST Excl)", null, 3.95, 3.95)] });
  check("PFD fuel levy no longer holds", h.length === 0, h);
  check("PFD fuel levy qty 1 @ 3.95", x.lines[2].qty === 1 && x.lines[2].unit_price === 3.95, x.lines[2]);
}
// 5. v9 case still works: value only, no unit price
{
  const { h, x } = holdsAfter({ kind: "invoice", totals: { subtotal: 22 }, lines: [L("Tea", 1, 10, 10), L("Freight", null, null, 12)] });
  check("v9 value-only freight still books qty 1 @ 12", h.length === 0 && x.lines[1].unit_price === 12, x.lines[1]);
}
// 6. unit price only (no line value read): books when the lines still add to the subtotal ($0 delivery);
//    a non-zero one leaves the lines short of the subtotal, so the totals guard keeps it held (safe side)
{
  const { h, x } = holdsAfter({ kind: "invoice", totals: { subtotal: 10 }, lines: [L("Tea", 1, 10, 10), L("Delivery", null, 0, null)] });
  check("unit-price-only $0 delivery books qty 1 @ 0", h.length === 0 && x.lines[1].qty === 1, x.lines[1]);
  const r2 = holdsAfter({ kind: "invoice", totals: { subtotal: 19.5 }, lines: [L("Tea", 1, 10, 10), L("Delivery", null, 9.5, null)] });
  check("unit-price-only $9.50 delivery stays held (totals guard)", r2.h.length === 1, r2.h);
}
// 7. conflicting values: stays held
{
  const { h } = holdsAfter({ kind: "invoice", totals: { subtotal: 10 }, lines: [L("Tea", 1, 10, 10), L("Freight", null, 5, 0)] });
  check("freight with conflicting unit price and line value stays held", h.length === 1 && /no quantity/.test(h[0]), h);
}
// 8. Sally Stanley 202627 (non-freight lines with no qty): stays held
{
  const { h } = holdsAfter({ kind: "invoice", totals: { gst: null, total: 595, subtotal: 595 }, lines: [
    L("WEEK DAYS", 5, 47, 235), L("SATURDAY", null, 53, null), L("SUNDAY", 6, 60, 360), L("PUBLIC HOLIDAY", null, 90, null)] });
  check("Sally Stanley (not freight) still holds on both lines", h.length === 2, h);
}
// 9. product line with no qty never gets a made-up qty
{
  const { h } = holdsAfter({ kind: "invoice", totals: { subtotal: 20 }, lines: [L("Organic Beef Bone Broth 500ml", null, 20, 20)] });
  check("product line with no qty still holds", h.length === 1, h);
}
// 10. totals don't add up: freight rule does not fire
{
  const { h } = holdsAfter({ kind: "invoice", totals: { subtotal: 500 }, lines: [L("Tea", 1, 10, 10), L("Freight", null, 0, 0)] });
  check("totals mismatch: freight rule does not fire", h.some((s) => /Freight/.test(s)), h);
}
// 11. v8 rule unchanged (TDLC: line value + qty, no unit price)
{
  const { h, x } = holdsAfter({ kind: "invoice", totals: { subtotal: 17.44 }, lines: [L("AFTER DINNER AMUSEMENTS", 2, null, 17.44)] });
  check("v8 derived unit price unchanged (8.72)", h.length === 0 && x.lines[0].unit_price === 8.72, x.lines[0]);
}
// 12. statements untouched
{
  const x = { kind: "statement", totals: { subtotal: 0 }, lines: [L("Freight", null, 0, 0)] };
  check("statements untouched", deriveUnitPrices(x, true).length === 0 && x.lines[0].qty === null);
}

console.log(fails ? `\n${fails} FAILED` : "\nall passed");
if (fails) throw new Error(`${fails} failed`);
