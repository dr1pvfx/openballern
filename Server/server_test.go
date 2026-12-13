package main

import (
	"bytes"
	"context"
	"crypto/sha256"
	"encoding/json"
	"io"
	"net/http"
	"net/http/httptest"
	"path/filepath"
	"strings"
	"testing"
	"time"

	"github.com/coder/websocket"
	"github.com/coder/websocket/wsjson"
)

type fixture struct {
	*httptest.Server
	app *app
}

func local(t *testing.T, configure ...func(*app)) *fixture {
	t.Helper()
	db, err := openStore(filepath.Join(t.TempDir(), "state.db"))
	if err != nil {
		t.Fatal(err)
	}
	a := newApp(db)
	for _, step := range configure {
		step(a)
	}
	ts := httptest.NewServer(a)
	t.Cleanup(func() { ts.Close(); a.close(); db.Close() })
	return &fixture{ts, a}
}

func (f *fixture) api(t *testing.T, path string, body any, token string, want int, out any) {
	t.Helper()
	var r io.Reader
	method := "GET"
	if body != nil {
		b, err := json.Marshal(body)
		if err != nil {
			t.Fatal(err)
		}
		r = bytes.NewReader(b)
		method = "POST"
	}
	req, err := http.NewRequestWithContext(t.Context(), method, f.URL+path, r)
	if err != nil {
		t.Fatal(err)
	}
	if token != "" {
		req.Header.Set("Authorization", "Bearer "+token)
	}
	resp, err := f.Client().Do(req)
	if err != nil {
		t.Fatal(err)
	}
	defer resp.Body.Close()
	if resp.StatusCode != want {
		t.Fatalf("%s HTTP %d, want %d", path, resp.StatusCode, want)
	}
	if resp.Header.Get("Cache-Control") != "no-store" {
		t.Fatal("cacheable reply")
	}
	if want >= 400 {
		var e struct{ Error string }
		if err := json.NewDecoder(resp.Body).Decode(&e); err != nil || e.Error == "" {
			t.Fatalf("%s missing JSON error", path)
		}
	} else if out != nil {
		if err := json.NewDecoder(resp.Body).Decode(out); err != nil {
			t.Fatal(err)
		}
	}
}

func fixtureAccount(user identity, username string) accountRecord {
	return accountRecord{identity: user, username: username, salt: make([]byte, 16), hash: make([]byte, 32)}
}

func TestAccounts(t *testing.T) {
	f := local(t)
	f.api(t, "/health", nil, "", 200, nil)
	f.api(t, "/v1/me", nil, "", 401, nil)
	f.api(t, "/v1/register", credentials{"bad@user", "example fixture", "", "rider@example.com"}, "", 400, nil)
	f.api(t, "/v1/register", credentials{"rider", "short", "", "rider@example.com"}, "", 400, nil)
	f.api(t, "/v1/register", credentials{"rider", "example fixture", "bad\nname", "rider@example.com"}, "", 400, nil)
	f.api(t, "/v1/register", credentials{"rider", "example fixture", strings.Repeat("x", 2048), "rider@example.com"}, "", 400, nil)
	c := credentials{"Indoor_1", "example fixture", "  Rivière  ", "Rider@example.com"}
	var first, again ticket
	f.api(t, "/v1/register", c, "", 200, &first)
	if first.ID == "" || first.Name != "Rivière" || first.Guest || len(first.Token) != 43 {
		t.Fatal("invalid registration")
	}
	c.Username = "indoor_1"
	f.api(t, "/v1/register", c, "", 409, nil)
	f.api(t, "/v1/login", credentials{c.Username, "incorrect", "", "rider@example.com"}, "", 401, nil)
	f.api(t, "/v1/login", c, "", 200, &again)
	if again.ID != first.ID || again.Token == first.Token {
		t.Fatal("invalid login")
	}
	var hash, salt, digest []byte
	if err := f.app.db.QueryRow("SELECT salt,password_hash,digest FROM accounts JOIN sessions ON id=account WHERE username=? ORDER BY sessions.rowid LIMIT 1", c.Username).Scan(&salt, &hash, &digest); err != nil {
		t.Fatal(err)
	}
	expected := sha256.Sum256([]byte(first.Token))
	if !bytes.Equal(digest, expected[:]) || len(salt) != 16 || len(hash) != 32 || !bytes.Equal(hash, passwordHash(c.Password, salt)) {
		t.Fatal("unexpected hash")
	}
	var st stats
	f.api(t, "/v1/me", nil, first.Token, 200, &st)
	if st.Name != first.Name || st.Meters != 0 || st.DistanceRank != 0 || st.Rides != 0 {
		t.Fatal(st)
	}
	f.api(t, "/v1/ride?world=bogus", nil, first.Token, 400, nil)
	f.api(t, "/v1/ride?world=azure&room=bad", nil, first.Token, 400, nil)
	f.api(t, "/v1/ride?world=azure&band=2", nil, first.Token, 400, nil)
	f.api(t, "/v1/logout", struct{}{}, first.Token, 200, nil)
	f.api(t, "/v1/me", nil, first.Token, 401, nil)
	f.api(t, "/v1/me", nil, again.Token, 200, nil)
}

func TestWALAndRankPersistence(t *testing.T) {
	path := filepath.Join(t.TempDir(), "rank.db")
	db, err := openStore(path)
	if err != nil {
		t.Fatal(err)
	}
	defer db.Close()
	var mode string
	if err := db.QueryRow("PRAGMA journal_mode").Scan(&mode); err != nil || mode != "wal" {
		t.Fatal(mode, err)
	}
	one := identity{ID: "one", Name: "First"}
	two := identity{ID: "two", Name: "Second"}
	a, err := db.issue(fixtureAccount(one, "one"), true, time.Now())
	if err != nil {
		t.Fatal(err)
	}
	if _, err = db.issue(fixtureAccount(two, "two"), true, time.Now()); err != nil {
		t.Fatal(err)
	}
	if err = db.save([]credit{
		{id: one.ID, world: "azure", meters: 900, seconds: 90.75, ascent: 20, best: 22.3, rides: 1},
		{id: two.ID, world: "azure", meters: 950, seconds: 80, ascent: 25, best: 20, rides: 1, wins: 1},
		{id: one.ID, world: "azure", meters: 100, seconds: 12.25, ascent: 8, best: 25},
		{id: one.ID, world: "dunes", meters: 600, seconds: 75, best: 23.1, rides: 1},
	}); err != nil {
		t.Fatal(err)
	}
	if err = db.Close(); err != nil {
		t.Fatal(err)
	}
	db, err = openStore(path)
	if err != nil {
		t.Fatal(err)
	}
	defer db.Close()
	hash := sha256.Sum256([]byte(a.Token))
	if ss, err := db.lookup(hash, time.Now()); err != nil || ss.ID != one.ID {
		t.Fatal("failed to restore valid session", err)
	}
	if _, err := db.lookup(hash, time.Now().Add(31*24*time.Hour)); err == nil {
		t.Fatal("expired session accepted")
	}
	foo, err := db.stats(one, "azure")
	if err != nil || foo.Meters != 1600 || foo.Seconds != 178 || foo.Ascent != 28 || foo.Rides != 2 || foo.DistanceRank != 1 || foo.SprintRank != 2 {
		t.Fatal(foo, err)
	}
	bar, err := db.stats(two, "dunes")
	if err != nil || bar.Wins != 1 || bar.DistanceRank != 2 || bar.SprintRank != 0 {
		t.Fatal(bar, err)
	}
	v, err := db.leaders("azure")
	if err != nil || len(v["sprint"]) != 2 || v["sprint"][0].Name != two.Name || v["sprint"][1].Value != 22.3 || v["distance"][0].Name != one.Name {
		t.Fatal(v, err)
	}
	v, err = db.leaders("dunes")
	if err != nil || len(v["sprint"]) != 1 || v["sprint"][0].Value != 23.1 {
		t.Fatal(v, err)
	}
}

func TestGuestAndRateLimits(t *testing.T) {
	f := local(t)
	var g ticket
	f.api(t, "/v1/guest", struct{}{}, "", 200, &g)
	if !g.Guest || g.Name == "" || g.ID == "" || len(g.Token) != 43 {
		t.Fatal("missing guest fields")
	}
	f.api(t, "/v1/leaders?world=azure", nil, g.Token, 200, nil)
	f.api(t, "/v1/logout", struct{}{}, g.Token, 200, nil)
	f.api(t, "/v1/me", nil, g.Token, 401, nil)
	var n int
	if err := f.app.db.QueryRow("SELECT (SELECT COUNT(*) FROM accounts)+(SELECT COUNT(*) FROM sessions)").Scan(&n); err != nil || n != 0 {
		t.Fatal("guest persisted", n, err)
	}
	req := httptest.NewRequest("GET", "/health", nil)
	req.RemoteAddr = "[::1]:2345"
	req.Header.Set("X-Forwarded-For", "192.0.2.1")
	if f.app.source(req) != "::1" {
		t.Fatal("trusted unverified proxy header")
	}
	var b bucket
	now := time.Now()
	if !b.take(now, 2, 1) || !b.take(now, 2, 1) || b.take(now, 2, 1) || !b.take(now.Add(time.Second), 2, 1) {
		t.Fatal("incorrect rate bucket")
	}
	f.app.mu.Lock()
	f.app.rates["guest:127.0.0.1"] = bucket{last: time.Now()}
	f.app.mu.Unlock()
	f.api(t, "/v1/guest", struct{}{}, "", 429, nil)
}

func (f *fixture) dial(ctx context.Context, token, q string) (*websocket.Conn, error) {
	c, _, err := websocket.Dial(ctx, "ws"+strings.TrimPrefix(f.URL, "http")+"/v1/ride?"+q, &websocket.DialOptions{
		HTTPClient: f.Client(), HTTPHeader: http.Header{"Authorization": {"Bearer " + token}},
	})
	return c, err
}

func sample(at float64) message {
	return message{Type: "tick", Distance: at, Speed: 10, SoloSpeed: 8, Watts: 165, RPM: 95, Bike: "terraRace", Color: 0xabcdef}
}

func TestWebSocketRide(t *testing.T) {
	f := local(t)
	var user, guest ticket
	f.api(t, "/v1/register", credentials{"person", "example fixture", "", "rider@example.com"}, "", 200, &user)
	if user.Name == "" || user.Guest {
		t.Fatal("missing random display name")
	}
	f.api(t, "/v1/guest", struct{}{}, "", 200, &guest)
	ctx, cancel := context.WithTimeout(t.Context(), 8*time.Second)
	defer cancel()
	dial := func(token, opts string) *websocket.Conn {
		c, err := f.dial(ctx, token, opts)
		if err != nil {
			t.Fatal(err)
		}
		t.Cleanup(func() { c.CloseNow() })
		return c
	}
	send := func(c *websocket.Conn, m message) {
		if err := wsjson.Write(ctx, c, m); err != nil {
			t.Fatal(err)
		}
	}
	finish := func(c *websocket.Conn) {
		send(c, message{Type: "finish"})
		for {
			_, _, err := c.Read(ctx)
			if err == nil {
				continue
			}
			if websocket.CloseStatus(err) != websocket.StatusNormalClosure {
				t.Fatal(err)
			}
			break
		}
	}
	const opts = "world=azure&room=CLUB&band=1"
	a := dial(user.Token, opts)
	b := dial(guest.Token, opts)
	for i := range 5 {
		if i != 0 {
			time.Sleep(260 * time.Millisecond)
		}
		send(a, sample(10+2.6*float64(i)))
		send(b, sample(15+2.6*float64(i)))
	}
	for {
		var v struct {
			Type   string
			Riders []publicRider
			Count  int
			Pace   float64
		}
		if err := wsjson.Read(ctx, a, &v); err != nil {
			t.Fatal(err)
		}
		if len(v.Riders) == 0 {
			continue
		}
		if v.Type != "state" || v.Count != 2 || len(v.Riders) != 1 || v.Riders[0].ID != guest.ID || v.Pace < 8 || v.Pace >= 10 {
			t.Fatal(v)
		}
		break
	}
	send(a, message{Type: "cheer", ID: guest.ID})
	for {
		var v struct{ Type, Name string }
		if err := wsjson.Read(ctx, b, &v); err != nil {
			t.Fatal(err)
		}
		if v.Type != "cheer" {
			continue
		}
		if v.Name != user.Name {
			t.Fatal("unexpected cheer")
		}
		break
	}
	finish(a)
	finish(b)
	var statsNow stats
	f.api(t, "/v1/me", nil, user.Token, 200, &statsNow)
	if statsNow.Rides != 1 || statsNow.Meters < 10 || statsNow.Meters > 11 || statsNow.DistanceRank != 1 {
		t.Fatal(statsNow)
	}
	demo := dial(user.Token, opts+"&demo=1")
	send(demo, sample(0))
	time.Sleep(250 * time.Millisecond)
	send(demo, sample(2.5))
	finish(demo)
	var after stats
	f.api(t, "/v1/me", nil, user.Token, 200, &after)
	if statsNow != after {
		t.Fatal("demo counted")
	}
	var board map[string][]rank
	f.api(t, "/v1/leaders", nil, guest.Token, 200, &board)
	if len(board["distance"]) != 1 || board["distance"][0].Name != user.Name {
		t.Fatal(board)
	}
	b = dial(guest.Token, opts)
	send(b, sample(0))
	if _, _, err := b.Read(ctx); err != nil {
		t.Fatal(err)
	}
	f.api(t, "/v1/logout", struct{}{}, guest.Token, 200, nil)
	for {
		if _, _, err := b.Read(ctx); err != nil {
			break
		}
	}
	if ctx.Err() != nil {
		t.Fatal("active socket not revoked")
	}
}

func TestSessionCap(t *testing.T) {
	f := local(t)
	user := identity{ID: "limited", Name: "Rider"}
	db := f.app.db
	base := time.Now()
	first, err := db.issue(fixtureAccount(user, "limited"), true, base)
	if err != nil {
		t.Fatal(err)
	}
	digest := sha256.Sum256([]byte(first.Token))
	for i := range 8 {
		token, err := db.issue(fixtureAccount(user, "limited"), false, base)
		if err != nil {
			t.Fatal(err)
		}
		if i == 7 && !bytes.Equal(token.evicted, digest[:]) {
			t.Fatal("wrong session evicted")
		}
		if i != 7 && len(token.evicted) != 0 {
			t.Fatal("session evicted too early")
		}
	}
	if _, err := db.lookup(digest, base); err == nil {
		t.Fatal("evicted session still valid")
	}
	var total int
	if err := db.QueryRow("SELECT count(*) FROM sessions").Scan(&total); err != nil || total != 8 {
		t.Fatal(total, err)
	}
}

func TestInvalidSocketInput(t *testing.T) {
	f := local(t)
	token, _ := f.app.makeGuest()
	ctx, cancel := context.WithTimeout(t.Context(), 4*time.Second)
	defer cancel()
	c, err := f.dial(ctx, token.Token, "world=azure")
	if err != nil {
		t.Fatal(err)
	}
	defer c.CloseNow()
	if err := wsjson.Write(ctx, c, sample(-1)); err != nil {
		t.Fatal(err)
	}
	if _, _, err = c.Read(ctx); websocket.CloseStatus(err) != websocket.StatusPolicyViolation {
		t.Fatal("invalid tick not rejected", err)
	}
}
