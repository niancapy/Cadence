package hub

import (
	"context"
	"encoding/json"
	"log"
	"sync"
	"time"

	"github.com/coder/websocket"
)

type PeerConn struct {
	DeviceID string
	Nickname string
	ColorHex string
	Role     string
	State    string // ONLINE | BUFFERING | READY | BACKGROUND | DETACHED
	Conn     *websocket.Conn
	SendCh   chan []byte
}

type Room struct {
	SpaceID string
	store   *SpaceStore

	mu             sync.Mutex
	spaceKind      SpaceKind
	spaceName      string
	isLocked       bool
	hostDeviceID   string
	timekeeperID   string
	controlMode    ControlMode
	peers          map[string]*PeerConn
	peerOrder      []string
	seq            uint64
	media          *MediaDescriptor
	anchorPosMs    int64
	anchorServerTS int64
	isPlaying      bool
	isBuffering    bool
	speed          float64
	readyPeers     map[string]bool
	barrierTimer   *time.Timer
}

func NewRoom(sp *Space, store *SpaceStore) *Room {
	mode := sp.ControlMode
	if mode == "" {
		mode = ControlCoControl
	}
	kind := sp.Kind
	if kind == "" {
		kind = SpaceKindPartyRoom
	}
	return &Room{
		SpaceID:        sp.SpaceID,
		store:          store,
		spaceKind:      kind,
		spaceName:      sp.SpaceName,
		isLocked:       sp.IsLocked,
		hostDeviceID:   sp.HostDeviceID,
		controlMode:    mode,
		peers:          make(map[string]*PeerConn),
		media:          sp.LastMedia, // Preload persisted progress for instant Duo/Group resume!
		anchorPosMs:    sp.LastPosMs,
		anchorServerTS: time.Now().UnixMilli(),
		speed:          1.0,
		readyPeers:     make(map[string]bool),
	}
}

func (r *Room) currentPositionLocked(nowMs int64) int64 {
	if !r.isPlaying || r.isBuffering {
		return r.anchorPosMs
	}
	elapsed := float64(nowMs-r.anchorServerTS) * r.speed
	if elapsed < 0 {
		elapsed = 0
	}
	return r.anchorPosMs + int64(elapsed)
}

func (r *Room) electTimekeeperLocked() string {
	isEligible := func(p *PeerConn) bool {
		return p != nil && p.State != "BACKGROUND" && p.State != "DETACHED"
	}
	if hostPeer, ok := r.peers[r.hostDeviceID]; ok && isEligible(hostPeer) {
		r.timekeeperID = r.hostDeviceID
		return r.timekeeperID
	}
	if cur, ok := r.peers[r.timekeeperID]; ok && isEligible(cur) {
		return r.timekeeperID
	}
	for _, id := range r.peerOrder {
		if p, ok := r.peers[id]; ok && isEligible(p) {
			r.timekeeperID = id
			return r.timekeeperID
		}
	}
	for _, id := range r.peerOrder {
		if _, ok := r.peers[id]; ok {
			r.timekeeperID = id
			return r.timekeeperID
		}
	}
	r.timekeeperID = ""
	return ""
}

func (r *Room) buildRosterLocked() []MemberPresence {
	sp, ok := r.store.GetSpaceSnapshot(r.SpaceID)
	if !ok {
		out := make([]MemberPresence, 0, len(r.peers))
		for _, p := range r.peers {
			out = append(out, MemberPresence{
				DeviceID: p.DeviceID,
				Nickname: p.Nickname,
				ColorHex: p.ColorHex,
				Role:     p.Role,
				State:    p.State,
				IsOnline: true,
			})
		}
		return out
	}

	r.isLocked = sp.IsLocked
	out := make([]MemberPresence, 0, len(sp.Members))
	for _, m := range sp.Members {
		p, online := r.peers[m.DeviceID]
		state := "OFFLINE"
		if online {
			state = p.State
		}
		out = append(out, MemberPresence{
			DeviceID: m.DeviceID,
			Nickname: m.Nickname,
			ColorHex: m.ColorHex,
			Role:     m.Role,
			State:    state,
			IsOnline: online,
		})
	}
	return out
}

func (r *Room) canControlTimelineLocked(deviceID string) bool {
	if r.controlMode == ControlCoControl {
		return true
	}
	return deviceID == r.hostDeviceID
}

func (r *Room) AddPeer(peer *PeerConn) {
	r.mu.Lock()
	if old, exists := r.peers[peer.DeviceID]; exists {
		close(old.SendCh)
	} else {
		r.peerOrder = append(r.peerOrder, peer.DeviceID)
	}
	peer.State = "ONLINE"
	r.peers[peer.DeviceID] = peer
	r.electTimekeeperLocked()

	now := time.Now().UnixMilli()
	roster := r.buildRosterLocked()
	snap := RoomSnapshotPayload{
		SpaceKind:    r.spaceKind,
		SpaceName:    r.spaceName,
		IsLocked:     r.isLocked,
		ControlMode:  r.controlMode,
		HostDeviceID: r.hostDeviceID,
		TimekeeperID: r.timekeeperID,
		Media:        r.media,
		PositionMs:   r.currentPositionLocked(now),
		IsPlaying:    r.isPlaying,
		Speed:        r.speed,
		IsBuffering:  r.isBuffering,
		Members:      roster,
	}
	seq := r.seq
	r.mu.Unlock()

	r.sendDirect(peer, MsgRoomSnapshot, "server", seq, snap)
	r.broadcastRoster()
}

func (r *Room) RemovePeer(deviceID string, conn *websocket.Conn) {
	now := time.Now().UnixMilli()
	var saveMedia *MediaDescriptor
	var savePos int64

	r.mu.Lock()
	cur, ok := r.peers[deviceID]
	if ok && cur.Conn == conn {
		delete(r.peers, deviceID)
		delete(r.readyPeers, deviceID)
		close(cur.SendCh)
		r.electTimekeeperLocked()
	}
	// When everyone leaves the room, auto-pause and persist final timestamp for next session
	if len(r.peers) == 0 {
		r.anchorPosMs = r.currentPositionLocked(now)
		r.anchorServerTS = now
		r.isPlaying = false
		r.isBuffering = false
		saveMedia = r.media
		savePos = r.anchorPosMs
	}
	shouldCheckBarrier := r.isBuffering
	r.mu.Unlock()

	if saveMedia != nil {
		r.store.SaveWatchProgress(r.SpaceID, saveMedia, savePos)
	}
	r.broadcastRoster()
	if shouldCheckBarrier {
		r.evaluateBarrier(false)
	}
}

func (r *Room) HandleMessage(sender *PeerConn, env Envelope) {
	now := time.Now().UnixMilli()

	switch env.Type {
	case MsgPing:
		r.sendRaw(sender, Envelope{
			Type:     MsgPong,
			SpaceID:  r.SpaceID,
			SenderID: "server",
			Seq:      env.Seq,
			ServerTS: now,
			Payload:  env.Payload,
		})

	case MsgRoomLock:
		var req RoomLockPayload
		if err := json.Unmarshal(env.Payload, &req); err != nil {
			return
		}
		r.mu.Lock()
		if sender.DeviceID != r.hostDeviceID {
			seq := r.seq
			r.mu.Unlock()
			r.sendDirect(sender, MsgError, "server", seq, map[string]string{
				"message": "仅房主可锁定或解锁房间",
			})
			return
		}
		r.mu.Unlock()

		if err := r.store.SetRoomLocked(r.SpaceID, req.IsLocked); err != nil {
			r.sendDirect(sender, MsgError, "server", 0, map[string]string{
				"message": err.Error(),
			})
			return
		}

		r.mu.Lock()
		r.isLocked = req.IsLocked
		r.seq++
		seq := r.seq
		r.mu.Unlock()

		r.broadcast(MsgRoomLock, sender.DeviceID, seq, RoomLockPayload{
			IsLocked:      req.IsLocked,
			ActorNickname: sender.Nickname,
		}, "")

	case MsgRoomMode:
		var req RoomModePayload
		if err := json.Unmarshal(env.Payload, &req); err != nil {
			return
		}
		r.mu.Lock()
		if sender.DeviceID != r.hostDeviceID {
			seq := r.seq
			r.mu.Unlock()
			r.sendDirect(sender, MsgError, "server", seq, map[string]string{
				"message": "仅房主可切换房间控场模式",
			})
			return
		}
		if req.ControlMode == ControlCoControl || req.ControlMode == ControlHostOnly {
			r.controlMode = req.ControlMode
			r.store.UpdateControlMode(r.SpaceID, req.ControlMode)
		}
		r.seq++
		seq := r.seq
		out := RoomModePayload{
			ControlMode:  r.controlMode,
			HostDeviceID: r.hostDeviceID,
			TimekeeperID: r.electTimekeeperLocked(),
		}
		r.mu.Unlock()
		r.broadcast(MsgRoomMode, sender.DeviceID, seq, out, "")

	case MsgLoadMedia:
		var media MediaDescriptor
		if err := json.Unmarshal(env.Payload, &media); err != nil {
			return
		}
		r.mu.Lock()
		if !r.canControlTimelineLocked(sender.DeviceID) {
			seq := r.seq
			r.mu.Unlock()
			r.sendDirect(sender, MsgError, "server", seq, map[string]string{
				"message": "当前为房主控场模式，仅房主可切集换片",
			})
			return
		}
		r.seq++
		seq := r.seq
		r.media = &media
		r.anchorPosMs = media.StartPositionMs
		r.anchorServerTS = now
		r.isPlaying = false
		r.isBuffering = true
		r.readyPeers = make(map[string]bool)
		for _, p := range r.peers {
			if p.State != "BACKGROUND" && p.State != "DETACHED" {
				p.State = "BUFFERING"
			}
		}
		if r.barrierTimer != nil {
			r.barrierTimer.Stop()
		}
		r.barrierTimer = time.AfterFunc(10*time.Second, func() {
			r.evaluateBarrier(true)
		})
		r.mu.Unlock()

		r.store.SaveWatchProgress(r.SpaceID, &media, media.StartPositionMs)
		r.broadcast(MsgLoadMedia, sender.DeviceID, seq, media, "")
		r.broadcastRoster()
		r.evaluateBarrier(false)

	case MsgClientReady:
		var ready ClientReadyPayload
		if err := json.Unmarshal(env.Payload, &ready); err != nil {
			return
		}
		r.mu.Lock()
		if r.media == nil || ready.EpID != r.media.EpID {
			r.mu.Unlock()
			return
		}
		sender.State = "READY"
		r.readyPeers[sender.DeviceID] = true

		if !r.isBuffering {
			targetTS := now + 250
			catchUpPos := r.anchorPosMs
			if r.isPlaying {
				catchUpPos = r.currentPositionLocked(targetTS)
			}
			playAt := PlayAtPayload{
				EpID:           r.media.EpID,
				PositionMs:     catchUpPos,
				TargetServerTS: targetTS,
				Speed:          r.speed,
			}
			seq := r.seq
			isPlaying := r.isPlaying
			r.mu.Unlock()

			if isPlaying {
				r.sendDirect(sender, MsgPlayAt, "server", seq, playAt)
			}
			r.broadcastRoster()
			return
		}
		r.mu.Unlock()

		r.broadcastRoster()
		r.evaluateBarrier(false)

	case MsgForceStart:
		r.mu.Lock()
		allowed := sender.DeviceID == r.hostDeviceID || r.controlMode == ControlCoControl
		isBuffering := r.isBuffering
		r.mu.Unlock()
		if allowed && isBuffering {
			r.evaluateBarrier(true)
		}

	case MsgResyncMe:
		r.mu.Lock()
		if r.media == nil {
			r.mu.Unlock()
			return
		}
		sender.State = "ONLINE"
		r.electTimekeeperLocked()
		targetTS := now + 250
		pos := r.currentPositionLocked(targetTS)
		isPlaying := r.isPlaying && !r.isBuffering
		speed := r.speed
		epID := r.media.EpID
		seq := r.seq
		r.mu.Unlock()

		if isPlaying {
			r.sendDirect(sender, MsgPlayAt, "server", seq, PlayAtPayload{
				EpID:           epID,
				PositionMs:     pos,
				TargetServerTS: targetTS,
				Speed:          speed,
			})
		} else {
			r.sendDirect(sender, MsgPlayState, "server", seq, PlayStatePayload{
				Action:     "SEEK",
				PositionMs: pos,
				IsPlaying:  false,
				Speed:      speed,
			})
		}
		r.broadcastRoster()

	case MsgPlayState:
		var st PlayStatePayload
		if err := json.Unmarshal(env.Payload, &st); err != nil {
			return
		}
		var saveMedia *MediaDescriptor
		r.mu.Lock()
		if !r.canControlTimelineLocked(sender.DeviceID) {
			seq := r.seq
			r.mu.Unlock()
			r.sendDirect(sender, MsgError, "server", seq, map[string]string{
				"message": "当前为房主控场模式，普通成员暂停仅在本地生效",
			})
			return
		}
		r.seq++
		seq := r.seq
		r.isBuffering = false
		r.anchorPosMs = st.PositionMs
		r.anchorServerTS = now
		r.isPlaying = st.IsPlaying
		if st.Speed > 0 {
			r.speed = st.Speed
		}
		if sender.State != "BACKGROUND" && sender.State != "DETACHED" {
			r.timekeeperID = sender.DeviceID
		}
		st.ActorNickname = sender.Nickname
		saveMedia = r.media
		r.mu.Unlock()

		if !st.IsPlaying || st.Action == "SEEK" {
			r.store.SaveWatchProgress(r.SpaceID, saveMedia, st.PositionMs)
		}
		r.broadcast(MsgPlayState, sender.DeviceID, seq, st, sender.DeviceID)

	case MsgProgressTick:
		var tick ProgressTickPayload
		if err := json.Unmarshal(env.Payload, &tick); err != nil {
			return
		}
		r.mu.Lock()
		if !r.isPlaying || r.isBuffering {
			r.mu.Unlock()
			return
		}
		tk := r.electTimekeeperLocked()
		if sender.DeviceID != tk {
			r.mu.Unlock()
			return
		}
		r.anchorPosMs = tick.PositionMs
		r.anchorServerTS = now
		syncTick := SyncTickPayload{
			PositionMs:     tick.PositionMs,
			Speed:          r.speed,
			TimekeeperID:   tk,
			AnchorServerTS: now,
		}
		seq := r.seq
		r.mu.Unlock()

		r.broadcast(MsgSyncTick, sender.DeviceID, seq, syncTick, sender.DeviceID)

	case MsgPeerStatus:
		var ps PeerStatusPayload
		if err := json.Unmarshal(env.Payload, &ps); err != nil {
			return
		}
		r.mu.Lock()
		if ps.State != "" {
			sender.State = ps.State
		}
		r.electTimekeeperLocked()
		shouldEval := r.isBuffering && (ps.State == "BACKGROUND" || ps.State == "DETACHED")
		r.mu.Unlock()

		r.broadcastRoster()
		if shouldEval {
			r.evaluateBarrier(false)
		}

	case MsgChatBubble:
		var bubble ChatBubblePayload
		if err := json.Unmarshal(env.Payload, &bubble); err != nil {
			return
		}
		bubble.SenderNickname = sender.Nickname
		bubble.ColorHex = sender.ColorHex
		r.mu.Lock()
		seq := r.seq
		r.mu.Unlock()
		r.broadcast(MsgChatBubble, sender.DeviceID, seq, bubble, sender.DeviceID)
	}
}

func (r *Room) evaluateBarrier(forceStart bool) {
	r.mu.Lock()
	if !r.isBuffering || r.media == nil {
		r.mu.Unlock()
		return
	}

	readyNames := make([]string, 0, len(r.peers))
	waitingNames := make([]string, 0, len(r.peers))
	readyTargets := make([]*PeerConn, 0, len(r.peers))
	targetCount := 0

	for _, id := range r.peerOrder {
		p, ok := r.peers[id]
		if !ok || p.State == "BACKGROUND" || p.State == "DETACHED" {
			continue
		}
		targetCount++
		if r.readyPeers[id] {
			readyNames = append(readyNames, p.Nickname)
			readyTargets = append(readyTargets, p)
		} else {
			waitingNames = append(waitingNames, p.Nickname)
		}
	}

	statusPayload := BarrierStatusPayload{
		EpID:             r.media.EpID,
		ReadyNicknames:   readyNames,
		WaitingNicknames: waitingNames,
		ReadyCount:       len(readyNames),
		TargetCount:      targetCount,
	}

	quorumMet := targetCount > 0 && len(readyNames) >= targetCount
	shouldStart := quorumMet || (forceStart && len(readyTargets) > 0)

	if !shouldStart {
		seq := r.seq
		r.mu.Unlock()
		r.broadcast(MsgBarrierStatus, "server", seq, statusPayload, "")
		return
	}

	if r.barrierTimer != nil {
		r.barrierTimer.Stop()
	}
	now := time.Now().UnixMilli()
	startAt := now + 350
	r.seq++
	seq := r.seq
	r.isBuffering = false
	r.isPlaying = true
	r.anchorServerTS = startAt
	r.electTimekeeperLocked()

	playAt := PlayAtPayload{
		EpID:           r.media.EpID,
		PositionMs:     r.anchorPosMs,
		TargetServerTS: startAt,
		Speed:          r.speed,
	}
	for _, p := range readyTargets {
		p.State = "ONLINE"
	}
	r.mu.Unlock()

	for _, p := range readyTargets {
		r.sendDirect(p, MsgPlayAt, "server", seq, playAt)
	}
	r.broadcastRoster()
}

func (r *Room) broadcastRoster() {
	r.mu.Lock()
	roster := r.buildRosterLocked()
	tk := r.timekeeperID
	mode := r.controlMode
	host := r.hostDeviceID
	locked := r.isLocked
	seq := r.seq
	r.mu.Unlock()

	r.broadcast(MsgRosterUpdate, "server", seq, map[string]any{
		"is_locked":      locked,
		"control_mode":   mode,
		"host_device_id": host,
		"timekeeper_id":  tk,
		"members":        roster,
	}, "")
}

func (r *Room) broadcast(t MsgType, senderID string, seq uint64, payload any, excludeDevice string) {
	raw, err := json.Marshal(payload)
	if err != nil {
		return
	}
	msgBytes, err := json.Marshal(Envelope{
		Type:     t,
		SpaceID:  r.SpaceID,
		SenderID: senderID,
		Seq:      seq,
		ServerTS: time.Now().UnixMilli(),
		Payload:  raw,
	})
	if err != nil {
		return
	}

	r.mu.Lock()
	defer r.mu.Unlock()
	for id, p := range r.peers {
		if id == excludeDevice {
			continue
		}
		select {
		case p.SendCh <- msgBytes:
		default:
			log.Printf("[room %s] dropping slow packet for peer %s", r.SpaceID, id)
		}
	}
}

func (r *Room) sendDirect(peer *PeerConn, t MsgType, senderID string, seq uint64, payload any) {
	raw, err := json.Marshal(payload)
	if err != nil {
		return
	}
	r.sendRaw(peer, Envelope{
		Type:     t,
		SpaceID:  r.SpaceID,
		SenderID: senderID,
		Seq:      seq,
		ServerTS: time.Now().UnixMilli(),
		Payload:  raw,
	})
}

func (r *Room) sendRaw(peer *PeerConn, env Envelope) {
	b, err := json.Marshal(env)
	if err != nil {
		return
	}
	select {
	case peer.SendCh <- b:
	default:
	}
}

func (p *PeerConn) WritePump(ctx context.Context) {
	for {
		select {
		case <-ctx.Done():
			return
		case msg, ok := <-p.SendCh:
			if !ok {
				return
			}
			writeCtx, cancel := context.WithTimeout(ctx, 5*time.Second)
			err := p.Conn.Write(writeCtx, websocket.MessageText, msg)
			cancel()
			if err != nil {
				return
			}
		}
	}
}
