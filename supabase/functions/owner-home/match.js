// COPIED from poppies-kitchen public/match.js (branch claude/project-thread-tlkxye, c9c7c2f). Don't edit here.
// Used by the page and the server, so both agree on what counts as the same item.
// "Lemons", "lemon" and "LEMON " match; so do "Milk 2 L" and "2L milk".
export function words(text) {
  const s = String(text ?? "").toLowerCase().normalize("NFKD").replace(/[\u0300-\u036f]/g, "")
    .replace(/['’]/g, "").replace(/[^\p{L}\p{N}.%]+/gu, " ").replace(/\.(?!\d)/g, " ")
    .replace(/(\d)\s+(kg|g|ml|l|lt|litre|litres)\b/g, "$1$2").replace(/(\d)(lt|litres?)\b/g, "$1l");
  return s.split(" ").filter(Boolean).map(w =>
    /^[a-z]{3,}oes$/.test(w) ? w.slice(0, -2) : /^[a-z]{2,}[a-rt-z]s$/.test(w) ? w.slice(0, -1) : w);
}
export const itemKey = (text) => words(text).sort().join(" ");
// "same" = the same item; "similar" = every word of the shorter name is in the longer one ("milk" and "oat milk")
export function compare(a, b) {
  const x = words(a), y = words(b);
  if (!x.length || !y.length) return "";
  if ([...x].sort().join(" ") === [...y].sort().join(" ")) return "same";
  const [s, l] = x.length <= y.length ? [x, y] : [y, x];
  return s.every(w => l.includes(w)) ? "similar" : "";
}

// Is this delivery for this area? One rule for Home's numbers, the day strip and the cards, so they always agree.
// Nothing sorted yet, or no items listed, counts for everyone. No area means All.
export const concerns = (delivery, area) => !area || !delivery.lines.length || delivery.lines.some((l) => !l.area || l.area === area);
export const tally = (view, area) => {
  const ours = view.deliveries.filter((d) => d.status !== "not_coming" && concerns(d, area)), check = ours.filter((d) => d.status === "check").length;
  return { due: ours.length - check, check };
};
