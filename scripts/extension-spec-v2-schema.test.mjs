import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { join } from 'node:path';
import test from 'node:test';
import { fixtureMatcher } from './schema-fixture.mjs';

const read = path => JSON.parse(readFileSync(path, 'utf8'));
const schema = read(new URL('../shared/protocol/extension-index.v2.schema.json', import.meta.url));
const accepts = fixtureMatcher(schema.$defs);
const entry = { schemaVersion: 2, id: 'demo', name: 'Demo', lang: 'zh', nsfw: false,
  version: '1', sha256: 'a'.repeat(64), scriptUrl: './demo.js', mediaType: 'comic',
  capabilities: ['search', 'detail', 'pages'] };

for (const file of ['index.v2.json', 'video-index.v2.json']) {
  test(file, () => {
    const plugin = file.startsWith('video')
      ? { ...entry, mediaType: 'video', capabilities: ['search', 'detail', 'streams'] } : entry;
    const index = process.env.CADENCE_INDEX_DIR ? read(join(process.env.CADENCE_INDEX_DIR, file))
      : { schemaVersion: 2, repo: { id: 'demo', name: 'Demo' }, plugins: [plugin] };
    assert.ok(accepts(schema, index));
  });
}

test('optional v2.1 fields', () => {
  const select = { key: 'host', label: 'Host', type: 'select' };
  const limit = { permits: 1, periodMs: 100 };
  assert.ok(accepts(schema.$defs.entry, { ...entry, capabilities: [...entry.capabilities, 'lazyPages'],
    preferences: [{ ...select, options: [{ value: 'a', label: 'A' }] }],
    rateLimit: { ...limit, hosts: { 'demo.test': limit } },
    verified: { at: '2026-12-28', stage: 'pages' } }));
  for (const patch of [{ preferences: [select] }, { preferences: [{ ...select, type: 'bad' }] },
    { rateLimit: { permits: '1', periodMs: 100 } }, { verified: { at: 'bad', stage: 'pages' } }]) {
    assert.equal(accepts(schema.$defs.entry, { ...entry, ...patch }), false);
  }
  // fixtureMatcher does not implement numeric or array bounds.
  const fields = schema.$defs.manifest.properties;
  assert.equal(fields.preferences.maxItems, 16);
  assert.equal(fields.rateLimit.properties.permits.minimum, 1);
  assert.equal(fields.rateLimit.properties.periodMs.minimum, 100);
});
