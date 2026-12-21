import { createClient } from "jsr:@supabase/supabase-js@2";

// Poppie's Xero bridge (standard Web app, OAuth2 auth code + rotating refresh token).
// Routes:
//   GET  /xero-api/connect?state=..  one-time link from public.xero_connect_link() -> Xero consent
//   GET  /xero-api/callback          Xero redirect; stores tokens + tenant
//   POST /xero-api                   API proxy; x-proxy-key checked against Vault 'xero_proxy_key'
// Writes approved by Josh (POST/PUT only, guarded below):
//   24 Nov 2026: Invoices  - bills only (Type ACCPAY); no VOIDED, no attachments/history
//   25 Nov 2026 (v13): Invoices DELETED allowed (Josh: "unblock from deleting", 09:02). Xero itself only lets
//                            DRAFT / SUBMITTED (awaiting approval) bills be deleted; approved bills must be voided,
//                            which stays blocked. Each deletion still needs Josh's yes per the reconcile skill.
//   24 Nov 2026: Contacts  - create/update; no ARCHIVED, no attachments
//   24 Nov 2026: Payroll   - Timesheets (DRAFT/APPROVED), PayRuns (create/update as DRAFT only, never POSTED),
//                            Payslip line edits (Xero rejects edits on posted runs)
//   24 Nov 2026 (v9/v11): ManualJournals - department reclass only: every line on account 200 (sales), 230/231
//                            (purchases), 232 (super) or 233 (wages); each account nets to zero; 200/230/231 lines
//                            must be BASEXCLUDED; Status DRAFT or POSTED
//   25 Nov 2026 (v12): ManualJournals VOIDED allowed ONLY for the 8 superseded monthly reclass journals listed in
//                            VOID_ALLOW (Josh asked Claude to void them, 25 Nov 08:38). Nothing else can be voided.
//   24 Nov 2026 (v10): BankTransactions - tracking-only updates of existing transactions. The original is read
//                            from Xero first; type, contact, date, totals and every line's account/amount/tax must match.
//                            (Xero itself refuses edits to reconciled transactions.)
//   POST /xero-api/sync              read-only mirror of CreditNotes + Payments into Supabase (24 Nov 2026, Josh approved);
//                                    x-proxy-key required; GET only; cron 'xero_sync' every 3 h
//                                    v8 (24 Nov 2026): also mirrors bills (ACCPAY, from 20 Mar 2026) via upsert_xero_bills
//   v15 (27 Nov 2026): proxy GETs that return a file (e.g. Invoices/{id}/Attachments/{name}) return
//                      {binary, content_type, length, base64} instead of mangled text. Read-only change.
//   v16 (10 Dec 2026, Josh: Supabase improvements): the x-proxy-key check (rpc xero_proxy_key_ok) retries once on a
//                      database error and answers 503 instead of 401, so a hiccup on the first call of a batch is no
//                      longer reported as a wrong key. First time this function's source is kept in the repo
//                      (copied from live v15; only keyOk() and its two callers changed). No write rules changed.
//   v17 (22 Dec 2026, Josh: harden the app and Supabase): Xero replaces the refresh token each time it is used, so losing
//                      the new one means reconnecting Xero by hand. Now: the database must accept a write before the
//                      token is used; the new token is saved with retries and, if that still fails, kept in memory and
//                      saved on the next call; calls arriving together share one refresh; and if another copy of this
//                      function refreshed first, its saved token is used. An unreadable database is no longer reported as
//                      "Xero not connected". Only getAccess() changed. No write rules changed.

const sb = createClient(Deno.env.get("SUPABASE_URL")!, Deno.env.get("SUPABASE_SERVICE_ROLE_KEY")!);
const REDIRECT = "https://xcolpextsojdtbfscvse.supabase.co/functions/v1/xero-api/callback";
const SCOPES = [
  "offline_access",
  "accounting.attachments", "accounting.banktransactions", "accounting.budgets.read", "accounting.contacts",
  "accounting.invoices", "accounting.manualjournals", "accounting.payments",
  "accounting.reports.aged.read", "accounting.reports.balancesheet.read", "accounting.reports.banksummary.read",
  "accounting.reports.budgetsummary.read", "accounting.reports.executivesummary.read",
  "accounting.reports.profitandloss.read", "accounting.reports.taxreports.read", "accounting.reports.trialbalance.read",
  "accounting.settings", "assets.read", "files",
  "payroll.employees", "payroll.payruns", "payroll.payslip", "payroll.settings", "payroll.timesheets",
].join(" ");
const ALLOWED_PREFIXES = ["api.xro/2.0/", "payroll.xro/1.0/", "assets.xro/1.1/", "files.xro/1.0/"];
const WRITE_PATHS = [
  "api.xro/2.0/Invoices", "api.xro/2.0/Contacts", "api.xro/2.0/ManualJournals", "api.xro/2.0/BankTransactions",
  "payroll.xro/1.0/Timesheets", "payroll.xro/1.0/PayRuns", "payroll.xro/1.0/Payslip",
];
const JOURNAL_ACCOUNTS = ["200", "230", "231", "232", "233"];
const JOURNAL_BASEXCLUDED = ["200", "230", "231"];
const VOID_ALLOW = [
  "0c33c0ea-4c6b-43e2-ac6c-e604aebf0dc9", "2036430f-73a4-4285-b26b-62c52f2c5295", "f55cd39d-2655-4421-83bf-d786904921a8",
  "0506e764-68bf-4edb-a3d0-b0f316af9f25", "6e373229-ba37-412a-9f69-222b93a8e4e1",
  "ad0ecf3a-65a1-4e80-a2e4-0549e264198f", "090831a9-d141-436d-b01a-17e9b8fb7418", "8cf9eb24-a444-4c18-9916-15fcc1d1e7ea",
];

const json = (o: unknown, s = 200) => new Response(JSON.stringify(o), { status: s, headers: { "Content-Type": "application/json" } });
const page = (msg: string, s = 200) => new Response(msg, { status: s, headers: { "Content-Type": "text/plain; charset=utf-8" } });

// v16: "yes" / "no" / "unavailable". A database error is retried once; it is never treated as a wrong key.
async function keyOk(k: string): Promise<"yes" | "no" | "unavailable"> {
  let r = await sb.rpc("xero_proxy_key_ok", { k });
  if (r.error) { await new Promise((res) => setTimeout(res, 400)); r = await sb.rpc("xero_proxy_key_ok", { k }); }
  if (r.error) return "unavailable";
  return r.data === true ? "yes" : "no";
}
const keyRefusal = (v: "no" | "unavailable") =>
  v === "unavailable" ? json({ error: "key check unavailable, try again" }, 503) : json({ error: "unauthorised" }, 401);

function creds() {
  const id = Deno.env.get("XERO_CLIENT_ID"), secret = Deno.env.get("XERO_CLIENT_SECRET");
  if (!id || !secret) throw new Error("XERO_CLIENT_ID / XERO_CLIENT_SECRET not set in Supabase Edge Function secrets");
  return { id, secret };
}

async function tokenCall(params: Record<string, string>) {
  const { id, secret } = creds();
  const r = await fetch("https://identity.xero.com/connect/token", {
    method: "POST",
    headers: { Authorization: "Basic " + btoa(`${id}:${secret}`), "Content-Type": "application/x-www-form-urlencoded" },
    body: new URLSearchParams(params),
  });
  const t = await r.json();
  if (!r.ok) throw new Error(`Xero token error ${r.status}: ${JSON.stringify(t)}`);
  return t as { access_token: string; refresh_token: string; expires_in: number };
}

type Access = { token: string; tenant: string };
type Tokens = { access_token: string; refresh_token: string; access_expires_at: string; updated_at: string };
const nap = (ms: number) => new Promise((res) => setTimeout(res, ms));
let refreshing: Promise<Access> | null = null;                  // calls arriving together share one refresh
let unsaved: { replaces: string; tokens: Tokens } | null = null; // a new token the database wouldn't take yet

async function readOauth() {
  let r = await sb.from("xero_oauth").select("*").eq("id", 1).maybeSingle();
  if (r.error) { await nap(400); r = await sb.from("xero_oauth").select("*").eq("id", 1).maybeSingle(); }
  if (r.error) throw new Error("couldn't read the Xero connection from the database, try again");
  if (!r.data?.refresh_token || !r.data?.tenant_id) throw new Error("Xero not connected yet: open a link from public.xero_connect_link()");
  return r.data;
}
// Saves only over the token it replaces, so a newer token (another copy's, or a fresh connection) is never overwritten.
// "saved", "newer" (the row already holds a different token) or "failed" (the database didn't answer).
async function saveTokens(replaces: string, tokens: Tokens, tries: number): Promise<"saved" | "newer" | "failed"> {
  for (let i = 0; i < tries; i++) {
    if (i) await nap(500 * i);
    const { data, error } = await sb.from("xero_oauth").update(tokens).eq("id", 1).eq("refresh_token", replaces).select("id");
    if (!error && data?.length) return "saved";
    if (error) continue;
    // nothing matched: an earlier try may have saved it although its reply was lost
    const now = await sb.from("xero_oauth").select("refresh_token").eq("id", 1).maybeSingle();
    if (!now.error) return now.data?.refresh_token === tokens.refresh_token ? "saved" : "newer";
  }
  return "failed";
}
const fresh = (row: { access_token?: string | null; access_expires_at?: string | null }) =>
  !!row.access_token && new Date(row.access_expires_at ?? 0).getTime() > Date.now() + 60_000;

async function getAccess(): Promise<Access> {
  let row = await readOauth();
  if (unsaved && row.refresh_token === unsaved.replaces) {
    const { replaces, tokens } = unsaved;
    if (await saveTokens(replaces, tokens, 2) !== "failed") unsaved = null;
    row = { ...row, ...tokens };
  } else unsaved = null;
  if (fresh(row)) return { token: row.access_token, tenant: row.tenant_id };
  refreshing ??= refresh(row).finally(() => { refreshing = null; });
  return await refreshing;
}
// deno-lint-ignore no-explicit-any
async function refresh(row: any): Promise<Access> {
  const old = String(row.refresh_token);
  if (!unsaved) {
    // prove the database takes writes before spending the token (this changes nothing)
    const probe = await sb.from("xero_oauth").update({ tenant_id: row.tenant_id }).eq("id", 1).select("id");
    if (probe.error || !probe.data?.length) throw new Error("the database isn't accepting changes, so the Xero connection wasn't refreshed; try again");
  }
  let t;
  try { t = await tokenCall({ grant_type: "refresh_token", refresh_token: old }); }
  catch (e) {
    await nap(1000);   // another copy may have refreshed first: use what it saved
    const now = await readOauth();
    if (now.refresh_token !== old && fresh(now)) return { token: now.access_token, tenant: now.tenant_id };
    throw e;
  }
  const tokens: Tokens = {
    access_token: t.access_token, refresh_token: t.refresh_token,
    access_expires_at: new Date(Date.now() + t.expires_in * 1000).toISOString(), updated_at: new Date().toISOString(),
  };
  const replaces = unsaved ? unsaved.replaces : old;
  const saved = await saveTokens(replaces, tokens, 5);
  if (saved === "failed") {
    unsaved = { replaces, tokens };
    console.error("xero-api: new Xero token not saved after 5 tries; kept in memory, will save on the next call");
  } else unsaved = null;
  return { token: t.access_token, tenant: row.tenant_id };
}

async function log(method: string, path: string, status: number | null, body: unknown, error: string | null) {
  await sb.from("xero_api_log").insert({ method, path, status, request_body: method === "GET" ? null : body, error });
}

async function checkState(state: string | null, consume: boolean) {
  if (!state) return false;
  const { data } = await sb.from("xero_oauth_state").select("*").eq("state", state).maybeSingle();
  if (!data) return false;
  if (Date.now() - new Date(data.created_at).getTime() > 30 * 60_000) return false;
  if (consume) {
    if (data.used_at) return false;
    await sb.from("xero_oauth_state").update({ used_at: new Date().toISOString() }).eq("state", state);
  }
  return true;
}

const items = (body: any, key: string): any[] =>
  Array.isArray(body?.[key]) ? body[key] : Array.isArray(body) ? body : body && typeof body === "object" ? [body] : [];
const up = (v: unknown) => String(v ?? "").toUpperCase();
const cents = (v: unknown) => Math.round(Number(v ?? 0) * 100);

// Per-endpoint guards. Returns a reason to block, or null.
function writeProblem(path: string, body: any): string | null {
  if (/\/(Attachments|History)/i.test(path)) return "attachments/history writes are not enabled";

  if (path.startsWith("api.xro/2.0/Invoices")) {
    const list = items(body, "Invoices");
    if (!list.length) return "no invoice in body";
    for (const inv of list) {
      if (inv.Type !== "ACCPAY") return "only bills (Type ACCPAY) may be written; include Type on every invoice";
      if (up(inv.Status) === "VOIDED") return "voiding bills is not enabled";
      if (up(inv.Status) === "DELETED" && !inv.InvoiceID) return "deleting needs the bill's InvoiceID";
    }
    return null;
  }

  if (path.startsWith("api.xro/2.0/Contacts")) {
    const list = items(body, "Contacts");
    if (!list.length) return "no contact in body";
    for (const c of list) if (up(c.ContactStatus) === "ARCHIVED") return "archiving contacts is not enabled";
    return null;
  }

  if (path.startsWith("api.xro/2.0/ManualJournals")) {
    const list = items(body, "ManualJournals");
    if (!list.length) return "no manual journal in body";
    for (const j of list) {
      const s = up(j.Status);
      if (s === "VOIDED") {
        if (!VOID_ALLOW.includes(String(j.ManualJournalID ?? ""))) return "voiding is only enabled for the listed superseded reclass journals";
        continue;
      }
      if (s && !["DRAFT", "POSTED"].includes(s)) return "manual journals may only be DRAFT or POSTED";
      const lines: any[] = j.JournalLines ?? [];
      if (!lines.length) return "journal has no lines";
      const per: Record<string, number> = {};
      for (const l of lines) {
        const a = String(l.AccountCode ?? "");
        if (!JOURNAL_ACCOUNTS.includes(a)) return "journals may only touch accounts 200, 230, 231, 232 and 233";
        if (JOURNAL_BASEXCLUDED.includes(a) && up(l.TaxType) !== "BASEXCLUDED") return `account ${a} reclass lines must be TaxType BASEXCLUDED`;
        per[a] = (per[a] ?? 0) + cents(l.LineAmount);
      }
      for (const a in per) if (per[a] !== 0) return `journal lines for account ${a} must net to zero`;
    }
    return null;
  }

  if (path.startsWith("api.xro/2.0/BankTransactions")) {
    const list = items(body, "BankTransactions");
    if (!list.length) return "no bank transaction in body";
    for (const t of list) {
      if (!t.BankTransactionID) return "only existing bank transactions may be updated (BankTransactionID required)";
      if (["DELETED", "VOIDED"].includes(up(t.Status))) return "deleting or voiding bank transactions is not enabled";
    }
    return null; // the tracking-only comparison runs in bankTrackingOnly() before sending
  }

  if (path.startsWith("payroll.xro/1.0/Timesheets")) {
    for (const t of items(body, "Timesheets")) {
      const s = up(t.Status);
      if (s && !["DRAFT", "APPROVED"].includes(s)) return "timesheets may only be DRAFT or APPROVED";
    }
    return null;
  }

  if (path.startsWith("payroll.xro/1.0/PayRuns")) {
    for (const r of items(body, "PayRuns")) {
      const s = up(r.PayRunStatus);
      if (s && s !== "DRAFT") return "pay runs may only be created/updated as DRAFT; posting stays manual";
    }
    return null;
  }

  if (path.startsWith("payroll.xro/1.0/Payslip")) return null; // line edits; Xero itself rejects edits on posted runs

  return "no guard defined for this path";
}

// Bank transactions: read each original from Xero and allow only Tracking to differ.
async function bankTrackingOnly(body: any): Promise<string | null> {
  const { token, tenant } = await getAccess();
  for (const t of items(body, "BankTransactions")) {
    const r = await fetch(`https://api.xero.com/api.xro/2.0/BankTransactions/${encodeURIComponent(t.BankTransactionID)}`, {
      headers: { Authorization: `Bearer ${token}`, "xero-tenant-id": tenant, Accept: "application/json" },
    });
    if (!r.ok) return `could not read original bank transaction ${t.BankTransactionID} (HTTP ${r.status})`;
    const o = (await r.json()).BankTransactions?.[0];
    if (!o) return `bank transaction ${t.BankTransactionID} not found`;
    if (["DELETED", "VOIDED"].includes(up(o.Status))) return "original is deleted or voided";
    for (const k of ["Type", "LineAmountTypes"]) if (t[k] !== undefined && up(t[k]) !== up(o[k])) return `${k} may not change`;
    if (t.Contact?.ContactID && t.Contact.ContactID !== o.Contact?.ContactID) return "contact may not change";
    if (t.BankAccount?.AccountID && t.BankAccount.AccountID !== o.BankAccount?.AccountID) return "bank account may not change";
    if (t.Date !== undefined && String(t.Date).slice(0, 10) !== String(o.DateString ?? "").slice(0, 10)) return "date may not change";
    if (t.Reference !== undefined && (t.Reference ?? "") !== (o.Reference ?? "")) return "reference may not change";
    const nl: any[] = t.LineItems ?? [], ol: any[] = o.LineItems ?? [];
    if (nl.length !== ol.length) return "line items may not be added or removed";
    for (const n of nl) {
      const m = ol.find((x) => x.LineItemID === n.LineItemID);
      if (!m) return "every line must carry its existing LineItemID";
      if (String(n.AccountCode ?? "") !== String(m.AccountCode ?? "")) return "line account may not change";
      if (cents(n.LineAmount) !== cents(m.LineAmount)) return "line amount may not change";
      if (up(n.TaxType) !== up(m.TaxType)) return "line tax type may not change";
      if (n.TaxAmount !== undefined && cents(n.TaxAmount) !== cents(m.TaxAmount)) return "line tax amount may not change";
      if (n.Quantity !== undefined && Number(n.Quantity) !== Number(m.Quantity)) return "line quantity may not change";
      if (n.UnitAmount !== undefined && cents(n.UnitAmount) !== cents(m.UnitAmount)) return "line unit amount may not change";
    }
  }
  return null;
}


// ---------- Read-only sync (Invoices=bills, CreditNotes, Payments) ----------
const BILLS_FROM = "DateTime(2026,03,20)"; // matches the existing xero_bills history
const msDate = (v: unknown): string | null => {
  const m = /\((-?\d+)/.exec(String(v ?? ""));
  return m ? new Date(Number(m[1])).toISOString() : null;
};
const dOnly = (v: unknown) => msDate(v)?.slice(0, 10) ?? null; // Xero dates are midnight UTC of the local date

function mapCreditNote(c: any) {
  return {
    credit_note_id: c.CreditNoteID, type: c.Type, status: c.Status,
    contact_id: c.Contact?.ContactID ?? null, contact_name: c.Contact?.Name ?? null,
    credit_note_number: c.CreditNoteNumber ?? null, reference: c.Reference ?? null,
    credit_date: dOnly(c.Date), fully_paid_on: dOnly(c.FullyPaidOnDate),
    sub_total: c.SubTotal ?? null, total_tax: c.TotalTax ?? null, total: c.Total ?? null, remaining_credit: c.RemainingCredit ?? null,
    currency_code: c.CurrencyCode ?? null,
    allocations: c.Allocations ?? [], payments: c.Payments ?? [],
    line_items: (c.LineItems ?? []).map((l: any) => ({ Description: l.Description, Quantity: l.Quantity, UnitAmount: l.UnitAmount, LineAmount: l.LineAmount, AccountCode: l.AccountCode, TaxType: l.TaxType, TaxAmount: l.TaxAmount, Tracking: l.Tracking })),
    updated_utc: msDate(c.UpdatedDateUTC), fetched_at: new Date().toISOString(),
  };
}
function mapPayment(p: any) {
  const inv = p.Invoice, cn = p.CreditNote;
  const contact = inv?.Contact ?? cn?.Contact ?? null;
  return {
    payment_id: p.PaymentID, payment_type: p.PaymentType ?? null, status: p.Status ?? null,
    payment_date: dOnly(p.Date), amount: p.Amount ?? null, bank_amount: p.BankAmount ?? null,
    invoice_id: inv?.InvoiceID ?? null, invoice_number: inv?.InvoiceNumber ?? null, invoice_type: inv?.Type ?? null,
    credit_note_id: cn?.CreditNoteID ?? null, credit_note_number: cn?.CreditNoteNumber ?? null,
    contact_id: contact?.ContactID ?? null, contact_name: contact?.Name ?? null,
    account_code: p.Account?.Code ?? null, reference: p.Reference ?? null,
    is_reconciled: p.IsReconciled ?? null, batch_payment_id: p.BatchPaymentID ?? null,
    updated_utc: msDate(p.UpdatedDateUTC), fetched_at: new Date().toISOString(),
  };
}

// Same shape the Xero connector returned, so upsert_xero_bills (and its contact auto-mapping) is reused as-is.
function mapBill(i: any) {
  return {
    bill_id: i.InvoiceID, contact: { contact_id: i.Contact?.ContactID ?? null, name: i.Contact?.Name ?? null },
    bill_number: i.InvoiceNumber ?? "", reference: i.Reference ?? "",
    bill_date: dOnly(i.Date), due_date: dOnly(i.DueDate), status: i.Status,
    amount_net: i.SubTotal ?? null, amount_tax: i.TotalTax ?? null, amount_total: i.Total ?? null,
    amount_paid: i.AmountPaid ?? null, amount_credited: i.AmountCredited ?? null,
    has_attachments: i.HasAttachments ?? false, repeating_bill_id: i.RepeatingInvoiceID ?? "",
  };
}

async function storeBills(list: any[]): Promise<number> {
  let n = 0;
  const live = list.filter((i) => i.Type === "ACCPAY" && ["AUTHORISED", "PAID"].includes(i.Status)).map(mapBill);
  if (live.length) {
    const { error } = await sb.rpc("upsert_xero_bills", { p: { bills: live } });
    if (error) throw new Error(`upsert_xero_bills: ${error.message}`);
    n += live.length;
  }
  // Voided/deleted in Xero: update rows we already hold (views exclude them); never insert them. DRAFT/SUBMITTED skipped.
  for (const st of ["VOIDED", "DELETED"]) {
    const ids = list.filter((i) => i.Type === "ACCPAY" && i.Status === st).map((i) => i.InvoiceID);
    if (ids.length) {
      const { error } = await sb.from("xero_bills").update({ status: st, fetched_at: new Date().toISOString() }).in("bill_id", ids);
      if (error) throw new Error(`xero_bills ${st}: ${error.message}`);
    }
  }
  return n;
}

async function syncEntity(entity: "Invoices" | "CreditNotes" | "Payments", full: boolean) {
  const startedAt = new Date();
  const { data: st } = await sb.from("xero_sync_state").select("*").eq("entity", entity).maybeSingle();
  const since = !full && st?.modified_since ? new Date(new Date(st.modified_since).getTime() - 10 * 60_000) : null;
  let n = 0;
  try {
    for (let pageNo = 1; pageNo <= 50; pageNo++) {
      const { token, tenant } = await getAccess();
      const u = new URL(`https://api.xero.com/api.xro/2.0/${entity}`);
      u.searchParams.set("page", String(pageNo));
      u.searchParams.set("pageSize", "1000");
      if (entity === "Invoices") u.searchParams.set("where", `Type=="ACCPAY" AND Date>=${BILLS_FROM}`);
      const h: Record<string, string> = { Authorization: `Bearer ${token}`, "xero-tenant-id": tenant, Accept: "application/json" };
      if (since) h["If-Modified-Since"] = since.toISOString().slice(0, 19);
      const r = await fetch(u, { headers: h });
      if (r.status === 304) break;
      const text = await r.text();
      await log("GET", `api.xro/2.0/${entity}?page=${pageNo}`, r.status, null, r.ok ? null : text.slice(0, 2000));
      if (!r.ok) throw new Error(`${entity} page ${pageNo}: HTTP ${r.status} ${text.slice(0, 300)}`);
      const list: any[] = JSON.parse(text)[entity] ?? [];
      if (list.length && entity === "Invoices") {
        n += await storeBills(list);
      } else if (list.length) {
        const rows = list.map(entity === "CreditNotes" ? mapCreditNote : mapPayment);
        const table = entity === "CreditNotes" ? "xero_credit_notes" : "xero_payments";
        const pk = entity === "CreditNotes" ? "credit_note_id" : "payment_id";
        const { error } = await sb.from(table).upsert(rows, { onConflict: pk });
        if (error) throw new Error(`${table} upsert: ${error.message}`);
        n += rows.length;
      }
      if (list.length < 100) break; // last page (endpoints that ignore pageSize return 100 per page)
    }
    await sb.from("xero_sync_state").update({
      modified_since: startedAt.toISOString(), last_run_at: startedAt.toISOString(), last_ok_at: new Date().toISOString(),
      last_status: "ok", last_error: null, rows_upserted: n,
    }).eq("entity", entity);
    return { entity, ok: true, rows: n };
  } catch (e) {
    // keep the old watermark so nothing is skipped next time
    await sb.from("xero_sync_state").update({ last_run_at: startedAt.toISOString(), last_status: "failed", last_error: String(e).slice(0, 1000), rows_upserted: n }).eq("entity", entity);
    return { entity, ok: false, rows: n, error: String(e) };
  }
}

Deno.serve(async (req) => {
  const url = new URL(req.url);

  if (req.method === "POST" && url.pathname.endsWith("/sync")) {
    const ok = await keyOk(req.headers.get("x-proxy-key") ?? "");
    if (ok !== "yes") return keyRefusal(ok);
    let full = false;
    try { full = Boolean((await req.json())?.full); } catch { /* default incremental */ }
    const results = [];
    for (const e of ["Invoices", "CreditNotes", "Payments"] as const) results.push(await syncEntity(e, full));
    return json({ results }, results.every((r) => r.ok) ? 200 : 502);
  }

  if (req.method === "GET" && url.pathname.endsWith("/connect")) {
    const state = url.searchParams.get("state");
    if (!(await checkState(state, false))) return page("This link has expired. Ask Claude for a fresh one.", 400);
    const a = new URL("https://login.xero.com/identity/connect/authorize");
    a.search = new URLSearchParams({ response_type: "code", client_id: creds().id, redirect_uri: REDIRECT, scope: SCOPES, state: state! }).toString();
    return Response.redirect(a.toString(), 302);
  }

  if (req.method === "GET" && url.pathname.endsWith("/callback")) {
    try {
      if (url.searchParams.get("error")) return page("Xero access was not granted. Nothing was saved.", 400);
      if (!(await checkState(url.searchParams.get("state"), true))) return page("This link has expired or was already used. Ask Claude for a fresh one.", 400);
      const t = await tokenCall({ grant_type: "authorization_code", code: url.searchParams.get("code") ?? "", redirect_uri: REDIRECT });
      const c = await fetch("https://api.xero.com/connections", { headers: { Authorization: `Bearer ${t.access_token}` } });
      const conns = (await c.json()) as { tenantId: string; tenantName: string; tenantType: string }[];
      const orgs = conns.filter((x) => x.tenantType === "ORGANISATION");
      const org = orgs.find((x) => /poppies/i.test(x.tenantName)) ?? (orgs.length === 1 ? orgs[0] : null);
      if (!org) return page("Connected, but couldn't pick the Poppies Anglesea organisation. Tell Claude.", 400);
      await sb.from("xero_oauth").upsert({
        id: 1, access_token: t.access_token, refresh_token: t.refresh_token,
        access_expires_at: new Date(Date.now() + t.expires_in * 1000).toISOString(),
        tenant_id: org.tenantId, tenant_name: org.tenantName, connected_at: new Date().toISOString(), updated_at: new Date().toISOString(),
      });
      await log("CONNECT", "oauth/callback", 200, null, null);
      return page(`Connected to ${org.tenantName}. You can close this tab.`);
    } catch (e) {
      await log("CONNECT", "oauth/callback", null, null, String(e));
      return page("Something went wrong connecting to Xero. Tell Claude.", 500);
    }
  }

  if (req.method !== "POST") return json({ error: "not found" }, 404);
  const ok = await keyOk(req.headers.get("x-proxy-key") ?? "");
  if (ok !== "yes") return keyRefusal(ok);

  let p: { method?: string; path?: string; query?: Record<string, string>; body?: unknown; headers?: Record<string, string> };
  try { p = await req.json(); } catch { return json({ error: "bad json" }, 400); }
  const method = (p.method ?? "GET").toUpperCase();
  const path = (p.path ?? "").replace(/^\/+/, "");
  if (!ALLOWED_PREFIXES.some((x) => path.startsWith(x)) || path.includes("..")) return json({ error: "path not allowed" }, 400);

  if (method !== "GET") {
    if (!["POST", "PUT"].includes(method)) {
      await log(method, path, null, p.body, "write blocked: method not allowed");
      return json({ error: "only POST/PUT writes are allowed" }, 403);
    }
    const writes = [...WRITE_PATHS, ...(Deno.env.get("XERO_WRITE_PATHS") ?? "").split(",").map((s) => s.trim()).filter(Boolean)];
    if (!writes.some((w) => path.startsWith(w))) {
      await log(method, path, null, p.body, "write blocked: path not enabled");
      return json({ error: "writes not enabled for this path" }, 403);
    }
    let problem = writeProblem(path, p.body);
    if (!problem && path.startsWith("api.xro/2.0/BankTransactions")) {
      if (method !== "POST") problem = "bank transactions may only be updated (POST), not created";
      else {
        try { problem = await bankTrackingOnly(p.body); } catch (e) { problem = "could not verify original: " + String(e); }
      }
    }
    if (problem) {
      await log(method, path, null, p.body, "write blocked: " + problem);
      return json({ error: problem }, 403);
    }
  }

  try {
    const { token, tenant } = await getAccess();
    const u = new URL("https://api.xero.com/" + path);
    for (const [k, v] of Object.entries(p.query ?? {})) u.searchParams.set(k, String(v));
    const extra: Record<string, string> = {};
    if (p.headers?.["If-Modified-Since"]) extra["If-Modified-Since"] = p.headers["If-Modified-Since"];
    const r = await fetch(u, {
      method,
      headers: { Authorization: `Bearer ${token}`, "xero-tenant-id": tenant, Accept: "application/json", "Content-Type": "application/json", ...extra },
      body: method === "GET" ? undefined : JSON.stringify(p.body ?? {}),
    });
    // v15 (27 Nov 2026, Josh: "harden systems"): binary GETs (bill attachments, files) come back base64 in JSON,
    // so supplier PDFs held only in Xero (e.g. Dext uploads) can be recovered into Drive. Read-only; no write rules changed.
    const ct = r.headers.get("Content-Type") ?? "";
    if (method === "GET" && r.ok && !/json|xml|text/i.test(ct)) {
      const bytes = new Uint8Array(await r.arrayBuffer());
      let bin = "";
      for (let i = 0; i < bytes.length; i += 0x8000) bin += String.fromCharCode(...bytes.subarray(i, i + 0x8000));
      await log(method, path, r.status, null, null);
      return json({ binary: true, content_type: ct, length: bytes.length, base64: btoa(bin) }, 200);
    }
    const text = await r.text();
    await log(method, path, r.status, p.body, r.ok ? null : text.slice(0, 2000));
    return new Response(text, { status: r.status, headers: { "Content-Type": ct || "application/json" } });
  } catch (e) {
    await log(method, path, null, p.body, String(e));
    return json({ error: String(e) }, 502);
  }
});
