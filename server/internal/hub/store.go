package hub

import (
	"crypto/rand"
	"encoding/hex"
	"encoding/json"
	"errors"
	"fmt"
	"math/big"
	"os"
	"path/filepath"
	"sync"
	"time"
)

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
	_ = s.load()
	return s, nil
}

func (s *SpaceStore) CreateSpace(kind SpaceKind, deviceID, nickname, spaceName string, maxMembers, ttlMinutes int) (*Space, *Member, string, time.Time, error) {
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

	if kind == SpaceKindDuoPrivate {
		maxMembers = 2
		if spaceName == "" {
			spaceName = nickname + " 的私密双人空间"
		}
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
		if spaceName == "" {
			spaceName = nickname + " 的好友放映厅"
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
		HostDeviceID: deviceID,
		ControlMode:  ControlCoControl,
		IsLocked:     false,
		MaxMembers:   maxMembers,
		Members:      []Member{host},
		CreatedAt:    time.Now().UnixMilli(),
	}
	s.spaces[sp.SpaceID] = sp

	code, exp, err := s.issueInviteLocked(sp.SpaceID, ttlMinutes)
	if err != nil {
		return nil, nil, "", time.Time{}, err
	}
	if err := s.saveLocked(); err != nil {
		return nil, nil, "", time.Time{}, err
	}
	return sp, &host, code, exp, nil
}

func (s *SpaceStore) CreateInviteForSpace(spaceID, deviceID, token string, ttlMinutes int) (string, time.Time, error) {
	s.mu.Lock()
	defer s.mu.Unlock()

	s.pruneExpiredInvitesLocked()
	sp, ok := s.spaces[spaceID]
	if !ok {
		return "", time.Time{}, errors.New("空间不存在")
	}
	if !hasValidMemberToken(sp, deviceID, token) {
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

	// Allow existing bound member to rejoin idempotently even if room is locked
	for i := range sp.Members {
		if sp.Members[i].DeviceID == deviceID {
			if nickname != "" {
				sp.Members[i].Nickname = nickname
			}
			_ = s.saveLocked()
			m := sp.Members[i]
			return sp, &m, nil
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
	sp.Members = append(sp.Members, newMember)

	// CRITICAL PRIVACY GUARANTEE: Once the 2nd person binds a DUO_PRIVATE space,
	// immediately burn the invite code and permanently lock the space against any 3rd person!
	if sp.Kind == SpaceKindDuoPrivate && len(sp.Members) >= 2 {
		sp.IsLocked = true
		delete(s.invites, code)
	}

	if err := s.saveLocked(); err != nil {
		return nil, nil, err
	}
	return sp, &newMember, nil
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
	sp.IsLocked = locked
	return s.saveLocked()
}

func (s *SpaceStore) UpdateControlMode(spaceID string, mode ControlMode) {
	s.mu.Lock()
	defer s.mu.Unlock()
	if sp, ok := s.spaces[spaceID]; ok {
		sp.ControlMode = mode
		_ = s.saveLocked()
	}
}

// SaveWatchProgress persists the latest episode & position so Private Duo / persistent groups can resume days later.
func (s *SpaceStore) SaveWatchProgress(spaceID string, media *MediaDescriptor, posMs int64) {
	if media == nil {
		return
	}
	s.mu.Lock()
	defer s.mu.Unlock()
	sp, ok := s.spaces[spaceID]
	if !ok {
		return
	}
	cp := *media
	cp.StartPositionMs = posMs
	sp.LastMedia = &cp
	sp.LastPosMs = posMs
	sp.LastUpdatedTS = time.Now().UnixMilli()
	_ = s.saveLocked()
}

func (s *SpaceStore) ValidateMember(spaceID, deviceID, token string) (*Space, *Member, bool) {
	s.mu.RLock()
	defer s.mu.RUnlock()
	sp, ok := s.spaces[spaceID]
	if !ok {
		return nil, nil, false
	}
	for i := range sp.Members {
		if sp.Members[i].DeviceID == deviceID && sp.Members[i].Token == token {
			cp := *sp
			cp.Members = append([]Member(nil), sp.Members...)
			m := sp.Members[i]
			return &cp, &m, true
		}
	}
	return nil, nil, false
}

func (s *SpaceStore) GetSpaceSnapshot(spaceID string) (*Space, bool) {
	s.mu.RLock()
	defer s.mu.RUnlock()
	sp, ok := s.spaces[spaceID]
	if !ok {
		return nil, false
	}
	cp := *sp
	cp.Members = append([]Member(nil), sp.Members...)
	return &cp, true
}

func hasValidMemberToken(sp *Space, deviceID, token string) bool {
	for _, m := range sp.Members {
		if m.DeviceID == deviceID && m.Token == token {
			return true
		}
	}
	return false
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

func (s *SpaceStore) load() error {
	raw, err := os.ReadFile(s.filePath)
	if err != nil {
		return err
	}
	return json.Unmarshal(raw, &s.spaces)
}

func (s *SpaceStore) saveLocked() error {
	raw, err := json.MarshalIndent(s.spaces, "", "  ")
	if err != nil {
		return err
	}
	tmp := s.filePath + ".tmp"
	if err := os.WriteFile(tmp, raw, 0o600); err != nil {
		return err
	}
	return os.Rename(tmp, s.filePath)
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
