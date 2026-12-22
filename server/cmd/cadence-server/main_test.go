package main

import (
	"encoding/json"
	"net/http"
	"net/http/httptest"
	"net/url"
	"strings"
	"testing"

	"cadence-server/internal/hub"
)

func TestCreateControlMode(t *testing.T) {
	store, err := hub.NewSpaceStore(t.TempDir())
	if err != nil {
		t.Fatal(err)
	}
	s := NewServer(store)
	for _, tc := range []struct {
		body string
		want hub.ControlMode
	}{
		{`{"device_id":"host","kind":"PARTY_ROOM"}`, hub.ControlCoControl},
		{`{"device_id":"host","kind":"PARTY_ROOM","control_mode":"CO_CONTROL"}`, hub.ControlCoControl},
		{`{"device_id":"host","kind":"PARTY_ROOM","control_mode":"HOST_ONLY"}`, hub.ControlHostOnly},
		{`{"device_id":"host","kind":"DUO_PRIVATE"}`, hub.ControlCoControl},
		{`{"device_id":"host","kind":"DUO_PRIVATE","control_mode":"CO_CONTROL"}`, hub.ControlCoControl},
		{`{"device_id":"host","kind":"DUO_PRIVATE","control_mode":"HOST_ONLY"}`, ""},
		{`{"device_id":"host","max_members":2,"control_mode":"HOST_ONLY"}`, ""},
		{`{"device_id":"host","control_mode":"other"}`, ""},
		{`{"device_id":"host","control_mode":""}`, ""},
		{`{"device_id":"host","control_mode":null}`, ""},
		{`{"device_id":"host","control_mode":1}`, ""},
	} {
		w := httptest.NewRecorder()
		s.handleSpaceCreate(w, httptest.NewRequest(http.MethodPost, "/api/v1/space/create", strings.NewReader(tc.body)))
		if tc.want == "" {
			if w.Code != http.StatusBadRequest {
				t.Errorf("%s: got HTTP %d, want 400", tc.body, w.Code)
			}
			continue
		}
		var created hub.Space
		if err := json.Unmarshal(w.Body.Bytes(), &created); err != nil {
			t.Fatal(err)
		}
		saved, ok := store.GetSpaceSnapshot(created.SpaceID)
		if w.Code != http.StatusOK || created.ControlMode != tc.want || !ok || saved.ControlMode != tc.want {
			t.Errorf("%s: got HTTP %d, mode %q, want %q in response and store", tc.body, w.Code, created.ControlMode, tc.want)
		}
	}
}

func TestMemberCredentials(t *testing.T) {
	store, err := hub.NewSpaceStore(t.TempDir())
	if err != nil {
		t.Fatal(err)
	}
	s := NewServer(store)
	post := func(handler http.HandlerFunc, body map[string]string, status int) map[string]any {
		t.Helper()
		raw, err := json.Marshal(body)
		if err != nil {
			t.Fatal(err)
		}
		w := httptest.NewRecorder()
		handler(w, httptest.NewRequest(http.MethodPost, "/", strings.NewReader(string(raw))))
		if w.Code != status {
			t.Fatalf("POST got %d, want %d", w.Code, status)
		}
		if status != 200 {
			if strings.Contains(w.Body.String(), "\"token\"") {
				t.Error("credential in error response")
			}
			return nil
		}
		var result map[string]any
		if err := json.Unmarshal(w.Body.Bytes(), &result); err != nil {
			t.Fatal(err)
		}
		return result
	}
	create := map[string]string{"kind": "PARTY_ROOM", "device_id": "host"}
	room := post(s.handleSpaceCreate, create, 200)
	other := post(s.handleSpaceCreate, create, 200)
	id := room["space_id"].(string)
	code := room["code"].(string)
	member := post(s.handleSpaceJoin, map[string]string{"code": code, "device_id": "guest"}, 200)
	if member["role"] != "MEMBER" || member["token"] == room["token"] {
		t.Fatal("guest did not receive a distinct member credential")
	}
	for _, bad := range []struct{ device, token string }{
		{"host", member["token"].(string)},
		{"guest", room["token"].(string)},
		{"host", other["token"].(string)},
		{"host", ""},
		{"host", "forged"},
	} {
		post(s.handleSpaceInvite, map[string]string{"space_id": id, "device_id": bad.device, "token": bad.token}, 403)
		query := url.Values{"space_id": {id}, "device_id": {bad.device}, "token": {bad.token}}
		w := httptest.NewRecorder()
		s.handleWS(w, httptest.NewRequest(http.MethodGet, "/ws?"+query.Encode(), nil))
		if w.Code != 401 {
			t.Errorf("WS invalid credential got %d, want 401", w.Code)
		}
	}
	for _, device := range []string{"host", "guest"} {
		post(s.handleSpaceJoin, map[string]string{"code": code, "device_id": device, "nickname": "impostor"}, 400)
	}
	post(s.handleSpaceInvite, map[string]string{"space_id": id, "device_id": "host", "token": room["token"].(string)}, 200)
}
