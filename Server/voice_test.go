package main

import (
	"context"
	"encoding/json"
	"reflect"
	"strings"
	"testing"
	"time"

	"github.com/coder/websocket/wsjson"
	"github.com/golang-jwt/jwt/v5"
)

func testVoiceConfig() *voiceConfig {
	return &voiceConfig{"wss://media.example.org", "test", []byte(randomID(32))}
}

func TestVoiceConfiguration(t *testing.T) {
	t.Setenv("LIVEKIT_URL", "")
	t.Setenv("LIVEKIT_API_KEY", "")
	t.Setenv("LIVEKIT_API_SECRET", "")
	if c, err := voiceFromEnv(); c != nil || err != nil {
		t.Fatal("voice should be optional")
	}
	t.Setenv("LIVEKIT_URL", "wss://media.example.org/")
	t.Setenv("LIVEKIT_API_KEY", "test")
	if c, err := voiceFromEnv(); c != nil || err == nil {
		t.Fatal("partial configuration accepted")
	}
	t.Setenv("LIVEKIT_API_SECRET", randomID(32))
	if c, err := voiceFromEnv(); err != nil || c.url != "wss://media.example.org" {
		t.Fatal("valid configuration rejected")
	}
	for _, invalid := range []string{"ws://media.example.org", "https://media.example.org", "wss://media.example.org:65536",
		"wss://user@media.example.org", "wss://media.example.org?x=1", "wss://media.example.org/path"} {
		t.Setenv("LIVEKIT_URL", invalid)
		if c, err := voiceFromEnv(); err == nil || c != nil {
			t.Fatal("invalid LiveKit origin accepted")
		}
	}
	t.Setenv("LIVEKIT_URL", "ws://127.0.0.1:7880")
	if _, err := voiceFromEnv(); err != nil {
		t.Fatal("loopback development server rejected")
	}
}

type voiceFrame struct {
	Type, URL, Token, Identity string
	VoiceAvailable             bool
	Riders                     []struct{ ID, VoiceID, Design string }
}

func TestVoiceRide(t *testing.T) {
	cfg := testVoiceConfig()
	t.Setenv("LIVEKIT_URL", cfg.url)
	t.Setenv("LIVEKIT_API_KEY", cfg.key)
	t.Setenv("LIVEKIT_API_SECRET", string(cfg.secret))
	f := local(t)
	var a, b ticket
	f.api(t, "/v1/guest", struct{}{}, "", 200, &a)
	f.api(t, "/v1/guest", struct{}{}, "", 200, &b)
	ctx, cancel := context.WithTimeout(t.Context(), 5*time.Second)
	defer cancel()
	const query = "world=azure&room=PRIVATE"
	one, err := f.dial(ctx, a.Token, query)
	if err != nil {
		t.Fatal(err)
	}
	defer one.CloseNow()
	two, err := f.dial(ctx, b.Token, query)
	if err != nil {
		t.Fatal(err)
	}
	defer two.CloseNow()
	if err := wsjson.Write(ctx, one, sample(7998)); err != nil {
		t.Fatal(err)
	}
	var state voiceFrame
	if err := wsjson.Read(ctx, one, &state); err != nil || state.Type != "state" || !state.VoiceAvailable {
		t.Fatal("server did not advertise voice on an ordinary state frame", err)
	}
	m := sample(7998)
	m.Voice, m.VoiceToken = true, true
	if err := wsjson.Write(ctx, one, m); err != nil {
		t.Fatal(err)
	}
	var notice voiceFrame
	for notice.Type != "voice" {
		if err := wsjson.Read(ctx, one, &notice); err != nil {
			t.Fatal(err)
		}
	}
	if notice.URL != cfg.url || len(notice.Identity) != 22 || notice.Identity == a.ID {
		t.Fatal("unexpected media endpoint or identity")
	}
	token, err := jwt.Parse(notice.Token, func(*jwt.Token) (any, error) { return cfg.secret, nil },
		jwt.WithValidMethods([]string{"HS256"}), jwt.WithIssuer(cfg.key), jwt.WithSubject(notice.Identity),
		jwt.WithExpirationRequired())
	if err != nil {
		t.Fatal("invalid LiveKit token")
	}
	claims := token.Claims.(jwt.MapClaims)
	if claims["exp"].(float64)-claims["iat"].(float64) != 120 {
		t.Fatal("unexpected grant duration")
	}
	video := claims["video"].(map[string]any)
	room := video["room"].(string)
	if len(room) != 22 || strings.Contains(room, "PRIVATE") || !reflect.DeepEqual(video, map[string]any{
		"room": room, "roomJoin": true, "canPublish": true, "canSubscribe": true,
		"canPublishData": false, "canPublishSources": []any{"microphone", "camera"},
	}) {
		t.Fatal("unexpected room or permissions")
	}
	m.Distance, m.VoiceToken = 2, false
	if err := wsjson.Write(ctx, two, m); err != nil {
		t.Fatal(err)
	}
	for {
		var reply voiceFrame
		if err := wsjson.Read(ctx, two, &reply); err != nil {
			t.Fatal(err)
		}
		if reply.Type != "state" || reply.Token != "" {
			t.Fatal("ticket leaked to neighbor")
		}
		if len(reply.Riders) == 1 && reply.Riders[0].ID == a.ID && reply.Riders[0].VoiceID == notice.Identity {
			break
		}
	}
}

func TestVoiceProximity(t *testing.T) {
	now := time.Now()
	h := newHub(nil)
	h.voice = testVoiceConfig()
	key := roomKey{"azure", "ONE"}
	add := func(id string, k roomKey) *peer {
		p := testPeer(id, k)
		h.apply(event{kind: "join", p: p, when: now})
		return p
	}
	tick := func(p *peer, distance float64, active, paused bool) {
		m := sample(distance)
		m.Voice, m.VoiceToken, m.Paused = active, true, paused
		h.apply(event{kind: "tick", p: p, msg: m, when: now})
	}
	a, b := add("a", key), add("b", key)
	b.design = "YWJj"
	check := func(visible bool) {
		t.Helper()
		h.rooms[key].publish(now, laps[key.world])
		for p, other := range map[*peer]*peer{a: b, b: a} {
			var v voiceFrame
			if len(p.frames) == 0 || json.Unmarshal(<-p.frames, &v) != nil || len(v.Riders) != 1 {
				t.Fatal("expected a valid state with one rider")
			}
			want := ""
			if visible {
				want = other.voiceID
			}
			if v.Riders[0].VoiceID != want {
				t.Fatal("voice identity was not scoped to active, consenting neighbors")
			}
		}
	}
	tick(a, 7998, true, false)
	tick(b, 48, true, false)
	check(true)
	tick(b, 48.01, true, false)
	check(false)
	tick(b, 48, false, false)
	check(false)
	tick(b, 48, true, true)
	check(false)
	tick(b, 48, true, false)
	check(true)
	if len(b.notices) != 2 {
		t.Fatal("ticket burst was not limited")
	}
	now = now.Add(5 * time.Second)
	tick(a, 7998, true, false)
	check(false) // b is stale
	tick(b, 48, true, false)
	check(true)
	if len(b.notices) != 3 {
		t.Fatal("ticket budget did not refill")
	}
	for _, k := range []roomKey{{"azure", "TWO"}, {"dunes", "ONE"}, {"gpx-abc", "ONE"}} {
		p := add(k.world+k.code, k)
		tick(p, 0, true, false)
		if h.rooms[k].voiceRoom == "" || h.rooms[k].voiceRoom == h.rooms[key].voiceRoom {
			t.Fatal("media room shared across routes or room codes")
		}
	}
	old := a
	a = add("a", key)
	tick(a, 7998, false, false)
	tick(a, 7998, true, true)
	if old.voiceID == a.voiceID || len(a.notices) != 0 {
		t.Fatal("reused connection identity or offered a ticket without consent")
	}
	a.expires = now
	tick(a, 7998, true, false)
	check(false)
	if len(a.notices) != 0 {
		t.Fatal("issued a ticket after session expiry")
	}
}

func TestRideNoticeIDs(t *testing.T) {
	now := time.Now()
	h := newHub(nil)
	h.voice = nil // Identity-based filters must work without LiveKit.
	key := roomKey{"azure", "PRIVATE"}
	a, b := testPeer("rider-a", key), testPeer("rider-b", key)
	other := testPeer("other", roomKey{"azure", "ELSEWHERE"})
	for _, p := range []*peer{a, b, other} {
		p.Name = "Same Display Name"
		h.apply(event{kind: "join", p: p, when: now})
		m := sample(10)
		m.Voice, m.VoiceToken = true, true
		h.apply(event{kind: "tick", p: p, when: now, msg: m})
		if len(p.notices) != 0 || p.voiceID != "" {
			t.Fatal("voice available without media configuration")
		}
	}
	other.best, a.best = 19, 20
	h.rooms[key].publish(now, laps[key.world])
	var state struct {
		Leader, LeaderID string
		VoiceAvailable   bool
	}
	if err := json.Unmarshal(<-b.frames, &state); err != nil || state.Leader != a.Name || state.LeaderID != a.ID || state.VoiceAvailable {
		t.Fatal("leader must identify the winning rider in this room")
	}
	h.apply(event{kind: "cheer", p: a, when: now, msg: message{ID: b.ID}})
	if len(b.notices) != 1 || len(a.notices) != 0 || len(other.notices) != 0 {
		t.Fatal("cheer escaped its recipient")
	}
	var notice map[string]string
	if err := json.Unmarshal(<-b.notices, &notice); err != nil || !reflect.DeepEqual(notice, map[string]string{
		"type": "cheer", "id": a.ID, "name": a.Name,
	}) {
		t.Fatal("cheer must identify its sender")
	}
	h.rooms[key].publish(now.Add(3*time.Second), laps[key.world])
	var stale map[string]any
	if err := json.Unmarshal(<-b.frames, &stale); err != nil || stale["leaderID"] != nil {
		t.Fatal("leader identity persisted after expiry")
	}
}
