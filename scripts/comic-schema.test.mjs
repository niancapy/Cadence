import { strict as assert } from 'node:assert';
import { readFileSync } from 'node:fs';
import test from 'node:test';
import { fixtureMatcher } from './schema-fixture.mjs';

const read = url => JSON.parse(readFileSync(url, 'utf8'));
const legacy = new URL('../protocol/ws_messages.schema.json', import.meta.url);
const schema = new URL(read(legacy).$ref, legacy);
const { $defs, allOf, properties } = read(schema);
const { comicMetadata, roomMessages, roomText } = read(new URL('media-examples.json', schema));

const accepts = fixtureMatcher($defs);

function payload(type) {
  assert.ok(properties.type.enum.includes(type), type);
  return allOf.find(branch => branch.if.properties.type.const === type).then.properties.payload;
}

test('room settings, presenter and reaction payloads match shared examples', () => {
  for (const [group, texts] of Object.entries(roomText)) {
    for (const text of texts) {
      assert.equal(accepts($defs.SpaceCreate, { device_id: 'me', space_name: text }), group === 'valid', text);
      assert.equal(accepts($defs.Pin.properties.sender_name, text), group === 'valid', text);
      assert.equal(accepts($defs.Video.properties.title, text), group === 'valid', text);
      assert.equal(accepts(payload('ROOM_SETTINGS_UPDATE'), { description: text }), group === 'valid', text);
      assert.equal(accepts(payload('DUO_REACTION'), { reaction: 'WHISPER', text }), group === 'valid', text);
    }
  }
  assert.equal(accepts($defs.Video.properties.episode_title, 'Profile: Alice.mp4'), true);
  assert.equal(accepts($defs.PlainText, 'Profile: Alice.mp4'), false);
  for (const [type, body, valid] of roomMessages) {
    assert.equal(accepts(payload(type), body), valid, JSON.stringify([type, body]));
  }
  for (const [field, limit] of [['space_name', 40], ['description', 160], ['text', 48]]) {
    const reaction = field === 'text';
    const rule = payload(reaction ? 'DUO_REACTION' : 'ROOM_SETTINGS_UPDATE');
    const body = reaction ? {reaction: 'WHISPER'} : {};
    body[field] = '🌙'.repeat(limit);
    assert.equal(accepts(rule, body), true, field);
    body[field] += '星';
    assert.equal(accepts(rule, body), false, field);
  }
});

test('server events carry complete identity and failed summaries expose only status and space_id', () => {
  const identity = { owner_id: 'o', host_device_id: 'o', presenter_id: 'p', timekeeper_id: 'p' };
  const actor = { ...identity, actor_nickname: '房主' };
  const settings = { ...actor, space_name: '新房间', description: '', control_mode: 'HOST_ONLY' };
  const transfer = { ...actor, previous_presenter_id: 'o', presenter_nickname: '小葵', actor_id: 'o', reason: 'MANUAL_TRANSFER' };
  const reaction = { reaction: 'HUG', sender_id: 'o', sender_name: 'reader.png', color_hex: '#F472B6', sent_ts: 1000 };
  for (const [type, event] of [['ROOM_SETTINGS_UPDATE', settings], ['TRANSFER_PRESENTER', transfer], ['DUO_REACTION', reaction]]) {
    assert.equal(accepts(payload(type), event), true, type);
    assert.equal(accepts(payload(type), { ...event, extra: true }), false, type);
  }
  const denied = { space_id: 's', status: 'unauthorized' };
  assert.equal(accepts($defs.RoomSummary, denied), true);
  assert.equal(accepts($defs.RoomSummary, { ...denied, ...identity }), false);
  assert.equal(accepts($defs.SpaceCreate, { device_id: 'o', kind: 'DUO_PRIVATE', control_mode: 'HOST_ONLY' }), false);
});

test('comic metadata matches the shared schema through the V1 alias', () => {
  assert.equal(schema.href, new URL('../shared/protocol/protocol.v1.json', import.meta.url).href);
  const failures = comicMetadata.filter(([field, value, valid]) => {
    const model = field === 'sender_name' ? $defs.Pin : $defs.Comic;
    return accepts(model.properties[field], value) !== valid;
  });
  assert.deepEqual(failures, []);
});
