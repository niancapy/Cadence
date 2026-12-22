package hub

import (
	"context"
	"encoding/json"
	"log"
	"slices"
	"sync"
	"time"

	"github.com/coder/websocket"
)

type PeerConn struct {
	Comic    bool
	reader   comicReader
	pinTimes []time.Time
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
	comic          *comicSession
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
	r := &Room{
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
	if r.media != nil && r.media.MediaType == "comic" {
		r.seq++
		r.startComic("")
	}
	return r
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
	if r.comic != nil {
		r.timekeeperID = ""
		return ""
	}
	isEligible := func(p *PeerConn) bool {
		return p != nil && (p.State == "ONLINE" || p.State == "READY")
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
			Nickname: displayName(m.Nickname),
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

// Serialize each transition and its nonblocking sends with peer replacement and removal.
func (r *Room) AddPeer(peer *PeerConn) error {
	r.mu.Lock()
	defer r.mu.Unlock()
	if r.comic != nil && !peer.Comic {
		return ErrComicRequired
	}
	if old, exists := r.peers[peer.DeviceID]; exists {
		old.reader.cancelProgress()
		close(old.SendCh)
		delete(r.readyPeers, peer.DeviceID)
	} else {
		r.peerOrder = append(r.peerOrder, peer.DeviceID)
	}
	peer.Nickname = displayName(peer.Nickname)
	peer.State = "ONLINE"
	r.peers[peer.DeviceID] = peer
	r.electTimekeeperLocked()
	if r.comic != nil {
		r.initReader(peer)
		r.electLeader()
		r.broadcastComicState(peer.DeviceID)
	}
	r.sendSnapshot(peer)
	r.broadcastRoster()
	return nil
}

func (r *Room) sendSnapshot(peer *PeerConn) {
	now := time.Now().UnixMilli()
	roster := r.buildRosterLocked()
	snap := RoomSnapshotPayload{
		Comic:        peer.Comic,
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
	if r.comic != nil {
		snap.ComicState = r.comicState(true)
	}
	r.sendDirect(peer, MsgRoomSnapshot, "server", r.seq, snap)
}

func (r *Room) RemovePeer(deviceID string, conn *websocket.Conn) {
	r.mu.Lock()
	defer r.mu.Unlock()
	cur, ok := r.peers[deviceID]
	if !ok || cur.Conn != conn {
		return
	}
	delete(r.peers, deviceID)
	cur.reader.cancelProgress()
	delete(r.readyPeers, deviceID)
	i := slices.Index(r.peerOrder, deviceID)
	r.peerOrder = slices.Delete(r.peerOrder, i, i+1)
	close(cur.SendCh)
	r.electTimekeeperLocked()
	if r.comic != nil {
		if len(r.peers) == 0 {
			r.seq++
			r.comic = nil
			r.startComic("")
			return
		}
		r.electLeader()
		r.broadcastComicState("")
		r.broadcastRoster()
		return
	}
	if len(r.peers) == 0 {
		now := time.Now().UnixMilli()
		r.anchorPosMs = r.currentPositionLocked(now)
		r.anchorServerTS = now
		r.isPlaying = false
		r.isBuffering = false
		if r.barrierTimer != nil {
			r.barrierTimer.Stop()
		}
		if err := r.store.SaveWatchProgress(r.SpaceID, r.media, r.anchorPosMs); err != nil {
			log.Printf("[room %s] save progress on disconnect: %v", r.SpaceID, err)
		}
		return
	}
	r.broadcastRoster()
	r.evaluateBarrier(false)
}

func (r *Room) HandleMessage(sender *PeerConn, env Envelope) {
	r.mu.Lock()
	defer r.mu.Unlock()
	if r.peers[sender.DeviceID] != sender {
		return
	}
	if env.SpaceID != r.SpaceID || env.SenderID != sender.DeviceID {
		r.sendError(sender, "消息空间或发送者与连接不符")
		return
	}
	now := time.Now().UnixMilli()

	switch env.Type {
	case MsgComicProgress, MsgComicFollowMode, MsgComicPinBubble, MsgComicSyncState:
		r.handleComic(sender, env)
		return
	case MsgClientReady, MsgForceStart, MsgPlayState, MsgProgressTick:
		if r.comic != nil {
			return
		}
	}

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
		if sender.DeviceID != r.hostDeviceID {
			r.sendError(sender, "仅房主可锁定或解锁房间")
			return
		}

		if err := r.store.SetRoomLocked(r.SpaceID, req.IsLocked); err != nil {
			r.sendError(sender, err.Error())
			return
		}

		r.isLocked = req.IsLocked
		r.seq++

		r.broadcast(MsgRoomLock, sender.DeviceID, r.seq, RoomLockPayload{
			IsLocked:      req.IsLocked,
			ActorNickname: sender.Nickname,
		}, "")

	case MsgRoomMode:
		var req RoomModePayload
		if err := json.Unmarshal(env.Payload, &req); err != nil {
			return
		}
		if sender.DeviceID != r.hostDeviceID {
			r.sendError(sender, "仅房主可切换房间控场模式")
			return
		}
		if req.ControlMode == ControlCoControl || req.ControlMode == ControlHostOnly {
			if err := r.store.UpdateControlMode(r.SpaceID, req.ControlMode); err != nil {
				r.storageError(sender, err)
				return
			}
			r.controlMode = req.ControlMode
		}
		r.seq++
		out := RoomModePayload{
			ControlMode:  r.controlMode,
			HostDeviceID: r.hostDeviceID,
			TimekeeperID: r.electTimekeeperLocked(),
		}
		r.broadcast(MsgRoomMode, sender.DeviceID, r.seq, out, "")

	case MsgLoadMedia:
		if !r.canControlTimelineLocked(sender.DeviceID) {
			r.sendError(sender, "当前为房主控场模式，仅房主可切集换片")
			return
		}
		media, valid := parseMedia(env.Payload)
		if !valid {
			r.sendError(sender, "请使用有效的媒体逻辑标识")
			return
		}
		if media.MediaType == "comic" {
			if sender.State == "BACKGROUND" || sender.State == "DETACHED" {
				r.sendError(sender, "请先归队再切话")
				return
			}
			for _, p := range r.peers {
				if !p.Comic {
					r.sendDirect(sender, MsgError, "server", r.seq, map[string]string{
						"code": "COMIC_CAPABILITY_REQUIRED", "message": "房间内有旧版客户端，请全员升级后再共读",
					})
					return
				}
			}
		}
		if err := r.store.SaveWatchProgress(r.SpaceID, &media, media.StartPositionMs); err != nil {
			r.storageError(sender, err)
			if media.MediaType == "comic" || r.comic != nil {
				r.sendSnapshot(sender)
			}
			return
		}
		if r.barrierTimer != nil {
			r.barrierTimer.Stop()
			r.barrierTimer = nil
		}
		if r.comic != nil {
			for _, p := range r.peers {
				p.reader.cancelProgress()
				p.reader = comicReader{}
			}
		}
		r.seq++
		r.media = &media
		r.anchorPosMs = media.StartPositionMs
		r.anchorServerTS = now
		r.isPlaying = false
		r.readyPeers = make(map[string]bool)
		if media.MediaType == "comic" {
			r.isBuffering = false
			r.timekeeperID = ""
			r.speed = 1
			r.startComic(sender.DeviceID)
			r.broadcast(MsgLoadMedia, sender.DeviceID, r.seq, media, "")
			r.broadcastComicState("")
			r.broadcastRoster()
			return
		}
		r.comic = nil
		r.isBuffering = true
		for _, p := range r.peers {
			if p.State != "BACKGROUND" && p.State != "DETACHED" {
				p.State = "BUFFERING"
			}
		}
		r.electTimekeeperLocked()
		r.barrierTimer = time.AfterFunc(10*time.Second, func() {
			r.mu.Lock()
			defer r.mu.Unlock()
			if r.media == &media {
				r.evaluateBarrier(true)
			}
		})

		r.broadcast(MsgLoadMedia, sender.DeviceID, r.seq, media, "")
		r.broadcastRoster()
		r.evaluateBarrier(false)

	case MsgClientReady:
		var ready ClientReadyPayload
		if err := json.Unmarshal(env.Payload, &ready); err != nil {
			return
		}
		if r.media == nil || ready.EpID != r.media.EpID || sender.State == "BACKGROUND" || sender.State == "DETACHED" {
			return
		}
		sender.State = "READY"
		r.electTimekeeperLocked()
		r.readyPeers[sender.DeviceID] = true

		if !r.isBuffering && r.isPlaying {
			r.sendCatchUp(sender, now)
		}
		r.broadcastRoster()
		r.evaluateBarrier(false)

	case MsgForceStart:
		if r.canControlTimelineLocked(sender.DeviceID) {
			r.evaluateBarrier(true)
		}

	case MsgResyncMe:
		if r.media == nil {
			return
		}
		sender.State = "ONLINE"
		if r.comic != nil {
			sender.reader.cancelProgress()
			sender.reader.mode = "FOLLOWING"
			sender.reader.position = r.media.ComicPosition
			if r.electLeader() {
				r.broadcastComicState(sender.DeviceID)
			}
			r.sendSnapshot(sender)
			r.broadcastRoster()
			return
		}
		r.electTimekeeperLocked()
		if r.isPlaying && !r.isBuffering {
			r.sendCatchUp(sender, now)
		} else {
			r.sendDirect(sender, MsgPlayState, "server", r.seq, PlayStatePayload{
				Action:     "SEEK",
				PositionMs: r.anchorPosMs,
				IsPlaying:  false,
				Speed:      r.speed,
			})
		}
		r.broadcastRoster()

	case MsgPlayState:
		var st PlayStatePayload
		if err := json.Unmarshal(env.Payload, &st); err != nil {
			return
		}
		if !r.canControlTimelineLocked(sender.DeviceID) {
			r.sendError(sender, "当前为房主控场模式，普通成员暂停仅在本地生效")
			return
		}
		if !st.IsPlaying || st.Action == "SEEK" {
			if err := r.store.SaveWatchProgress(r.SpaceID, r.media, st.PositionMs); err != nil {
				r.storageError(sender, err)
				return
			}
		}
		r.seq++
		r.isBuffering = false
		if r.barrierTimer != nil {
			r.barrierTimer.Stop()
		}
		r.anchorPosMs = st.PositionMs
		r.anchorServerTS = now
		r.isPlaying = st.IsPlaying
		if st.Speed > 0 {
			r.speed = st.Speed
		}
		r.electTimekeeperLocked()
		st.ActorNickname = sender.Nickname
		r.broadcast(MsgPlayState, sender.DeviceID, r.seq, st, sender.DeviceID)

	case MsgProgressTick:
		var tick ProgressTickPayload
		if err := json.Unmarshal(env.Payload, &tick); err != nil {
			return
		}
		if !r.isPlaying || r.isBuffering {
			return
		}
		tk := r.electTimekeeperLocked()
		if sender.DeviceID != tk {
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

		r.broadcast(MsgSyncTick, sender.DeviceID, r.seq, syncTick, sender.DeviceID)

	case MsgPeerStatus:
		var ps PeerStatusPayload
		if err := json.Unmarshal(env.Payload, &ps); err != nil {
			return
		}
		if r.comic != nil {
			switch ps.State {
			case "ONLINE", "BACKGROUND", "DETACHED":
				sender.State = ps.State
				sender.reader.cancelProgress()
				r.electLeader()
				r.broadcastComicState("")
				r.broadcastRoster()
			}
			return
		}
		switch ps.State {
		case "ONLINE", "BUFFERING", "READY", "BACKGROUND", "DETACHED":
			sender.State = ps.State
		default:
			return
		}
		r.electTimekeeperLocked()
		shouldEval := r.isBuffering && (ps.State == "BACKGROUND" || ps.State == "DETACHED")

		r.broadcastRoster()
		if shouldEval {
			r.evaluateBarrier(false)
		}

	case MsgChatBubble:
		var bubble ChatBubblePayload
		if err := json.Unmarshal(env.Payload, &bubble); err != nil {
			return
		}
		if r.comic != nil && (!plainComicText(bubble.Content) || !plainComicText(bubble.Kind)) {
			r.sendError(sender, "共读消息仅支持纯文本")
			return
		}
		bubble.SenderNickname = sender.Nickname
		bubble.ColorHex = sender.ColorHex
		r.broadcast(MsgChatBubble, sender.DeviceID, r.seq, bubble, sender.DeviceID)
	}
}

func (r *Room) sendCatchUp(peer *PeerConn, now int64) {
	target := max(now+250, r.anchorServerTS)
	r.sendDirect(peer, MsgPlayAt, "server", r.seq, PlayAtPayload{
		EpID:           r.media.EpID,
		PositionMs:     r.currentPositionLocked(target),
		TargetServerTS: target,
		Speed:          r.speed,
	})
}

func (r *Room) evaluateBarrier(forceStart bool) {
	if !r.isBuffering || r.media == nil {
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
		r.broadcast(MsgBarrierStatus, "server", r.seq, statusPayload, "")
		return
	}

	if r.barrierTimer != nil {
		r.barrierTimer.Stop()
	}
	now := time.Now().UnixMilli()
	startAt := now + 350
	r.seq++
	r.isBuffering = false
	r.isPlaying = true
	r.anchorServerTS = startAt

	playAt := PlayAtPayload{
		EpID:           r.media.EpID,
		PositionMs:     r.anchorPosMs,
		TargetServerTS: startAt,
		Speed:          r.speed,
	}
	for _, p := range readyTargets {
		p.State = "ONLINE"
	}
	r.electTimekeeperLocked()

	for _, p := range readyTargets {
		r.sendDirect(p, MsgPlayAt, "server", r.seq, playAt)
	}
	r.broadcastRoster()
}

func (r *Room) broadcastRoster() {
	roster := r.buildRosterLocked()
	r.broadcast(MsgRosterUpdate, "server", r.seq, map[string]any{
		"is_locked":      r.isLocked,
		"control_mode":   r.controlMode,
		"host_device_id": r.hostDeviceID,
		"timekeeper_id":  r.timekeeperID,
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

func (r *Room) storageError(peer *PeerConn, err error) {
	log.Printf("[room %s] save failed: %v", r.SpaceID, err)
	r.sendError(peer, "空间保存失败，请重试")
}

func (r *Room) sendError(peer *PeerConn, message string) {
	r.sendDirect(peer, MsgError, "server", r.seq, map[string]string{"message": message})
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
	defer p.Conn.CloseNow()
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
