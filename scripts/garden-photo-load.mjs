#!/usr/bin/env node
// Garden lookup one-off photo load (5 Dec 2026). Re-runnable: a photo already loaded is skipped (same Storage path),
// so run it again after new Garden stock lands to pick up new Square tile photos.
//   SUPABASE_URL=... SUPABASE_SERVICE_ROLE_KEY=... node scripts/garden-photo-load.mjs <tiles.json> [<colour-photo-dir>] [--dry-run]
// tiles.json: { "<square item_id>": "<Square catalogue image URL>" } — read from Square's catalogue API (read-only).
// colour-photo-dir: files named by SKU stem. PR2021-GR.jpg covers every live variation whose SKU is PR2021-GR or
// PR2021-GR-<S|M|L|XL>; 31648.jpg covers SKU 31648 only (31648-W.jpg is the White). Skips the _work folder and
// CL262010-ALL.jpg. Uploads only to the private bucket garden-lookup, then records each photo with garden_media_add.
// Never writes to Square. Photos are never copied into the repo. Prints a summary and any stem that matched nothing.
import { readFileSync, readdirSync, statSync } from 'node:fs';
import { extname, basename, join } from 'node:path';

const args = process.argv.slice(2).filter((a) => a !== '--dry-run');
const DRY = process.argv.includes('--dry-run');
const [tilesFile, colourDir] = args;
const URL_ = process.env.SUPABASE_URL, KEY = process.env.SUPABASE_SERVICE_ROLE_KEY;
if (!tilesFile || !URL_ || !KEY) { console.error('usage: SUPABASE_URL=... SUPABASE_SERVICE_ROLE_KEY=... node scripts/garden-photo-load.mjs tiles.json [colour-dir] [--dry-run]'); process.exit(2); }
const H = { apikey: KEY, authorization: `Bearer ${KEY}` };
const BUCKET = 'garden-lookup';
const SKIP = new Set(['CL262010-ALL']);
const TYPES = { '.jpg': 'image/jpeg', '.jpeg': 'image/jpeg', '.png': 'image/png', '.webp': 'image/webp' };

async function rpc(fn, args) {
  const r = await fetch(`${URL_}/rest/v1/rpc/${fn}`, { method: 'POST', headers: { ...H, 'content-type': 'application/json' }, body: JSON.stringify(args) });
  if (!r.ok) throw new Error(`${fn}: HTTP ${r.status} ${await r.text()}`);
  return r.json();
}
async function upload(path, bytes, type) {
  if (DRY) return 'dry';
  const r = await fetch(`${URL_}/storage/v1/object/${BUCKET}/${path}`, { method: 'POST', headers: { ...H, 'content-type': type, 'x-upsert': 'false' }, body: bytes });
  if (r.ok) return 'uploaded';
  const t = await r.text();
  if (r.status === 409 || /already exists|Duplicate/i.test(t)) return 'already there';
  throw new Error(`upload ${path}: HTTP ${r.status} ${t}`);
}
async function record(item, variation, kind, path, source) {
  if (DRY) return;
  const out = await rpc('garden_media_add', { p_item_id: item, p_variation_id: variation, p_kind: kind, p_path: path, p_source: source, p_by: 'photo loader' });
  if (out?.http !== 200) throw new Error(`garden_media_add ${path} ${variation ?? ''}: ${JSON.stringify(out)}`);
}

const cat = await rpc('garden_catalogue', {});
const vars = cat.variations ?? [];
const items = new Set(vars.map((v) => v.item_id));
const sum = { tiles: 0, tiles_skipped: [], colour_files: 0, colour_rows: 0, unmatched_stems: [], errors: [] };

// 1. Square tile photos (one per item)
const tiles = JSON.parse(readFileSync(tilesFile, 'utf8'));
for (const [item, url] of Object.entries(tiles)) {
  if (!items.has(item)) { sum.tiles_skipped.push(item); continue; }
  try {
    const r = await fetch(url);
    if (!r.ok) throw new Error(`download HTTP ${r.status}`);
    const type = (r.headers.get('content-type') || '').split(';')[0];
    const ext = type === 'image/png' ? 'png' : type === 'image/webp' ? 'webp' : 'jpg';
    const path = `product/${item}.${ext}`;
    await upload(path, new Uint8Array(await r.arrayBuffer()), type === 'image/png' || type === 'image/webp' ? type : 'image/jpeg');
    await record(item, null, 'product', path, 'Square tile photo');
    sum.tiles++;
  } catch (e) { sum.errors.push(`tile ${item}: ${e.message}`); }
}

// 2. colour photos by SKU stem
if (colourDir) {
  for (const f of readdirSync(colourDir)) {
    const full = join(colourDir, f), ext = extname(f).toLowerCase(), stem = basename(f, extname(f));
    if (f.startsWith('.') || f === '_work' || statSync(full).isDirectory() || !TYPES[ext] || SKIP.has(stem)) continue;
    const re = new RegExp(`^${stem.replace(/[.*+?^${}()|[\]\\]/g, '\\$&')}(-(S|M|L|XL))?$`);
    const hits = vars.filter((v) => v.sku && re.test(v.sku));
    if (!hits.length) { sum.unmatched_stems.push(f); continue; }
    try {
      const path = `colour/${stem}${ext === '.jpeg' ? '.jpg' : ext}`;
      await upload(path, readFileSync(full), TYPES[ext]);
      for (const v of hits) { await record(v.item_id, v.variation_id, 'colour', path, `colour photo ${f}`); sum.colour_rows++; }
      sum.colour_files++;
    } catch (e) { sum.errors.push(`colour ${f}: ${e.message}`); }
  }
}
console.log(JSON.stringify({ dry_run: DRY, ...sum }, null, 2));
process.exit(sum.errors.length ? 1 : 0);
