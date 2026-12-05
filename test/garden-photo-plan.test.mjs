// Garden photo loader (5 Dec 2026): image type from the bytes, not the filename. Regression: PR2617-GY.png on Josh's
// Mac is JPEG bytes and covers Relic Grey S/M/L. Synthetic bytes and variations; no network, no Storage.
import assert from 'node:assert/strict';
import { test } from 'node:test';
import { sniffImage, planColour, planTile, stemMatches } from '../scripts/garden-photo-plan.mjs';

const JPEG = Uint8Array.from([0xff, 0xd8, 0xff, 0xe1, 0, 0x10, 0x45, 0x78, 0x69, 0x66]);
const PNG = Uint8Array.from([0x89, 0x50, 0x4e, 0x47, 0x0d, 0x0a, 0x1a, 0x0a, 0, 0, 0, 13]);
const WEBP = Uint8Array.from([...Buffer.from('RIFF'), 1, 2, 3, 4, ...Buffer.from('WEBPVP8 ')]);
const HTML = Uint8Array.from(Buffer.from('<!doctype html><title>403</title>'));
const v = (variation_id, sku, item_id = 'ASPER') => ({ variation_id, item_id, sku });
const VARS = [v('GY-S', 'PR2617-GY-S'), v('GY-M', 'PR2617-GY-M'), v('GY-L', 'PR2617-GY-L'), v('CH-L', 'PR2617-CH-L'),
  v('R', '31648', 'BIRD'), v('W', '31648-W', 'BIRD'), v('X', 'PR2617-GYX-L')];

test('sniffImage: JPEG, PNG and WebP by magic bytes; anything else refused', () => {
  assert.deepEqual(sniffImage(JPEG), { type: 'image/jpeg', ext: 'jpg' });
  assert.deepEqual(sniffImage(PNG), { type: 'image/png', ext: 'png' });
  assert.deepEqual(sniffImage(WEBP), { type: 'image/webp', ext: 'webp' });
  assert.equal(sniffImage(HTML), null);
  assert.equal(sniffImage(new Uint8Array(0)), null);
});

test('regression: PR2617-GY.png holding JPEG bytes is stored as colour/PR2617-GY.jpg (image/jpeg) for grey S/M/L', () => {
  const c = planColour('PR2617-GY.png', JPEG, VARS);
  assert.equal(c.path, 'colour/PR2617-GY.jpg');
  assert.equal(c.type, 'image/jpeg');
  assert.equal(c.renamed, true);
  assert.equal(c.file, 'PR2617-GY.png', 'local filename is kept as is');
  assert.deepEqual(c.hits.map((x) => x.variation_id), ['GY-S', 'GY-M', 'GY-L']);
});

test('a real PNG keeps .png; .jpeg JPEGs are stored as .jpg without being flagged', () => {
  assert.equal(planColour('PR2617-GY.png', PNG, VARS).path, 'colour/PR2617-GY.png');
  assert.equal(planColour('PR2617-GY.png', PNG, VARS).renamed, false);
  const j = planColour('PR2617-CH.jpeg', JPEG, VARS);
  assert.equal(j.path, 'colour/PR2617-CH.jpg'); assert.equal(j.renamed, false);
});

test('a colour file that is not an image is refused, not uploaded', () => {
  assert.equal(planColour('PR2617-GY.jpg', HTML, VARS).skip, 'not a JPEG, PNG or WebP image');
});

test('stem matching: 31648 is Red only, 31648-W is White; size suffixes only; CL262010-ALL and dot files skipped', () => {
  assert.deepEqual(stemMatches('31648', VARS).map((x) => x.variation_id), ['R']);
  assert.deepEqual(stemMatches('31648-W', VARS).map((x) => x.variation_id), ['W']);
  assert.deepEqual(stemMatches('PR2617-GY', VARS).map((x) => x.variation_id), ['GY-S', 'GY-M', 'GY-L'], 'PR2617-GYX-L not caught');
  assert.equal(planColour('CL262010-ALL.jpg', JPEG, VARS).skip, 'not a colour photo');
  assert.equal(planColour('.DS_Store', JPEG, VARS).skip, 'not a colour photo');
  assert.equal(planColour('NOPE-1.jpg', JPEG, VARS).skip, 'no matching SKU');
});

test('tiles: type and suffix from the downloaded bytes; a non-image reply is refused', () => {
  assert.deepEqual(planTile('ITEM1', PNG), { item: 'ITEM1', path: 'product/ITEM1.png', type: 'image/png' });
  assert.deepEqual(planTile('ITEM2', JPEG), { item: 'ITEM2', path: 'product/ITEM2.jpg', type: 'image/jpeg' });
  assert.equal(planTile('ITEM3', HTML).skip, 'tile is not a JPEG, PNG or WebP image');
});
