package hub

import (
	"encoding/json"
	"slices"
	"strings"
	"time"
	"unicode/utf8"
)

type ComicMember struct {
	DeviceID string `json:"device_id"`
	Mode     string `json:"mode"`
	ComicPosition
}

type comicMode struct {
	MediaSeq uint64 `json:"media_seq"`
	Mode     string `json:"mode"`
	LeaderID string `json:"leader_id"`
}

type ComicState struct {
	comicMode
	Anchor  ComicPosition `json:"anchor"`
	Members []ComicMember `json:"members"`
	Pins    []comicPin    `json:"pins,omitempty"`
}

type comicPin struct {
	MediaSeq    uint64  `json:"media_seq"`
	ChapterID   string  `json:"chapter_id"`
	PageIndex   int     `json:"page_index"`
	NormX       float64 `json:"norm_x"`
	NormY       float64 `json:"norm_y"`
	Text        string  `json:"text"`
	SenderID    string  `json:"sender_id"`
	SenderName  string  `json:"sender_name"`
	RemainingMs int64   `json:"remaining_ms,omitempty"`
	created     time.Time
}

type comicSession struct {
	comicMode
	designated bool
	changedAt  uint64
	pins       []comicPin
}

type comicReader struct {
	mode         string
	position     ComicPosition
	lastProgress time.Time
	timer        *time.Timer
	pending      Envelope
}

func (c *comicReader) cancelProgress() {
	if c.timer != nil {
		c.timer.Stop()
		c.timer = nil
		c.pending = Envelope{}
	}
}

// All comic transitions, including timer callbacks, run under Room.mu.
func (r *Room) startComic(sender string) {
	c := &comicSession{comicMode: comicMode{MediaSeq: r.seq, Mode: "FREE_READ"}, changedAt: r.seq}
	if r.comic != nil {
		c.Mode = r.comic.Mode
		c.LeaderID = r.comic.LeaderID
		c.designated = r.comic.designated
	} else if r.spaceKind == SpaceKindDuoPrivate {
		c.Mode = "VIEWPORT_FOLLOW"
		c.LeaderID = sender
	}
	crossMedia := r.comic == nil
	r.comic = c
	for _, p := range r.peers {
		if p.State == "BUFFERING" || p.State == "READY" || (crossMedia && p.State == "DETACHED") {
			p.State = "ONLINE"
		}
		r.initReader(p)
	}
	r.electLeader()
}

func (r *Room) initReader(p *PeerConn) {
	p.reader.position = r.media.ComicPosition
	p.reader.mode = "FOLLOWING"
	if r.comic.Mode == "FREE_READ" {
		p.reader.mode = "FREE_READ"
	}
}

func (r *Room) activeReader(id string) bool {
	p := r.peers[id]
	return p != nil && p.State == "ONLINE"
}

func (r *Room) canDesignateComicLeaderLocked(id string) bool {
	return r.spaceKind == SpaceKindDuoPrivate || r.isOwnerOrPresenter(id)
}

func (r *Room) followPresenter(previous string) bool {
	if previous != r.presenterID && r.comic.LeaderID == previous && r.activeReader(r.presenterID) {
		r.comic.designated = false
	}
	return r.electLeader()
}

func (r *Room) electLeader() bool {
	c := r.comic
	if (r.spaceKind == SpaceKindDuoPrivate || c.designated) && r.activeReader(c.LeaderID) {
		return false
	}
	next := ""
	if r.activeReader(r.presenterID) {
		next = r.presenterID
	} else if r.activeReader(r.hostDeviceID) {
		next = r.hostDeviceID
	} else if r.spaceKind == SpaceKindDuoPrivate {
		for _, id := range r.peerOrder {
			if r.activeReader(id) {
				next = id
				break
			}
		}
	}
	if next == c.LeaderID {
		return false
	}
	c.LeaderID = next
	c.designated = false
	c.changedAt = r.seq + 1
	if next != "" {
		r.peers[next].reader.cancelProgress()
		r.peers[next].reader.position = r.media.ComicPosition
	}
	return true
}

func (c *comicSession) expirePins(now time.Time) {
	c.pins = slices.DeleteFunc(c.pins, func(pin comicPin) bool { return now.Sub(pin.created) >= 10*time.Second })
}

func (r *Room) comicState(snapshot bool) *ComicState {
	state := &ComicState{comicMode: r.comic.comicMode, Anchor: r.media.ComicPosition}
	for _, id := range r.peerOrder {
		p := r.peers[id]
		mode := p.reader.mode
		if p.State != "ONLINE" {
			mode = "DETACHED"
		}
		state.Members = append(state.Members, ComicMember{id, mode, p.reader.position})
	}
	if snapshot {
		now := time.Now()
		r.comic.expirePins(now)
		for _, pin := range r.comic.pins {
			pin.RemainingMs = 10000 - now.Sub(pin.created).Milliseconds()
			state.Pins = append(state.Pins, pin)
		}
	}
	return state
}

func (r *Room) broadcastComicState(exclude string) {
	r.seq++
	r.broadcast(MsgComicSyncState, "server", r.seq, r.comicState(false), exclude)
}

func (r *Room) handleComic(p *PeerConn, env Envelope) {
	if !p.Comic || r.comic == nil || env.Type == MsgComicSyncState {
		r.sendError(p, "当前不接受此共读消息")
		return
	}
	var fields map[string]json.RawMessage
	var seq uint64
	if json.Unmarshal(env.Payload, &fields) != nil || json.Unmarshal(fields["media_seq"], &seq) != nil || seq != r.comic.MediaSeq {
		r.sendError(p, "漫画代次已失效，请重新同步")
		return
	}
	if env.Type == MsgComicFollowMode {
		var req comicMode
		if !validFields(fields, "media_seq mode", "leader_id") || json.Unmarshal(env.Payload, &req) != nil {
			r.sendError(p, "无效的领读设置")
			return
		}
		r.changeFollowMode(p, req)
		return
	}
	if p.State != "ONLINE" {
		r.sendError(p, "请先归队再参与共读")
		return
	}
	if env.Type == MsgComicPinBubble {
		var pin comicPin
		if !validFields(fields, "media_seq chapter_id page_index norm_x norm_y text", "") || json.Unmarshal(env.Payload, &pin) != nil {
			r.sendError(p, "无效的分镜气泡")
			return
		}
		r.pinBubble(p, pin)
		return
	}
	var pos ComicPosition
	if !validFields(fields, "media_seq chapter_id page_index viewport_ratio", "") || json.Unmarshal(env.Payload, &pos) != nil ||
		pos.ChapterID != r.media.ChapterID || pos.PageIndex < 0 || pos.ViewportRatio < 0 || pos.ViewportRatio > 1 {
		r.sendError(p, "无效的漫画位置")
		return
	}
	r.reportProgress(p, env, pos)
}

func (r *Room) changeFollowMode(p *PeerConn, req comicMode) {
	c := r.comic
	switch {
	case req.Mode == "DETACHED":
		p.State = "DETACHED"
		p.reader.cancelProgress()
		r.electLeader()
	case req.Mode == "FOLLOWING" || (req.Mode == "FREE_READ" && req.LeaderID == ""):
		if p.State == "BACKGROUND" || (req.LeaderID != "" && req.LeaderID != c.LeaderID) {
			r.sendError(p, "请确认当前领读者")
			return
		}
		p.reader.cancelProgress()
		p.State = "ONLINE"
		p.reader.mode = req.Mode
		if req.Mode == "FOLLOWING" {
			p.reader.position = r.media.ComicPosition
		}
		r.electLeader()
	case req.Mode == "VIEWPORT_FOLLOW" || req.Mode == "FREE_READ":
		if p.State != "ONLINE" || !r.canDesignateComicLeaderLocked(p.DeviceID) || !r.activeReader(req.LeaderID) {
			r.sendError(p, "请由房主或主持人指定在线领读者")
			return
		}
		c.comicMode = req
		c.designated = true
		c.changedAt = r.seq + 2
		for _, peer := range r.peers {
			peer.reader.cancelProgress()
			r.initReader(peer)
		}
	default:
		r.sendError(p, "无效的共读模式")
		return
	}
	if req.Mode != "FREE_READ" || req.LeaderID != "" {
		req.LeaderID = c.LeaderID
	}
	r.seq++
	r.broadcast(MsgComicFollowMode, p.DeviceID, r.seq, req, "")
	r.broadcastComicState("")
	r.broadcastRoster()
}

func (r *Room) reportProgress(p *PeerConn, env Envelope, pos ComicPosition) {
	c := r.comic
	reader := &p.reader
	duoFollow := r.spaceKind == SpaceKindDuoPrivate && c.Mode == "VIEWPORT_FOLLOW" && reader.mode == "FOLLOWING"
	if duoFollow && (env.Seq < c.changedAt || env.Seq > r.seq) {
		r.sendError(p, "领读已变更，请按最新状态同步")
		r.sendDirect(p, MsgComicSyncState, "server", r.seq, r.comicState(false))
		return
	}
	if wait := 150*time.Millisecond - time.Since(reader.lastProgress); wait > 0 {
		reader.pending = env
		if reader.timer == nil {
			var timer *time.Timer
			timer = time.AfterFunc(wait, func() {
				r.mu.Lock()
				defer r.mu.Unlock()
				if reader.timer != timer {
					return
				}
				pending := reader.pending
				reader.pending = Envelope{}
				reader.timer = nil
				r.handleComic(p, pending)
			})
			reader.timer = timer
		}
		return
	}
	reader.cancelProgress()
	if p.DeviceID == c.LeaderID || duoFollow {
		if pos != r.media.ComicPosition {
			next := *r.media
			next.ComicPosition = pos
			if err := r.store.SaveWatchProgress(r.SpaceID, &next, 0); err != nil {
				r.storageError(p, err)
				r.sendDirect(p, MsgComicSyncState, "server", r.seq, r.comicState(false))
				return
			}
			r.media = &next
		}
		if p.DeviceID != c.LeaderID {
			c.LeaderID = p.DeviceID
			c.changedAt = r.seq + 1
		}
	} else if reader.mode == "FOLLOWING" {
		p.State = "DETACHED"
		r.broadcastRoster()
	}
	reader.position = pos
	reader.lastProgress = time.Now()
	r.broadcastComicState("")
}

func (r *Room) pinBubble(p *PeerConn, pin comicPin) {
	pin.Text = strings.TrimSpace(pin.Text)
	if pin.ChapterID != r.media.ChapterID || pin.PageIndex < 0 || pin.NormX < 0 || pin.NormX > 1 || pin.NormY < 0 || pin.NormY > 1 ||
		pin.Text == "" || utf8.RuneCountInString(pin.Text) > 120 || !plainComicText(pin.Text) {
		r.sendError(p, "无效的分镜坐标或气泡文字")
		return
	}
	now := time.Now()
	recent := slices.DeleteFunc(p.pinTimes, func(t time.Time) bool { return now.Sub(t) >= time.Second })
	if len(recent) >= 3 {
		r.sendError(p, "分镜气泡每秒最多三条")
		return
	}
	p.pinTimes = append(recent, now)
	pin.SenderID = p.DeviceID
	pin.SenderName = displayName(p.Nickname)
	pin.created = now
	r.comic.expirePins(now)
	r.comic.pins = append(r.comic.pins, pin)
	r.seq++
	r.broadcast(MsgComicPinBubble, p.DeviceID, r.seq, pin, "")
}
