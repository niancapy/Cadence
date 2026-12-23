import assert from "node:assert/strict";
import { execFileSync, spawn } from "node:child_process";
import { on, once } from "node:events";
import { mkdtempSync, rmSync } from "node:fs";
import { createServer } from "node:net";
import { tmpdir } from "node:os";
import { join } from "node:path";
import { setTimeout as delay } from "node:timers/promises";
import examples from "../shared/protocol/media-examples.json" with { type: "json" };

const media = {
  plugin_id: "mock_vod_demo",
  repo_url: "",
  media_id: "bbb_demo",
  line_index: 0,
  ep_id: "bbb_demo_ep1",
  title: "Big Buck Bunny",
  episode_title: "正片全集",
  start_position_ms: 1200,
};
const pause = { action: "PAUSE", position_ms: 45678, is_playing: false, speed: 1 };

const temp = mkdtempSync(join(tmpdir(), "cadence-smoke-"));
const binary = join(temp, process.platform === "win32" ? "cadence-server.exe" : "cadence-server");
let address;

async function withServer(run) {
  const port = createServer();
  port.listen(0, "127.0.0.1");
  await once(port, "listening");
  address = `127.0.0.1:${port.address().port}`;
  await new Promise(resolve => port.close(resolve));

  const child = spawn(binary, ["-addr", address, "-data", join(temp, "data")], { stdio: "inherit" });
  const stop = () => child.kill("SIGKILL");
  const closed = new Promise(resolve => child.once("close", resolve));
  process.once("SIGINT", stop);
  process.once("SIGTERM", stop);
  try {
    await once(child, "spawn");
    const signal = AbortSignal.timeout(10000);
    while (true) {
      assert.equal(child.exitCode, null, "cadence-server exited before /healthz");
      try {
        const response = await fetch(`http://${address}/healthz`, { signal });
        assert.equal((await response.json()).ok, true);
        break;
      } catch (error) {
        if (error.cause?.code !== "ECONNREFUSED") throw error;
        await delay(50, undefined, { signal });
      }
    }
    return await run();
  } finally {
    // Stop with peers attached so last-disconnect persistence cannot mask a broken PAUSE.
    stop();
    await closed;
    process.off("SIGINT", stop);
    process.off("SIGTERM", stop);
  }
}

async function register(device_id, options, rejection, comic = false) {
  const action = options.kind ? "create" : "join";
  const response = await fetch(`http://${address}/api/v1/space/${action}${comic ? "?comic=1" : ""}`, {
    method: "POST",
    headers: { "Content-Type": "application/json" },
    body: JSON.stringify({ device_id, nickname: device_id, ...options }),
    signal: AbortSignal.timeout(5000),
  });
  assert.equal(response.status, rejection ? 400 : 200, `${action} ${device_id}`);
  if (rejection) {
    assert.match(await response.text(), rejection);
    return;
  }
  const result = await response.json();
  if (options.kind) assert.equal(result.kind, options.kind);
  return { ...result, device_id };
}

async function connect({ space_id, device_id, token, kind }, comic = false) {
  const query = new URLSearchParams({ space_id, device_id, token });
  if (comic) query.set("comic", "1");
  const socket = new WebSocket(`ws://${address}/ws?${query}`);
  const messages = on(socket, "message", {
    close: ["error", "close"],
    signal: AbortSignal.timeout(8000),
  });
  let seq = 0;
  let applied = 0;
  function send(type, payload = {}, gestureSeq = ++seq) {
    socket.send(JSON.stringify({ type, space_id, sender_id: device_id, seq: gestureSeq, server_ts: 0, payload }));
  }
  async function expect(type) {
    while (true) {
      const { value, done } = await messages.next();
      assert.ok(!done, `${device_id} disconnected before ${type}`);
      const message = JSON.parse(value[0].data);
      assert.equal(message.space_id, space_id);
      if (message.type === "ROSTER_UPDATE" && type !== message.type) continue;
      assert.equal(message.type, type, `${device_id} expected ${type}, got ${message.type}`);
      applied = message.seq;
      return message.payload;
    }
  }
  const snapshot = await expect("ROOM_SNAPSHOT");
  assert.equal(snapshot.space_kind, kind);
  assert.equal(snapshot.comic, comic || undefined);
  async function expectClosed() {
    if (socket.readyState !== WebSocket.CLOSED) {
      await once(socket, "close", { signal: AbortSignal.timeout(5000) });
    }
  }
  return { send, expect, snapshot, expectClosed, close: () => socket.close(), get seq() { return applied; } };
}

function credentials({ space_id, device_id, token }) {
  return { space_id, device_id, token };
}

async function postRoom(action, body) {
  const response = await fetch(`http://${address}/api/v1/space/${action}`, {
    method: "POST",
    headers: { "Content-Type": "application/json" },
    body: JSON.stringify(body),
    signal: AbortSignal.timeout(5000),
  });
  assert.equal(response.status, 200, action);
  return response.json();
}

async function leave(member, peer, removed) {
  assert.deepEqual(await postRoom("leave", credentials(member)), { ok: true, removed });
  await peer.expectClosed();
}

async function summary(member) {
  const { items } = await postRoom("summaries", { spaces: [credentials(member)] });
  assert.equal(items[0].status, "ok");
  return items[0];
}

const play = { action: "PLAY", position_ms: 5000, is_playing: true, speed: 1 };

async function checkOffline(owner) {
  const offline = await summary(owner);
  assert.equal(offline.online_count, 0);
  assert.equal(offline.presenter_id, "");
  assert.equal(offline.is_playing, false);
  assert.equal(offline.pause_reason, "ALL_OFFLINE");
  assert.ok(offline.last_pos_ms >= 5000);
  await delay(500);
  const peer = await connect(owner);
  assert.equal(peer.snapshot.is_playing, false);
  assert.equal(peer.snapshot.is_buffering, false);
  assert.equal(peer.snapshot.pause_reason, "ALL_OFFLINE");
  assert.equal(peer.snapshot.position_ms, offline.last_pos_ms);
  peer.send("PLAY_STATE", { ...play, position_ms: offline.last_pos_ms });
  peer.send("PING");
  await peer.expect("PONG");
  const resumed = await summary(owner);
  assert.equal(resumed.pause_reason, "");
  assert.equal(resumed.is_playing, true);
}

async function duoReactions() {
  const owner = await register("lover", { kind: "DUO_PRIVATE" });
  const partner = await register("partner", { code: owner.code });
  const host = await connect(owner);
  const guest = await connect(partner);
  host.send("LOAD_MEDIA", media);
  for (const peer of [host, guest]) {
    await peer.expect("LOAD_MEDIA");
    await peer.expect("BARRIER_STATUS");
  }
  host.send("PLAY_STATE", play);
  await guest.expect("PLAY_STATE");
  for (const reaction of ["HEART", "HUG", "LAUGH"]) {
    host.send("DUO_REACTION", { reaction });
    const event = await guest.expect("DUO_REACTION");
    assert.equal(event.reaction, reaction);
    assert.equal(event.sender_id, "lover");
    assert.equal(event.sender_name, "lover");
    assert.equal(event.color_hex, owner.color_hex);
    assert.ok(Number.isInteger(event.sent_ts));
    assert.deepEqual(await host.expect("DUO_REACTION"), event);
  }
  host.send("DUO_REACTION", { reaction: "NUDGE" });
  assert.match((await host.expect("ERROR")).message, /频繁/);
  guest.send("DUO_REACTION", { reaction: "WHISPER", text: " 晚安 " });
  const reply = await host.expect("DUO_REACTION");
  assert.equal(reply.text, "晚安");
  assert.equal(reply.sender_id, "partner");
  assert.deepEqual(await guest.expect("DUO_REACTION"), reply);
  await leave(partner, guest, false);
  await leave(owner, host, false);
  const room = await summary(partner);
  assert.equal(room.member_count, 2);
  assert.equal(room.is_locked, true);
  await checkOffline(owner);
  console.log("PASS DUO reactions, throttle, locked seats, offline pause and manual resume");
}

async function partySettings() {
  const owner = await register("owner", { kind: "PARTY_ROOM", space_name: "周末", description: "旧描述" });
  const first = await register("first", { code: owner.code });
  const second = await register("second", { code: owner.code });
  assert.equal(first.owner_id, owner.host_device_id);
  assert.equal(first.description, "旧描述");
  const host = await connect(owner);
  const a = await connect(first);
  const b = await connect(second);
  const settings = { space_name: "新名称", description: "新描述", control_mode: "HOST_ONLY" };
  host.send("ROOM_SETTINGS_UPDATE", settings);
  for (const peer of [host, a, b]) {
    const update = await peer.expect("ROOM_SETTINGS_UPDATE");
    assert.deepEqual(update, { ...settings, owner_id: "owner", host_device_id: "owner", presenter_id: "owner",
      actor_nickname: "owner", timekeeper_id: "owner" });
  }
  host.close();
  const roster = await a.expect("ROSTER_UPDATE");
  assert.equal(roster.presenter_id, "first");
  assert.equal(roster.owner_id, "owner");
  assert.equal(roster.space_name, "新名称");
  a.send("LOAD_MEDIA", media);
  for (const peer of [a, b]) {
    assert.deepEqual(await peer.expect("LOAD_MEDIA"), media);
    await peer.expect("BARRIER_STATUS");
  }
  a.send("PLAY_STATE", play);
  assert.deepEqual(await b.expect("PLAY_STATE"), { ...play, actor_nickname: "first" });
  a.send("TRANSFER_PRESENTER", { target_device_id: "second" });
  for (const peer of [a, b]) {
    const transfer = await peer.expect("TRANSFER_PRESENTER");
    assert.equal(transfer.reason, "MANUAL_TRANSFER");
    assert.equal(transfer.previous_presenter_id, "first");
    assert.equal(transfer.presenter_id, "second");
    assert.equal((await peer.expect("ROSTER_UPDATE")).presenter_id, "second");
  }
  const live = await summary(first);
  assert.equal(live.presenter_nickname, "second");
  assert.equal(live.owner_online, false);
  assert.equal(live.online_count, 2);
  assert.equal(live.is_playing, true);
  assert.equal(live.last_media.ep_id, media.ep_id);
  const returned = await connect(owner);
  assert.equal(returned.snapshot.presenter_id, "owner");
  assert.equal(returned.snapshot.description, "新描述");
  returned.send("TRANSFER_PRESENTER", { target_device_id: "second" });
  assert.equal((await b.expect("TRANSFER_PRESENTER")).presenter_id, "second");
  await leave(second, b, true);
  assert.equal((await summary(owner)).presenter_id, "owner");
  await leave(first, a, true);
  const { items } = await postRoom("summaries", { spaces: [credentials(first), credentials(owner)] });
  assert.deepEqual(items[0], { space_id: owner.space_id, status: "unauthorized" });
  assert.equal(items[1].member_count, 1);
  await leave(owner, returned, false);
  await checkOffline(owner);
  console.log("PASS PARTY settings, presenter succession and transfer, owner return, summaries, leave, offline pause");
}

async function pairDuo() {
  const owner = await register("owner", { kind: "DUO_PRIVATE" });
  const invite = { code: owner.code };
  const partner = await register("partner", invite);
  assert.equal(partner.space_id, owner.space_id);
  assert.equal(partner.is_locked, true);
  await register("third", invite, /邀请码无效或已过期/);

  const host = await connect(owner);
  const guest = await connect(partner);
  host.send("LOAD_MEDIA", media);
  assert.deepEqual(await guest.expect("LOAD_MEDIA"), media);
  assert.equal((await guest.expect("BARRIER_STATUS")).target_count, 2);
  host.send("PLAY_STATE", pause);
  assert.deepEqual(await guest.expect("PLAY_STATE"), { ...pause, actor_nickname: "owner" });
  return [owner, partner];
}

async function resumeDuo(members) {
  for (const member of members) {
    const { snapshot } = await connect(member);
    assert.equal(snapshot.is_locked, true);
    assert.equal(snapshot.is_playing, false);
    assert.deepEqual(snapshot.media, { ...media, start_position_ms: pause.position_ms });
    assert.equal(snapshot.position_ms, pause.position_ms);
  }
  console.log("PASS DUO_PRIVATE: third refused, both credentials restored 正片全集 at 45678 ms after restart");
}

async function party() {
  const owner = await register("host", { kind: "PARTY_ROOM" });
  const invite = { code: owner.code };
  const host = await connect(owner);
  const guest = await connect(await register("guest", invite));
  const away = await connect(await register("away", invite));
  const background = await connect(await register("background", invite));
  const peers = [host, guest, away, background];
  assert.equal(background.snapshot.members.length, 4);

  host.send("ROOM_MODE", { control_mode: "HOST_ONLY" });
  for (const peer of peers) {
    assert.equal((await peer.expect("ROOM_MODE")).control_mode, "HOST_ONLY");
  }
  guest.send("PLAY_STATE", pause);
  assert.match((await guest.expect("ERROR")).message, /房主控场模式/);

  guest.send("CHAT_BUBBLE", { kind: "POKE", content: "戳一戳" });
  for (const peer of [host, away, background]) {
    const poke = await peer.expect("CHAT_BUBBLE");
    assert.equal(poke.kind, "POKE");
    assert.equal(poke.content, "戳一戳");
    assert.equal(poke.sender_nickname, "guest");
  }
  host.send("ROOM_LOCK", { is_locked: true });
  for (const peer of peers) assert.equal((await peer.expect("ROOM_LOCK")).is_locked, true);
  await register("late", invite, /已被锁定/);

  host.send("LOAD_MEDIA", media);
  for (const peer of peers) assert.deepEqual(await peer.expect("LOAD_MEDIA"), media);
  const ready = { ep_id: media.ep_id, position_ms: media.start_position_ms };
  async function barrier(readyNames, waitingNames) {
    for (const peer of peers) {
      assert.deepEqual(await peer.expect("BARRIER_STATUS"), {
        ep_id: media.ep_id,
        ready_nicknames: readyNames,
        waiting_nicknames: waitingNames,
        ready_count: readyNames.length,
        target_count: readyNames.length + waitingNames.length,
      });
    }
  }
  await barrier([], ["host", "guest", "away", "background"]);
  host.send("CLIENT_READY", ready);
  await barrier(["host"], ["guest", "away", "background"]);
  away.send("PEER_STATUS", { state: "DETACHED" });
  await barrier(["host"], ["guest", "background"]);
  background.send("PEER_STATUS", { state: "BACKGROUND" });
  await barrier(["host"], ["guest"]);
  guest.send("CLIENT_READY", ready);
  const start = await host.expect("PLAY_AT");
  assert.equal(start.ep_id, media.ep_id);
  assert.equal(start.position_ms, media.start_position_ms);
  assert.ok(start.target_server_ts > 0);
  assert.deepEqual(await guest.expect("PLAY_AT"), start);

  host.send("PROGRESS_TICK", { position_ms: 32000, is_playing: true, speed: 1 });
  const tick = await guest.expect("SYNC_TICK");
  assert.equal(tick.timekeeper_id, "host");
  assert.equal(tick.position_ms, 32000);
  assert.deepEqual(await away.expect("SYNC_TICK"), tick);
  assert.deepEqual(await background.expect("SYNC_TICK"), tick);
  away.send("RESYNC_ME");
  const catchUp = await away.expect("PLAY_AT");
  assert.equal(catchUp.ep_id, media.ep_id);
  assert.ok(catchUp.target_server_ts > tick.anchor_server_ts);
  assert.equal(catchUp.position_ms, 32000 + (catchUp.target_server_ts - tick.anchor_server_ts));
  // PONG follows any mistakenly broadcast PLAY_AT on each ordered connection.
  for (const peer of [host, guest, background]) {
    peer.send("PING");
    await peer.expect("PONG");
  }
  console.log("PASS PARTY_ROOM: host + 3, HOST_ONLY, POKE, lock, DETACHED/BACKGROUND, 2/2 ready, targeted RESYNC_ME");
}

async function comicDuo() {
  const owner = await register("reader", { kind: "DUO_PRIVATE" });
  const host = await connect(owner, true);
  const invite = { code: owner.code };
  const book = { ...examples.comic, page_index: 0, viewport_ratio: 0 };
  host.send("LOAD_MEDIA", book);
  assert.deepEqual(await host.expect("LOAD_MEDIA"), book);
  const media_seq = host.seq;
  const initial = await host.expect("COMIC_SYNC_STATE");
  assert.equal(initial.media_seq, media_seq);
  assert.equal(initial.leader_id, "reader");
  await register("legacy", invite, /COMIC_CAPABILITY_REQUIRED/);
  const partner = await register("partner", invite, undefined, true);
  assert.deepEqual(partner.last_media, book);
  assert.equal(partner.is_locked, true);
  await register("third", invite, /邀请码无效或已过期/);
  const guest = await connect(partner, true);
  assert.deepEqual(guest.snapshot.media, book);
  await host.expect("COMIC_SYNC_STATE");
  const previous = host.seq;
  const anchor = { chapter_id: "river:2", page_index: 3, viewport_ratio: 0.42 };
  guest.send("COMIC_PROGRESS", { media_seq, ...anchor }, guest.seq);
  for (const peer of [guest, host]) {
    const state = await peer.expect("COMIC_SYNC_STATE");
    assert.equal(state.leader_id, "partner");
    assert.deepEqual(state.anchor, anchor);
  }
  host.send("COMIC_PROGRESS", { media_seq, ...anchor, page_index: 1 }, previous);
  assert.match((await host.expect("ERROR")).message, /领读/);
  assert.deepEqual((await host.expect("COMIC_SYNC_STATE")).anchor, anchor);
  const pin = { media_seq, chapter_id: "river:2", page_index: 3, norm_x: 0, norm_y: 1, text: "渡口" };
  guest.send("COMIC_PIN_BUBBLE", { ...pin, norm_y: 1.1 });
  assert.match((await guest.expect("ERROR")).message, /气泡/);
  guest.send("COMIC_PIN_BUBBLE", pin);
  const confirmed = { ...pin, sender_id: "partner", sender_name: "partner" };
  for (const peer of [guest, host]) assert.deepEqual(await peer.expect("COMIC_PIN_BUBBLE"), confirmed);
  guest.send("RESYNC_ME");
  const pins = (await guest.expect("ROOM_SNAPSHOT")).comic_state.pins;
  const remaining = pins[0].remaining_ms;
  assert.ok(Number.isInteger(remaining) && remaining > 0 && remaining <= 10000);
  assert.deepEqual(pins, [{ ...confirmed, remaining_ms: remaining }]);
  return [owner, partner];
}

async function resumeComic(members) {
  for (const member of members) {
    const { snapshot } = await connect(member, true);
    assert.equal(snapshot.is_locked, true);
    assert.deepEqual(snapshot.media, examples.comic);
    assert.equal(snapshot.position_ms, 0);
    assert.equal(snapshot.is_buffering, false);
    assert.deepEqual(snapshot.comic_state.anchor, { chapter_id: "river:2", page_index: 3, viewport_ratio: 0.42 });
    assert.deepEqual(snapshot.comic_state.pins ?? [], []);
  }
  console.log("PASS comic DUO_PRIVATE: legacy ticket protected, takeover, stale gesture, pins, restart at river:2 page 3 ratio 0.42");
}

async function comicParty() {
  const owner = await register("host", { kind: "PARTY_ROOM", control_mode: "HOST_ONLY" });
  const invite = { code: owner.code };
  const host = await connect(owner, true);
  const guest = await connect(await register("guest", invite), true);
  const member = await register("reader", invite);
  const legacy = await connect(member);
  host.send("LOAD_MEDIA", media);
  for (const peer of [host, guest, legacy]) {
    assert.deepEqual(await peer.expect("LOAD_MEDIA"), media);
    assert.equal((await peer.expect("BARRIER_STATUS")).target_count, 3);
  }
  host.send("LOAD_MEDIA", examples.comic);
  assert.equal((await host.expect("ERROR")).code, "COMIC_CAPABILITY_REQUIRED");
  host.send("CLIENT_READY", { ep_id: media.ep_id });
  for (const peer of [host, guest, legacy]) assert.equal((await peer.expect("BARRIER_STATUS")).ready_count, 1);
  const reader = await connect(member, true);
  const peers = [host, guest, reader];
  host.send("LOAD_MEDIA", examples.comic);
  for (const peer of peers) {
    assert.deepEqual(await peer.expect("LOAD_MEDIA"), examples.comic);
  }
  const media_seq = host.seq;
  for (const peer of peers) {
    const state = await peer.expect("COMIC_SYNC_STATE");
    assert.equal(state.media_seq, media_seq);
    assert.equal(state.mode, "FREE_READ");
  }
  const position = { media_seq, chapter_id: "river:2", page_index: 1, viewport_ratio: 0.25 };
  reader.send("COMIC_PROGRESS", position, reader.seq);
  for (const peer of peers) {
    const state = await peer.expect("COMIC_SYNC_STATE");
    assert.equal(state.anchor.page_index, 3);
    assert.equal(state.members.find(m => m.device_id === "reader").page_index, 1);
  }
  const mode = { media_seq, mode: "VIEWPORT_FOLLOW", leader_id: "guest" };
  host.send("COMIC_FOLLOW_MODE", mode);
  for (const peer of peers) {
    assert.deepEqual(await peer.expect("COMIC_FOLLOW_MODE"), mode);
    assert.equal((await peer.expect("COMIC_SYNC_STATE")).leader_id, "guest");
  }
  guest.send("LOAD_MEDIA", examples.comicByID);
  assert.match((await guest.expect("ERROR")).message, /房主/);
  reader.send("PEER_STATUS", { state: "DETACHED" });
  for (const peer of peers) await peer.expect("COMIC_SYNC_STATE");
  guest.send("COMIC_PROGRESS", position, guest.seq);
  for (const peer of peers) assert.equal((await peer.expect("COMIC_SYNC_STATE")).anchor.page_index, 1);
  reader.send("RESYNC_ME");
  const { comic_state } = await reader.expect("ROOM_SNAPSHOT");
  assert.equal(comic_state.leader_id, "guest");
  assert.equal(comic_state.anchor.page_index, 1);
  host.send("ROOM_MODE", { control_mode: "CO_CONTROL" });
  for (const peer of peers) assert.equal((await peer.expect("ROOM_MODE")).control_mode, "CO_CONTROL");
  guest.send("LOAD_MEDIA", examples.comicByID);
  for (const peer of peers) {
    assert.equal((await peer.expect("LOAD_MEDIA")).chapter_id, "river:1");
    const state = await peer.expect("COMIC_SYNC_STATE");
    assert.ok(state.media_seq > media_seq);
    assert.equal(state.mode, "VIEWPORT_FOLLOW");
    assert.equal(state.leader_id, "guest");
  }
  reader.send("COMIC_PROGRESS", position, reader.seq);
  assert.match((await reader.expect("ERROR")).message, /代次/);
  guest.send("LOAD_MEDIA", media);
  for (const peer of peers) {
    assert.deepEqual(await peer.expect("LOAD_MEDIA"), media);
    assert.equal((await peer.expect("BARRIER_STATUS")).target_count, 3);
  }
  console.log("PASS comic PARTY_ROOM: mixed version barrier, FREE_READ, HOST_ONLY, designated leader, targeted resync, CO_CONTROL, chapter change, video barrier");
}

async function crossMedia(kind) {
  const owner = await register("owner", { kind });
  const member = await register("member", { code: owner.code }, undefined, true);
  const host = await connect(owner, true);
  const guest = await connect(member, true);
  const peers = [host, guest];
  host.send("LOAD_MEDIA", media);
  for (const peer of peers) {
    assert.deepEqual(await peer.expect("LOAD_MEDIA"), media);
    assert.equal((await peer.expect("BARRIER_STATUS")).target_count, 2);
  }
  guest.send("PEER_STATUS", { state: "DETACHED" });
  guest.send("LOAD_MEDIA", examples.comic);
  for (const peer of peers) {
    assert.equal((await peer.expect("BARRIER_STATUS")).target_count, 1);
    assert.deepEqual(await peer.expect("LOAD_MEDIA"), examples.comic);
    const state = await peer.expect("COMIC_SYNC_STATE");
    assert.equal(state.mode, kind === "DUO_PRIVATE" ? "VIEWPORT_FOLLOW" : "FREE_READ");
    assert.ok(state.members.every(m => m.mode !== "DETACHED"));
  }
  guest.send("PEER_STATUS", { state: "DETACHED" });
  for (const peer of peers) await peer.expect("COMIC_SYNC_STATE");
  host.send("LOAD_MEDIA", media);
  for (const peer of peers) {
    assert.deepEqual(await peer.expect("LOAD_MEDIA"), media);
    assert.equal((await peer.expect("BARRIER_STATUS")).target_count, 2);
    peer.send("CLIENT_READY", { ep_id: media.ep_id });
  }
  for (const peer of peers) {
    assert.equal((await peer.expect("BARRIER_STATUS")).ready_count, 1);
    assert.equal((await peer.expect("PLAY_AT")).position_ms, 1200);
  }
  host.send("PLAY_STATE", pause);
  assert.equal((await guest.expect("PLAY_STATE")).position_ms, 45678);
  return [owner, member];
}

try {
  execFileSync("go", ["build", "-o", binary, "./cmd/cadence-server"], {
    cwd: new URL("../server/", import.meta.url),
    stdio: "inherit",
  });
  const members = await withServer(pairDuo);
  const readers = await withServer(async () => {
    await resumeDuo(members);
    await party();
    return comicDuo();
  });
  const switched = await withServer(async () => {
    await resumeComic(readers);
    await comicParty();
    await duoReactions();
    await partySettings();
    return [...await crossMedia("DUO_PRIVATE"), ...await crossMedia("PARTY_ROOM")];
  });
  await withServer(async () => {
    for (const member of switched) {
      const { snapshot } = await connect(member, true);
      assert.deepEqual(snapshot.media, { ...media, start_position_ms: 45678 });
      assert.equal(snapshot.position_ms, 45678);
      assert.equal(snapshot.comic_state, undefined);
    }
    console.log("PASS DUO_PRIVATE + PARTY_ROOM video -> comic -> video, detached reset, restart at 45678 ms");
  });
} finally {
  rmSync(temp, { recursive: true, force: true, maxRetries: 3 });
}
