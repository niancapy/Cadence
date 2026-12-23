package hub

import (
	"context"
	"encoding/json"
	"log"
	"slices"
	"strings"
	"sync"
	"time"

	"github.com/coder/websocket"
)

type PeerConn struct {
	Comic                bool
	videoGenerationAware bool
	awaitingVideo        bool
	reader               comicReader
	pinTimes             []time.Time
	reactionTimes        []time.Time
	DeviceID             string
	Nickname             string
	ColorHex             string
	Role                 string
	State                string // ONLINE | BUFFERING | READY | BACKGROUND | DETACHED
	Conn                 *websocket.Conn
	SendCh               chan []byte
}

type Room struct {
	SpaceID string
	store   *SpaceStore

	mu                        sync.Mutex
	spaceKind                 SpaceKind
	spaceName                 string
	description               string
	presenterID               string
	presenterDelegatedByOwner bool
	pauseReason               string
	isLocked                  bool
	hostDeviceID              string
	timekeeperID              string
	controlMode               ControlMode
	peers                     map[string]*PeerConn
	peerOrder                 []string
	seq                       uint64
	videoSeq                  uint64
	boostOwner                *PeerConn
	speedBeforeBoost          float64
	media                     *MediaDescriptor
	comic                     *comicSession
	anchorPosMs               int64
	anchorServerTS            int64
	isPlaying                 bool
	isBuffering               bool
	speed                     float64
	readyPeers                map[string]bool
	barrierTimer              *time.Timer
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
		description:    sp.Description,
		pauseReason:    sp.PauseReason,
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
	if r.media != nil {
		r.seq++
		if r.media.MediaType == "comic" {
			r.startComic("")
		} else {
			r.videoSeq = r.seq
		}
	}
	return r
}

// Take the room lock before reading membership, as in Leave and AddAuthenticatedPeer.
func (s *SpaceStore) Summary(room *Room, spaceID, deviceID, token string) map[string]any {
	if room != nil {
		room.mu.Lock()
		defer room.mu.Unlock()
	}
	sp, _, ok := s.ValidateMember(spaceID, deviceID, token)
	if !ok {
		status := "unauthorized"
		if _, exists := s.GetSpaceSnapshot(spaceID); !exists {
			status = "not_found"
		}
		return map[string]any{"space_id": spaceID, "status": status}
	}
	item := map[string]any{
		"space_id": spaceID, "status": "ok", "kind": sp.Kind,
		"space_name": sp.SpaceName, "description": sp.Description, "control_mode": sp.ControlMode,
		"is_locked": sp.IsLocked, "owner_id": sp.HostDeviceID, "host_device_id": sp.HostDeviceID,
		"presenter_id": "", "presenter_nickname": "", "owner_online": false, "online_count": 0,
		"member_count": len(sp.Members), "max_members": sp.MaxMembers, "is_playing": false,
		"pause_reason": sp.PauseReason, "last_pos_ms": sp.LastPosMs, "last_updated_ts": sp.LastUpdatedTS,
	}
	if room != nil {
		item["online_count"] = len(room.peers)
		item["owner_online"] = room.peers[sp.HostDeviceID] != nil
		item["presenter_id"] = room.presenterID
		if presenter := room.peers[room.presenterID]; presenter != nil {
			item["presenter_nickname"] = presenter.Nickname
		}
		item["is_playing"] = room.isPlaying
		item["pause_reason"] = room.pauseReason
		item["last_pos_ms"] = room.currentPositionLocked(time.Now().UnixMilli())
		sp.LastMedia = room.media
	}
	if sp.LastMedia != nil {
		item["last_media"] = *sp.LastMedia
	}
	return item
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
	for _, id := range []string{r.presenterID, r.hostDeviceID, r.timekeeperID} {
		if isEligible(r.peers[id]) {
			r.timekeeperID = id
			return id
		}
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
	return r.controlMode == ControlCoControl || r.isOwnerOrPresenter(deviceID)
}

func (r *Room) isOwnerOrPresenter(id string) bool {
	return id == r.hostDeviceID || (r.presenterID != "" && id == r.presenterID)
}

func (r *Room) electPresenterLocked(ownerConnected bool) {
	if r.spaceKind != SpaceKindPartyRoom {
		return
	}
	if ownerConnected || r.peers[r.hostDeviceID] == nil || r.peers[r.presenterID] == nil {
		r.presenterDelegatedByOwner = false
	}
	switch {
	case len(r.peerOrder) == 0:
		r.presenterID = ""
	case r.peers[r.hostDeviceID] != nil && !r.presenterDelegatedByOwner:
		r.presenterID = r.hostDeviceID
	case r.peers[r.presenterID] == nil:
		r.presenterID = r.peerOrder[0]
	}
}

// A concurrent leave may revoke the credential during the HTTP upgrade.
func (r *Room) AddAuthenticatedPeer(peer *PeerConn, token string) error {
	r.mu.Lock()
	defer r.mu.Unlock()
	if _, _, ok := r.store.ValidateMember(r.SpaceID, peer.DeviceID, token); !ok {
		return ErrUnauthorized
	}
	return r.addPeerLocked(peer)
}

// Serialize each transition and its nonblocking sends with peer replacement and removal.
func (r *Room) AddPeer(peer *PeerConn) error {
	r.mu.Lock()
	defer r.mu.Unlock()
	return r.addPeerLocked(peer)
}

func (r *Room) addPeerLocked(peer *PeerConn) error {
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
	oldPresenter := r.presenterID
	r.electPresenterLocked(peer.DeviceID == r.hostDeviceID)
	r.restoreRevokedBoost(peer.DeviceID)
	r.electTimekeeperLocked()
	if r.comic != nil {
		r.initReader(peer)
		r.followPresenter(oldPresenter)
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
		MediaSeq:     r.videoSeq,
		BaseSpeed:    r.speedBeforeBoost,
		Comic:        peer.Comic,
		SpaceKind:    r.spaceKind,
		SpaceName:    r.spaceName,
		Description:  r.description,
		OwnerID:      r.hostDeviceID,
		PresenterID:  r.presenterID,
		PauseReason:  r.pauseReason,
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
	peer.awaitingVideo = r.isPlaying || r.isBuffering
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
	r.removePeerLocked(cur)
}

func (r *Room) Leave(deviceID, token string) (bool, error) {
	r.mu.Lock()
	defer r.mu.Unlock()
	removed, err := r.store.RemovePartyMember(r.SpaceID, deviceID, token)
	if err != nil {
		return false, err
	}
	if peer := r.peers[deviceID]; peer != nil {
		r.removePeerLocked(peer)
	} else if removed {
		r.broadcastRoster()
	}
	return removed, nil
}

func (r *Room) removePeerLocked(cur *PeerConn) {
	deviceID := cur.DeviceID
	delete(r.peers, deviceID)
	cur.reader.cancelProgress()
	delete(r.readyPeers, deviceID)
	i := slices.Index(r.peerOrder, deviceID)
	r.peerOrder = slices.Delete(r.peerOrder, i, i+1)
	close(cur.SendCh)
	r.electPresenterLocked(false)
	r.restoreRevokedBoost("")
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
		if r.isPlaying || r.isBuffering {
			r.pauseReason = "ALL_OFFLINE"
		}
		r.isPlaying = false
		r.isBuffering = false
		r.seq++
		clear(r.readyPeers)
		if r.barrierTimer != nil {
			r.barrierTimer.Stop()
			r.barrierTimer = nil
		}
		if err := r.store.saveProgress(r.SpaceID, r.media, r.anchorPosMs, r.pauseReason); err != nil {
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
	case MsgDuoReaction:
		r.handleReaction(sender, env.Payload)
		return
	case MsgTransferPresenter:
		r.transferPresenter(sender, env.Payload)
		return
	case MsgRoomSettingsUpdate:
		r.updateSettings(sender, env)
		return
	case MsgComicProgress, MsgComicFollowMode, MsgComicPinBubble, MsgComicSyncState:
		r.handleComic(sender, env)
		return
	case MsgClientReady, MsgForceStart, MsgPlayState, MsgProgressTick:
		if r.comic != nil {
			return
		}
		// Client envelope sequences advance independently of the server's load sequence.
		var generation struct {
			MediaSeq json.RawMessage `json:"media_seq"`
		}
		if json.Unmarshal(env.Payload, &generation) != nil {
			return
		}
		if generation.MediaSeq != nil {
			var seq uint64
			if json.Unmarshal(generation.MediaSeq, &seq) != nil || seq == 0 || seq != r.videoSeq {
				return
			}
			sender.videoGenerationAware = true
		} else if sender.videoGenerationAware && (env.Type == MsgClientReady || env.Type == MsgPlayState) {
			return
		}
		// On an ordered legacy connection, READY acknowledges the new load.
		// The initial loader can still control its first video immediately.
		if env.Type == MsgPlayState && (sender.awaitingVideo || (r.isBuffering && sender.videoGenerationAware)) {
			return
		}
	}

	// A rejected resume or episode change must restore the sender's optimistic UI.
	if r.pauseReason != "" && (env.Type == MsgLoadMedia || env.Type == MsgPlayState) {
		seq := r.seq
		defer func() {
			if r.seq == seq {
				r.sendSnapshot(sender)
			}
		}()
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
		r.updateSettings(sender, env)

	case MsgLoadMedia:
		if !r.canControlTimelineLocked(sender.DeviceID) {
			r.sendError(sender, "仅房主或主持人可切集换片")
			return
		}
		media, valid := parseMedia(env.Payload)
		if !valid {
			r.sendError(sender, "请使用有效的媒体逻辑标识")
			return
		}
		if media.MediaType == "comic" {
			if sender.State == "BACKGROUND" || (r.comic != nil && sender.State == "DETACHED") {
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
			// Replaying the current video snapshot would interrupt a rejected switch.
			if r.comic != nil {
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
		replacing := r.media != nil
		r.videoSeq = r.seq
		if r.boostOwner != nil {
			r.speed = r.speedBeforeBoost
			r.boostOwner, r.speedBeforeBoost = nil, 0
		}
		r.media = &media
		r.pauseReason = ""
		r.anchorPosMs = media.StartPositionMs
		r.anchorServerTS = now
		r.isPlaying = false
		r.readyPeers = make(map[string]bool)
		if media.MediaType == "comic" {
			r.isBuffering = false
			r.timekeeperID = ""
			r.speed = 1
			r.videoSeq = 0
			r.startComic(sender.DeviceID)
			r.broadcast(MsgLoadMedia, sender.DeviceID, r.seq, media, "")
			r.broadcastComicState("")
			r.broadcastRoster()
			return
		}
		wasComic := r.comic != nil
		r.comic = nil
		r.isBuffering = true
		for _, p := range r.peers {
			p.awaitingVideo = replacing
			if p.State != "BACKGROUND" && (wasComic || p == sender || p.State != "DETACHED") {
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

		if !r.isBuffering {
			if r.isPlaying {
				sender.awaitingVideo = false
				r.sendCatchUp(sender, now)
			} else {
				// Playback may have paused while the late joiner resolved the stream.
				r.sendSnapshot(sender)
			}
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
		if !r.isBuffering {
			sender.awaitingVideo = false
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
				BaseSpeed:  r.speedBeforeBoost,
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
		if r.media == nil {
			r.sendError(sender, "请先选择影片")
			return
		}
		if st.Temporary && (st.Action != "SPEED" || st.Speed != 2) {
			return
		}
		exclude := sender.DeviceID
		if r.boostOwner != nil && st.Action == "SPEED" && !st.Temporary && st.Speed > 0 {
			// Release can cross a PLAY or PAUSE from another connection. Confirm
			// the restored speed to both sides without replaying a stale position.
			st.PositionMs = r.currentPositionLocked(now)
			st.IsPlaying = r.isPlaying
			exclude = ""
		}
		reason := r.pauseReason
		if st.IsPlaying {
			reason = ""
		}
		if !st.IsPlaying || st.Action == "SEEK" || reason != r.pauseReason {
			if err := r.store.saveProgress(r.SpaceID, r.media, st.PositionMs, reason); err != nil {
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
		r.pauseReason = reason
		if st.Temporary {
			if r.boostOwner == nil {
				r.speedBeforeBoost = r.speed
			}
			r.boostOwner = sender
		} else if st.Action != "SPEED" && r.boostOwner != nil {
			// PLAY, PAUSE and SEEK carry the sender's base speed.
			st.Speed = r.speed
		} else if st.Speed > 0 {
			r.boostOwner, r.speedBeforeBoost = nil, 0
		}
		st.BaseSpeed = r.speedBeforeBoost
		if st.Speed > 0 {
			r.speed = st.Speed
		}
		r.electTimekeeperLocked()
		st.ActorNickname = sender.Nickname
		r.broadcast(MsgPlayState, sender.DeviceID, r.seq, st, exclude)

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
			BaseSpeed:      r.speedBeforeBoost,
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
		if !plainComicText(bubble.Content) || !plainComicText(bubble.Kind) {
			r.sendError(sender, "房间消息仅支持纯文本")
			return
		}
		bubble.SenderNickname = sender.Nickname
		bubble.ColorHex = sender.ColorHex
		r.broadcast(MsgChatBubble, sender.DeviceID, r.seq, bubble, sender.DeviceID)
	}
}

func decodeRoomPayload(raw json.RawMessage, required, optional string, dst any) bool {
	var fields map[string]json.RawMessage
	return json.Unmarshal(raw, &fields) == nil && len(fields) > 0 &&
		validFields(fields, required, optional) && json.Unmarshal(raw, dst) == nil
}

func (r *Room) updateSettings(sender *PeerConn, env Envelope) {
	if sender.DeviceID != r.hostDeviceID {
		r.sendError(sender, "仅房主可修改房间设置")
		return
	}
	var settings struct {
		Name        string      `json:"space_name"`
		Description string      `json:"description"`
		Mode        ControlMode `json:"control_mode"`
	}
	settings.Name, settings.Description, settings.Mode = r.spaceName, r.description, r.controlMode
	if env.Type == MsgRoomMode {
		var req RoomModePayload
		if json.Unmarshal(env.Payload, &req) != nil {
			r.sendError(sender, "无效的操作模式")
			return
		}
		settings.Mode = req.ControlMode
	} else if !decodeRoomPayload(env.Payload, "", "space_name description control_mode", &settings) {
		r.sendError(sender, "无效的房间设置")
		return
	}
	if err := r.store.UpdateRoomSettings(r.SpaceID, settings.Name, settings.Description, settings.Mode); err != nil {
		if err == ErrInvalidRoomText || err == ErrInvalidControlMode {
			r.sendError(sender, err.Error())
		} else {
			r.storageError(sender, err)
		}
		return
	}
	r.spaceName = strings.TrimSpace(settings.Name)
	r.description = strings.TrimSpace(settings.Description)
	r.controlMode = settings.Mode
	r.seq++
	out := map[string]any{
		"owner_id": r.hostDeviceID, "host_device_id": r.hostDeviceID, "presenter_id": r.presenterID,
		"control_mode": r.controlMode, "timekeeper_id": r.timekeeperID,
	}
	if env.Type == MsgRoomSettingsUpdate {
		out["space_name"] = r.spaceName
		out["description"] = r.description
		out["actor_nickname"] = sender.Nickname
	}
	r.broadcast(env.Type, sender.DeviceID, r.seq, out, "")
	r.restoreRevokedBoost("")
}

func (r *Room) transferPresenter(sender *PeerConn, raw json.RawMessage) {
	if r.spaceKind != SpaceKindPartyRoom {
		r.sendError(sender, "情侣房无需移交主持人")
		return
	}
	if !r.isOwnerOrPresenter(sender.DeviceID) {
		r.sendError(sender, "仅当前主持人或房主可移交主持权")
		return
	}
	var req struct {
		Target string `json:"target_device_id"`
	}
	if !decodeRoomPayload(raw, "target_device_id", "", &req) || r.peers[req.Target] == nil {
		r.sendError(sender, "目标成员当前不在线，无法移交主持人")
		return
	}
	previous, target := r.presenterID, req.Target
	r.presenterID = target
	r.presenterDelegatedByOwner = r.peers[r.hostDeviceID] != nil && target != r.hostDeviceID
	reason := "MANUAL_TRANSFER"
	if sender.DeviceID == r.hostDeviceID && target == r.hostDeviceID {
		reason = "OWNER_RECLAIM"
	}
	out := map[string]string{
		"previous_presenter_id": previous, "presenter_id": target, "presenter_nickname": r.peers[target].Nickname,
		"owner_id": r.hostDeviceID, "host_device_id": r.hostDeviceID, "actor_id": sender.DeviceID,
		"actor_nickname": sender.Nickname, "reason": reason, "timekeeper_id": r.electTimekeeperLocked(),
	}
	if previous == target {
		r.sendDirect(sender, MsgTransferPresenter, sender.DeviceID, r.seq, out)
		return
	}
	r.seq++
	r.broadcast(MsgTransferPresenter, sender.DeviceID, r.seq, out, "")
	r.restoreRevokedBoost("")
	r.broadcastRoster()
	if r.comic != nil && r.followPresenter(previous) {
		r.broadcastComicState("")
	}
}

func (r *Room) handleReaction(sender *PeerConn, raw json.RawMessage) {
	if r.spaceKind != SpaceKindDuoPrivate {
		r.sendError(sender, "亲密互动仅在情侣房可用")
		return
	}
	var req struct {
		Reaction string `json:"reaction"`
		Text     string `json:"text"`
	}
	if !decodeRoomPayload(raw, "reaction", "text", &req) ||
		!slices.Contains([]string{"HEART", "HUG", "NUDGE", "LAUGH", "WHISPER"}, req.Reaction) ||
		!validRoomText(req.Text, 48) || (req.Reaction == "WHISPER" && strings.TrimSpace(req.Text) == "") {
		r.sendError(sender, "无效的亲密互动")
		return
	}
	now := time.Now()
	sender.reactionTimes = slices.DeleteFunc(sender.reactionTimes, func(t time.Time) bool { return now.Sub(t) >= 5*time.Second })
	if len(sender.reactionTimes) >= 3 {
		r.sendError(sender, "互动太频繁啦，稍等片刻再发")
		return
	}
	sender.reactionTimes = append(sender.reactionTimes, now)
	r.broadcast(MsgDuoReaction, sender.DeviceID, r.seq, map[string]any{
		"reaction": req.Reaction, "text": strings.TrimSpace(req.Text), "sender_id": sender.DeviceID,
		"sender_name": sender.Nickname, "color_hex": sender.ColorHex, "sent_ts": now.UnixMilli(),
	}, "")
}

func (r *Room) restoreRevokedBoost(exclude string) {
	owner := r.boostOwner
	if owner == nil || (r.peers[owner.DeviceID] == owner && r.canControlTimelineLocked(owner.DeviceID)) {
		return
	}
	now := time.Now().UnixMilli()
	r.anchorPosMs = r.currentPositionLocked(now)
	r.anchorServerTS = now
	r.speed = r.speedBeforeBoost
	r.boostOwner, r.speedBeforeBoost = nil, 0
	r.seq++
	r.broadcast(MsgPlayState, "server", r.seq, PlayStatePayload{
		Action: "SPEED", PositionMs: r.anchorPosMs, Speed: r.speed, IsPlaying: r.isPlaying,
	}, exclude)
}

func (r *Room) sendCatchUp(peer *PeerConn, now int64) {
	target := max(now+250, r.anchorServerTS)
	r.sendDirect(peer, MsgPlayAt, "server", r.seq, PlayAtPayload{
		BaseSpeed:      r.speedBeforeBoost,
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
		BaseSpeed:      r.speedBeforeBoost,
		EpID:           r.media.EpID,
		PositionMs:     r.anchorPosMs,
		TargetServerTS: startAt,
		Speed:          r.speed,
	}
	for _, p := range readyTargets {
		p.awaitingVideo = false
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
		"space_name":     r.spaceName,
		"description":    r.description,
		"owner_id":       r.hostDeviceID,
		"presenter_id":   r.presenterID,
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
