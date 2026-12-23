package hub

import (
	"bytes"
	"encoding/json"
	"fmt"
	"os"
	"path/filepath"
	"strings"
	"sync"
	"testing"
	"time"
)

func TestComicMetadata(t *testing.T) {
	raw, err := os.ReadFile("../../../shared/protocol/media-examples.json")
	if err != nil {
		t.Fatal(err)
	}
	var examples struct {
		Comic         map[string]any
		ComicMetadata [][]any
	}
	if err := json.Unmarshal(raw, &examples); err != nil {
		t.Fatal(err)
	}
	for _, sample := range examples.ComicMetadata {
		key, value, valid := sample[0].(string), sample[1].(string), sample[2].(bool)
		if key == "sender_name" {
			r, _, p := comicDuo(t)
			p.Nickname = value
			send(r, p, MsgComicPinBubble, pinJSON)
			pin := receive[comicPin](t, p, MsgComicPinBubble)
			if (pin.SenderName == value) != valid {
				t.Errorf("sender_name %q: %q", value, pin.SenderName)
			}
			continue
		}
		original := examples.Comic[key]
		examples.Comic[key] = value
		payload, err := json.Marshal(examples.Comic)
		if err != nil {
			t.Fatal(err)
		}
		examples.Comic[key] = original
		if _, ok := parseMedia(payload); ok != valid {
			t.Errorf("%s %q accepted=%v", key, value, ok)
		}
	}
}

func TestComicMediaExamples(t *testing.T) {
	raw, err := os.ReadFile("../../../shared/protocol/media-examples.json")
	if err != nil {
		t.Fatal(err)
	}
	var examples struct {
		Video, ExplicitVideo, Comic, ComicByID json.RawMessage
		Invalid                                []json.RawMessage
	}
	if err := json.Unmarshal(raw, &examples); err != nil {
		t.Fatal(err)
	}
	r, _, host, a, _ := party(t)
	for _, payload := range []json.RawMessage{examples.Video, examples.ExplicitVideo} {
		send(r, host, MsgLoadMedia, string(payload))
		got := receive[map[string]any](t, a, MsgLoadMedia)
		if got["ep_id"] != "ep1" || got["media_type"] != nil {
			t.Fatalf("video = %v", got)
		}
	}
	send(r, host, MsgPlayState, `{"action":"PAUSE"}`)
	messages(t, host, MsgLoadMedia)
	send(r, host, MsgLoadMedia, string(examples.Comic))
	if got := receive[map[string]string](t, host, MsgError); got["code"] != "COMIC_CAPABILITY_REQUIRED" {
		t.Fatalf("mixed room refusal = %v", got)
	}
	if r.media.EpID != "ep1" || r.isPlaying {
		t.Fatal("video was replaced")
	}
	host = readerPeer(t, r, "host")
	a = readerPeer(t, r, "a")
	readerPeer(t, r, "b")
	for _, payload := range examples.Invalid {
		send(r, host, MsgLoadMedia, string(payload))
		receive[map[string]string](t, host, MsgError)
		expectNone(t, MsgLoadMedia, a)
	}
	for _, payload := range []json.RawMessage{examples.Comic, examples.ComicByID} {
		send(r, host, MsgLoadMedia, string(payload))
		got := receive[map[string]any](t, a, MsgLoadMedia)
		if got["media_type"] != "comic" || got["ep_id"] != nil || got["line_index"] != nil || got["start_position_ms"] != nil {
			t.Fatalf("comic shape = %v", got)
		}
		if got["media_id"] == "river" && got["page_index"] == float64(3) && got["viewport_ratio"] == 0.42 {
			continue
		}
		if got["comic_id"] != "river" || got["page_index"] != float64(0) || got["viewport_ratio"] != float64(0) {
			t.Fatalf("comic = %v", got)
		}
	}
}

const comicJSON = `{"media_type":"comic","plugin_id":"demo","repo_url":"local://custom","media_id":"river","chapter_id":"river:2","chapter_title":"渡口"}`
const progressJSON = `{"media_seq":1,"chapter_id":"river:2","page_index":3,"viewport_ratio":0.42}`
const pinJSON = `{"media_seq":1,"chapter_id":"river:2","page_index":3,"norm_x":0,"norm_y":1,"text":"  晚霞  "}`

func readerPeer(t *testing.T, r *Room, id string) *PeerConn {
	t.Helper()
	p := &PeerConn{DeviceID: id, Nickname: id, Comic: true, SendCh: make(chan []byte, 64)}
	if err := r.AddPeer(p); err != nil {
		t.Fatal(err)
	}
	return p
}

func comicDuo(t *testing.T) (*Room, *PeerConn, *PeerConn) {
	t.Helper()
	store := newStore(t, t.TempDir())
	sp, code := createSpace(t, store, SpaceKindDuoPrivate)
	if _, _, err := store.JoinByCode(code, "a", "a"); err != nil {
		t.Fatal(err)
	}
	r := NewRoom(sp, store)
	host, a := readerPeer(t, r, "host"), readerPeer(t, r, "a")
	send(r, host, MsgLoadMedia, comicJSON)
	for _, p := range []*PeerConn{host, a} {
		got := receive[ComicState](t, p, MsgComicSyncState)
		if got.MediaSeq != 1 || got.Mode != "VIEWPORT_FOLLOW" || got.LeaderID != "host" || len(got.Members) != 2 {
			t.Fatalf("initial state = %+v", got)
		}
	}
	return r, host, a
}

func progress(r *Room, p *PeerConn, seq uint64, payload string) {
	r.HandleMessage(p, Envelope{Type: MsgComicProgress, SpaceID: r.SpaceID, SenderID: p.DeviceID, Seq: seq, Payload: json.RawMessage(payload)})
}

func TestComicLoadValidation(t *testing.T) {
	for _, tc := range [][2]string{
		{"river:2", "/page"}, {"river:2", "p.JPEG"}, {"river:2", "data:image/png;base64,ABC"},
		{"local://custom", "https://user:pass@example.org/index.json"},
		{"local://custom", "https://example.org/cover.jpg"}, {"local://custom", "http://example.org/index.json"},
		{"local://custom", "https://example.org/index.json?token=x"},
		{"渡口", "https://example.org/image"}, {"渡口", "data:image/png;base64,abc"},
		{"}", `,"page_index":-1}`}, {"}", `,"viewport_ratio":null}`}, {"}", `,"headers":{}}`},
		{"}", `,"comic_id":"river"}`}, {"}", `,"episode_title":""}`}, {"}", `,"page_index":0.4}`},
	} {
		if _, ok := parseMedia([]byte(strings.Replace(comicJSON, tc[0], tc[1], 1))); ok {
			t.Errorf("accepted %q", tc[1])
		}
	}
	if _, ok := parseMedia([]byte(strings.Replace(comicJSON, "local://custom", "https://repo.example/index.json", 1))); !ok {
		t.Fatal("rejected HTTPS index")
	}
}

func TestNamespacedChapterSurvivesLoadAndRestart(t *testing.T) {
	dir := t.TempDir()
	store := newStore(t, dir)
	sp, _ := createSpace(t, store, SpaceKindPartyRoom)
	room := NewRoom(sp, store)
	host := readerPeer(t, room, "host")
	receive[RoomSnapshotPayload](t, host, MsgRoomSnapshot)
	want := ComicPosition{"book:ws:1", 2, 0.3}
	send(room, host, MsgLoadMedia, `{"media_type":"comic","plugin_id":"demo","repo_url":"local://custom","media_id":"book","chapter_id":"book:ws:1","page_index":2,"viewport_ratio":0.3}`)
	if len(messages(t, host, MsgError)) != 0 || room.media == nil || room.media.ComicPosition != want {
		t.Fatal("LOAD_MEDIA rejected or changed the namespaced chapter")
	}

	restarted := newStore(t, dir)
	saved, ok := restarted.GetSpaceSnapshot(sp.SpaceID)
	if !ok || saved.LastMedia == nil || saved.LastMedia.ComicPosition != want {
		t.Fatal("lost namespaced chapter on disk reload")
	}
	restored := NewRoom(saved, restarted)
	snap := receive[RoomSnapshotPayload](t, readerPeer(t, restored, "host"), MsgRoomSnapshot)
	if snap.Media == nil || snap.Media.ComicPosition != want || snap.ComicState == nil || snap.ComicState.Anchor != want {
		t.Fatal("reconnect lost the original chapter or anchor")
	}
}

func TestComicInvalidIPv6PreservesBookmarkOnRestart(t *testing.T) {
	r, host, peer := comicDuo(t)
	progress(r, host, 1, progressJSON)
	receive[ComicState](t, peer, MsgComicSyncState)
	for _, addr := range []string{"[abcd]", "[::1::2]", "[127.0.0.1]"} {
		send(r, host, MsgLoadMedia, strings.Replace(comicJSON, "local://custom", "https://"+addr+"/index.json", 1))
		if len(messages(t, host, MsgError)) != 1 {
			t.Errorf("missing rejection for %s", addr)
		}
		expectNone(t, MsgLoadMedia, peer)
	}
	want := ComicPosition{"river:2", 3, 0.42}
	if r.media.RepoURL != "local://custom" || r.media.ComicPosition != want {
		t.Errorf("changed active bookmark: %+v", r.media)
	}
	reloaded := newStore(t, filepath.Dir(r.store.filePath))
	saved, _ := reloaded.GetSpaceSnapshot(r.SpaceID)
	if saved.LastMedia == nil || saved.LastMedia.RepoURL != "local://custom" || saved.LastMedia.ComicPosition != want {
		t.Fatalf("changed persisted bookmark: %+v", saved.LastMedia)
	}
	restored := NewRoom(saved, reloaded)
	snap := receive[RoomSnapshotPayload](t, readerPeer(t, restored, "host"), MsgRoomSnapshot)
	if snap.Media == nil || snap.Media.RepoURL != "local://custom" || snap.ComicState == nil || snap.ComicState.Anchor != want {
		t.Fatalf("changed restart snapshot: %+v", snap)
	}
}

func TestComicConcurrentAdmission(t *testing.T) {
	store := newStore(t, t.TempDir())
	sp, code := createSpace(t, store, SpaceKindDuoPrivate)
	r := NewRoom(sp, store)
	host := readerPeer(t, r, "host")
	send(r, host, MsgLoadMedia, comicJSON)
	var wg sync.WaitGroup
	for i := range 12 {
		wg.Add(1)
		go func() {
			defer wg.Done()
			if _, _, err := store.JoinByCode(code, fmt.Sprint(i), "legacy"); err != ErrComicRequired {
				t.Errorf("legacy admission = %v", err)
			}
			if err := r.AddPeer(&PeerConn{DeviceID: "host"}); err != ErrComicRequired {
				t.Errorf("legacy replacement = %v", err)
			}
		}()
	}
	wg.Wait()
	saved, _ := store.GetSpaceSnapshot(sp.SpaceID)
	if saved.IsLocked || len(saved.Members) != 1 || r.peers["host"] != host {
		t.Fatal("legacy attempt changed membership")
	}
	joined, _, err := store.JoinWithCapability(code, "a", "a", true)
	if err != nil || !joined.IsLocked || len(joined.Members) != 2 {
		t.Fatalf("pairing failed: %v", err)
	}
	if _, _, err := store.JoinWithCapability(code, "b", "b", true); err == nil {
		t.Fatal("ticket remained valid")
	}
}

func TestComicConcurrentLoadAndLegacyConnect(t *testing.T) {
	store := newStore(t, t.TempDir())
	sp, code := createSpace(t, store, SpaceKindPartyRoom)
	if _, _, err := store.JoinByCode(code, "a", "a"); err != nil {
		t.Fatal(err)
	}
	r := NewRoom(sp, store)
	host := readerPeer(t, r, "host")
	send(r, host, MsgLoadMedia, mediaJSON)
	legacy := &PeerConn{DeviceID: "a", SendCh: make(chan []byte, 64)}
	result := make(chan error)
	go func() { result <- r.AddPeer(legacy) }()
	send(r, host, MsgLoadMedia, comicJSON)
	err := <-result
	if err == nil {
		if r.comic != nil || !r.isBuffering || r.media.EpID != "ep1" {
			t.Fatal("legacy connection failed to protect video barrier")
		}
		send(r, host, MsgClientReady, readyJSON)
		send(r, legacy, MsgClientReady, readyJSON)
		receive[PlayAtPayload](t, legacy, MsgPlayAt)
	} else if err != ErrComicRequired || r.comic == nil || r.peers["a"] != nil {
		t.Fatalf("inconsistent join refusal: %v", err)
	}
}

func TestComicTakeoverFailureAndRestart(t *testing.T) {
	r, host, a := comicDuo(t)
	tmp := r.store.filePath + ".tmp"
	if err := os.Mkdir(tmp, 0700); err != nil {
		t.Fatal(err)
	}
	progress(r, a, 2, progressJSON)
	receive[map[string]string](t, a, MsgError)
	expectNone(t, MsgComicSyncState, host)
	if r.seq != 2 || r.comic.LeaderID != "host" || r.media.PageIndex != 0 {
		t.Fatal("failed save moved anchor")
	}
	if err := os.Remove(tmp); err != nil {
		t.Fatal(err)
	}
	progress(r, a, 2, progressJSON)
	for _, p := range []*PeerConn{host, a} {
		got := receive[ComicState](t, p, MsgComicSyncState)
		if got.LeaderID != "a" || got.Anchor != (ComicPosition{"river:2", 3, 0.42}) {
			t.Fatalf("takeover = %+v", got)
		}
	}
	progress(r, host, 2, strings.Replace(progressJSON, "3", "1", 1))
	receive[map[string]string](t, host, MsgError)
	expectNone(t, MsgComicSyncState, a)
	send(r, a, MsgComicPinBubble, pinJSON)
	data, err := os.ReadFile(r.store.filePath)
	if err != nil {
		t.Fatal(err)
	}
	for _, key := range []string{"leader_id", "norm_x", "ep_id", "晚霞", "headers", "start_position_ms"} {
		if bytes.Contains(data, []byte(key)) {
			t.Errorf("unexpected saved field %s", key)
		}
	}
	reloaded := newStore(t, filepath.Dir(r.store.filePath))
	saved, _ := reloaded.GetSpaceSnapshot(r.SpaceID)
	if saved.LastPosMs != 0 || !saved.IsLocked || saved.LastMedia.ChapterTitle != "渡口" {
		t.Fatal("lost bookmark metadata")
	}
	restored := NewRoom(saved, reloaded)
	snap := receive[RoomSnapshotPayload](t, readerPeer(t, restored, "host"), MsgRoomSnapshot)
	if !snap.Comic || snap.ComicState.LeaderID != "host" || snap.ComicState.Anchor != (ComicPosition{"river:2", 3, 0.42}) ||
		snap.Media.ComicPosition != snap.ComicState.Anchor || snap.IsBuffering || snap.IsPlaying || len(snap.ComicState.Pins) != 0 {
		t.Fatalf("restored snapshot = %+v", snap)
	}
}

func TestComicThrottledTailCannotUndoTakeover(t *testing.T) {
	r, host, a := comicDuo(t)
	progress(r, host, 2, progressJSON)
	messages(t, host, MsgComicSyncState)
	// Force a pending tail, then wait for its rejection through the ordinary peer queue.
	r.mu.Lock()
	host.reader.lastProgress = time.Now()
	r.mu.Unlock()
	progress(r, host, 3, strings.Replace(progressJSON, "3", "2", 1))
	progress(r, a, 3, strings.Replace(progressJSON, "3", "1", 1))
	timeout := time.After(3 * time.Second)
	for {
		select {
		case raw := <-host.SendCh:
			var msg Envelope
			if err := json.Unmarshal(raw, &msg); err != nil {
				t.Fatal(err)
			}
			if msg.Type == MsgError {
				r.mu.Lock()
				defer r.mu.Unlock()
				if r.comic.LeaderID != "a" || r.media.PageIndex != 1 || r.seq != 4 {
					t.Fatal("stale tail overtook leader")
				}
				return
			}
		case <-timeout:
			t.Fatal("pending stale progress was not rejected")
		}
	}
}

func TestComicPartyControlsAndRejoin(t *testing.T) {
	r, _, _, _, _ := party(t)
	host, a, b := readerPeer(t, r, "host"), readerPeer(t, r, "a"), readerPeer(t, r, "b")
	for _, p := range []*PeerConn{host, a, b} {
		snap := receive[RoomSnapshotPayload](t, p, MsgRoomSnapshot)
		if !snap.Comic || snap.Media != nil {
			t.Fatalf("capability snapshot = %+v", snap)
		}
	}
	send(r, host, MsgLoadMedia, comicJSON)
	if got := receive[ComicState](t, b, MsgComicSyncState); got.Mode != "FREE_READ" || got.LeaderID != "host" {
		t.Fatalf("party defaults = %+v", got)
	}
	progress(r, b, 0, progressJSON)
	state := receive[ComicState](t, b, MsgComicSyncState)
	if state.Anchor.PageIndex != 0 || state.Members[2].PageIndex != 3 {
		t.Fatalf("free read moved anchor: %+v", state)
	}
	send(r, host, MsgRoomMode, `{"control_mode":"HOST_ONLY"}`)
	const follow = `{"media_seq":1,"mode":"VIEWPORT_FOLLOW","leader_id":"a"}`
	send(r, a, MsgComicFollowMode, follow)
	receive[map[string]string](t, a, MsgError)
	send(r, host, MsgComicFollowMode, follow)
	send(r, a, MsgLoadMedia, comicJSON)
	receive[map[string]string](t, a, MsgError)
	send(r, b, MsgComicFollowMode, `{"media_seq":1,"mode":"DETACHED"}`)
	progress(r, a, 0, progressJSON)
	messages(t, b, MsgComicSyncState)
	send(r, b, MsgResyncMe, `{}`)
	snap := receive[RoomSnapshotPayload](t, b, MsgRoomSnapshot)
	if snap.ComicState.LeaderID != "a" || snap.ComicState.Anchor.PageIndex != 3 || snap.ComicState.Members[2].Mode != "FOLLOWING" ||
		snap.ComicState.Members[2].PageIndex != 3 {
		t.Fatalf("resync = %+v", snap.ComicState)
	}
	expectNone(t, MsgRoomSnapshot, host, a)
	send(r, a, MsgPeerStatus, `{"state":"BACKGROUND"}`)
	if got := receive[ComicState](t, host, MsgComicSyncState); got.LeaderID != "host" || got.Anchor.PageIndex != 3 {
		t.Fatalf("failover = %+v", got)
	}
	send(r, host, MsgRoomMode, `{"control_mode":"CO_CONTROL"}`)
	send(r, b, MsgLoadMedia, strings.Replace(comicJSON, "river:2", "river:1", 1))
	if got := receive[MediaDescriptor](t, host, MsgLoadMedia); got.ChapterID != "river:1" {
		t.Fatal("co-control chapter change failed")
	}
}

func TestComicPinsAndGeneration(t *testing.T) {
	r, host, a := comicDuo(t)
	for _, tc := range [][2]string{
		{`"norm_x":0`, `"norm_x":-0.01`}, {`"norm_y":1`, `"norm_y":1.0001`},
		{`"norm_x":0`, `"norm_x":null`}, {`"norm_x":0,`, ""}, {`"norm_y":1`, `"norm_y":1e999`},
		{"river:2", "river:1"}, {"晚霞", "https://example.org/page"}, {"晚霞", strings.Repeat("漫", 121)},
		{"晚霞", " "}, {"}", `,"sender_id":"host"}`},
	} {
		send(r, a, MsgComicPinBubble, strings.Replace(pinJSON, tc[0], tc[1], 1))
		receive[map[string]string](t, a, MsgError)
		expectNone(t, MsgComicPinBubble, host)
	}
	for range 3 {
		send(r, a, MsgComicPinBubble, pinJSON)
		for _, p := range []*PeerConn{host, a} {
			pin := receive[comicPin](t, p, MsgComicPinBubble)
			if pin.SenderID != "a" || pin.SenderName != "a" || pin.NormX != 0 || pin.NormY != 1 || pin.Text != "晚霞" {
				t.Fatalf("pin = %+v", pin)
			}
		}
	}
	send(r, a, MsgComicPinBubble, pinJSON)
	receive[map[string]string](t, a, MsgError)
	send(r, host, MsgResyncMe, `{}`)
	if got := receive[RoomSnapshotPayload](t, host, MsgRoomSnapshot); len(got.ComicState.Pins) != 3 {
		t.Fatal("missing active pins")
	}
	send(r, host, MsgLoadMedia, comicJSON)
	if got := receive[ComicState](t, a, MsgComicSyncState); got.MediaSeq != 6 {
		t.Fatalf("reload generation = %d", got.MediaSeq)
	}
	send(r, host, MsgComicPinBubble, pinJSON)
	receive[map[string]string](t, host, MsgError)
	progress(r, host, 7, progressJSON)
	receive[map[string]string](t, host, MsgError)
	send(r, host, MsgResyncMe, `{}`)
	if got := receive[RoomSnapshotPayload](t, host, MsgRoomSnapshot); len(got.ComicState.Pins) != 0 || got.Media.PageIndex != 0 {
		t.Fatal("stale pin or progress survived reload")
	}
}

func TestCrossMediaRoundTrip(t *testing.T) {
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
			send(r, a, MsgPeerStatus, `{"state":"DETACHED"}`)
			send(r, a, MsgLoadMedia, comicJSON)
			state := receive[ComicState](t, host, MsgComicSyncState)
			if state.MediaSeq != 2 || host.State != "ONLINE" || a.State != "ONLINE" ||
				r.isPlaying || r.isBuffering || r.barrierTimer != nil || len(r.readyPeers) != 0 || r.timekeeperID != "" {
				t.Fatal("old video state survived the switch")
			}
			leader := host
			if kind == SpaceKindDuoPrivate {
				leader = a
			}
			if state.LeaderID != leader.DeviceID {
				t.Fatalf("leader = %q", state.LeaderID)
			}
			progress(r, leader, 3, strings.Replace(progressJSON, `"media_seq":1`, `"media_seq":2`, 1))
			send(r, leader, MsgComicPinBubble, strings.Replace(pinJSON, `"media_seq":1`, `"media_seq":2`, 1))
			reload := func() *Room {
				s := newStore(t, dir)
				saved, _ := s.GetSpaceSnapshot(r.SpaceID)
				return NewRoom(saved, s)
			}
			book := reload()
			if book.comic == nil || book.media.ComicPosition != (ComicPosition{"river:2", 3, .42}) ||
				book.anchorPosMs != 0 || len(book.comic.pins) != 0 || len(r.comic.pins) != 1 {
				t.Fatal("wrong comic checkpoint or transient pins")
			}
			send(r, a, MsgPeerStatus, `{"state":"DETACHED"}`)
			send(r, a, MsgLoadMedia, comicJSON)
			receive[map[string]string](t, a, MsgError)
			send(r, host, MsgLoadMedia, mediaJSON)
			if r.comic != nil || a.reader.mode != "" || a.State != "BUFFERING" || host.State != "BUFFERING" {
				t.Fatal("old comic state survived the switch")
			}
			send(r, host, MsgClientReady, readyJSON)
			expectNone(t, MsgPlayAt, host)
			send(r, a, MsgClientReady, readyJSON)
			if got := receive[PlayAtPayload](t, host, MsgPlayAt); got.PositionMs != 1234 {
				t.Fatalf("start = %+v", got)
			}
			video := reload()
			if video.comic != nil || video.media.EpID != "ep1" || video.anchorPosMs != 1234 || video.pauseReason != "" {
				t.Fatal("wrong video checkpoint")
			}
		})
	}
}

func TestCrossMediaPermissions(t *testing.T) {
	r, _, _, _, legacy := party(t)
	host, a := readerPeer(t, r, "host"), readerPeer(t, r, "a")
	send(r, host, MsgRoomMode, `{"control_mode":"HOST_ONLY"}`)
	send(r, host, MsgTransferPresenter, `{"target_device_id":"a"}`)
	send(r, a, MsgLoadMedia, mediaJSON)
	send(r, host, MsgClientReady, readyJSON)
	timer := r.barrierTimer
	send(r, host, MsgLoadMedia, comicJSON)
	if got := receive[map[string]string](t, host, MsgError); got["code"] != "COMIC_CAPABILITY_REQUIRED" ||
		r.barrierTimer != timer || !r.readyPeers["host"] || legacy.State != "BUFFERING" {
		t.Fatal("mixed version rejection disturbed barrier")
	}
	b := readerPeer(t, r, "b")
	send(r, b, MsgLoadMedia, comicJSON)
	receive[map[string]string](t, b, MsgError)
	if r.media.EpID != "ep1" || r.barrierTimer != timer || !r.readyPeers["host"] {
		t.Fatal("unauthorized member changed video")
	}
	send(r, b, MsgPeerStatus, `{"state":"BACKGROUND"}`)
	send(r, host, MsgPeerStatus, `{"state":"DETACHED"}`)
	send(r, a, MsgLoadMedia, comicJSON)
	if r.comic == nil || host.State != "ONLINE" || b.State != "BACKGROUND" {
		t.Fatal("presenter switch failed to reset detached owner or changed background member")
	}
	send(r, b, MsgLoadMedia, mediaJSON)
	receive[map[string]string](t, b, MsgError)
	if r.media.ChapterID != "river:2" {
		t.Fatal("unauthorized member replaced comic")
	}
	send(r, host, MsgLoadMedia, mediaJSON)
	if r.comic != nil || r.presenterID != "a" || b.State != "BACKGROUND" {
		t.Fatal("owner switch disturbed presenter or background member")
	}
	r.barrierTimer.Stop()
}

func TestCrossMediaFailedSavePreservesVideo(t *testing.T) {
	dir := t.TempDir()
	store := newStore(t, dir)
	sp, _ := createSpace(t, store, SpaceKindDuoPrivate)
	r := NewRoom(sp, store)
	host := readerPeer(t, r, "host")
	send(r, host, MsgLoadMedia, mediaJSON)
	send(r, host, MsgClientReady, readyJSON)
	receive[PlayAtPayload](t, host, MsgPlayAt)
	tmp := store.filePath + ".tmp"
	if err := os.Mkdir(tmp, 0700); err != nil {
		t.Fatal(err)
	}
	send(r, host, MsgLoadMedia, comicJSON)
	if len(host.SendCh) != 1 || !r.isPlaying || r.media.EpID != "ep1" {
		t.Fatal("failed switch restarted or replaced the playing video")
	}
	receive[map[string]string](t, host, MsgError)
	if err := os.Remove(tmp); err != nil {
		t.Fatal(err)
	}
	r.RemovePeer("host", host.Conn)
	host = readerPeer(t, r, "host")
	if receive[RoomSnapshotPayload](t, host, MsgRoomSnapshot).PauseReason != "ALL_OFFLINE" {
		t.Fatal("missing offline pause before switch")
	}
	send(r, host, MsgLoadMedia, comicJSON)
	saved, _ := newStore(t, dir).GetSpaceSnapshot(r.SpaceID)
	if r.pauseReason != "" || saved.PauseReason != "" || saved.LastMedia.MediaType != "comic" {
		t.Fatal("comic inherited offline pause")
	}
}

func TestConcurrentCrossMedia(t *testing.T) {
	r, host, a := comicDuo(t)
	send(r, a, MsgPeerStatus, `{"state":"DETACHED"}`)
	var wg sync.WaitGroup
	for _, op := range []struct {
		peer    *PeerConn
		typ     MsgType
		payload string
	}{
		{host, MsgLoadMedia, mediaJSON}, {a, MsgLoadMedia, comicJSON},
		{host, MsgComicProgress, progressJSON}, {host, MsgClientReady, readyJSON},
		{host, MsgPlayState, `{"action":"PAUSE","position_ms":321}`},
	} {
		wg.Add(1)
		go func() {
			defer wg.Done()
			send(r, op.peer, op.typ, op.payload)
		}()
	}
	wg.Wait()
	r.mu.Lock()
	defer r.mu.Unlock()
	if r.barrierTimer != nil {
		r.barrierTimer.Stop()
	}
	saved, _ := newStore(t, filepath.Dir(r.store.filePath)).GetSpaceSnapshot(r.SpaceID)
	if a.State == "DETACHED" || saved.LastMedia.MediaType != r.media.MediaType || saved.LastPosMs != r.anchorPosMs {
		t.Fatal("inconsistent final media, position or membership")
	}
	if r.comic != nil && (r.isBuffering || r.isPlaying || len(r.readyPeers) > 0 || r.media.PageIndex != 0) {
		t.Fatal("late events crossed into new comic")
	}
}

func TestComicVideoIsolationAndPeerReplacement(t *testing.T) {
	r, host, a := comicDuo(t)
	send(r, host, MsgClientReady, `{"ep_id":""}`)
	send(r, host, MsgPlayState, `{"action":"PLAY","is_playing":true}`)
	send(r, host, MsgForceStart, `{}`)
	send(r, host, MsgProgressTick, `{"position_ms":1000}`)
	if r.isPlaying || r.isBuffering || r.anchorPosMs != 0 || r.timekeeperID != "" || len(r.readyPeers) != 0 {
		t.Fatal("video control crossed into comic")
	}
	replacement := readerPeer(t, r, "a")
	progress(r, a, 3, progressJSON)
	send(r, replacement, MsgComicSyncState, `{}`)
	receive[map[string]string](t, replacement, MsgError)
	if r.media.PageIndex != 0 {
		t.Fatal("old connection controlled room")
	}
	send(r, host, MsgLoadMedia, mediaJSON)
	if r.comic != nil || !r.isBuffering || r.media.EpID != "ep1" {
		t.Fatal("video barrier missing")
	}
	send(r, host, MsgClientReady, readyJSON)
	send(r, replacement, MsgClientReady, readyJSON)
	receive[PlayAtPayload](t, replacement, MsgPlayAt)
}

func TestComicPersonalModesAndLeaderFailover(t *testing.T) {
	r, host, a := comicDuo(t)
	send(r, a, MsgComicFollowMode, `{"media_seq":1,"mode":"FREE_READ"}`)
	if mode := receive[comicMode](t, host, MsgComicFollowMode); mode.Mode != "FREE_READ" || mode.LeaderID != "" {
		t.Fatalf("personal free read changed room mode: %+v", mode)
	}
	progress(r, a, 4, progressJSON)
	messages(t, host, MsgComicSyncState)
	send(r, host, MsgResyncMe, `{}`)
	snap := receive[RoomSnapshotPayload](t, host, MsgRoomSnapshot)
	if snap.ComicState.Members[1].Mode != "FREE_READ" || snap.ComicState.Members[1].PageIndex != 3 || snap.ComicState.Anchor.PageIndex != 0 {
		t.Fatalf("independent progress = %+v", snap.ComicState)
	}
	send(r, a, MsgComicFollowMode, `{"media_seq":1,"mode":"FOLLOWING","leader_id":"host"}`)
	if state := receive[ComicState](t, host, MsgComicSyncState); state.Members[1].Mode != "FOLLOWING" || state.Members[1].PageIndex != 0 {
		t.Fatalf("following = %+v", state)
	}
	send(r, host, MsgComicFollowMode, `{"media_seq":1,"mode":"DETACHED"}`)
	if state := receive[ComicState](t, host, MsgComicSyncState); state.LeaderID != "a" || state.Members[0].Mode != "DETACHED" {
		t.Fatalf("detached = %+v", state)
	}
	send(r, a, MsgPeerStatus, `{"state":"BACKGROUND"}`)
	if state := receive[ComicState](t, host, MsgComicSyncState); state.LeaderID != "" {
		t.Fatal("inactive leader")
	}
	send(r, host, MsgResyncMe, `{}`)
	if snap := receive[RoomSnapshotPayload](t, host, MsgRoomSnapshot); snap.ComicState.LeaderID != "host" {
		t.Fatal("no leader on return")
	}
}

func TestComicSlowPeerAndCoalescedTail(t *testing.T) {
	r, host, a := comicDuo(t)
	for len(a.SendCh) < cap(a.SendCh) {
		a.SendCh <- nil
	}
	progress(r, host, 2, progressJSON)
	receive[ComicState](t, host, MsgComicSyncState)
	progress(r, host, 3, strings.Replace(progressJSON, "3", "2", 1))
	progress(r, host, 3, strings.Replace(progressJSON, "3", "1", 1))
	select {
	case raw := <-host.SendCh:
		var msg Envelope
		if err := json.Unmarshal(raw, &msg); err != nil {
			t.Fatal(err)
		}
		var state ComicState
		if err := json.Unmarshal(msg.Payload, &state); err != nil {
			t.Fatal(err)
		}
		if msg.Type != MsgComicSyncState || msg.Seq != 4 || state.Anchor.PageIndex != 1 {
			t.Fatalf("coalesced state = %+v", state)
		}
	case <-time.After(3 * time.Second):
		t.Fatal("missing tail confirmation")
	}
}
