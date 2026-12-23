package hub

import (
	"encoding/json"
	"slices"
	"testing"
)

const mediaJSON = `{"plugin_id":"demo","repo_url":"https://repo.example/index.json","media_id":"film","line_index":2,"ep_id":"ep1","title":"Film","episode_title":"Pilot","start_position_ms":1234}`
const readyJSON = `{"ep_id":"ep1","position_ms":1234}`

func connect(r *Room, id string) *PeerConn {
	p := &PeerConn{DeviceID: id, Nickname: id, SendCh: make(chan []byte, 64)}
	r.AddPeer(p)
	return p
}

func party(t *testing.T) (*Room, string, *PeerConn, *PeerConn, *PeerConn) {
	t.Helper()
	store := newStore(t, t.TempDir())
	sp, code := createSpace(t, store, SpaceKindPartyRoom)
	for _, id := range []string{"a", "b"} {
		if _, _, err := store.JoinByCode(code, id, id); err != nil {
			t.Fatal(err)
		}
	}
	r := NewRoom(sp, store)
	return r, code, connect(r, "host"), connect(r, "a"), connect(r, "b")
}

func send(r *Room, p *PeerConn, typ MsgType, payload string) {
	r.HandleMessage(p, Envelope{Type: typ, SenderID: p.DeviceID, SpaceID: r.SpaceID, Payload: json.RawMessage(payload)})
}

func messages(t *testing.T, p *PeerConn, typ MsgType) []json.RawMessage {
	t.Helper()
	var found []json.RawMessage
	for len(p.SendCh) > 0 {
		var env Envelope
		if err := json.Unmarshal(<-p.SendCh, &env); err != nil {
			t.Fatal(err)
		}
		if env.Type == typ {
			found = append(found, env.Payload)
		}
	}
	return found
}

func receive[T any](t *testing.T, p *PeerConn, typ MsgType) T {
	t.Helper()
	all := messages(t, p, typ)
	if len(all) != 1 {
		t.Fatalf("%s received %d %s, want one", p.DeviceID, len(all), typ)
	}
	var got T
	if err := json.Unmarshal(all[0], &got); err != nil {
		t.Fatal(err)
	}
	return got
}

func expectNone(t *testing.T, typ MsgType, peers ...*PeerConn) {
	t.Helper()
	for _, p := range peers {
		if len(messages(t, p, typ)) > 0 {
			t.Errorf("unexpected %s for %s", typ, p.DeviceID)
		}
	}
}

func TestPartyCreatedHostOnly(t *testing.T) {
	dir := t.TempDir()
	store := newStore(t, dir)
	sp, _, code, _, err := store.CreateSpace(SpaceKindPartyRoom, ControlHostOnly, "host", "host", "movie", 8, 0)
	if err != nil {
		t.Fatal(err)
	}
	if _, _, err := store.JoinByCode(code, "guest", "guest"); err != nil {
		t.Fatal(err)
	}
	r := NewRoom(sp, store)
	host, guest := connect(r, "host"), connect(r, "guest")
	if receive[RoomSnapshotPayload](t, guest, MsgRoomSnapshot).ControlMode != ControlHostOnly {
		t.Fatal("initial snapshot lost host-only mode")
	}
	send(r, guest, MsgLoadMedia, mediaJSON)
	send(r, guest, MsgPlayState, `{"action":"PLAY","is_playing":true,"position_ms":555}`)
	if len(messages(t, guest, MsgError)) != 2 || r.media != nil || r.isPlaying || r.anchorPosMs != 0 {
		t.Fatal("guest changed the timeline before any ROOM_MODE")
	}
	send(r, host, MsgLoadMedia, mediaJSON)
	if receive[MediaDescriptor](t, guest, MsgLoadMedia).EpID != "ep1" {
		t.Fatal("host could not load media")
	}
	if saved, ok := newStore(t, dir).GetSpaceSnapshot(sp.SpaceID); !ok || saved.ControlMode != ControlHostOnly {
		t.Fatal("restart lost host-only mode")
	}
}

func TestPartyHostControls(t *testing.T) {
	r, code, host, a, b := party(t)
	send(r, a, MsgRoomLock, `{"is_locked":true}`)
	receive[map[string]string](t, a, MsgError)
	if _, _, err := r.store.JoinByCode(code, "c", "c"); err != nil {
		t.Fatal(err)
	}
	send(r, host, MsgRoomLock, `{"is_locked":true}`)
	if !receive[RoomLockPayload](t, b, MsgRoomLock).IsLocked {
		t.Error("missing room lock")
	}
	if _, _, err := r.store.JoinByCode(code, "d", "d"); err == nil {
		t.Error("joined locked party")
	}
	if _, _, err := r.store.JoinByCode(code, "host", "fake"); err == nil {
		t.Error("locked room disclosed host credential")
	}
	send(r, host, MsgRoomLock, `{"is_locked":false}`)
	if _, _, err := r.store.JoinByCode(code, "d", "d"); err != nil {
		t.Fatal(err)
	}
	send(r, host, MsgRoomMode, `{"control_mode":"HOST_ONLY"}`)
	send(r, a, MsgRoomMode, `{"control_mode":"CO_CONTROL"}`)
	send(r, a, MsgLoadMedia, mediaJSON)
	send(r, a, MsgPlayState, `{"action":"PLAY","is_playing":true,"position_ms":555}`)
	if got := len(messages(t, a, MsgError)); got != 3 || r.media != nil || r.isPlaying || r.anchorPosMs != 0 {
		t.Errorf("host-only controls bypassed, errors=%d", got)
	}
}

func TestEmptyRoomRejectsPlayback(t *testing.T) {
	r, _, host, guest, _ := party(t)
	send(r, host, MsgPlayState, `{"action":"SEEK","position_ms":9000,"is_playing":true}`)
	receive[map[string]string](t, host, MsgError)
	expectNone(t, MsgPlayState, guest)
	if r.isPlaying || r.anchorPosMs != 0 || r.seq != 0 {
		t.Fatal("empty room acquired a timeline")
	}
}

func TestTimekeeperFailover(t *testing.T) {
	r, _, host, a, b := party(t)
	send(r, host, MsgLoadMedia, mediaJSON)
	for _, peer := range []*PeerConn{host, a, b} {
		send(r, peer, MsgClientReady, readyJSON)
	}
	send(r, host, MsgPlayState, `{"action":"PLAY","is_playing":true,"position_ms":10}`)
	send(r, b, MsgProgressTick, `{"position_ms":999}`)
	expectNone(t, MsgSyncTick, host, a)
	if r.anchorPosMs != 10 || r.timekeeperID != "host" {
		t.Error("follower changed the anchor")
	}
	r.RemovePeer("host", host.Conn)
	send(r, a, MsgProgressTick, `{"position_ms":222}`)
	tick := receive[SyncTickPayload](t, b, MsgSyncTick)
	if tick.TimekeeperID != "a" || tick.PositionMs != 222 || r.anchorPosMs != 222 {
		t.Errorf("wrong failover tick: %+v", tick)
	}
	expectNone(t, MsgSyncTick, a)
	send(r, a, MsgPeerStatus, `{"state":"BACKGROUND"}`)
	if r.timekeeperID != "b" {
		t.Error("background peer retained clock")
	}
	send(r, b, MsgPeerStatus, `{"state":"DETACHED"}`)
	if r.timekeeperID != "" {
		t.Error("inactive room elected a clock")
	}
	send(r, a, MsgProgressTick, `{"position_ms":333}`)
	if r.anchorPosMs != 222 {
		t.Error("inactive peer advanced clock")
	}
	connect(r, "host")
	if r.timekeeperID != "host" {
		t.Error("returning host did not reclaim clock")
	}
}

func TestBarrierExcludesInactiveAndReconnects(t *testing.T) {
	r, _, host, a, b := party(t)
	send(r, a, MsgPeerStatus, `{"state":"BACKGROUND"}`)
	send(r, b, MsgPeerStatus, `{"state":"DETACHED"}`)
	r.RemovePeer("host", host.Conn)
	host = connect(r, "host")
	send(r, host, MsgLoadMedia, mediaJSON)
	status := receive[BarrierStatusPayload](t, host, MsgBarrierStatus)
	if status.TargetCount != 1 || status.ReadyCount != 0 || !slices.Equal(status.WaitingNicknames, []string{"host"}) {
		t.Errorf("wrong barrier: %+v", status)
	}
	send(r, a, MsgClientReady, readyJSON)
	send(r, b, MsgClientReady, readyJSON)
	if a.State != "BACKGROUND" || b.State != "DETACHED" {
		t.Error("late ready message cancelled inactive state")
	}
	send(r, host, MsgClientReady, readyJSON)
	if got := receive[PlayAtPayload](t, host, MsgPlayAt); got.PositionMs != 1234 || got.EpID != "ep1" {
		t.Errorf("wrong initial play: %+v", got)
	}
	expectNone(t, MsgPlayAt, a, b)
}

func TestForceStartAndUnicast(t *testing.T) {
	r, _, host, a, b := party(t)
	send(r, host, MsgRoomMode, `{"control_mode":"HOST_ONLY"}`)
	send(r, host, MsgLoadMedia, mediaJSON)
	send(r, a, MsgClientReady, readyJSON)
	a = connect(r, "a")
	send(r, host, MsgForceStart, `{}`)
	send(r, host, MsgClientReady, readyJSON)
	send(r, a, MsgForceStart, `{}`)
	if !r.isBuffering || r.isPlaying {
		t.Fatal("forced without readiness or host authorization")
	}
	expectNone(t, MsgPlayAt, host, a, b)
	send(r, host, MsgForceStart, `{}`)
	start := receive[PlayAtPayload](t, host, MsgPlayAt)
	if start.PositionMs != 1234 || start.EpID != "ep1" || start.TargetServerTS != r.anchorServerTS {
		t.Errorf("wrong force start: %+v", start)
	}
	expectNone(t, MsgPlayAt, a, b)
	send(r, a, MsgResyncMe, `{}`)
	if early := receive[PlayAtPayload](t, a, MsgPlayAt); early.TargetServerTS < start.TargetServerTS {
		t.Error("catch-up scheduled before the room start")
	}
	expectNone(t, MsgPlayAt, host, b)
	send(r, host, MsgProgressTick, `{"position_ms":8000}`)
	tick := receive[SyncTickPayload](t, a, MsgSyncTick)
	send(r, a, MsgClientReady, readyJSON)
	late := receive[PlayAtPayload](t, a, MsgPlayAt)
	expectNone(t, MsgPlayAt, host, b)
	send(r, b, MsgPeerStatus, `{"state":"DETACHED"}`)
	send(r, b, MsgResyncMe, `{}`)
	resync := receive[PlayAtPayload](t, b, MsgPlayAt)
	expectNone(t, MsgPlayAt, host, a)
	for _, got := range []PlayAtPayload{late, resync} {
		if got.EpID != "ep1" || got.Speed != 1 || got.PositionMs != 8000+(got.TargetServerTS-tick.AnchorServerTS) || got.TargetServerTS < tick.AnchorServerTS+250 {
			t.Errorf("wrong catch-up: %+v", got)
		}
	}
}

func TestMismatchedEnvelope(t *testing.T) {
	r, _, host, _, _ := party(t)
	for _, env := range []Envelope{
		{SpaceID: "other", SenderID: "host"},
		{SpaceID: r.SpaceID, SenderID: "a"},
	} {
		env.Type = MsgRoomLock
		env.Payload = json.RawMessage(`{"is_locked":true}`)
		r.HandleMessage(host, env)
		if r.isLocked {
			t.Error("accepted lock from mismatched room or sender")
		}
		receive[map[string]string](t, host, MsgError)
	}
}

func TestReplacedPeerLosesAuthorityAndReadiness(t *testing.T) {
	r, _, host, a, b := party(t)
	send(r, host, MsgLoadMedia, mediaJSON)
	send(r, host, MsgClientReady, readyJSON)
	fresh := connect(r, "host")
	send(r, host, MsgRoomLock, `{"is_locked":true}`)
	send(r, a, MsgClientReady, readyJSON)
	send(r, b, MsgClientReady, readyJSON)
	if r.isLocked || r.isPlaying {
		t.Error("replaced connection retained authority or readiness")
	}
	send(r, fresh, MsgClientReady, readyJSON)
	receive[PlayAtPayload](t, fresh, MsgPlayAt)
}

func TestConcurrentReplacement(t *testing.T) {
	r, _, host, _, _ := party(t)
	begin := make(chan struct{})
	done := make(chan struct{})
	go func() {
		defer close(done)
		<-begin
		for range 16 {
			send(r, host, MsgPing, `{}`)
		}
	}()
	close(begin)
	fresh := connect(r, "host")
	<-done
	send(r, host, MsgRoomMode, `{"control_mode":"HOST_ONLY"}`)
	send(r, fresh, MsgPing, `{"probe":42}`)
	if r.controlMode != ControlCoControl || receive[map[string]int](t, fresh, MsgPong)["probe"] != 42 {
		t.Error("only the replacement should control the room and receive its own pong")
	}
}

func TestLoadMediaCoordinates(t *testing.T) {
	r, _, host, a, _ := party(t)
	send(r, host, MsgLoadMedia, `{"plugin_id":"demo","media_id":"film","ep_id":"https://cdn.example/video.m3u8"}`)
	expectNone(t, MsgLoadMedia, a)
	send(r, host, MsgLoadMedia, `{"plugin_id":"demo","media_id":"film","ep_id":"ep1","url":"https://cdn.example/video.m3u8","headers":{"test":"value"}}`)
	got := receive[map[string]any](t, a, MsgLoadMedia)
	if got["ep_id"] != "ep1" || got["episode_title"] != nil || got["url"] != nil || got["headers"] != nil {
		t.Error("unexpected media fields")
	}
	send(r, host, MsgLoadMedia, mediaJSON)
	if receive[map[string]any](t, a, MsgLoadMedia)["episode_title"] != "Pilot" {
		t.Error("episode_title lost in transit")
	}
	send(r, host, MsgPlayState, `{"action":"PAUSE"}`)
}
