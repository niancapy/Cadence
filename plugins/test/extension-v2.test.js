const assert = require('node:assert/strict');
const { readFileSync } = require('node:fs');
const { join } = require('node:path');
const { test } = require('node:test');

const read = name => JSON.parse(readFileSync(join(__dirname, '../../shared/protocol', name), 'utf8'));
const index = read('extension-index.v2.schema.json');
const manifest = read('extension-manifest.v2.schema.json');
const protocol = read('protocol.v1.json');
const { entry, manifest: core, httpsReference } = index.$defs;

test('the standalone manifest and repository share one v2 contract and protocol text rules', () => {
  assert.equal(new URL(manifest.$ref, manifest.$id).href, index.$id + entry.$ref);
  assert.equal(index.properties.schemaVersion.const, 2);
  assert.equal(core.properties.schemaVersion.const, 2);
  assert.deepEqual(entry.required, ['sha256', 'scriptUrl']);
  for (const name of ['SafeText', 'DisplayText', 'PlainText']) {
    assert.deepEqual(index.$defs[name], { type: 'string', ...protocol.$defs[name] });
  }
  assert.deepEqual(core.properties.id.not, protocol.$defs.ComicKey.not);
  const key = 'k1:' + Buffer.from('/manga/one-piece/').toString('base64url');
  assert.match(key, new RegExp(protocol.$defs.ComicKey.pattern, 'u'));
  assert.doesNotMatch(key, new RegExp(protocol.$defs.ComicKey.not.pattern, 'u'));
});

test('extension IDs, versions, digests and resource references reject malformed input', () => {
  const { id, version } = core.properties;
  for (const [rule, valid, invalid] of [
    [id, 'kei.zh.demo', ['a', 'x'.repeat(65), 'kei.zh/abc', 'id?sig=x', 'id.png']],
    [version, '1.6.12', ['1.', '-1', 'v1.6']],
    [index.$defs.digest, 'abcdef01'.repeat(8), ['a'.repeat(63), 'A'.repeat(64), '0'.repeat(65)]],
    [httpsReference, './plugins/demo.js', ['http://repo.test/a', 'file:///a', '//evil.test/a', 'https://user@repo.test/a', '#x']],
  ]) {
    const accepts = value => new RegExp(rule.pattern, 'u').test(value) &&
      (!rule.not || !new RegExp(rule.not.pattern, 'u').test(value));
    assert.ok(accepts(valid), valid);
    for (const value of invalid) assert.ok(!accepts(value), value);
  }
});
