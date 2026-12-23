package hub

import (
	"encoding/json"
	"net/netip"
	"net/url"
	"regexp"
	"slices"
	"strconv"
	"strings"
	"unicode/utf8"
)

type ComicPosition struct {
	ChapterID     string  `json:"chapter_id"`
	PageIndex     int     `json:"page_index"`
	ViewportRatio float64 `json:"viewport_ratio"`
}

// Keep the V1 video wire shape, including zero values, on disk and on both transports.
func (m MediaDescriptor) MarshalJSON() ([]byte, error) {
	if m.MediaType == "comic" {
		return json.Marshal(struct {
			MediaType    string `json:"media_type"`
			PluginID     string `json:"plugin_id"`
			RepoURL      string `json:"repo_url"`
			MediaID      string `json:"media_id,omitempty"`
			ComicID      string `json:"comic_id,omitempty"`
			Title        string `json:"title,omitempty"`
			ChapterTitle string `json:"chapter_title,omitempty"`
			ComicPosition
		}{m.MediaType, m.PluginID, m.RepoURL, m.MediaID, m.ComicID, m.Title, m.ChapterTitle, m.ComicPosition})
	}
	return json.Marshal(struct {
		PluginID        string `json:"plugin_id"`
		RepoURL         string `json:"repo_url"`
		MediaID         string `json:"media_id"`
		LineIndex       int    `json:"line_index"`
		EpID            string `json:"ep_id"`
		Title           string `json:"title"`
		EpisodeTitle    string `json:"episode_title,omitempty"`
		StartPositionMs int64  `json:"start_position_ms"`
	}{m.PluginID, m.RepoURL, m.MediaID, m.LineIndex, m.EpID, m.Title, m.EpisodeTitle, m.StartPositionMs})
}

// Go accepts null for scalar fields and matches struct keys case-insensitively.
// Check exact keys and presence before decoding coordinates where zero is valid.
func validFields(fields map[string]json.RawMessage, required, optional string) bool {
	for _, name := range strings.Fields(required) {
		if fields[name] == nil {
			return false
		}
	}
	allowed := strings.Fields(required + " " + optional)
	for name, value := range fields {
		if string(value) == "null" || !slices.Contains(allowed, name) {
			return false
		}
	}
	return true
}

func parseMedia(raw json.RawMessage) (MediaDescriptor, bool) {
	var m MediaDescriptor
	var fields map[string]json.RawMessage
	if json.Unmarshal(raw, &fields) != nil || json.Unmarshal(raw, &m) != nil {
		return m, false
	}
	if m.MediaType == "comic" {
		if !validFields(fields, "media_type plugin_id repo_url chapter_id", "media_id comic_id title chapter_title page_index viewport_ratio") ||
			(fields["comic_id"] == nil) == (fields["media_id"] == nil) {
			return m, false
		}
	} else {
		// V1 clients may include extra transport fields. Discard them as before.
		for name, value := range fields {
			switch strings.ToLower(name) {
			case "comic_id", "chapter_id", "chapter_title", "page_index", "viewport_ratio":
				return m, false
			case "media_type":
				if name != "media_type" || string(value) != `"video"` {
					return m, false
				}
			}
		}
		m.MediaType = ""
	}
	return m, m.hasLogicalIDs()
}

const uriScheme = `(?:data|javascript|file|blob|https?|wss?):`

var comicKey = regexp.MustCompile(`^[\pL\pN_][\pL\pN_.:-]*$`)
var unsafeComicKey = regexp.MustCompile(`(?i)^` + uriScheme + `|www\.`)
var mediaFile = regexp.MustCompile(`(?i)\.(jpe?g|png|gif|webp|avif|bmp|svg|mp4|m3u8|webm|html?)(\b|$)`)
var linkText = regexp.MustCompile(`(?i)://|(?:^|[^a-z0-9_+-])(?:` + uriScheme + `|(?:www\.|//)\S)`)
var plainTextExclusions = regexp.MustCompile(`(?i)//|\\|www\.|<script`)

var repoIndex = regexp.MustCompile(`^https://(?:[^/@:?#\\\[\]%]+|\[[0-9A-Fa-f:.]+\])(?::[0-9]+)?/[^?#\\]*\.json$`)
var invalidRepo = regexp.MustCompile(`(?i)[\s\v\pZ\x{0085}\x{feff}]|/\.{1,2}/|%(?:[013-7][a-f0-9]|2[1-9a-f])`)

func displayName(name string) string {
	name = strings.TrimSpace(name)
	if name == "" || strings.Contains(name, "/") || plainTextExclusions.MatchString(name) || !validDisplayText(name) {
		return "伙伴"
	}
	return name
}

func validDisplayText(s string) bool {
	return !unsafeText.MatchString(s) && !linkText.MatchString(s)
}

func plainComicText(s string) bool {
	return !plainTextExclusions.MatchString(s) && !mediaFile.MatchString(s) && validDisplayText(s)
}

var unsafeText = regexp.MustCompile(`(?i)[\p{Cc}\x{2028}\x{2029}]|<[^>]*>|` +
	`(?:^|[^a-z0-9_])(?:(?:sig|signature|token|expires|x-amz-(?:signature|credential|security-token|expires)|` +
	`x-goog-(?:signature|credential|expires)|access[_-]token|api[_-]key)[\s\p{Z}\x{feff}]*=|` +
	`(?:authorization|cookie|referer|user-agent|headers|x-api-key|x-auth-token|x-token|api-key|x-access-token)[\s\p{Z}\x{feff}]*[:：])`)

func validRoomText(s string, limit int) bool {
	return utf8.RuneCountInString(strings.TrimSpace(s)) <= limit && plainComicText(s)
}

func defaultRoomName(kind SpaceKind, nickname string) string {
	suffix := " 的多人房"
	if kind == SpaceKindDuoPrivate {
		suffix = " 的情侣房"
	}
	if !validRoomText(nickname+suffix, 40) {
		nickname = "伙伴"
	}
	return nickname + suffix
}

func (m MediaDescriptor) validComic() bool {
	if (m.MediaID == "") == (m.ComicID == "") || m.PageIndex < 0 || m.ViewportRatio < 0 || m.ViewportRatio > 1 {
		return false
	}
	for _, id := range []string{m.PluginID, m.MediaID + m.ComicID, m.ChapterID} {
		// Colons and dots separate namespaces inside a key.
		if !comicKey.MatchString(id) || unsafeComicKey.MatchString(id) ||
			unsafeText.MatchString(id) || mediaFile.MatchString(id) {
			return false
		}
	}
	if !plainComicText(m.Title) || !plainComicText(m.ChapterTitle) {
		return false
	}
	if m.RepoURL == "local://custom" {
		return true
	}
	if !repoIndex.MatchString(m.RepoURL) || invalidRepo.MatchString(m.RepoURL) {
		return false
	}
	u, err := url.Parse(m.RepoURL)
	if err != nil || mediaFile.MatchString(u.Path) {
		return false
	}
	if strings.HasPrefix(u.Host, "[") {
		addr, err := netip.ParseAddr(u.Hostname())
		if err != nil || !addr.Is6() || addr.Zone() != "" {
			return false
		}
	}
	if port := u.Port(); port != "" {
		_, err = strconv.ParseUint(port, 10, 16)
	}
	return err == nil
}
