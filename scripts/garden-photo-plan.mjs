// Pure helpers for scripts/garden-photo-load.mjs (5 Dec 2026), kept separate so they can be tested without Storage.
// The type of a photo comes from its bytes, never its filename: PR2617-GY.png on Josh's Mac is really a JPEG.

// JPEG / PNG / WebP by magic bytes; anything else is refused.
export function sniffImage(bytes) {
  const b = bytes instanceof Uint8Array ? bytes : new Uint8Array(bytes);
  if (b.length >= 3 && b[0] === 0xff && b[1] === 0xd8 && b[2] === 0xff) return { type: 'image/jpeg', ext: 'jpg' };
  if (b.length >= 8 && b[0] === 0x89 && b[1] === 0x50 && b[2] === 0x4e && b[3] === 0x47 && b[4] === 0x0d && b[5] === 0x0a && b[6] === 0x1a && b[7] === 0x0a) return { type: 'image/png', ext: 'png' };
  if (b.length >= 12 && String.fromCharCode(...b.slice(0, 4)) === 'RIFF' && String.fromCharCode(...b.slice(8, 12)) === 'WEBP') return { type: 'image/webp', ext: 'webp' };
  return null;
}

export const NAME_EXTS = new Set(['.jpg', '.jpeg', '.png', '.webp']);
export const SKIP_STEMS = new Set(['CL262010-ALL']);
const esc = (s) => s.replace(/[.*+?^${}()|[\]\\]/g, '\\$&');

// Variations a colour photo covers: SKU equal to the stem, or the stem plus -S/-M/-L/-XL.
export function stemMatches(stem, vars) {
  const re = new RegExp(`^${esc(stem)}(-(S|M|L|XL))?$`);
  return vars.filter((v) => v.sku && re.test(v.sku));
}

// One colour file -> what to store. The object suffix follows the real bytes (canonical jpg/png/webp);
// the local filename is only read, never renamed.
export function planColour(file, bytes, vars) {
  const dot = file.lastIndexOf('.'), ext = dot > 0 ? file.slice(dot).toLowerCase() : '', stem = dot > 0 ? file.slice(0, dot) : file;
  if (file.startsWith('.') || !NAME_EXTS.has(ext) || SKIP_STEMS.has(stem)) return { skip: 'not a colour photo' };
  const kind = sniffImage(bytes);
  if (!kind) return { skip: 'not a JPEG, PNG or WebP image', file };
  const hits = stemMatches(stem, vars);
  if (!hits.length) return { skip: 'no matching SKU', file };
  return { file, stem, path: `colour/${stem}.${kind.ext}`, type: kind.type, renamed: ext.replace('.jpeg', '.jpg') !== '.' + kind.ext, hits };
}

// A Square tile download -> what to store, checked the same way.
export function planTile(item, bytes) {
  const kind = sniffImage(bytes);
  if (!kind) return { skip: 'tile is not a JPEG, PNG or WebP image', item };
  return { item, path: `product/${item}.${kind.ext}`, type: kind.type };
}
