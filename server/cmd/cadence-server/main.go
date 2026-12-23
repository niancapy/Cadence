package main

import (
	"context"
	"encoding/json"
	"errors"
	"flag"
	"log"
	"net/http"
	"os"
	"os/signal"
	"sync"
	"syscall"
	"time"

	"cadence-server/internal/hub"

	"github.com/coder/websocket"
)

type Server struct {
	store   *hub.SpaceStore
	roomsMu sync.Mutex
	rooms   map[string]*hub.Room
}

func NewServer(store *hub.SpaceStore) *Server {
	return &Server{
		store: store,
		rooms: make(map[string]*hub.Room),
	}
}

func (s *Server) getOrCreateRoom(sp *hub.Space) *hub.Room {
	s.roomsMu.Lock()
	defer s.roomsMu.Unlock()
	rm, ok := s.rooms[sp.SpaceID]
	if !ok {
		rm = hub.NewRoom(sp, s.store)
		s.rooms[sp.SpaceID] = rm
	}
	return rm
}

// POST /api/v1/space/create
func (s *Server) handleSpaceCreate(w http.ResponseWriter, r *http.Request) {
	if r.Method != http.MethodPost {
		http.Error(w, "method not allowed", http.StatusMethodNotAllowed)
		return
	}
	var req struct {
		Kind        hub.SpaceKind    `json:"kind"` // "DUO_PRIVATE" | "PARTY_ROOM"
		ControlMode *hub.ControlMode `json:"control_mode"`
		DeviceID    string           `json:"device_id"`
		Nickname    string           `json:"nickname"`
		SpaceName   *string          `json:"space_name"`
		Name        *string          `json:"name"`
		Description *string          `json:"description"`
		MaxMembers  int              `json:"max_members"`
		TTLMinutes  int              `json:"ttl_minutes"`
	}
	// Omission keeps the default, while explicit null is invalid.
	defaultMode := hub.ControlCoControl
	req.ControlMode = &defaultMode
	req.SpaceName, req.Name, req.Description = new(string), new(string), new(string)
	if err := json.NewDecoder(r.Body).Decode(&req); err != nil || req.ControlMode == nil ||
		req.SpaceName == nil || req.Name == nil || req.Description == nil {
		http.Error(w, "invalid request body", http.StatusBadRequest)
		return
	}
	if *req.Name != "" && *req.SpaceName != "" && *req.Name != *req.SpaceName {
		http.Error(w, "conflicting room names", http.StatusBadRequest)
		return
	}
	if *req.SpaceName == "" {
		req.SpaceName = req.Name
	}
	if req.Nickname == "" {
		req.Nickname = "房主"
	}
	sp, member, code, exp, err := s.store.CreateSpaceWithDescription(
		req.Kind,
		*req.ControlMode,
		req.DeviceID,
		req.Nickname,
		*req.SpaceName,
		*req.Description,
		req.MaxMembers,
		req.TTLMinutes,
	)
	if errors.Is(err, hub.ErrInvalidControlMode) || errors.Is(err, hub.ErrInvalidRoomText) || errors.Is(err, hub.ErrInvalidDeviceID) {
		http.Error(w, err.Error(), http.StatusBadRequest)
		return
	}
	if err != nil {
		http.Error(w, err.Error(), http.StatusInternalServerError)
		return
	}
	writeJSON(w, map[string]any{
		"space_id":       sp.SpaceID,
		"kind":           sp.Kind,
		"control_mode":   sp.ControlMode,
		"space_name":     sp.SpaceName,
		"description":    sp.Description,
		"owner_id":       sp.HostDeviceID,
		"host_device_id": sp.HostDeviceID,
		"member_count":   len(sp.Members),
		"is_locked":      sp.IsLocked,
		"token":          member.Token,
		"role":           member.Role,
		"color_hex":      member.ColorHex,
		"max_members":    sp.MaxMembers,
		"code":           code,
		"expires_at":     exp.UnixMilli(),
	})
}

// POST /api/v1/space/invite
func (s *Server) handleSpaceInvite(w http.ResponseWriter, r *http.Request) {
	if r.Method != http.MethodPost {
		http.Error(w, "method not allowed", http.StatusMethodNotAllowed)
		return
	}
	var req struct {
		SpaceID    string `json:"space_id"`
		DeviceID   string `json:"device_id"`
		Token      string `json:"token"`
		TTLMinutes int    `json:"ttl_minutes"`
	}
	if err := json.NewDecoder(r.Body).Decode(&req); err != nil || req.SpaceID == "" {
		http.Error(w, "invalid request body", http.StatusBadRequest)
		return
	}
	code, exp, err := s.store.CreateInviteForSpace(req.SpaceID, req.DeviceID, req.Token, req.TTLMinutes)
	if err != nil {
		http.Error(w, err.Error(), http.StatusForbidden)
		return
	}
	writeJSON(w, map[string]any{
		"space_id":   req.SpaceID,
		"code":       code,
		"expires_at": exp.UnixMilli(),
	})
}

// POST /api/v1/space/join
func (s *Server) handleSpaceJoin(w http.ResponseWriter, r *http.Request) {
	if r.Method != http.MethodPost {
		http.Error(w, "method not allowed", http.StatusMethodNotAllowed)
		return
	}
	var req struct {
		Code     string `json:"code"`
		DeviceID string `json:"device_id"`
		Nickname string `json:"nickname"`
	}
	if err := json.NewDecoder(r.Body).Decode(&req); err != nil || req.Code == "" {
		http.Error(w, "invalid request body", http.StatusBadRequest)
		return
	}
	if req.Nickname == "" {
		req.Nickname = "伙伴"
	}
	sp, member, err := s.store.JoinWithCapability(req.Code, req.DeviceID, req.Nickname, r.URL.Query().Get("comic") == "1")
	if err != nil {
		http.Error(w, err.Error(), http.StatusBadRequest)
		return
	}
	writeJSON(w, map[string]any{
		"space_id":       sp.SpaceID,
		"kind":           sp.Kind,
		"space_name":     sp.SpaceName,
		"description":    sp.Description,
		"owner_id":       sp.HostDeviceID,
		"is_locked":      sp.IsLocked,
		"host_device_id": sp.HostDeviceID,
		"control_mode":   sp.ControlMode,
		"token":          member.Token,
		"role":           member.Role,
		"color_hex":      member.ColorHex,
		"member_count":   len(sp.Members),
		"max_members":    sp.MaxMembers,
		"last_media":     sp.LastMedia,
		"last_pos_ms":    sp.LastPosMs,
	})
}

type credentials struct {
	SpaceID  string `json:"space_id"`
	DeviceID string `json:"device_id"`
	Token    string `json:"token"`
}

func (s *Server) handleSpaceSummaries(w http.ResponseWriter, r *http.Request) {
	if r.Method != http.MethodPost {
		http.Error(w, "method not allowed", http.StatusMethodNotAllowed)
		return
	}
	var req struct {
		Spaces []credentials `json:"spaces"`
	}
	if err := json.NewDecoder(http.MaxBytesReader(w, r.Body, 64<<10)).Decode(&req); err != nil || req.Spaces == nil || len(req.Spaces) > 32 {
		http.Error(w, "invalid request body", http.StatusBadRequest)
		return
	}
	items := make([]map[string]any, 0, len(req.Spaces))
	for _, c := range req.Spaces {
		s.roomsMu.Lock()
		room := s.rooms[c.SpaceID]
		s.roomsMu.Unlock()
		items = append(items, s.store.Summary(room, c.SpaceID, c.DeviceID, c.Token))
	}
	writeJSON(w, map[string]any{"items": items})
}

func (s *Server) handleSpaceLeave(w http.ResponseWriter, r *http.Request) {
	if r.Method != http.MethodPost {
		http.Error(w, "method not allowed", http.StatusMethodNotAllowed)
		return
	}
	var c credentials
	if err := json.NewDecoder(http.MaxBytesReader(w, r.Body, 64<<10)).Decode(&c); err != nil {
		http.Error(w, "invalid request body", http.StatusBadRequest)
		return
	}
	sp, _, ok := s.store.ValidateMember(c.SpaceID, c.DeviceID, c.Token)
	if !ok {
		http.Error(w, "unauthorized", http.StatusUnauthorized)
		return
	}
	removed, err := s.getOrCreateRoom(sp).Leave(c.DeviceID, c.Token)
	if errors.Is(err, hub.ErrUnauthorized) {
		http.Error(w, "unauthorized", http.StatusUnauthorized)
		return
	}
	if err != nil {
		log.Printf("leave failed: %v", err)
		http.Error(w, "空间保存失败，请重试", http.StatusInternalServerError)
		return
	}
	writeJSON(w, map[string]bool{"ok": true, "removed": removed})
}

func (s *Server) handleWS(w http.ResponseWriter, r *http.Request) {
	q := r.URL.Query()
	spaceID := q.Get("space_id")
	deviceID := q.Get("device_id")
	token := q.Get("token")

	sp, member, ok := s.store.ValidateMember(spaceID, deviceID, token)
	if !ok {
		http.Error(w, "unauthorized space or member token", http.StatusUnauthorized)
		return
	}

	comic := q.Get("comic") == "1"
	if !comic && sp.LastMedia != nil && sp.LastMedia.MediaType == "comic" {
		http.Error(w, hub.ErrComicRequired.Error(), http.StatusBadRequest)
		return
	}
	conn, err := websocket.Accept(w, r, &websocket.AcceptOptions{
		InsecureSkipVerify: true,
	})
	if err != nil {
		log.Printf("websocket accept error: %v", err)
		return
	}
	defer conn.CloseNow()
	conn.SetReadLimit(64 * 1024)

	ctx, cancel := context.WithCancel(r.Context())
	defer cancel()

	peer := &hub.PeerConn{
		Comic:    comic,
		DeviceID: member.DeviceID,
		Nickname: member.Nickname,
		ColorHex: member.ColorHex,
		Role:     member.Role,
		State:    "ONLINE",
		Conn:     conn,
		SendCh:   make(chan []byte, 64),
	}

	room := s.getOrCreateRoom(sp)
	// LOAD_MEDIA can race the HTTP upgrade. Recheck before replacing any live peer.
	if err := room.AddAuthenticatedPeer(peer, token); err != nil {
		conn.Close(websocket.StatusPolicyViolation, err.Error())
		return
	}
	defer room.RemovePeer(deviceID, conn)

	go peer.WritePump(ctx)

	for {
		_, data, err := conn.Read(ctx)
		if err != nil {
			return
		}
		var env hub.Envelope
		if err := json.Unmarshal(data, &env); err != nil {
			continue
		}
		room.HandleMessage(peer, env)
	}
}

func writeJSON(w http.ResponseWriter, v any) {
	w.Header().Set("Content-Type", "application/json; charset=utf-8")
	_ = json.NewEncoder(w).Encode(v)
}

func main() {
	addr := flag.String("addr", ":8080", "HTTP/WebSocket listen address")
	dataDir := flag.String("data", "./data", "Directory for space persistence")
	flag.Parse()

	store, err := hub.NewSpaceStore(*dataDir)
	if err != nil {
		log.Fatalf("failed to init space store: %v", err)
	}
	srv := NewServer(store)

	mux := http.NewServeMux()
	mux.HandleFunc("/healthz", func(w http.ResponseWriter, _ *http.Request) {
		writeJSON(w, map[string]any{"ok": true, "server_ts": time.Now().UnixMilli()})
	})
	mux.HandleFunc("/api/v1/space/create", srv.handleSpaceCreate)
	mux.HandleFunc("/api/v1/space/invite", srv.handleSpaceInvite)
	mux.HandleFunc("/api/v1/space/join", srv.handleSpaceJoin)
	mux.HandleFunc("/api/v1/space/summaries", srv.handleSpaceSummaries)
	mux.HandleFunc("/api/v1/space/leave", srv.handleSpaceLeave)
	mux.HandleFunc("/ws", srv.handleWS)

	httpSrv := &http.Server{
		Addr:              *addr,
		Handler:           mux,
		ReadHeaderTimeout: 5 * time.Second,
	}

	go func() {
		log.Printf("Cadence Relay Server (DuoPrivate + PartyRoom) listening on %s", *addr)
		if err := httpSrv.ListenAndServe(); err != nil && err != http.ErrServerClosed {
			log.Fatalf("listen error: %v", err)
		}
	}()

	stop := make(chan os.Signal, 1)
	signal.Notify(stop, syscall.SIGINT, syscall.SIGTERM)
	<-stop

	ctx, cancel := context.WithTimeout(context.Background(), 5*time.Second)
	defer cancel()
	_ = httpSrv.Shutdown(ctx)
}
