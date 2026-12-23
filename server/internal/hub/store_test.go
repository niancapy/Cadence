package hub

import (
	"encoding/json"
	"fmt"
	"os"
	"path/filepath"
	"testing"
	"time"
)

func newStore(t *testing.T, dir string) *SpaceStore {
	t.Helper()
	store, err := NewSpaceStore(dir)
	if err != nil {
		t.Fatal(err)
	}
	return store
}

func createSpace(t *testing.T, store *SpaceStore, kind SpaceKind) (*Space, string) {
	t.Helper()
	sp, _, code, _, err := store.CreateSpace(kind, ControlCoControl, "host", "host", "movie", 8, 0)
	if err != nil {
		t.Fatal(err)
	}
	return sp, code
}

func TestDuoPairing(t *testing.T) {
	dir := t.TempDir()
	store := newStore(t, dir)
	sp, code := createSpace(t, store, SpaceKindDuoPrivate)
	other, _, err := store.CreateInviteForSpace(sp.SpaceID, "host", sp.Members[0].Token, 60)
	if err != nil {
		t.Fatal(err)
	}
	if _, _, err := store.JoinByCode(code, "host", "impostor"); err == nil {
		t.Error("ticket disclosed an existing host credential")
	}

	const contenders = 32
	begin := make(chan struct{})
	result := make(chan string, contenders)
	for i := range contenders {
		go func() {
			<-begin
			id := fmt.Sprintf("guest-%d", i)
			if _, _, err := store.JoinByCode([]string{code, other}[i%2], id, id); err != nil {
				id = ""
			}
			result <- id
		}()
	}
	close(begin)
	var winners []string
	for range contenders {
		if id := <-result; id != "" {
			winners = append(winners, id)
		}
	}
	if len(winners) != 1 {
		t.Fatalf("expected one partner, got %v", winners)
	}
	if len(store.invites) != 0 {
		t.Error("pairing left a live invite")
	}
	if sp.MaxMembers != 2 || len(sp.Members) != 1 || sp.IsLocked {
		t.Error("create response did not preserve the initial two-seat snapshot")
	}
	saved, ok := newStore(t, dir).GetSpaceSnapshot(sp.SpaceID)
	if !ok || saved.MaxMembers != 2 || !saved.IsLocked || len(saved.Members) != 2 ||
		saved.Members[0].Nickname != "host" || saved.Members[1].DeviceID != winners[0] {
		t.Fatal("disk state does not match the locked pair")
	}
	if err := store.SetRoomLocked(sp.SpaceID, false); err == nil {
		t.Error("paired space unlocked")
	}
	if _, _, err := store.CreateInviteForSpace(sp.SpaceID, "host", sp.Members[0].Token, 60); err == nil {
		t.Error("paired space issued another ticket")
	}
}

func TestPairingWriteFailure(t *testing.T) {
	dir := t.TempDir()
	store := newStore(t, dir)
	sp, code := createSpace(t, store, SpaceKindDuoPrivate)
	tmp := filepath.Join(dir, "spaces.json.tmp")
	if err := os.Mkdir(tmp, 0700); err != nil {
		t.Fatal(err)
	}
	if _, _, err := store.JoinByCode(code, "failed", "failed"); err == nil {
		t.Fatal("pairing succeeded with unwritable staging file")
	}
	for _, s := range []*SpaceStore{store, newStore(t, dir)} {
		got, ok := s.GetSpaceSnapshot(sp.SpaceID)
		if !ok || got.IsLocked || len(got.Members) != 1 {
			t.Error("failed write consumed the seat or locked the space")
		}
	}
	if err := os.Remove(tmp); err != nil {
		t.Fatal(err)
	}
	if _, _, err := store.JoinByCode(code, "retry", "retry"); err != nil {
		t.Fatalf("retry with original code failed: %v", err)
	}
}

func TestPartyTickets(t *testing.T) {
	store := newStore(t, t.TempDir())
	sp, code := createSpace(t, store, SpaceKindPartyRoom)
	first, member, err := store.JoinByCode(code, "a", "a")
	if err != nil {
		t.Fatal(err)
	}
	if _, _, err := store.JoinByCode(code, "a", "fake"); err == nil {
		t.Error("reissued a bound member credential")
	}
	second, _, err := store.JoinByCode(code, "b", "b")
	if err != nil || len(second.Members) != 3 || len(first.Members) != 2 || second.Members[1].Nickname != "a" {
		t.Fatalf("wrong membership after ticket reuse: %v", err)
	}
	extra, _, err := store.CreateInviteForSpace(sp.SpaceID, "a", member.Token, 1)
	if err != nil {
		t.Fatal(err)
	}
	store.invites[code].ExpiresAt = time.Unix(1, 0)
	if _, _, err := store.JoinByCode(code, "c", "c"); err == nil {
		t.Error("expired ticket accepted")
	}
	if _, _, err := store.JoinByCode(extra, "c", "c"); err != nil {
		t.Fatal(err)
	}
}

func TestStoreRejectsCorruptFile(t *testing.T) {
	dir := t.TempDir()
	if err := os.WriteFile(filepath.Join(dir, "spaces.json"), []byte(`{"broken":`), 0600); err != nil {
		t.Fatal(err)
	}
	if _, err := NewSpaceStore(dir); err == nil {
		t.Error("opened corrupt file as an empty store")
	}
}

func TestLegacyMediaNotRelayed(t *testing.T) {
	dir := t.TempDir()
	const old = `{"party":{"space_id":"party","kind":"PARTY_ROOM","max_members":3,"host_device_id":"host","members":[{"device_id":"host","token":"fixture"}],"last_media":{"plugin_id":"demo","media_id":"film","ep_id":"https://cdn.example/old.m3u8"},"last_pos_ms":1234}}`
	if err := os.WriteFile(filepath.Join(dir, "spaces.json"), []byte(old), 0600); err != nil {
		t.Fatal(err)
	}
	store := newStore(t, dir)
	sp, _, ok := store.ValidateMember("party", "host", "fixture")
	if !ok || sp.LastMedia != nil || sp.LastPosMs != 0 {
		t.Fatal("legacy media exposed on reconnect or host identity lost")
	}
	code, _, err := store.CreateInviteForSpace("party", "host", "fixture", 60)
	if err != nil {
		t.Fatal(err)
	}
	joined, _, err := store.JoinByCode(code, "guest", "guest")
	if err != nil || joined.LastMedia != nil || joined.LastPosMs != 0 {
		t.Fatalf("legacy media exposed on join or join failed: %v", err)
	}
}

func TestRoomWriteFailure(t *testing.T) {
	r, _, host, a, _ := party(t)
	send(r, host, MsgLoadMedia, mediaJSON)
	send(r, host, MsgPlayState, `{"action":"PAUSE","position_ms":4000}`)
	messages(t, a, MsgLoadMedia)
	if err := os.Mkdir(r.store.filePath+".tmp", 0700); err != nil {
		t.Fatal(err)
	}
	send(r, host, MsgRoomLock, `{"is_locked":true}`)
	send(r, host, MsgRoomMode, `{"control_mode":"HOST_ONLY"}`)
	send(r, host, MsgPlayState, `{"action":"SEEK","position_ms":99000}`)
	send(r, host, MsgLoadMedia, `{"plugin_id":"demo","media_id":"film","ep_id":"ep2"}`)
	if got := len(messages(t, host, MsgError)); got != 4 {
		t.Errorf("expected 4 persistence errors, got %d", got)
	}
	expectNone(t, MsgLoadMedia, a)
	saved, _ := r.store.GetSpaceSnapshot(r.SpaceID)
	if r.isLocked || saved.IsLocked || r.controlMode != ControlCoControl || saved.ControlMode != ControlCoControl ||
		r.anchorPosMs != 4000 || saved.LastPosMs != 4000 || r.media.EpID != "ep1" || saved.LastMedia.EpID != "ep1" {
		t.Error("failed write changed room or store state")
	}
}

func TestV1VideoTitlesSurviveRestartAndOtherRoomWrite(t *testing.T) {
	for _, titles := range [][2]string{{"Metadata: A Film", "Profile: Alice"}, {"clip.mp4", "episode.webm"}} {
		t.Run(titles[0], func(t *testing.T) {
			dir := t.TempDir()
			store := newStore(t, dir)
			a, _ := createSpace(t, store, SpaceKindPartyRoom)
			room := NewRoom(a, store)
			host := connect(room, "host")
			want := MediaDescriptor{PluginID: "demo", MediaID: "film", EpID: "ep1", Title: titles[0], EpisodeTitle: titles[1], StartPositionMs: 45678}
			payload, err := json.Marshal(want)
			if err != nil {
				t.Fatal(err)
			}
			send(room, host, MsgLoadMedia, string(payload))
			send(room, host, MsgPlayState, `{"action":"PAUSE","position_ms":45678,"is_playing":false}`)
			b, _ := createSpace(t, store, SpaceKindPartyRoom)

			restarted := newStore(t, dir)
			saved, _, ok := restarted.ValidateMember(a.SpaceID, "host", a.Members[0].Token)
			if !ok {
				t.Fatal("host could not reconnect")
			}
			snap := receive[RoomSnapshotPayload](t, connect(NewRoom(saved, restarted), "host"), MsgRoomSnapshot)
			if snap.Media == nil || *snap.Media != want || snap.PositionMs != 45678 || snap.IsPlaying {
				t.Error("lost video metadata or paused position on restart")
			}
			if err := restarted.SetRoomLocked(b.SpaceID, true); err != nil {
				t.Fatal(err)
			}
			raw, err := os.ReadFile(restarted.filePath)
			if err != nil {
				t.Fatal(err)
			}
			var disk map[string]Space
			if err := json.Unmarshal(raw, &disk); err != nil {
				t.Fatal(err)
			}
			video := disk[a.SpaceID]
			if !disk[b.SpaceID].IsLocked || video.LastMedia == nil || *video.LastMedia != want || video.LastPosMs != 45678 {
				t.Error("locking room B overwrote room A on disk")
			}
			again, ok := newStore(t, dir).GetSpaceSnapshot(a.SpaceID)
			if !ok || again.LastMedia == nil || *again.LastMedia != want || again.LastPosMs != 45678 {
				t.Error("lost room A after reloading the cross-room write")
			}
		})
	}
}

func TestDuoResume(t *testing.T) {
	dir := t.TempDir()
	store := newStore(t, dir)
	sp, code := createSpace(t, store, SpaceKindDuoPrivate)
	if _, _, err := store.JoinByCode(code, "partner", "partner"); err != nil {
		t.Fatal(err)
	}
	r := NewRoom(sp, store)
	host := connect(r, "host")
	send(r, host, MsgLoadMedia, mediaJSON)
	send(r, host, MsgPlayState, `{"action":"PAUSE","position_ms":87654,"is_playing":false}`)
	raw, err := os.ReadFile(filepath.Join(dir, "spaces.json"))
	if err != nil {
		t.Fatal(err)
	}
	var disk map[string]struct {
		LastPos int64           `json:"last_pos_ms"`
		Media   MediaDescriptor `json:"last_media"`
	}
	if err := json.Unmarshal(raw, &disk); err != nil {
		t.Fatal(err)
	}
	want := MediaDescriptor{PluginID: "demo", RepoURL: "https://repo.example/index.json", MediaID: "film", LineIndex: 2, EpID: "ep1", Title: "Film", EpisodeTitle: "Pilot", StartPositionMs: 87654}
	if disk[sp.SpaceID].LastPos != 87654 || disk[sp.SpaceID].Media != want {
		t.Error("wrong position or episode in spaces.json")
	}
	reloaded := newStore(t, dir)
	saved, _, ok := reloaded.ValidateMember(sp.SpaceID, "host", sp.Members[0].Token)
	if !ok {
		t.Fatal("original host cannot reconnect")
	}
	snapshot := receive[RoomSnapshotPayload](t, connect(NewRoom(saved, reloaded), "host"), MsgRoomSnapshot)
	if !snapshot.IsLocked || snapshot.PositionMs != 87654 || snapshot.IsPlaying || snapshot.Media == nil || *snapshot.Media != want {
		t.Error("reconnected snapshot lost pairing or resume position")
	}
	saved.LastMedia.EpID = "mutated"
	again, _ := reloaded.GetSpaceSnapshot(sp.SpaceID)
	if again.LastMedia.EpID != "ep1" {
		t.Error("snapshot mutation overwrote stored episode")
	}
}
