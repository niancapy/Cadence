package hub

import (
	"crypto/rand"
	"encoding/hex"
	"encoding/json"
	"errors"
	"fmt"
	"maps"
	"math/big"
	"os"
	"path/filepath"
	"slices"
	"strings"
	"sync"
	"time"
)

var ErrInvalidControlMode = errors.New("invalid control_mode for space kind")
var ErrInvalidRoomText = errors.New("房间名或描述含非法内容或超长")
var ErrInvalidDeviceID = errors.New("invalid device_id")
var ErrUnauthorized = errors.New("无效的成员凭证")
var ErrComicRequired = errors.New("COMIC_CAPABILITY_REQUIRED: 漫画共读需要升级客户端")

var memberPalette = []string{
	"#60A5FA", // Sky Blue
	"#F472B6", // Rose Pink
	"#34D399", // Emerald
	"#FBBF24", // Amber
	"#A78BFA", // Violet
	"#FB7185", // Coral
	"#38BDF8", // Cyan
	"#4ADE80", // Green
}

type InviteTicket struct {
	Code      string    `json:"code"`
	SpaceID   string    `json:"space_id"`
	ExpiresAt time.Time `json:"expires_at"`
}

type SpaceStore struct {
	mu       sync.RWMutex
	filePath string
	spaces   map[string]*Space
	invites  map[string]*InviteTicket
}

func NewSpaceStore(dataDir string) (*SpaceStore, error) {
	if err := os.MkdirAll(dataDir, 0o755); err != nil {
		return nil, err
	}
	s := &SpaceStore{
		filePath: filepath.Join(dataDir, "spaces.json"),
		spaces:   make(map[string]*Space),
		invites:  make(map[string]*InviteTicket),
	}
	if err := s.load(); err != nil && !errors.Is(err, os.ErrNotExist) {
		return nil, err
	}
	return s, nil
}

func (s *SpaceStore) CreateSpace(kind SpaceKind, mode ControlMode, deviceID, nickname, spaceName string, maxMembers, ttlMinutes int) (*Space, *Member, string, time.Time, error) {
	return s.CreateSpaceWithDescription(kind, mode, deviceID, nickname, spaceName, "", maxMembers, ttlMinutes)
}

func (s *SpaceStore) CreateSpaceWithDescription(kind SpaceKind, mode ControlMode, deviceID, nickname, spaceName, description string, maxMembers, ttlMinutes int) (*Space, *Member, string, time.Time, error) {
	if !validDeviceID(deviceID) {
		return nil, nil, "", time.Time{}, ErrInvalidDeviceID
	}
	nickname = displayName(nickname)
	s.mu.Lock()
	defer s.mu.Unlock()

	s.pruneExpiredInvitesLocked()

	if kind != SpaceKindDuoPrivate && kind != SpaceKindPartyRoom {
		if maxMembers == 2 {
			kind = SpaceKindDuoPrivate
		} else {
			kind = SpaceKindPartyRoom
		}
	}

	if !validControlMode(kind, mode) {
		return nil, nil, "", time.Time{}, ErrInvalidControlMode
	}
	if !validRoomText(spaceName, 40) || !validRoomText(description, 160) {
		return nil, nil, "", time.Time{}, ErrInvalidRoomText
	}
	spaceName = strings.TrimSpace(spaceName)
	if spaceName == "" {
		spaceName = defaultRoomName(kind, nickname)
	}

	if kind == SpaceKindDuoPrivate {
		maxMembers = 2
		if ttlMinutes <= 0 {
			ttlMinutes = 1440 // 24h pairing window until partner binds
		}
	} else {
		if maxMembers < 2 {
			maxMembers = 8
		}
		if maxMembers > 24 {
			maxMembers = 24
		}
		if ttlMinutes <= 0 {
			ttlMinutes = 120
		}
	}

	rawID, err := randomHex(6)
	if err != nil {
		return nil, nil, "", time.Time{}, err
	}
	hostToken, err := randomHex(16)
	if err != nil {
		return nil, nil, "", time.Time{}, err
	}

	host := Member{
		DeviceID: deviceID,
		Nickname: nickname,
		ColorHex: memberPalette[0],
		Token:    hostToken,
		Role:     "HOST",
	}

	prefix := "pty_"
	if kind == SpaceKindDuoPrivate {
		prefix = "duo_"
	}

	sp := &Space{
		SpaceID:      prefix + rawID,
		Kind:         kind,
		SpaceName:    spaceName,
		Description:  strings.TrimSpace(description),
		HostDeviceID: deviceID,
		ControlMode:  mode,
		IsLocked:     false,
		MaxMembers:   maxMembers,
		Members:      []Member{host},
		CreatedAt:    time.Now().UnixMilli(),
	}
	code, exp, err := s.issueInviteLocked(sp.SpaceID, ttlMinutes)
	if err != nil {
		return nil, nil, "", time.Time{}, err
	}
	if err := s.saveLocked(sp); err != nil {
		delete(s.invites, code)
		return nil, nil, "", time.Time{}, err
	}
	return sp.snapshot(), &host, code, exp, nil
}

func (s *SpaceStore) CreateInviteForSpace(spaceID, deviceID, token string, ttlMinutes int) (string, time.Time, error) {
	s.mu.Lock()
	defer s.mu.Unlock()

	s.pruneExpiredInvitesLocked()
	sp, ok := s.spaces[spaceID]
	if !ok {
		return "", time.Time{}, errors.New("空间不存在")
	}
	if sp.authenticate(deviceID, token) == nil {
		return "", time.Time{}, errors.New("无权限生成邀请码")
	}
	if sp.Kind == SpaceKindDuoPrivate && len(sp.Members) >= 2 {
		return "", time.Time{}, errors.New("私密双人空间已绑定满 2 人并永久锁定，不可邀请第 3 人")
	}
	if sp.IsLocked {
		return "", time.Time{}, errors.New("当前房间已上锁，请先由房主解锁后再邀请新成员")
	}
	if ttlMinutes <= 0 {
		ttlMinutes = 60
	}
	return s.issueInviteLocked(spaceID, ttlMinutes)
}

func (s *SpaceStore) JoinByCode(code, deviceID, nickname string) (*Space, *Member, error) {
	return s.JoinWithCapability(code, deviceID, nickname, false)
}

func (s *SpaceStore) JoinWithCapability(code, deviceID, nickname string, comic bool) (*Space, *Member, error) {
	if !validDeviceID(deviceID) {
		return nil, nil, ErrInvalidDeviceID
	}
	nickname = displayName(nickname)
	s.mu.Lock()
	defer s.mu.Unlock()

	s.pruneExpiredInvitesLocked()
	ticket, ok := s.invites[code]
	if !ok || time.Now().After(ticket.ExpiresAt) {
		delete(s.invites, code)
		return nil, nil, errors.New("邀请码无效或已过期")
	}

	sp, ok := s.spaces[ticket.SpaceID]
	if !ok {
		return nil, nil, errors.New("目标房间不存在")
	}
	if !comic && sp.LastMedia != nil && sp.LastMedia.MediaType == "comic" {
		return nil, nil, ErrComicRequired
	}

	// An invite admits a new device. Only the original token authenticates a reconnect.
	for _, m := range sp.Members {
		if m.DeviceID == deviceID {
			return nil, nil, errors.New("设备已绑定，请使用原凭证重连")
		}
	}

	if sp.IsLocked {
		return nil, nil, errors.New("该房间已被锁定，无法加入新设备")
	}
	if len(sp.Members) >= sp.MaxMembers {
		return nil, nil, fmt.Errorf("房间人数已满 (%d/%d)", len(sp.Members), sp.MaxMembers)
	}

	tok, err := randomHex(16)
	if err != nil {
		return nil, nil, err
	}
	color := memberPalette[len(sp.Members)%len(memberPalette)]
	newMember := Member{
		DeviceID: deviceID,
		Nickname: nickname,
		ColorHex: color,
		Token:    tok,
		Role:     "MEMBER",
	}
	next := *sp
	next.Members = append(slices.Clone(sp.Members), newMember)
	if next.Kind == SpaceKindDuoPrivate {
		next.IsLocked = true
	}
	if err := s.saveLocked(&next); err != nil {
		return nil, nil, err
	}
	if next.Kind == SpaceKindDuoPrivate {
		for key, t := range s.invites {
			if t.SpaceID == next.SpaceID {
				delete(s.invites, key)
			}
		}
	}
	return next.snapshot(), &newMember, nil
}

func (s *SpaceStore) SetRoomLocked(spaceID string, locked bool) error {
	s.mu.Lock()
	defer s.mu.Unlock()
	sp, ok := s.spaces[spaceID]
	if !ok {
		return errors.New("space not found")
	}
	if sp.Kind == SpaceKindDuoPrivate && len(sp.Members) >= 2 && !locked {
		return errors.New("私密双人空间满员后不可解除人数锁定")
	}
	next := *sp
	next.IsLocked = locked
	return s.saveLocked(&next)
}

func validDeviceID(id string) bool {
	return strings.TrimSpace(id) != "" && !plainTextExclusions.MatchString(id) && validDisplayText(id)
}

func validControlMode(kind SpaceKind, mode ControlMode) bool {
	return mode == ControlCoControl || (kind == SpaceKindPartyRoom && mode == ControlHostOnly)
}

func (s *SpaceStore) UpdateRoomSettings(spaceID, name, description string, mode ControlMode) error {
	s.mu.Lock()
	defer s.mu.Unlock()
	sp, ok := s.spaces[spaceID]
	if !ok {
		return errors.New("space not found")
	}
	if !validControlMode(sp.Kind, mode) {
		return ErrInvalidControlMode
	}
	if strings.TrimSpace(name) == "" || !validRoomText(name, 40) || !validRoomText(description, 160) {
		return ErrInvalidRoomText
	}
	next := *sp
	next.SpaceName = strings.TrimSpace(name)
	next.Description = strings.TrimSpace(description)
	next.ControlMode = mode
	return s.saveLocked(&next)
}

func (s *SpaceStore) RemovePartyMember(spaceID, deviceID, token string) (bool, error) {
	s.mu.Lock()
	defer s.mu.Unlock()
	sp := s.spaces[spaceID]
	if sp == nil || sp.authenticate(deviceID, token) == nil {
		return false, ErrUnauthorized
	}
	if sp.Kind != SpaceKindPartyRoom || deviceID == sp.HostDeviceID {
		return false, nil
	}
	next := *sp
	next.Members = slices.DeleteFunc(slices.Clone(sp.Members), func(m Member) bool { return m.DeviceID == deviceID })
	if err := s.saveLocked(&next); err != nil {
		return false, err
	}
	return true, nil
}

// Comic bookmarks live in the descriptor itself.
func (s *SpaceStore) SaveWatchProgress(spaceID string, media *MediaDescriptor, posMs int64) error {
	return s.saveProgress(spaceID, media, posMs, "")
}

func (s *SpaceStore) saveProgress(spaceID string, media *MediaDescriptor, posMs int64, pauseReason string) error {
	if media == nil {
		return nil
	}
	s.mu.Lock()
	defer s.mu.Unlock()
	sp, ok := s.spaces[spaceID]
	if !ok {
		return errors.New("space not found")
	}
	cp := *media
	if cp.MediaType == "comic" {
		posMs = 0
	}
	cp.StartPositionMs = posMs
	next := *sp
	next.LastMedia = &cp
	next.LastPosMs = posMs
	next.PauseReason = pauseReason
	next.LastUpdatedTS = time.Now().UnixMilli()
	return s.saveLocked(&next)
}

func (s *SpaceStore) ValidateMember(spaceID, deviceID, token string) (*Space, *Member, bool) {
	s.mu.RLock()
	defer s.mu.RUnlock()
	sp, ok := s.spaces[spaceID]
	if !ok {
		return nil, nil, false
	}
	member := sp.authenticate(deviceID, token)
	if member == nil {
		return nil, nil, false
	}
	return sp.snapshot(), member, true
}

func (s *SpaceStore) GetSpaceSnapshot(spaceID string) (*Space, bool) {
	s.mu.RLock()
	defer s.mu.RUnlock()
	sp, ok := s.spaces[spaceID]
	if !ok {
		return nil, false
	}
	return sp.snapshot(), true
}

func (sp *Space) snapshot() *Space {
	cp := *sp
	cp.Members = slices.Clone(sp.Members)
	if !validRoomText(cp.SpaceName, 40) || strings.TrimSpace(cp.SpaceName) == "" {
		cp.SpaceName = defaultRoomName(cp.Kind, "伙伴")
	}
	if !validRoomText(cp.Description, 160) {
		cp.Description = ""
	}
	if sp.LastMedia != nil {
		// Older plugins used stream URLs as episode IDs. Keep them out of REST and WS responses.
		if !sp.LastMedia.hasLogicalIDs() {
			cp.LastMedia = nil
			cp.LastPosMs = 0
			cp.PauseReason = ""
			return &cp
		}
		media := *sp.LastMedia
		if media.MediaType == "comic" {
			cp.LastPosMs = 0
		}
		cp.LastMedia = &media
	}
	return &cp
}

func (sp *Space) authenticate(deviceID, token string) *Member {
	if strings.TrimSpace(deviceID) == "" || token == "" {
		return nil
	}
	for _, m := range sp.Members {
		if m.DeviceID == deviceID && m.Token == token {
			return &m
		}
	}
	return nil
}

func (s *SpaceStore) issueInviteLocked(spaceID string, ttlMinutes int) (string, time.Time, error) {
	for attempt := 0; attempt < 10; attempt++ {
		code, err := randomDigits(6)
		if err != nil {
			return "", time.Time{}, err
		}
		if _, exists := s.invites[code]; !exists {
			exp := time.Now().Add(time.Duration(ttlMinutes) * time.Minute)
			s.invites[code] = &InviteTicket{
				Code:      code,
				SpaceID:   spaceID,
				ExpiresAt: exp,
			}
			return code, exp, nil
		}
	}
	return "", time.Time{}, errors.New("failed to allocate unique invite code")
}

func (s *SpaceStore) pruneExpiredInvitesLocked() {
	now := time.Now()
	for k, v := range s.invites {
		if now.After(v.ExpiresAt) {
			delete(s.invites, k)
		}
	}
}

// Older clients allowed angle brackets in display text. Keep coordinates strict.
func storedDisplayText(text string, valid func(string) bool) string {
	if valid(text) {
		return text
	}
	text = strings.ReplaceAll(strings.ReplaceAll(text, "<", "＜"), ">", "＞")
	if !valid(text) {
		return ""
	}
	return text
}

func (s *SpaceStore) load() error {
	raw, err := os.ReadFile(s.filePath)
	if err != nil {
		return err
	}
	if err := json.Unmarshal(raw, &s.spaces); err != nil {
		return err
	}
	if s.spaces == nil {
		return errors.New("invalid spaces.json: expected a space map")
	}
	for _, sp := range s.spaces {
		if sp == nil {
			return errors.New("invalid spaces.json: expected a space")
		}
		sp.SpaceName = storedDisplayText(sp.SpaceName, plainComicText)
		sp.Description = storedDisplayText(sp.Description, plainComicText)
		for i := range sp.Members {
			sp.Members[i].Nickname = displayName(sp.Members[i].Nickname)
		}
		if sp.LastMedia != nil {
			media := *sp.LastMedia
			if media.MediaType == "comic" {
				media.Title = storedDisplayText(media.Title, plainComicText)
				media.ChapterTitle = storedDisplayText(media.ChapterTitle, plainComicText)
			} else {
				media.Title = storedDisplayText(media.Title, validDisplayText)
				media.EpisodeTitle = storedDisplayText(media.EpisodeTitle, validDisplayText)
			}
			sp.LastMedia = &media
		}
		if sp.Kind == "" {
			sp.Kind = SpaceKindPartyRoom
		}
		if sp.ControlMode == "" {
			sp.ControlMode = ControlCoControl
		}
	}
	return nil
}

func (s *SpaceStore) saveLocked(next *Space) error {
	spaces := maps.Clone(s.spaces)
	spaces[next.SpaceID] = next
	raw, err := json.MarshalIndent(spaces, "", "  ")
	if err != nil {
		return err
	}
	tmp := s.filePath + ".tmp"
	if err := os.WriteFile(tmp, raw, 0o600); err != nil {
		return err
	}
	if err := os.Rename(tmp, s.filePath); err != nil {
		return err
	}
	s.spaces = spaces
	return nil
}

func randomDigits(length int) (string, error) {
	max := big.NewInt(1)
	for i := 0; i < length; i++ {
		max.Mul(max, big.NewInt(10))
	}
	n, err := rand.Int(rand.Reader, max)
	if err != nil {
		return "", err
	}
	return fmt.Sprintf("%0*d", length, n.Int64()), nil
}

func randomHex(bytesLen int) (string, error) {
	b := make([]byte, bytesLen)
	if _, err := rand.Read(b); err != nil {
		return "", err
	}
	return hex.EncodeToString(b), nil
}
