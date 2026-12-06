// 6 Dec 2026: the Edge function forwards the set-up note and the halves tick (source checks; synthetic).
import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { test } from 'node:test';

const src = readFileSync(new URL('../supabase/functions/delivery-app/index.ts', import.meta.url), 'utf8');

test('count answer passes p_setup_note and p_also_half only for a new product', () => {
  assert.match(src, /p_setup_note: !item && typeof b\.setup_note === "string"/);
  assert.match(src, /p_also_half: !item && b\.also_half === true/);
  assert.match(src, /b\.setup_note\.trim\(\)\.slice\(0, 300\)/, 'note is trimmed and capped');
});

test('photo-delivery line sanitiser keeps also_half only when it is exactly true', () => {
  assert.match(src, /\.\.\.\(l\.also_half === true \? \{ also_half: true \} : \{\}\)/);
});
