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

func TestRoomTextBoundaries(t *testing.T) {
	raw, err := os.ReadFile("../../../shared/protocol/media-examples.json")
	if err != nil {
		t.Fatal(err)
	}
	var fixtures struct {
		RoomText struct{ Valid, Invalid []string }
	}
	if err := json.Unmarshal(raw, &fixtures); err != nil {
		t.Fatal(err)
	}
	if len(fixtures.RoomText.Valid) == 0 || len(fixtures.RoomText.Invalid) == 0 {
		t.Fatal("missing room text examples")
	}
	for _, text := range fixtures.RoomText.Valid {
		if !validRoomText(text, 40) || displayName(text) != text {
			t.Fatal("ordinary room text rejected")
		}
	}
	r, host, peer := comicDuo(t)
	before, _ := r.store.GetSpaceSnapshot(r.SpaceID)
	for _, text := range fixtures.RoomText.Invalid {
		if displayName(text) != "伙伴" {
			t.Error("unsafe nickname")
		}
		if _, _, _, _, err := r.store.CreateSpace(SpaceKindPartyRoom, ControlCoControl, "host", "甲", text, 8, 0); err != ErrInvalidRoomText {
			t.Fatal("unsafe room name accepted")
		}
		video, _ := json.Marshal(MediaDescriptor{PluginID: "demo", MediaID: "film", EpID: "ep1", Title: text})
		if _, valid := parseMedia(video); valid {
			t.Fatal("unsafe video title accepted")
		}
		settings, _ := json.Marshal(map[string]string{"description": text})
		reaction, _ := json.Marshal(map[string]string{"reaction": "WHISPER", "text": text})
		send(r, host, MsgRoomSettingsUpdate, string(settings))
		send(r, host, MsgDuoReaction, string(reaction))
		if len(messages(t, host, MsgError)) != 2 {
			t.Fatal("unsafe room text accepted")
		}
	}
	if len(peer.SendCh) != 0 {
		t.Fatal("unsafe text reached the other member")
	}
	saved, _ := newStore(t, filepath.Dir(r.store.filePath)).GetSpaceSnapshot(r.SpaceID)
	if saved.Description != before.Description {
		t.Fatal("unsafe description persisted")
	}
}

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

func TestOfflineRejectionRestoresSender(t *testing.T) {
	r, _, host, a, b := party(t)
	send(r, host, MsgRoomMode, `{"control_mode":"HOST_ONLY"}`)
	send(r, host, MsgLoadMedia, mediaJSON)
	r.RemovePeer("a", a.Conn)
	r.RemovePeer("b", b.Conn)
	r.RemovePeer("host", host.Conn)
	connect(r, "host")
	guest := connect(r, "a")
	receive[RoomSnapshotPayload](t, guest, MsgRoomSnapshot)
	for typ, body := range map[MsgType]string{
		MsgPlayState: `{"action":"PLAY","is_playing":true}`,
		MsgLoadMedia: mediaJSON,
	} {
		send(r, guest, typ, body)
		snap := receive[RoomSnapshotPayload](t, guest, MsgRoomSnapshot)
		if snap.PauseReason != "ALL_OFFLINE" || snap.IsPlaying || snap.Media.EpID != "ep1" {
			t.Fatalf("%s did not restore the sender's paused episode", typ)
		}
	}
}

func TestLegacyDisplayTextPreservesResume(t *testing.T) {
	dir := t.TempDir()
	const old = "A < B > C"
	const clean = "A ＜ B ＞ C"
	anchor := ComicPosition{"ch1", 2, 0.3}
	spaces := map[string]Space{
		"video": {
			LastMedia: &MediaDescriptor{PluginID: "demo", MediaID: "film", EpID: "ep1", Title: old, EpisodeTitle: old},
			LastPosMs: 45678, PauseReason: "ALL_OFFLINE",
		},
		"comic": {
			LastMedia: &MediaDescriptor{MediaType: "comic", PluginID: "demo", RepoURL: "local://custom", ComicID: "river",
				ComicPosition: anchor, Title: old, ChapterTitle: old},
		},
	}
	for id, sp := range spaces {
		sp.SpaceID, sp.HostDeviceID = id, "host"
		sp.SpaceName, sp.Description = old, "X-Api-Key: example"
		sp.Members = []Member{{DeviceID: "host", Token: "fixture"}}
		spaces[id] = sp
		raw, err := json.Marshal(sp.LastMedia)
		if err != nil {
			t.Fatal(err)
		}
		if _, ok := parseMedia(raw); ok {
			t.Errorf("%s accepted legacy markup on the wire", id)
		}
	}
	invalid := *spaces["comic"].LastMedia
	invalid.RepoURL = "https://cdn.invalid/page.jpg"
	spaces["badRepo"] = Space{SpaceID: "badRepo", LastMedia: &invalid}
	raw, err := json.Marshal(spaces)
	if err != nil {
		t.Fatal(err)
	}
	if err := os.WriteFile(filepath.Join(dir, "spaces.json"), raw, 0600); err != nil {
		t.Fatal(err)
	}
	store := newStore(t, dir)
	bad, ok := store.GetSpaceSnapshot("badRepo")
	if !ok || bad.LastMedia != nil {
		t.Fatal("title cleanup admitted a direct image URL as a repository")
	}
	for _, id := range []string{"video", "comic"} {
		t.Run(id, func(t *testing.T) {
			want := spaces[id]
			sp, ok := store.GetSpaceSnapshot(id)
			if !ok || sp.LastMedia == nil || sp.LastPosMs != want.LastPosMs || sp.PauseReason != want.PauseReason {
				t.Fatal("lost saved media, progress or pause reason")
			}
			if sp.LastMedia.Title != clean || sp.SpaceName != clean || sp.Description != "" {
				t.Fatal("unsafe or lost display text")
			}
			room := NewRoom(sp, store)
			snap := receive[RoomSnapshotPayload](t, readerPeer(t, room, "host"), MsgRoomSnapshot)
			if snap.Media == nil || snap.IsPlaying || snap.PauseReason != want.PauseReason {
				t.Fatal("lost paused media on reconnect")
			}
			if id == "video" {
				if snap.Media.EpID != "ep1" || snap.PositionMs != 45678 || snap.Media.EpisodeTitle != clean {
					t.Fatal("lost video episode or position")
				}
			} else if snap.ComicState == nil || snap.ComicState.Anchor != anchor || snap.Media.ChapterTitle != clean || snap.Media.ComicID != "river" {
				t.Fatal("lost comic bookmark")
			}
		})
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
