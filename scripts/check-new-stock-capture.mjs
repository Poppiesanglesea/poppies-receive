// Verify public-source and migration capture; no network or credentials.
import { readFileSync } from 'node:fs';
import { createHash } from 'node:crypto';
import assert from 'node:assert/strict';
const root = new URL('../', import.meta.url);
const read = p => readFileSync(new URL(p, root));
const hash = b => createHash('sha256').update(b).digest('hex');
const dir = 'db/history/20261130_new_stock_hardening/';
const manifest = JSON.parse(read(dir+'manifest.json'));
const migrations = JSON.parse(read(dir+'migrations.json'));
assert.equal(hash(read('supabase/functions/new-stock-setup/index.ts')),manifest.source_sha256);
assert.equal(migrations.length,manifest.migrations.length);
for (const [i,m] of migrations.entries()) {
  const expected=manifest.migrations[i];
  assert.equal(m.version,expected.version); assert.equal(m.name,expected.name);
  assert.deepEqual(m.statements.map(hash),expected.statement_sha256);
}
console.log(`Verified sanitized v${manifest.deployed_version} source and ${migrations.length} exact migration records.`);
