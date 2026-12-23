package hub

import (
	"encoding/json"
	"strings"
)

type MsgType string

const (
	MsgPing               MsgType = "PING"
	MsgPong               MsgType = "PONG"
	MsgRoomSnapshot       MsgType = "ROOM_SNAPSHOT"
	MsgRosterUpdate       MsgType = "ROSTER_UPDATE"
	MsgRoomMode           MsgType = "ROOM_MODE"
	MsgRoomSettingsUpdate MsgType = "ROOM_SETTINGS_UPDATE"
	MsgTransferPresenter  MsgType = "TRANSFER_PRESENTER"
	MsgDuoReaction        MsgType = "DUO_REACTION"
	MsgRoomLock           MsgType = "ROOM_LOCK"
	MsgLoadMedia          MsgType = "LOAD_MEDIA"
	MsgComicProgress      MsgType = "COMIC_PROGRESS"
	MsgComicSyncState     MsgType = "COMIC_SYNC_STATE"
	MsgComicFollowMode    MsgType = "COMIC_FOLLOW_MODE"
	MsgComicPinBubble     MsgType = "COMIC_PIN_BUBBLE"
	MsgClientReady        MsgType = "CLIENT_READY"
	MsgBarrierStatus      MsgType = "BARRIER_STATUS"
	MsgForceStart         MsgType = "FORCE_START"
	MsgPlayAt             MsgType = "PLAY_AT"
	MsgPlayState          MsgType = "PLAY_STATE"
	MsgProgressTick       MsgType = "PROGRESS_TICK"
	MsgSyncTick           MsgType = "SYNC_TICK"
	MsgResyncMe           MsgType = "RESYNC_ME"
	MsgPeerStatus         MsgType = "PEER_STATUS"
	MsgChatBubble         MsgType = "CHAT_BUBBLE"
	MsgError              MsgType = "ERROR"
)

type SpaceKind string

const (
	SpaceKindDuoPrivate SpaceKind = "DUO_PRIVATE" // Strictly 2 members, auto-locks permanently upon pairing, persists shared progress
	SpaceKindPartyRoom  SpaceKind = "PARTY_ROOM"  // 2~N friends room, reusable invite code, host lock/unlock & moderation
)

type ControlMode string

const (
	ControlCoControl ControlMode = "CO_CONTROL"
	ControlHostOnly  ControlMode = "HOST_ONLY"
)

type Envelope struct {
	Type     MsgType         `json:"type"`
	SpaceID  string          `json:"space_id"`
	SenderID string          `json:"sender_id"`
	Seq      uint64          `json:"seq"`
	ServerTS int64           `json:"server_ts"`
	Payload  json.RawMessage `json:"payload"`
}

type MediaDescriptor struct {
	MediaType    string `json:"media_type,omitempty"`
	ComicID      string `json:"comic_id,omitempty"`
	ChapterTitle string `json:"chapter_title,omitempty"`
	ComicPosition
	PluginID        string `json:"plugin_id"`
	RepoURL         string `json:"repo_url"`
	MediaID         string `json:"media_id"`
	LineIndex       int    `json:"line_index"`
	EpID            string `json:"ep_id"`
	Title           string `json:"title"`
	EpisodeTitle    string `json:"episode_title,omitempty"`
	StartPositionMs int64  `json:"start_position_ms"`
}

func (m MediaDescriptor) hasLogicalIDs() bool {
	if m.MediaType == "comic" {
		return m.validComic()
	}
	if m.MediaType != "" && m.MediaType != "video" {
		return false
	}
	if !validDisplayText(m.Title) || !validDisplayText(m.EpisodeTitle) {
		return false
	}
	for _, id := range []string{m.PluginID, m.MediaID, m.EpID} {
		id = strings.TrimSpace(id)
		if id == "" || strings.Contains(id, "://") || strings.HasPrefix(id, "//") {
			return false
		}
	}
	return true
}

type ClientReadyPayload struct {
	EpID       string `json:"ep_id"`
	PositionMs int64  `json:"position_ms"`
}

type BarrierStatusPayload struct {
	EpID             string   `json:"ep_id"`
	ReadyNicknames   []string `json:"ready_nicknames"`
	WaitingNicknames []string `json:"waiting_nicknames"`
	ReadyCount       int      `json:"ready_count"`
	TargetCount      int      `json:"target_count"`
}

type PlayAtPayload struct {
	BaseSpeed      float64 `json:"base_speed,omitempty"`
	EpID           string  `json:"ep_id"`
	PositionMs     int64   `json:"position_ms"`
	TargetServerTS int64   `json:"target_server_ts"`
	Speed          float64 `json:"speed"`
}

type PlayStatePayload struct {
	Temporary     bool    `json:"temporary,omitempty"`
	BaseSpeed     float64 `json:"base_speed,omitempty"`
	Action        string  `json:"action"` // PLAY | PAUSE | SEEK | SPEED
	PositionMs    int64   `json:"position_ms"`
	IsPlaying     bool    `json:"is_playing"`
	Speed         float64 `json:"speed"`
	ActorNickname string  `json:"actor_nickname,omitempty"`
}

type ProgressTickPayload struct {
	PositionMs        int64   `json:"position_ms"`
	IsPlaying         bool    `json:"is_playing"`
	Speed             float64 `json:"speed"`
	ClientEstServerTS int64   `json:"client_est_server_ts"`
}

type SyncTickPayload struct {
	BaseSpeed      float64 `json:"base_speed,omitempty"`
	PositionMs     int64   `json:"position_ms"`
	Speed          float64 `json:"speed"`
	TimekeeperID   string  `json:"timekeeper_id"`
	AnchorServerTS int64   `json:"anchor_server_ts"`
}

type RoomModePayload struct {
	ControlMode  ControlMode `json:"control_mode"`
	HostDeviceID string      `json:"host_device_id"`
	OwnerID      string      `json:"owner_id"`
	PresenterID  string      `json:"presenter_id"`
	TimekeeperID string      `json:"timekeeper_id"`
}

type RoomLockPayload struct {
	IsLocked      bool   `json:"is_locked"`
	ActorNickname string `json:"actor_nickname,omitempty"`
}

type PeerStatusPayload struct {
	State  string `json:"state"` // ONLINE | BUFFERING | READY | BACKGROUND | DETACHED | OFFLINE
	Detail string `json:"detail,omitempty"`
}

type ChatBubblePayload struct {
	Kind           string `json:"kind"` // TEXT | EMOJI | POKE
	Content        string `json:"content"`
	SenderNickname string `json:"sender_nickname,omitempty"`
	ColorHex       string `json:"color_hex,omitempty"`
}

type Member struct {
	DeviceID string `json:"device_id"`
	Nickname string `json:"nickname"`
	ColorHex string `json:"color_hex"`
	Token    string `json:"token"`
	Role     string `json:"role"` // HOST | MEMBER
}

type MemberPresence struct {
	DeviceID string `json:"device_id"`
	Nickname string `json:"nickname"`
	ColorHex string `json:"color_hex"`
	Role     string `json:"role"`
	State    string `json:"state"`
	IsOnline bool   `json:"is_online"`
}

type RoomSnapshotPayload struct {
	MediaSeq     uint64           `json:"media_seq,omitempty"`
	BaseSpeed    float64          `json:"base_speed,omitempty"`
	Description  string           `json:"description,omitempty"`
	OwnerID      string           `json:"owner_id"`
	PresenterID  string           `json:"presenter_id"`
	PauseReason  string           `json:"pause_reason,omitempty"`
	Comic        bool             `json:"comic,omitempty"`
	ComicState   *ComicState      `json:"comic_state,omitempty"`
	SpaceKind    SpaceKind        `json:"space_kind"`
	SpaceName    string           `json:"space_name"`
	IsLocked     bool             `json:"is_locked"`
	ControlMode  ControlMode      `json:"control_mode"`
	HostDeviceID string           `json:"host_device_id"`
	TimekeeperID string           `json:"timekeeper_id"`
	Media        *MediaDescriptor `json:"media,omitempty"`
	PositionMs   int64            `json:"position_ms"`
	IsPlaying    bool             `json:"is_playing"`
	Speed        float64          `json:"speed"`
	IsBuffering  bool             `json:"is_buffering"`
	Members      []MemberPresence `json:"members"`
}

type Space struct {
	Description   string           `json:"description,omitempty"`
	PauseReason   string           `json:"pause_reason,omitempty"`
	SpaceID       string           `json:"space_id"`
	Kind          SpaceKind        `json:"kind"`
	SpaceName     string           `json:"space_name"`
	HostDeviceID  string           `json:"host_device_id"`
	ControlMode   ControlMode      `json:"control_mode"`
	IsLocked      bool             `json:"is_locked"`
	MaxMembers    int              `json:"max_members"`
	Members       []Member         `json:"members"`
	LastMedia     *MediaDescriptor `json:"last_media,omitempty"`
	LastPosMs     int64            `json:"last_pos_ms"`
	LastUpdatedTS int64            `json:"last_updated_ts"`
	CreatedAt     int64            `json:"created_at"`
}
