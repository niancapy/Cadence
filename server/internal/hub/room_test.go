package hub

import (
	"encoding/json"
	"fmt"
	"slices"
	"strings"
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

func TestVideoGenerationAcrossComicSwitch(t *testing.T) {
	for _, kind := range []SpaceKind{SpaceKindDuoPrivate, SpaceKindPartyRoom} {
		t.Run(string(kind), func(t *testing.T) {
			dir := t.TempDir()
			store := newStore(t, dir)
			sp, code := createSpace(t, store, kind)
			if _, _, err := store.JoinByCode(code, "a", "a"); err != nil {
				t.Fatal(err)
			}
			r := NewRoom(sp, store)
			host, a := readerPeer(t, r, "host"), readerPeer(t, r, "a")
			send(r, host, MsgLoadMedia, mediaJSON)
			first := r.seq
			for _, p := range []*PeerConn{host, a} {
				send(r, p, MsgClientReady, readyJSON)
			}
			for _, p := range []*PeerConn{host, a} {
				receive[PlayAtPayload](t, p, MsgPlayAt)
			}
			old := Envelope{Type: MsgPlayState, SenderID: "a", SpaceID: r.SpaceID, Seq: r.seq + 1, Payload: json.RawMessage(`{"action":"PAUSE","is_playing":false,"speed":1.5,"position_ms":98765}`)}
			deliver := make(chan struct{})
			done := make(chan struct{})
			go func() { <-deliver; r.HandleMessage(a, old); close(done) }()
			send(r, host, MsgLoadMedia, comicJSON)
			send(r, host, MsgLoadMedia, strings.Replace(mediaJSON, "ep1", "ep2", 1))
			second := r.seq
			close(deliver)
			<-done
			if !r.isBuffering || r.anchorPosMs != 1234 || r.speed != 1 {
				t.Errorf("before ready: buffering=%t pos=%d speed=%v", r.isBuffering, r.anchorPosMs, r.speed)
			}
			for _, p := range []*PeerConn{host, a} {
				send(r, p, MsgClientReady, strings.Replace(readyJSON, "ep1", "ep2", 1))
			}
			saved, ok := newStore(t, dir).GetSpaceSnapshot(r.SpaceID)
			if !ok || saved.LastMedia.EpID != "ep2" || saved.LastPosMs != 1234 || r.media.EpID != "ep2" || r.anchorPosMs != 1234 || r.speed != 1 || !r.isPlaying || r.isBuffering {
				t.Errorf("ep2: playing=%t buffering=%t pos=%d disk=%d speed=%v", r.isPlaying, r.isBuffering, r.anchorPosMs, saved.LastPosMs, r.speed)
			}
			for _, p := range []*PeerConn{host, a} {
				at := receive[PlayAtPayload](t, p, MsgPlayAt)
				if at.EpID != "ep2" || at.PositionMs != 1234 || at.Speed != 1 {
					t.Errorf("%s: %+v", p.DeviceID, at)
				}
			}
			send(r, a, MsgPlayState, fmt.Sprintf(`{"media_seq":%d,"action":"PAUSE","position_ms":98765}`, first))
			if !r.isPlaying || r.anchorPosMs != 1234 {
				t.Fatal("accepted stale pause after startup")
			}
			send(r, host, MsgLoadMedia, strings.Replace(mediaJSON, "ep1", "ep2", 1))
			current := r.seq
			send(r, a, MsgClientReady, fmt.Sprintf(`{"media_seq":%d,"ep_id":"ep2"}`, second))
			if r.readyPeers[a.DeviceID] {
				t.Fatal("stale ready for same episode")
			}
			send(r, host, MsgClientReady, fmt.Sprintf(`{"media_seq":%d,"ep_id":"ep2"}`, current))
			send(r, host, MsgPlayState, fmt.Sprintf(`{"media_seq":%d,"action":"PAUSE","position_ms":98765}`, current))
			if !r.isBuffering || r.anchorPosMs != 1234 {
				t.Fatal("playback bypassed the pending barrier")
			}
			send(r, host, MsgForceStart, `{}`)
			receive[PlayAtPayload](t, host, MsgPlayAt)
			expectNone(t, MsgPlayAt, a)
			send(r, a, MsgClientReady, fmt.Sprintf(`{"media_seq":%d,"ep_id":"ep2"}`, current))
			receive[PlayAtPayload](t, a, MsgPlayAt)
			expectNone(t, MsgPlayAt, host)
			old.Seq = r.seq + 100
			old.Payload = json.RawMessage(fmt.Sprintf(`{"media_seq":%d,"action":"PAUSE","position_ms":4321}`, current))
			r.HandleMessage(a, old)
			if r.isPlaying || r.anchorPosMs != 4321 {
				t.Fatal("current control with independent client sequence rejected")
			}
		})
	}
}

func TestPausedLateReadySendsSnapshotOnlyAfterBarrier(t *testing.T) {
	r, _, host, a, b := party(t)
	send(r, host, MsgLoadMedia, mediaJSON)
	for _, p := range []*PeerConn{host, a, b} {
		receive[RoomSnapshotPayload](t, p, MsgRoomSnapshot)
	}
	send(r, host, MsgClientReady, readyJSON)
	send(r, a, MsgClientReady, readyJSON)
	expectNone(t, MsgRoomSnapshot, host, a, b)
	if !r.isBuffering || r.isPlaying {
		t.Fatal("started before the barrier released")
	}
	send(r, host, MsgForceStart, `{}`)
	receive[PlayAtPayload](t, host, MsgPlayAt)
	receive[PlayAtPayload](t, a, MsgPlayAt)
	expectNone(t, MsgPlayAt, b)
	send(r, host, MsgPlayState, `{"action":"PAUSE","position_ms":41000,"speed":1.5}`)
	send(r, b, MsgClientReady, readyJSON)
	snapshot := receive[RoomSnapshotPayload](t, b, MsgRoomSnapshot)
	if snapshot.IsPlaying || snapshot.IsBuffering || snapshot.PositionMs != 41000 ||
		snapshot.Speed != 1.5 || snapshot.MediaSeq != r.videoSeq || snapshot.Media == nil || snapshot.Media.EpID != "ep1" {
		t.Fatalf("paused catch-up: %+v", snapshot)
	}
	expectNone(t, MsgRoomSnapshot, host, a)
}

func TestDelayedBoostReleaseCannotUndoResume(t *testing.T) {
	r, _, host, a, b := party(t)
	send(r, host, MsgLoadMedia, mediaJSON)
	for _, p := range []*PeerConn{host, a, b} {
		send(r, p, MsgClientReady, readyJSON)
	}
	send(r, a, MsgPlayState, `{"action":"SPEED","is_playing":true,"speed":1.5}`)
	send(r, a, MsgPlayState, `{"action":"SPEED","is_playing":true,"speed":2,"temporary":true}`)
	send(r, host, MsgPlayState, `{"action":"PAUSE","position_ms":41000,"speed":1.5}`)
	send(r, host, MsgPlayState, `{"action":"PLAY","position_ms":42000,"is_playing":true,"speed":1.5}`)
	messages(t, host, MsgPlayState)
	messages(t, a, MsgPlayState)
	send(r, a, MsgPlayState, `{"action":"SPEED","position_ms":41000,"is_playing":false,"speed":1.5}`)
	for _, p := range []*PeerConn{host, a} {
		restored := receive[PlayStatePayload](t, p, MsgPlayState)
		if !restored.IsPlaying || restored.PositionMs < 42000 || restored.Speed != 1.5 || restored.BaseSpeed != 0 {
			t.Fatalf("delayed release rewound playback: %+v", restored)
		}
	}
	send(r, host, MsgProgressTick, `{"position_ms":43000}`)
	if tick := receive[SyncTickPayload](t, a, MsgSyncTick); tick.Speed != 1.5 || tick.PositionMs != 43000 {
		t.Fatalf("tick after release: %+v", tick)
	}
}

func TestTemporarySpeedEndsWithControl(t *testing.T) {
	r, _, host, a, b := party(t)
	send(r, host, MsgLoadMedia, mediaJSON)
	for _, p := range []*PeerConn{host, a, b} {
		send(r, p, MsgClientReady, readyJSON)
	}
	send(r, a, MsgPlayState, `{"action":"SPEED","is_playing":true,"speed":1.5}`)
	send(r, a, MsgPlayState, `{"action":"SPEED","is_playing":true,"speed":2,"temporary":true}`)
	if r.speed != 2 {
		t.Fatal("boost never started")
	}
	messages(t, b, MsgPlayState)
	for _, action := range []string{"SEEK", "PAUSE", "PLAY"} {
		playing := action != "PAUSE"
		send(r, host, MsgPlayState, fmt.Sprintf(`{"action":%q,"position_ms":41000,"is_playing":%t,"speed":1.5}`, action, playing))
		for _, p := range []*PeerConn{a, b} {
			st := receive[PlayStatePayload](t, p, MsgPlayState)
			if st.Action != action || st.IsPlaying != playing || st.PositionMs != 41000 || st.Speed != 2 || st.BaseSpeed != 1.5 {
				t.Fatalf("%s during boost: %+v", action, st)
			}
		}
	}
	send(r, host, MsgRoomMode, `{"control_mode":"HOST_ONLY"}`)
	if r.speed != 1.5 {
		t.Fatalf("speed remained %v", r.speed)
	}
	for _, p := range []*PeerConn{a, b} {
		st := receive[PlayStatePayload](t, p, MsgPlayState)
		if st.Action != "SPEED" || st.Speed != 1.5 || !st.IsPlaying {
			t.Errorf("restore: %+v", st)
		}
	}
}
