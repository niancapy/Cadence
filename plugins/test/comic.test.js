const assert = require('node:assert/strict');
const { readFileSync } = require('node:fs');
const { join } = require('node:path');
const { test } = require('node:test');
const { runInNewContext } = require('node:vm');

const repo = join(__dirname, '../repo');
const source = readFileSync(join(repo, 'examples/mock_comic_demo.js'), 'utf8');
const sdk = {};
runInNewContext(source, sdk);
const plain = value => JSON.parse(JSON.stringify(value));

test('comic index and the offline Flutter fixture match the standalone script', () => {
  const index = JSON.parse(readFileSync(join(repo, 'comic-index.json'), 'utf8'));
  const manifest = {
    id: 'mock_comic_demo', name: '离线漫画演示源', version: '1.0.0', type: 'comic',
  };
  assert.deepEqual(plain(sdk.manifest), manifest);
  assert.deepEqual(index.plugins, [{
    ...manifest, script_url: './examples/mock_comic_demo.js',
    description: '内嵌原创 PNG，断网可读《沿河》和《星夜列车》。',
  }]);
  const embedded = readFileSync(join(__dirname, '../../client/test/fixtures/comic_demo_fixture.dart'), 'utf8');
  assert.equal(embedded.split("'''")[1].trim().replaceAll('\r\n', '\n'),
    source.trim().replaceAll('\r\n', '\n'));
});

test('search and detail preserve logical IDs, order and absent dates', async () => {
  const results = plain(await sdk.search(''));
  assert.deepEqual(results.map(({ mediaId, title, remark }) => [mediaId, title, remark]),
    [['river', '沿河', '2 话'], ['train', '星夜列车', '2 话']]);
  assert.deepEqual(plain(await sdk.search('河', 1)), [results[0]]);
  assert.deepEqual(plain(await sdk.search('RIVER')), [results[0]]);
  assert.deepEqual(plain(await sdk.search('', 2)), []);
  assert.deepEqual(plain(await sdk.search('missing')), []);
  await assert.rejects(sdk.search('', 0), /Invalid page/);
  const detail = plain(await sdk.getDetail('river'));
  assert.equal(detail.title, '沿河');
  assert.equal(detail.cover, results[0].cover);
  assert.deepEqual(detail.chapters, [
    { chapter_id: 'river:1', title: '启航', index: 0, updated_at_ms: 1767225600000 },
    { chapter_id: 'river:2', title: '渡口', index: 1 },
  ]);
  await assert.rejects(sdk.getDetail('unknown'), /Unknown comic/);
});

test('both page signatures return distinct ordered offline PNGs for the correct book', async () => {
  const images = new Set();
  for (const [book, chapter, count] of [
    ['river', 'river:1', 2], ['river', 'river:2', 4],
    ['train', 'train:1', 2], ['train', 'train:2', 2],
  ]) {
    const { pages } = await sdk.getChapterPages(book, chapter);
    assert.deepEqual((await sdk.getChapterPages(chapter)).pages, pages);
    assert.equal(pages.length, count);
    for (const [index, page] of pages.entries()) {
      assert.equal(page.index, index);
      assert.deepEqual(plain(page.httpHeaders), {});
      assert.match(page.url, /^data:image\/png;base64,/);
      const png = Buffer.from(page.url.split(',')[1], 'base64');
      assert.equal(png.subarray(0, 8).toString('hex'), '89504e470d0a1a0a');
      assert.deepEqual([png.readUInt32BE(16), png.readUInt32BE(20)], [160, 280]);
      assert.deepEqual([page.width, page.height], [160, 280]);
      images.add(page.url);
    }
  }
  assert.equal(images.size, 10);
  await assert.rejects(sdk.getChapterPages('river', 'train:1'), /Unknown chapter/);
  await assert.rejects(sdk.getChapterPages('river:3'), /Unknown chapter/);
});
