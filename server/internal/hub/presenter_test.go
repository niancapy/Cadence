package hub

import (
	"fmt"
	"os"
	"path/filepath"
	"slices"
	"strings"
	"testing"
)

func TestPresenterTransitions(t *testing.T) {
	store := newStore(t, t.TempDir())
	sp, code := createSpace(t, store, SpaceKindPartyRoom)
	for _, id := range []string{"a", "b", "c"} {
		if _, _, err := store.JoinByCode(code, id, id); err != nil {
			t.Fatal(err)
		}
	}
	r := NewRoom(sp, store)
	check := func(step, id string, delegated bool, order ...string) {
		t.Helper()
		if r.presenterID != id || r.presenterDelegatedByOwner != delegated || !slices.Equal(r.peerOrder, order) {
			t.Fatalf("%s: presenter=%q delegated=%v order=%v", step, r.presenterID, r.presenterDelegatedByOwner, r.peerOrder)
		}
	}
	transfer := func(p *PeerConn, id, reason string) {
		t.Helper()
		prev, seq := r.presenterID, r.seq
		send(r, p, MsgTransferPresenter, `{"target_device_id":"`+id+`"}`)
		event := receive[map[string]string](t, p, MsgTransferPresenter)
		if event["reason"] != reason || event["actor_id"] != p.DeviceID || event["previous_presenter_id"] != prev ||
			event["presenter_id"] != id || event["timekeeper_id"] != id || event["owner_id"] != "host" || r.seq != seq+1 {
			t.Fatalf("transfer: %+v seq=%d", event, r.seq)
		}
		for _, peer := range r.peers {
			if peer != p {
				messages(t, peer, MsgTransferPresenter)
			}
		}
	}
	check("T1", "", false)
	o := connect(r, "host")
	check("T2", "host", false, "host")
	if snap := receive[RoomSnapshotPayload](t, o, MsgRoomSnapshot); snap.OwnerID != "host" || snap.PresenterID != "host" || snap.HostDeviceID != snap.OwnerID {
		t.Fatalf("invalid owner snapshot: %+v", snap)
	}
	r.RemovePeer("host", o.Conn)
	a := connect(r, "a")
	check("T3", "a", false, "a")
	b := connect(r, "b")
	check("T4", "a", false, "a", "b")
	o = connect(r, "host")
	check("T5", "host", false, "a", "b", "host")
	transfer(o, "a", "MANUAL_TRANSFER")
	check("T6", "a", true, "a", "b", "host")
	c := connect(r, "c")
	send(r, o, MsgRoomMode, `{"control_mode":"HOST_ONLY"}`)
	send(r, a, MsgLoadMedia, mediaJSON)
	for _, peer := range []*PeerConn{o, a, b, c} {
		send(r, peer, MsgClientReady, readyJSON)
	}
	send(r, a, MsgPlayState, `{"action":"PLAY","is_playing":true}`)
	check("T7", "a", true, "a", "b", "host", "c")
	transfer(a, "b", "MANUAL_TRANSFER")
	check("T8a", "b", true, "a", "b", "host", "c")
	transfer(b, "host", "MANUAL_TRANSFER")
	check("T8b", "host", false, "a", "b", "host", "c")
	transfer(o, "a", "MANUAL_TRANSFER")
	transfer(o, "host", "OWNER_RECLAIM")
	check("T9a", "host", false, "a", "b", "host", "c")
	transfer(o, "a", "MANUAL_TRANSFER")
	transfer(o, "b", "MANUAL_TRANSFER")
	check("T9b", "b", true, "a", "b", "host", "c")
	r.RemovePeer("b", b.Conn)
	check("T10", "host", false, "a", "host", "c")
	b = connect(r, "b")
	transfer(o, "c", "MANUAL_TRANSFER")
	r.RemovePeer("host", o.Conn)
	check("T11a", "c", false, "a", "c", "b")
	o = connect(r, "host")
	transfer(o, "a", "MANUAL_TRANSFER")
	o = connect(r, "host")
	check("T11b", "host", false, "a", "c", "b", "host")
	r.RemovePeer("host", o.Conn)
	r.RemovePeer("a", a.Conn)
	check("T12", "c", false, "c", "b")
	for _, state := range []string{"BACKGROUND", "DETACHED"} {
		send(r, c, MsgPeerStatus, `{"state":"`+state+`"}`)
		check("T13", "c", false, "c", "b")
		if r.timekeeperID != "b" {
			t.Fatalf("clock still %q", r.timekeeperID)
		}
	}
	r.RemovePeer("c", c.Conn)
	r.RemovePeer("b", b.Conn)
	check("T14", "", false)
	if r.timekeeperID != "" || r.isPlaying || r.pauseReason != "ALL_OFFLINE" {
		t.Fatal("empty room retained active clock")
	}
}

func TestPresenterAuthority(t *testing.T) {
	r, _, o, a, b := party(t)
	send(r, o, MsgRoomSettingsUpdate, `{"control_mode":"HOST_ONLY"}`)
	send(r, o, MsgTransferPresenter, `{"target_device_id":"a"}`)
	receive[map[string]string](t, a, MsgTransferPresenter)
	seq := r.seq
	send(r, a, MsgTransferPresenter, `{"target_device_id":"a"}`)
	receive[map[string]string](t, a, MsgTransferPresenter)
	if len(messages(t, b, MsgTransferPresenter)) != 1 {
		t.Fatal("duplicate broadcast")
	}
	for _, raw := range []string{`{"target_device_id":"missing"}`, `{"target_device_id":"b","extra":1}`, `{"target_device_id":null}`} {
		send(r, a, MsgTransferPresenter, raw)
		receive[map[string]string](t, a, MsgError)
	}
	send(r, b, MsgTransferPresenter, `{"target_device_id":"b"}`)
	send(r, b, MsgDuoReaction, `{"reaction":"HUG"}`)
	send(r, b, MsgLoadMedia, mediaJSON)
	send(r, b, MsgPlayState, `{"is_playing":true}`)
	if len(messages(t, b, MsgError)) != 4 {
		t.Fatal("nonpresenter bypassed permissions")
	}
	send(r, a, MsgRoomLock, `{"is_locked":true}`)
	send(r, a, MsgRoomSettingsUpdate, `{"description":"hijack"}`)
	send(r, a, MsgRoomMode, `{"control_mode":"CO_CONTROL"}`)
	if len(messages(t, a, MsgError)) != 3 || r.seq != seq || r.presenterID != "a" || r.controlMode != ControlHostOnly || r.isLocked {
		t.Fatal("rejected operation changed room state")
	}
	send(r, a, MsgLoadMedia, mediaJSON)
	send(r, a, MsgClientReady, readyJSON)
	send(r, b, MsgForceStart, `{}`)
	if !r.isBuffering {
		t.Fatal("guest forced playback")
	}
	send(r, a, MsgForceStart, `{}`)
	if !r.isPlaying || r.timekeeperID != "a" {
		t.Fatal("presenter cannot force start")
	}
	send(r, o, MsgPlayState, `{"action":"PAUSE","position_ms":900}`)
	if r.isPlaying || r.anchorPosMs != 900 {
		t.Fatal("owner lost playback control")
	}
	send(r, a, MsgPlayState, `{"action":"SPEED","speed":1.5,"is_playing":true}`)
	if r.speed != 1.5 || !r.isPlaying {
		t.Fatal("presenter lost playback control")
	}
	send(r, o, MsgRoomSettingsUpdate, `{"control_mode":"CO_CONTROL"}`)
	send(r, b, MsgPlayState, `{"action":"SEEK","position_ms":777}`)
	if r.anchorPosMs != 777 || r.presenterID != "a" {
		t.Fatal("co-control switched presenter or blocked guest")
	}
}

func TestComicPresenterAndOfflineBookmark(t *testing.T) {
	r, _, _, _, _ := party(t)
	o, a, b := readerPeer(t, r, "host"), readerPeer(t, r, "a"), readerPeer(t, r, "b")
	send(r, o, MsgLoadMedia, comicJSON)
	send(r, o, MsgRoomSettingsUpdate, `{"control_mode":"HOST_ONLY"}`)
	send(r, o, MsgTransferPresenter, `{"target_device_id":"a"}`)
	if r.comic.LeaderID != "a" || r.comic.changedAt != r.seq || r.timekeeperID != "" {
		t.Fatal("comic leader did not follow presenter")
	}
	progress(r, a, r.seq, progressJSON)
	if r.media.PageIndex != 3 {
		t.Fatal("presenter could not update bookmark")
	}
	send(r, a, MsgPeerStatus, `{"state":"BACKGROUND"}`)
	if r.presenterID != "a" || r.comic.LeaderID != "host" {
		t.Fatal("inactive presenter blocked leader election")
	}
	send(r, a, MsgPeerStatus, `{"state":"ONLINE"}`)
	if r.comic.LeaderID != "a" {
		t.Fatal("active presenter did not reclaim leadership")
	}
	send(r, a, MsgComicFollowMode, `{"media_seq":1,"mode":"VIEWPORT_FOLLOW","leader_id":"b"}`)
	send(r, o, MsgTransferPresenter, `{"target_device_id":"host"}`)
	if r.comic.LeaderID != "b" || r.comic.Mode != "VIEWPORT_FOLLOW" {
		t.Fatal("explicit designation lost")
	}
	r.RemovePeer("b", b.Conn)
	r.RemovePeer("host", o.Conn)
	if r.comic.LeaderID != "a" {
		t.Fatal("presenter did not succeed departing owner")
	}
	o = readerPeer(t, r, "host")
	if r.comic.LeaderID != "host" {
		t.Fatal("returning owner did not reclaim leader")
	}
	send(r, o, MsgTransferPresenter, `{"target_device_id":"a"}`)
	send(r, a, MsgLoadMedia, strings.Replace(comicJSON, "river:2", "river:3", 1))
	if r.media.ChapterID != "river:3" {
		t.Fatal("presenter could not change chapter")
	}
	pin := fmt.Sprintf(`{"media_seq":%d,"chapter_id":"river:3","page_index":0,"norm_x":0,"norm_y":1,"text":"晚霞"}`, r.comic.MediaSeq)
	send(r, a, MsgComicPinBubble, pin)
	if len(r.comic.pins) != 1 {
		t.Fatal("missing pin")
	}
	r.RemovePeer("a", a.Conn)
	r.RemovePeer("host", o.Conn)
	if r.comic.LeaderID != "" || len(r.comic.pins) != 0 || r.presenterID != "" {
		t.Fatal("empty comic session retained live state")
	}
	snap := receive[RoomSnapshotPayload](t, readerPeer(t, r, "a"), MsgRoomSnapshot)
	if snap.ComicState.Anchor.ChapterID != "river:3" || snap.ComicState.LeaderID != "a" || len(snap.ComicState.Pins) != 0 {
		t.Fatal("comic did not recover frozen bookmark")
	}
}

func TestRoomSettingsPersistence(t *testing.T) {
	r, _, o, a, _ := party(t)
	for _, payload := range []string{
		`{}`, `{"space_name":null}`, `{"space_name":"  "}`, `{"description":"bad\nline"}`,
		`{"description":"test.mp4"}`, `{"space_name":"https://example.org"}`,
		`{"is_locked":false}`, `{"control_mode":"BAD"}`,
		`{"space_name":"` + strings.Repeat("🌙", 41) + `"}`,
		`{"description":"` + strings.Repeat("字", 161) + `"}`,
	} {
		send(r, o, MsgRoomSettingsUpdate, payload)
		receive[map[string]string](t, o, MsgError)
	}
	if r.seq != 0 {
		t.Fatal("invalid updates changed sequence")
	}
	send(r, o, MsgRoomSettingsUpdate, `{"space_name":"  周末  ","description":"  一起看  ","control_mode":"HOST_ONLY"}`)
	event := receive[map[string]string](t, a, MsgRoomSettingsUpdate)
	if event["space_name"] != "周末" || event["description"] != "一起看" || event["control_mode"] != "HOST_ONLY" || event["owner_id"] != "host" || event["presenter_id"] != "host" {
		t.Fatal("incomplete settings event")
	}
	saved, _ := newStore(t, filepath.Dir(r.store.filePath)).GetSpaceSnapshot(r.SpaceID)
	if saved.SpaceName != "周末" || saved.Description != "一起看" || saved.ControlMode != ControlHostOnly {
		t.Fatal("settings not persisted")
	}
	send(r, o, MsgRoomSettingsUpdate, `{"description":""}`)
	if r.description != "" || r.spaceName != "周末" || r.controlMode != ControlHostOnly {
		t.Fatal("partial update lost state")
	}
	messages(t, a, MsgRoomSettingsUpdate)
	if err := os.Mkdir(r.store.filePath+".tmp", 0700); err != nil {
		t.Fatal(err)
	}
	send(r, o, MsgRoomSettingsUpdate, `{"space_name":"lost","description":"bad","control_mode":"CO_CONTROL"}`)
	receive[map[string]string](t, o, MsgError)
	expectNone(t, MsgRoomSettingsUpdate, a)
	saved, _ = r.store.GetSpaceSnapshot(r.SpaceID)
	if r.seq != 2 || r.spaceName != "周末" || saved.SpaceName != "周末" || r.description != "" || saved.Description != "" || r.controlMode != ControlHostOnly || saved.ControlMode != ControlHostOnly {
		t.Fatal("failed write changed settings")
	}
}
