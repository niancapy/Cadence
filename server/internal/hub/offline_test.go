package hub

import (
	"encoding/json"
	"os"
	"path/filepath"
	"slices"
	"strings"
	"sync"
	"testing"
	"time"
)

func TestDuoReactions(t *testing.T) {
	r, o, a := comicDuo(t)
	send(r, o, MsgRoomSettingsUpdate, `{"control_mode":"HOST_ONLY"}`)
	send(r, o, MsgRoomMode, `{"control_mode":"HOST_ONLY"}`)
	send(r, o, MsgTransferPresenter, `{"target_device_id":"a"}`)
	if len(messages(t, o, MsgError)) != 3 || r.controlMode != ControlCoControl || r.presenterID != "" {
		t.Fatal("duo admitted party controls")
	}
	for _, body := range []string{
		`{"reaction":"WHISPER","text":"   "}`, `{"reaction":"UNKNOWN"}`, `{"reaction":"NUDGE","text":false}`,
		`{"reaction":"HEART","text":"http://example.org"}`, `{"reaction":"HEART","text":"clip.m3u8"}`,
		`{"reaction":"HEART","text":"<script>"}`, `{"reaction":"HUG","text":"a\nb"}`,
		`{"reaction":"HEART","text":"` + strings.Repeat("🌙", 49) + `"}`, `{"reaction":"HUG","text":null}`,
		`{"reaction":"HUG","sender_id":"a"}`, `{"reaction":"HUG","color_hex":"fake"}`,
	} {
		send(r, o, MsgDuoReaction, body)
		receive[map[string]string](t, o, MsgError)
	}
	expectNone(t, MsgDuoReaction, a)
	o = &PeerConn{Comic: true, DeviceID: "host", Nickname: "https://invalid", ColorHex: "#60A5FA", SendCh: make(chan []byte, 32)}
	if err := r.AddPeer(o); err != nil {
		t.Fatal(err)
	}
	seq := r.seq
	text := strings.Repeat("🌙", 48)
	send(r, o, MsgDuoReaction, `{"reaction":"WHISPER","text":"  `+text+`  "}`)
	for _, peer := range []*PeerConn{o, a} {
		event := receive[map[string]any](t, peer, MsgDuoReaction)
		if event["sender_name"] != "伙伴" || event["sender_id"] != "host" || event["color_hex"] != "#60A5FA" || event["text"] != text || event["sent_ts"].(float64) <= 0 {
			t.Fatal("untrusted reaction fields")
		}
	}
	send(r, o, MsgDuoReaction, `{"reaction":"HEART"}`)
	send(r, o, MsgDuoReaction, `{"reaction":"HUG"}`)
	send(r, o, MsgDuoReaction, `{"reaction":"LAUGH"}`)
	if receive[map[string]string](t, o, MsgError)["message"] != "互动太频繁啦，稍等片刻再发" || len(messages(t, a, MsgDuoReaction)) != 2 {
		t.Fatal("fourth reaction escaped throttle")
	}
	o.reactionTimes[0] = time.Now().Add(-5 * time.Second)
	send(r, o, MsgDuoReaction, `{"reaction":"LAUGH"}`)
	send(r, a, MsgDuoReaction, `{"reaction":"NUDGE"}`)
	if len(messages(t, o, MsgDuoReaction)) != 2 || r.seq != seq || r.comic.LeaderID != "host" {
		t.Fatal("reaction affected shared state or another connection")
	}
}

func TestAllOfflinePersistence(t *testing.T) {
	for _, kind := range []SpaceKind{SpaceKindDuoPrivate, SpaceKindPartyRoom} {
		for _, playing := range []bool{true, false} {
			dir := t.TempDir()
			store := newStore(t, dir)
			sp, _ := createSpace(t, store, kind)
			r := NewRoom(sp, store)
			o := connect(r, "host")
			send(r, o, MsgLoadMedia, mediaJSON)
			if playing {
				send(r, o, MsgPlayState, `{"action":"PLAY","position_ms":5000,"is_playing":true,"speed":2}`)
				r.anchorServerTS = time.Now().UnixMilli() - 1000
			}
			seq := r.seq
			r.RemovePeer("host", o.Conn)
			pos := r.anchorPosMs
			if playing && pos < 7000 || !playing && pos != 1234 || r.currentPositionLocked(r.anchorServerTS+60000) != pos {
				t.Fatalf("wrong frozen position %d, playing=%t", pos, playing)
			}
			if r.seq != seq+1 || r.pauseReason != "ALL_OFFLINE" || r.barrierTimer != nil || len(r.readyPeers) != 0 || r.isPlaying || r.isBuffering {
				t.Fatal("uncleared playback state")
			}
			reloaded := newStore(t, dir)
			saved, _ := reloaded.GetSpaceSnapshot(sp.SpaceID)
			restored := NewRoom(saved, reloaded)
			peer := connect(restored, "host")
			snap := receive[RoomSnapshotPayload](t, peer, MsgRoomSnapshot)
			if snap.PauseReason != "ALL_OFFLINE" || snap.PositionMs != pos || snap.Media.StartPositionMs != pos || snap.IsPlaying || snap.IsBuffering {
				t.Fatal("restart lost automatic pause")
			}
			send(restored, peer, MsgClientReady, readyJSON)
			send(restored, peer, MsgPlayState, `{"action":"SEEK","position_ms":2222}`)
			if restored.isPlaying || restored.pauseReason != "ALL_OFFLINE" {
				t.Fatal("resync cleared pause")
			}
			send(restored, peer, MsgPlayState, `{"action":"PLAY","position_ms":2222,"is_playing":true}`)
			saved, _ = newStore(t, dir).GetSpaceSnapshot(sp.SpaceID)
			if !restored.isPlaying || restored.pauseReason != "" || saved.PauseReason != "" {
				t.Fatal("manual resume did not clear pause")
			}
		}
	}
}

func TestLegacySpaceWithoutRoomFields(t *testing.T) {
	dir := t.TempDir()
	raw := `{"old":{"space_id":"old","kind":"PARTY_ROOM","space_name":"旧房间","host_device_id":"host","control_mode":"HOST_ONLY","members":[{"device_id":"host","token":"test"}],"last_media":{"plugin_id":"demo","media_id":"film","ep_id":"e1"},"last_pos_ms":9000}}`
	if err := os.WriteFile(filepath.Join(dir, "spaces.json"), []byte(raw), 0600); err != nil {
		t.Fatal(err)
	}
	store := newStore(t, dir)
	sp, _, ok := store.ValidateMember("old", "host", "test")
	if !ok {
		t.Fatal("lost membership")
	}
	r := NewRoom(sp, store)
	snap := receive[RoomSnapshotPayload](t, connect(r, "host"), MsgRoomSnapshot)
	if snap.Description != "" || snap.PauseReason != "" || snap.OwnerID != "host" || snap.PresenterID != "host" || snap.ControlMode != ControlHostOnly || snap.Media.EpID != "e1" || snap.PositionMs != 9000 {
		t.Fatal("old snapshot changed")
	}
}

func TestConcurrentLeaveAndUpgrade(t *testing.T) {
	r, code, o, a, _ := party(t)
	sp, _ := r.store.GetSpaceSnapshot(r.SpaceID)
	token := sp.Members[1].Token
	var wg sync.WaitGroup
	for range 12 {
		wg.Add(1)
		go func() {
			defer wg.Done()
			p := &PeerConn{DeviceID: "a", SendCh: make(chan []byte, 64)}
			if err := r.AddAuthenticatedPeer(p, token); err != nil && err != ErrUnauthorized {
				t.Error(err)
			}
			send(r, p, MsgTransferPresenter, `{"target_device_id":"b"}`)
			send(r, o, MsgTransferPresenter, `{"target_device_id":"a"}`)
			if _, err := json.Marshal(r.store.Summary(r, r.SpaceID, "a", token)); err != nil {
				t.Error(err)
			}
		}()
	}
	if removed, err := r.Leave("a", token); err != nil || !removed {
		t.Fatal("leave failed")
	}
	wg.Wait()
	if r.peers["a"] != nil || r.presenterID == "a" || slices.Contains(r.peerOrder, "a") {
		t.Fatal("revoked device remained online")
	}
	if _, _, err := r.store.JoinByCode(code, "a", "again"); err != nil {
		t.Fatal(err)
	}
	if err := r.AddAuthenticatedPeer(a, token); err != ErrUnauthorized {
		t.Fatal("old credential replaced new member")
	}
}
