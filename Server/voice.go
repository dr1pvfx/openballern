package main

import (
	"encoding/json"
	"errors"
	"net/url"
	"os"
	"strconv"
	"strings"
	"time"

	"github.com/golang-jwt/jwt/v5"
)

const voiceRange = 50 // metres along the course

type voiceConfig struct {
	url, key string
	secret   []byte
}

func voiceFromEnv() (*voiceConfig, error) {
	raw, key, secret := os.Getenv("LIVEKIT_URL"), os.Getenv("LIVEKIT_API_KEY"), os.Getenv("LIVEKIT_API_SECRET")
	if raw == "" && key == "" && secret == "" {
		return nil, nil
	}
	u, err := url.Parse(raw)
	if err != nil || u.Hostname() == "" || u.User != nil || strings.ContainsAny(raw, "?#") ||
		(u.Path != "" && u.Path != "/") {
		return nil, errors.New("set LIVEKIT_URL to the public WSS origin")
	}
	if port := u.Port(); port != "" {
		if n, err := strconv.ParseUint(port, 10, 16); err != nil || n == 0 {
			return nil, errors.New("invalid LIVEKIT_URL port")
		}
	}
	local := u.Hostname() == "localhost" || u.Hostname() == "127.0.0.1" || u.Hostname() == "::1"
	if u.Scheme != "wss" && !(local && u.Scheme == "ws") {
		return nil, errors.New("LIVEKIT_URL requires WSS outside loopback")
	}
	if key == "" || secret == "" || (!local && len(secret) < 32) {
		return nil, errors.New("set LIVEKIT_API_KEY and LIVEKIT_API_SECRET with a secret of at least 32 bytes")
	}
	return &voiceConfig{strings.TrimSuffix(raw, "/"), key, []byte(secret)}, nil
}

func (p *peer) inVoice(now time.Time) bool {
	return p.voiceID != "" && p.previous.Voice && p.active(now) && now.Before(p.expires)
}

// Only the hub may issue a ticket, after the socket has passed room
// authorization and the tick has been applied to the current connection.
// The random room name dies with this world/code's last ride socket.
func (v *voiceConfig) offer(r *room, p *peer, now time.Time) {
	if !p.inVoice(now) || !p.voiceBudget.take(now, 2, 0.2) {
		return
	}
	if r.voiceRoom == "" {
		r.voiceRoom = randomID(16)
	}
	// https://docs.livekit.io/frontends/reference/tokens-grants/
	claims := jwt.MapClaims{
		"iss": v.key, "sub": p.voiceID, "iat": now.Unix(), "nbf": now.Unix(),
		"exp": min(now.Add(2*time.Minute).Unix(), p.expires.Unix()),
		"video": map[string]any{
			"roomJoin": true, "room": r.voiceRoom,
			"canPublish": true, "canSubscribe": true, "canPublishData": false,
			"canPublishSources": []string{"microphone", "camera"},
		},
	}
	token, err := jwt.NewWithClaims(jwt.SigningMethodHS256, claims).SignedString(v.secret)
	if err != nil {
		return
	}
	notice, _ := json.Marshal(map[string]string{
		"type": "voice", "url": v.url, "identity": p.voiceID, "token": token,
	})
	select {
	case p.notices <- notice:
	default: // The client can retry without delaying ride snapshots.
	}
}
