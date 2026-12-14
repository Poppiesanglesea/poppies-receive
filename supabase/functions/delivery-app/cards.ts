// Delivery cards for the shop iPad (v42, 14 Dec 2026). Pure, so test/guided-shifts-server-edge.test.mjs can cover it.
// - Price holds ('hold') and missing-price jobs ('noprice') are Josh's decisions, not staff work (Josh, 14 Dec: take
//   them off the staff lists). Without the owner key they are removed from each card and 'open' is recounted, so no
//   staff list or count can include them. The owner key gets every job, as before.
// - age_days (Melbourne days since the job was created) is added to each open shelf-tag and count job from
//   delivery_open_job_ages(), for the "carried over" mark (2+ days). If ages could not be read, jobs just carry none.
const OWNER_ONLY_KINDS = ["hold", "noprice"];

export function deliveryCards(cards: unknown, ages: Record<string, unknown> | null, owner: boolean) {
  if (!Array.isArray(cards)) return [];
  return cards.map((c: any) => {
    if (!c || typeof c !== "object" || !Array.isArray(c.tasks)) return c;
    const tasks = c.tasks
      .filter((t: any) => owner || !OWNER_ONLY_KINDS.includes(t?.kind))
      .map((t: any) => {
        const a = ages && t && (t.kind === "tag" || t.kind === "count") && t.status === "open" ? ages[String(t.id)] : undefined;
        return typeof a === "number" && Number.isInteger(a) && a >= 0 ? { ...t, age_days: a } : t;
      });
    const out = { ...c, tasks };
    if (!owner) out.open = tasks.filter((t: any) => t?.status === "open").length;
    return out;
  });
}
