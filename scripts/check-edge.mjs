#!/usr/bin/env node
// Deploy guard for the delivery-app Edge function (26 Nov 2026).
//   node scripts/check-edge.mjs            -> validate source, embedded SOURCE_SHA and MANIFEST.json (exit 1 on failure)
//   node scripts/check-edge.mjs --write    -> after a deliberate source change: embed SOURCE_SHA and rewrite MANIFEST.json
//   node scripts/check-edge.mjs --live '<json body of GET /health>'  -> compare the deployed build with this source
// Deploy exactly the files in MANIFEST.json from this repo, then run --live. A placeholder, partial or stale deploy
// fails. (The runtime cannot read its own bundled source, so /health reports the hashes embedded at build time;
// for a byte-for-byte check also compare the deployed files, e.g. Supabase get_edge_function, with this repo.)
import { createHash } from 'node:crypto';
import { readFileSync, writeFileSync } from 'node:fs';
import { fileURLToPath } from 'node:url';

const dir = new URL('../supabase/functions/delivery-app/', import.meta.url);
const FILES = ['index.ts', 'auth.ts', 'receipts.ts', 'tags.ts', 'retail.ts', 'ordering.ts', 'recent.ts', 'pilots.ts', 'notes.ts', 'garden.ts', 'calendar.ts', 'enquiries.ts', 'cards.ts', 'help.ts', 'help-guide.ts', 'item-sales.ts', 'attention.ts', 'errorlog.ts'];
const KEYS = ['index', 'auth', 'receipts', 'tags', 'retail', 'ordering', 'recent', 'pilots', 'notes', 'garden', 'calendar', 'enquiries', 'cards', 'help', 'help_guide', 'item_sales', 'attention', 'errorlog'];  // SOURCE_SHA keys, same order as FILES
const REQUIRED = {
  'index.ts': ['Deno.serve(', 'from "./auth.ts"', 'export const BUILD = "', 'export const SOURCE_SHA = {', '"/health"', '"/deliveries"', 'retailRoute(', 'retailOwnerRoute(', 'from "./retail.ts"',
               '"/recent-deliveries"', '"/prices/all"', '"/recent"', '"/suppliers"', '"/receipts"', 'op_id', 'ConfigUnavailable', 'whoFromHeaders', 'from "./receipts.ts"', 'from "./tags.ts"', 'confirmTag(', 'price_op_resolve',
               'from "./ordering.ts"', 'orderRoute(', 'orderOwnerRoute(', 'from "./recent.ts"', 'recentLinesRoute(', 'from "./pilots.ts"', 'pilotRoute(', 'CLAIM_STORE', 'CLAIMS_BUCKET', 'from "./notes.ts"', 'noteRoute(', 'NOTES_BUCKET', 'from "./garden.ts"', 'gardenRoute(', '"garden-lookup"', 'from "./calendar.ts"', 'calendarRoute(', 'from "./enquiries.ts"', 'enquiryRoute(', 'from "./errorlog.ts"', 'withErrorLog(', '"/client-errors"', 'log_app_error', 'from "./help.ts"', 'helpRoute(', 'helpOwnerRoute('],
  'help.ts': ['export async function helpRoute', 'export async function helpOwnerRoute', 'help_claim', 'help_log', 'help_escalated', 'help_report', 'suggest_send_to_josh'],
  'help-guide.ts': ['export const HELP_GUIDE'],
  'item-sales.ts': ['export async function itemSalesRoute'],
  'attention.ts': ['export async function attentionRoute'],
  'errorlog.ts': ['export function withErrorLog', 'export function recordError', 'export function cleanMessage', 'export function parseClientErrors', 'MAX_CLIENT_BYTES'],
  'auth.ts': ['export class ConfigUnavailable', 'export function makeCfg', 'export async function whoFromHeaders'],
  'tags.ts': ['export async function confirmTag', 'delivery_tag_claim', 'delivery_tag_apply', 'missingClaimFunction'],
  'retail.ts': ['export async function retailRoute', 'export async function retailOwnerRoute', 'delivery_retail_answer', 'delivery_retail_lines_list', 'delivery_retail_search', 'delivery_retail_promote', 'uncertain'],
  'ordering.ts': ['export async function orderRoute', 'export async function orderOwnerRoute', 'order_request_add', 'order_request_list_open',
                  'order_request_set_status', 'order_item_search', 'order_due_today', 'order_schedule_list', 'order_schedule_upsert', 'uncertain'],
  'pilots.ts': ['export async function pilotRoute', 'shift_label_board', 'shift_label_set', 'claim_report', 'claim_update', 'claim_list', 'uncertain', '"claim-photos"', 'p_photo_path'],
  'notes.ts': ['export async function noteRoute', 'shift_notes_list', 'shift_note_add', 'shift_note_done', 'shift_note_pin', 'shift_notes_history', 'owner_only', 'uncertain', 'signed link'],
  'garden.ts': ['export async function gardenRoute', 'garden_catalogue', 'garden_media_add', 'garden_media_remove', 'garden_unmatched_add', 'garden_unmatched_list', 'garden_unmatched_done', 'uncertain'],
  'calendar.ts': ['export async function calendarRoute', 'calendar_range', 'calendar_note_add', 'calendar_note_mark', 'calendar_note_stop', 'uncertain'],
  'enquiries.ts': ['export async function enquiryRoute', 'customer_enquiries_list', 'customer_enquiry_add', 'customer_enquiry_set_status', 'customer_enquiry_remove', 'uncertain'],
  'cards.ts': ['export function deliveryCards', 'OWNER_ONLY_KINDS', 'age_days'],
  'recent.ts': ['export async function recentLinesRoute', 'export function shapeInvoice', 'delivery_invoice_lines'],
  'receipts.ts': ['export async function createReceipt', 'export async function reconcileReceipt', 'status: "uploading"', 'upload_failed'],
};
const MIN_BYTES = { 'index.ts': 15000, 'auth.ts': 1500, 'receipts.ts': 5000, 'tags.ts': 1000, 'retail.ts': 1500, 'ordering.ts': 3000, 'recent.ts': 1500, 'pilots.ts': 5000, 'notes.ts': 5000, 'garden.ts': 5000, 'calendar.ts': 5000, 'enquiries.ts': 4000, 'cards.ts': 600, 'help.ts': 6000, 'help-guide.ts': 5000, 'item-sales.ts': 2000, 'attention.ts': 1500, 'errorlog.ts': 4000 };
const SHA_LINE = /^export const SOURCE_SHA = \{[^\n]*\};\n/m;
const sha = (t) => createHash('sha256').update(t).digest('hex');
const path = (f) => fileURLToPath(new URL(f, dir));
const read = (f) => readFileSync(path(f), 'utf8');
const args = process.argv.slice(2);
const errors = [];

const shaIndex = (text) => sha(text.replace(SHA_LINE, ''));
if (args[0] === '--write') {
  let idx = read('index.ts');
  if (!SHA_LINE.test(idx)) { console.error('index.ts has no SOURCE_SHA line'); process.exit(1); }
  const want = Object.fromEntries(KEYS.map((k, i) => [k, i === 0 ? shaIndex(idx) : sha(read(FILES[i]))]));
  idx = idx.replace(SHA_LINE, `export const SOURCE_SHA = { ${KEYS.map((k) => `${k}: "${want[k]}"`).join(', ')} };\n`);
  writeFileSync(path('index.ts'), idx);
}

const texts = {};
for (const f of FILES) {
  try { texts[f] = read(f); } catch { errors.push(`${f}: missing`); continue; }
  if (Buffer.byteLength(texts[f]) < MIN_BYTES[f]) errors.push(`${f}: only ${Buffer.byteLength(texts[f])} bytes (placeholder?)`);
  for (const needle of REQUIRED[f]) if (!texts[f].includes(needle)) errors.push(`${f}: missing ${needle}`);
}
const build = ((texts['index.ts'] || '').match(/export const BUILD = "([^"]+)"/) || [])[1];
const actual = Object.fromEntries(KEYS.map((k, i) => [k, i === 0 ? shaIndex(texts['index.ts'] || '') : sha(texts[FILES[i]] || '')]));
const line = ((texts['index.ts'] || '').match(SHA_LINE) || [''])[0];
const embedded = Object.fromEntries(KEYS.map((k) => [k, (line.match(new RegExp(`\\b${k}: "([0-9a-f]*)"`)) || [])[1]]));
if (KEYS.some((k) => embedded[k] !== actual[k])) errors.push('embedded SOURCE_SHA is stale (run --write after a deliberate change)');
const fileSha = Object.fromEntries(FILES.map((f) => [f, sha(texts[f] || '')]));

const manifestPath = path('MANIFEST.json');
if (args[0] === '--write' && !errors.length) writeFileSync(manifestPath, JSON.stringify({ build, source_sha: actual, file_sha256: fileSha }, null, 2) + '\n');
let manifest = null;
try { manifest = JSON.parse(readFileSync(manifestPath, 'utf8')); } catch { errors.push('MANIFEST.json missing or invalid'); }
if (manifest) {
  if (manifest.build !== build) errors.push(`MANIFEST build ${manifest.build} != source ${build}`);
  for (const f of FILES) if (manifest.file_sha256?.[f] !== fileSha[f]) errors.push(`MANIFEST hash for ${f} is stale`);
}
if (args[0] === '--live') {
  let live;
  try { live = JSON.parse(args[1]); } catch { errors.push('--live needs the JSON body of GET /health'); }
  if (live) {
    if (live.build !== build) errors.push(`live build "${live.build}" != source "${build}"`);
    if (KEYS.some((k) => live.source_sha?.[k] !== actual[k])) errors.push('live SOURCE_SHA does not match this source');
  }
}
console.log(JSON.stringify({ build, source_sha: actual, file_sha256: fileSha, ok: !errors.length, errors }, null, 2));
process.exit(errors.length ? 1 : 0);
