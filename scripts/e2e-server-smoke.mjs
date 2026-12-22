import assert from "node:assert/strict";
import { execFileSync, spawn } from "node:child_process";
import { on, once } from "node:events";
import { mkdtempSync, rmSync } from "node:fs";
import { createServer } from "node:net";
import { tmpdir } from "node:os";
import { join } from "node:path";
import { setTimeout as delay } from "node:timers/promises";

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

async function register(device_id, options, rejection) {
  const action = options.kind ? "create" : "join";
  const response = await fetch(`http://${address}/api/v1/space/${action}`, {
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

async function connect({ space_id, device_id, token, kind }) {
  const query = new URLSearchParams({ space_id, device_id, token });
  const socket = new WebSocket(`ws://${address}/ws?${query}`);
  const messages = on(socket, "message", {
    close: ["error", "close"],
    signal: AbortSignal.timeout(8000),
  });
  let seq = 0;
  function send(type, payload = {}) {
    socket.send(JSON.stringify({ type, space_id, sender_id: device_id, seq: ++seq, server_ts: 0, payload }));
  }
  async function expect(type) {
    while (true) {
      const { value, done } = await messages.next();
      assert.ok(!done, `${device_id} disconnected before ${type}`);
      const message = JSON.parse(value[0].data);
      assert.equal(message.space_id, space_id);
      if (message.type === "ROSTER_UPDATE") continue;
      assert.equal(message.type, type, `${device_id} expected ${type}, got ${message.type}`);
      return message.payload;
    }
  }
  const snapshot = await expect("ROOM_SNAPSHOT");
  assert.equal(snapshot.space_kind, kind);
  return { send, expect, snapshot };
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

try {
  execFileSync("go", ["build", "-o", binary, "./cmd/cadence-server"], {
    cwd: new URL("../server/", import.meta.url),
    stdio: "inherit",
  });
  const members = await withServer(pairDuo);
  await withServer(async () => {
    await resumeDuo(members);
    await party();
  });
} finally {
  rmSync(temp, { recursive: true, force: true, maxRetries: 3 });
}
