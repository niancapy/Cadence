package main

import (
	"bytes"
	"encoding/json"
	"net/http"
	"net/http/httptest"
	"os"
	"path/filepath"
	"strings"
	"testing"

	"cadence-server/internal/hub"
)

func roomPost(t *testing.T, handler http.HandlerFunc, body any, status int) map[string]any {
	t.Helper()
	raw, err := json.Marshal(body)
	if err != nil {
		t.Fatal(err)
	}
	w := httptest.NewRecorder()
	handler(w, httptest.NewRequest(http.MethodPost, "/", bytes.NewReader(raw)))
	if w.Code != status {
		t.Fatalf("got HTTP %d, want %d", w.Code, status)
	}
	if status != 200 {
		return nil
	}
	var result map[string]any
	if err := json.Unmarshal(w.Body.Bytes(), &result); err != nil {
		t.Fatal(err)
	}
	return result
}

func TestRoomCreateText(t *testing.T) {
	store, err := hub.NewSpaceStore(t.TempDir())
	if err != nil {
		t.Fatal(err)
	}
	s := NewServer(store)
	for _, invalid := range []map[string]any{
		{"space_name": "https://example.org"}, {"name": "a\nb"}, {"space_name": "a", "name": "b"},
		{"space_name": strings.Repeat("星", 41)}, {"description": strings.Repeat("星", 161)},
		{"description": "javascript:foo"}, {"description": "sig=example"}, {"description": "Referer: example"},
		{"description": "test.png"}, {"description": "\x00"}, {"description": nil}, {"space_name": nil},
	} {
		invalid["device_id"] = "o"
		roomPost(t, s.handleSpaceCreate, invalid, 400)
	}
	for kind, suffix := range map[string]string{"DUO_PRIVATE": " 的情侣房", "PARTY_ROOM": " 的多人房"} {
		created := roomPost(t, s.handleSpaceCreate, map[string]string{"kind": kind, "device_id": "o", "nickname": "星"}, 200)
		if created["space_name"] != "星"+suffix || created["description"] != "" || created["owner_id"] != "o" || created["host_device_id"] != "o" {
			t.Fatal("incorrect defaults")
		}
	}
	name, description := strings.Repeat("🌙", 40), strings.Repeat("星", 160)
	created := roomPost(t, s.handleSpaceCreate, map[string]string{"kind": "PARTY_ROOM", "device_id": "o", "name": " " + name, "description": description + " "}, 200)
	joined := roomPost(t, s.handleSpaceJoin, map[string]any{"code": created["code"], "device_id": "a"}, 200)
	for _, out := range []map[string]any{created, joined} {
		if out["space_name"] != name || out["description"] != description || out["owner_id"] != "o" || out["host_device_id"] != "o" {
			t.Fatal("missing metadata")
		}
	}
}

func TestRoomSummariesAndLeave(t *testing.T) {
	for _, kind := range []hub.SpaceKind{hub.SpaceKindDuoPrivate, hub.SpaceKindPartyRoom} {
		dir := t.TempDir()
		store, err := hub.NewSpaceStore(dir)
		if err != nil {
			t.Fatal(err)
		}
		s := NewServer(store)
		sp, owner, code, _, err := store.CreateSpace(kind, hub.ControlCoControl, "host", "房主", "周末", 8, 0)
		if err != nil {
			t.Fatal(err)
		}
		_, member, err := store.JoinByCode(code, "a", "小葵")
		if err != nil {
			t.Fatal(err)
		}
		o := credentials{sp.SpaceID, "host", owner.Token}
		a := credentials{sp.SpaceID, "a", member.Token}
		wrong := credentials{sp.SpaceID, "a", owner.Token}
		missing := credentials{"absent", "a", member.Token}
		summaries := func(cs ...credentials) []any {
			t.Helper()
			result := roomPost(t, s.handleSpaceSummaries, map[string]any{"spaces": cs}, 200)
			raw, err := json.Marshal(result)
			if err != nil || bytes.Contains(raw, []byte("token")) || bytes.Contains(raw, []byte(owner.Token)) || bytes.Contains(raw, []byte(member.Token)) {
				t.Fatal("credential leak")
			}
			return result["items"].([]any)
		}
		items := summaries(a, wrong, missing, o)
		if len(items) != 4 || items[0].(map[string]any)["online_count"] != float64(0) || items[3].(map[string]any)["status"] != "ok" || len(s.rooms) != 0 {
			t.Fatal("cold summaries must preserve order without loading a room")
		}
		for i, status := range []string{"unauthorized", "not_found"} {
			item := items[i+1].(map[string]any)
			if len(item) != 2 || item["status"] != status || item["space_id"] == nil {
				t.Fatal("unauthorized summary included details")
			}
		}
		roomPost(t, s.handleSpaceSummaries, map[string]any{"spaces": make([]credentials, 33)}, 400)
		roomPost(t, s.handleSpaceSummaries, map[string]any{"spaces": nil}, 400)
		if len(summaries(make([]credentials, 32)...)) != 32 {
			t.Fatal("batch limit")
		}
		r := s.getOrCreateRoom(sp)
		peer := &hub.PeerConn{DeviceID: "a", Nickname: "小葵", SendCh: make(chan []byte, 64)}
		if err := r.AddAuthenticatedPeer(peer, a.Token); err != nil {
			t.Fatal(err)
		}
		r.HandleMessage(peer, hub.Envelope{Type: hub.MsgLoadMedia, SpaceID: sp.SpaceID, SenderID: "a", Payload: json.RawMessage(`{"plugin_id":"demo","media_id":"v","ep_id":"1"}`)})
		r.HandleMessage(peer, hub.Envelope{Type: hub.MsgPlayState, SpaceID: sp.SpaceID, SenderID: "a", Payload: json.RawMessage(`{"action":"PLAY","is_playing":true,"position_ms":5555}`)})
		roomPost(t, s.handleSpaceLeave, wrong, 401)
		live := summaries(o)[0].(map[string]any)
		if live["online_count"] != float64(1) || live["member_count"] != float64(2) || live["is_playing"] != true || live["owner_online"] != false || live["last_pos_ms"].(float64) < 5555 || live["last_media"].(map[string]any)["ep_id"] != "1" {
			t.Fatal("summary did not use live room")
		}
		party := kind == hub.SpaceKindPartyRoom
		if party {
			if live["presenter_id"] != "a" || live["presenter_nickname"] != "小葵" {
				t.Fatal("missing presenter")
			}
			tmp := filepath.Join(dir, "spaces.json.tmp")
			if err := os.Mkdir(tmp, 0700); err != nil {
				t.Fatal(err)
			}
			roomPost(t, s.handleSpaceLeave, a, 500)
			if summaries(a)[0].(map[string]any)["online_count"] != float64(1) {
				t.Fatal("failed leave dropped member")
			}
			if err := os.Remove(tmp); err != nil {
				t.Fatal(err)
			}
		} else if live["presenter_id"] != "" || live["is_locked"] != true {
			t.Fatal("invalid duo summary")
		}
		if out := roomPost(t, s.handleSpaceLeave, a, 200); out["ok"] != true || out["removed"] != party {
			t.Fatal("wrong leave semantics")
		}
		if roomPost(t, s.handleSpaceLeave, o, 200)["removed"] != false {
			t.Fatal("owner removed")
		}
		offline := summaries(o)[0].(map[string]any)
		if offline["online_count"] != float64(0) || offline["is_playing"] != false || offline["pause_reason"] != "ALL_OFFLINE" {
			t.Fatal("leave did not trigger pause")
		}
		reload, err := hub.NewSpaceStore(dir)
		if err != nil {
			t.Fatal(err)
		}
		if _, _, ok := reload.ValidateMember(a.SpaceID, a.DeviceID, a.Token); ok == party {
			t.Fatal("member removal not durable")
		}
		if saved, _, ok := reload.ValidateMember(o.SpaceID, o.DeviceID, o.Token); !ok || saved.IsLocked == party || saved.PauseReason != "ALL_OFFLINE" {
			t.Fatal("lost owner, lock or pause")
		}
		if party {
			roomPost(t, s.handleSpaceLeave, a, 401)
		} else if _, _, err := store.JoinByCode(code, "third", "third"); err == nil {
			t.Fatal("duo reopened")
		}
	}
}
