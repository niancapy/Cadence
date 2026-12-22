const assert = require("node:assert/strict");
const fs = require("node:fs");
const path = require("node:path");
const { test } = require("node:test");
const vm = require("node:vm");
const { plugins } = require("../index.json");

function load(id, request) {
  const entry = plugins.find(item => item.id === id);
  const source = fs.readFileSync(path.resolve(__dirname, "..", entry.script_url), "utf8");
  const context = { sdk: { http: { request } } };
  vm.runInNewContext(source, context);
  return context;
}

function episodeIds(detail) {
  return Array.from(detail.lines, line => Array.from(line.episodes, episode => {
    assert.doesNotMatch(episode.epId, /https?:\/\/|\.m3u8|\.mp4/i);
    return episode.epId;
  }));
}

test("demo exposes logical episodes and rejects unknown coordinates", async () => {
  const demo = load("mock_vod_demo");
  const catalog = {
    bbb_demo: [["bbb_demo_ep1", "bbb_hls_720p", "bbb_hls_bonus"], ["bbb_backup_720p", "bbb_backup_480p"]],
    sintel_demo: [["sintel_demo_ep1", "sintel_ep02"]],
    tos_demo: [["tos_ep01"]]
  };
  assert.deepEqual(Array.from(await demo.search(""), item => item.mediaId), Object.keys(catalog));
  const urls = new Set();
  for (const [mediaId, expected] of Object.entries(catalog)) {
    const detail = await demo.getDetail(mediaId);
    assert.deepEqual(episodeIds(detail), expected);
    assert.doesNotMatch(JSON.stringify(detail.lines), /https?:\/\//i);
    for (const epId of expected.flat()) {
      const stream = await demo.getPlayUrl(epId);
      assert.match(stream.url, /^https:\/\/.+\.(mp4|m3u8)$/);
      assert.equal(stream.format, stream.url.endsWith(".mp4") ? "mp4" : "hls");
      assert.ok(!urls.has(stream.url), `duplicate URL for ${epId}`);
      urls.add(stream.url);
    }
  }
  await assert.rejects(demo.getPlayUrl("bbb_demo_ep10"), /Episode not found/);
  await assert.rejects(demo.getDetail("unknown"), /Media not found/);
  const items = await demo.search("sInTeL");
  assert.deepEqual(Array.from(items, item => item.mediaId), ["sintel_demo"]);
  assert.deepEqual(Object.keys(items[0]).sort(), ["cover", "mediaId", "remark", "title"]);
  const stream = await demo.getPlayUrl("sintel_demo_ep1");
  assert.equal(stream.url, "https://video.blender.org/object-storage/web_videos/0eb052d0-fd51-43e6-aa33-ecdbf77a5d40-720.mp4");
  assert.equal(stream.format, "mp4");
  assert.equal(stream.headers["User-Agent"], "Mozilla/5.0 (Cadence Client)");
});

test("MacCMS keeps original coordinates through filtering and refreshes URLs on a new device", async () => {
  let token = "old";
  const request = async ({ method, query, headers }) => {
    assert.equal(method, "GET");
    assert.equal(query.ac, "detail");
    assert.equal(headers.Referer, "https://example-vod-site.com/");
    if (query.wd !== undefined) {
      assert.equal(query.wd, "测试");
      assert.equal(query.pg, "2");
    } else {
      assert.equal(query.ids, "42");
    }
    const vod = {
      vod_id: 42, vod_name: "测试", vod_pic: "poster", vod_remarks: "更新",
      vod_content: "<b>介绍</b>", vod_play_from: "无效$$$高清$$$备用",
      vod_play_url: "bad$$$一$https://cdn.test/a.m3u8#bad#二$https://cdn.test/b.MP4?sig=" +
        token + "$x$$$https://cdn.test/c.m3u8"
    };
    return { status: 200, body: JSON.stringify({ list: [vod] }) };
  };
  const plugin = load("maccms_v10_template", request);
  assert.deepEqual(JSON.parse(JSON.stringify(await plugin.search("测试", 2))), [
    { mediaId: "42", title: "测试", cover: "poster", remark: "更新" }
  ]);
  const detail = await plugin.getDetail("42");
  assert.deepEqual(episodeIds(detail), [["42:1:0", "42:1:2"], ["42:2:0"]]);
  assert.equal(detail.lines[0].episodes[1].title, "二");
  assert.equal(detail.lines[0].name, "高清");
  assert.equal(detail.desc, "介绍");
  token = "new";
  const remote = load("maccms_v10_template", request);
  const stream = await remote.getPlayUrl("42:1:2");
  assert.equal(stream.url, "https://cdn.test/b.MP4?sig=new$x");
  assert.equal(stream.format, "mp4");
  assert.equal(stream.headers.Referer, "https://example-vod-site.com/");
  assert.match(stream.headers["User-Agent"], /^Mozilla\/5\.0 /);
  assert.equal((await remote.getPlayUrl("42:2:0")).format, "hls");
  await assert.rejects(remote.getPlayUrl("42:1:1"), /Episode not found/);
  await assert.rejects(remote.getPlayUrl("https://cdn.test/a.m3u8"), /Invalid episode/);
  await assert.rejects(remote.getPlayUrl("42:9:0"), /Episode not found/);
});

test("MacCMS cleans provider fields without renumbering sparse lines or splitting HTML entities", async () => {
  const vod = {
    vod_id: " 71 ", vod_name: " <b>星</b>&nbsp; &amp;  海 ",
    vod_pic: " &nbsp; ", vod_remarks: " &#x66f4;&#26032; ",
    vod_content: " <p>第一段</p><br> 第二段 &quot;原声&quot; ",
    vod_play_from: " 主&nbsp;线 $$$ 广告 $$$   ",
    vod_play_url: [
      " 预告$bad## 第&#49;集 $ https://cdn.test/a.m3u8?x=1&amp;y=$v # $ https://cdn.test/b.mp4 ",
      "仅解析$javascript:bad",
      " https://cdn.test/c.MP4 ",
      "无地址$#花絮$https://cdn.test/d.m3u8"
    ].join("$$$")
  };
  const plugin = load("maccms_v10_template", async () => ({
    status: 200, body: JSON.stringify({ code: 1, list: [null, {}, { vod_id: "a.mp4" }, vod] })
  }));
  assert.deepEqual(JSON.parse(JSON.stringify(await plugin.search("星"))), [
    { mediaId: "71", title: "星 & 海", cover: "", remark: "更新" }
  ]);
  const detail = await plugin.getDetail("71");
  assert.deepEqual(episodeIds(detail), [["71:0:2", "71:0:3"], ["71:2:0"], ["71:3:1"]]);
  assert.deepEqual(Array.from(detail.lines, line => line.name), ["主 线", "线路3", "线路4"]);
  assert.deepEqual(Array.from(detail.lines[0].episodes, ep => ep.title), ["第1集", "正片"]);
  assert.equal(detail.desc, '第一段 第二段 "原声"');
  assert.equal(detail.cover, "");
  assert.equal(detail.title, "星 & 海");
  vod.vod_play_url = vod.vod_play_url.replace("x=1", "x=2");
  const stream = await plugin.getPlayUrl("71:0:2");
  assert.equal(stream.url, "https://cdn.test/a.m3u8?x=2&y=$v");
  assert.equal(stream.headers.Referer, "https://example-vod-site.com/");
  assert.equal((await plugin.getPlayUrl("71:2:0")).format, "mp4");
  vod.vod_play_from = "A$$$B";
  vod.vod_play_url = "https://cdn.test/only.mp4";
  assert.deepEqual(episodeIds(await plugin.getDetail("71")), [["71:0:0"]]);
  await assert.rejects(plugin.getPlayUrl("71:0:2"), /Episode not found/);
});

test("MacCMS handles missing fields and rejects invalid payloads and coordinates", async () => {
  let data = { list: [{ vod_id: 5 }] };
  const plugin = load("maccms_v10_template", async () => ({ status: 200, body: JSON.stringify(data) }));
  assert.deepEqual(JSON.parse(JSON.stringify(await plugin.getDetail("5"))),
    { title: "", cover: "", desc: "", lines: [] });
  await assert.rejects(plugin.getDetail("5.mp4"), /Invalid media ID/);
  await assert.rejects(plugin.getPlayUrl("5:0:0.m3u8"), /Invalid episode ID/);
  await assert.rejects(plugin.getPlayUrl("5:0:0"), /Episode not found/);
  data = { code: 0, list: [] };
  await assert.rejects(plugin.search("a"), /MacCMS API/);
  for (data of [null, {}, { list: "bad" }]) {
    await assert.rejects(plugin.search("a"), /Invalid MacCMS list/);
  }
});

test("MacCMS propagates HTTP failures and rejects unrelated media", async () => {
  const offline = load("maccms_v10_template", async () => ({ status: 503, body: "" }));
  await assert.rejects(offline.search("a"), /HTTP 503/);
  const wrong = load("maccms_v10_template", async () => ({
    status: 200, body: '{"list":[{"vod_id":2}]}'
  }));
  await assert.rejects(wrong.getDetail("1"), /Media not found/);
});

test("index matches both versioned video manifests", () => {
  assert.deepEqual(plugins.map(item => item.id), ["mock_vod_demo", "maccms_v10_template"]);
  for (const { id, name, version, type } of plugins) {
    const manifest = load(id).manifest;
    assert.equal(type, "video");
    assert.match(version, /^\d+\.\d+\.\d+$/);
    assert.deepEqual([manifest.id, manifest.name, manifest.version, manifest.type], [id, name, version, type]);
  }
});
