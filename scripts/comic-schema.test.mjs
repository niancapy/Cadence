import { strict as assert } from 'node:assert';
import { readFileSync } from 'node:fs';
import test from 'node:test';

const read = url => JSON.parse(readFileSync(url, 'utf8'));
const legacy = new URL('../protocol/ws_messages.schema.json', import.meta.url);
const schema = new URL(read(legacy).$ref, legacy);
const { $defs } = read(schema);
const { comicMetadata } = read(new URL('media-examples.json', schema));

// Exercise the actual string constraints, including sibling keywords of $ref.
function accepts(rule, value) {
  if (rule.$ref && !accepts($defs[rule.$ref.split('/').at(-1)], value)) return false;
  if (rule.not && accepts(rule.not, value)) return false;
  return !rule.pattern || new RegExp(rule.pattern, 'u').test(value);
}

test('comic metadata matches the shared schema through the V1 alias', () => {
  assert.equal(schema.href, new URL('../shared/protocol/protocol.v1.json', import.meta.url).href);
  const failures = comicMetadata.filter(([field, value, valid]) => {
    const model = field === 'sender_name' ? $defs.Pin : $defs.Comic;
    return accepts(model.properties[field], value) !== valid;
  });
  assert.deepEqual(failures, []);
});
