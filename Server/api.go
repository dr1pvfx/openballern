package main

import (
	"context"
	"crypto/rand"
	"crypto/sha256"
	"database/sql"
	"encoding/json"
	"errors"
	"io"
	"net/http"
	"os"
	"regexp"
	"strings"
	"sync"
	"time"
	"unicode"
	"unicode/utf8"
)

var (
	usernamePattern = regexp.MustCompile(`^[a-zA-Z0-9_]{3,24}$`)
	roomPattern     = regexp.MustCompile(`^[A-Z0-9]{0,16}$`)
	// Each virtual course has its own rooms and sprint standings, even when it shares scenery.
	laps = withGrandPrixLaps(map[string]float64{
		"azure": 8000, "dunes": 4000, "fjord": 12000, "alpine": 24000,
		"blossom": 6000, "canyon": 16000, "ember": 20000, "midnight": 10000,
		"neonstraight": 5000, "polarstraight": 10000, "coaststraight": 20000, "desertstraight": 40000,
		"petalpath": 3000, "snowline": 8000, "lavaflow": 15000, "copperflats": 25000,
		"neonsprint": 2000, "cinderkick": 5000, "oasisrollers": 7000, "orchardhills": 9000,
		"mesasteps": 10000, "glacierrise": 11000, "beaconroad": 13000, "summitpass": 17000,
		"glenmore": 400,
	})
)

type app struct {
	*http.ServeMux
	atlasEnabled        bool
	trustProxy          bool
	maxRiders, maxPerIP int
	connections         int
	sockets             map[string]int
	requests            chan struct{}
	origin              http.CrossOriginProtection
	site                *os.Root
	links               *connections
	downloads           chan struct{}
	db                  *store
	hub                 *hub
	workers             chan struct{}
	sendCode            codeSender
	mailWorkers         chan struct{}
	codeKey             [32]byte
	mailWG              sync.WaitGroup
	mu                  sync.Mutex
	guests              map[[32]byte]session
	rates               map[string]bucket
	cancel              context.CancelFunc
	done                chan struct{}
}

func newApp(db *store) *app {
	ctx, cancel := context.WithCancel(context.Background())
	a := &app{
		ServeMux: http.NewServeMux(), db: db, hub: newHub(db), cancel: cancel, done: make(chan struct{}),
		links:       newConnections(),
		mailWorkers: make(chan struct{}, 4),
		workers:     make(chan struct{}, 4), guests: make(map[[32]byte]session), rates: make(map[string]bucket),
		maxRiders: defaultRiders, maxPerIP: defaultPerIP, sockets: make(map[string]int),
		requests: make(chan struct{}, 128), downloads: make(chan struct{}, 24),
	}
	rand.Read(a.codeKey[:])
	a.statusPage()
	a.website()
	a.connectionRoutes()
	a.calendar()
	a.clubRoutes()
	a.companion()
	a.HandleFunc("GET /health", func(w http.ResponseWriter, r *http.Request) {
		if a.hub.storeError.Load() {
			fail(w, 503, "Storage unavailable")
			return
		}
		if a.db.postgres {
			ctx, cancel := context.WithTimeout(r.Context(), 2*time.Second)
			defer cancel()
			if err := a.db.PingContext(ctx); err != nil {
				fail(w, 503, "Storage unavailable")
				return
			}
		}
		reply(w, 200, map[string]any{"ok": true, "online": a.hub.online.Load()})
	})
	a.HandleFunc("POST /v1/register", a.account)
	a.HandleFunc("POST /v1/login", a.account)
	a.HandleFunc("POST /v1/email", a.member(a.linkEmail))
	a.HandleFunc("POST /v1/verify", a.verify)
	a.HandleFunc("POST /v1/resend", a.requestCode)
	a.HandleFunc("POST /v1/forgot", a.requestCode)
	a.HandleFunc("POST /v1/reset", a.reset)
	a.HandleFunc("POST /v1/guest", a.guest)
	a.HandleFunc("POST /v1/hardware-support", a.auth(a.hardwareSupport))
	a.HandleFunc("POST /v1/shifting-calibrations", a.submitShiftingCalibration)
	a.HandleFunc("GET /v1/me", a.auth(a.profile))
	a.HandleFunc("GET /v1/session", a.authenticate(a.profile, true))
	a.HandleFunc("GET /v1/leaders", a.auth(a.leaders))
	a.HandleFunc("POST /v1/logout", a.auth(a.logout))
	a.HandleFunc("GET /v1/ride", a.rideHandler())
	a.HandleFunc("GET /v1/social", a.member(a.social))
	a.HandleFunc("POST /v1/friends", a.member(a.friends))
	a.HandleFunc("POST /v1/schedule", a.member(a.schedule))
	a.HandleFunc("POST /v1/join", a.member(a.join))
	a.HandleFunc("/", func(w http.ResponseWriter, r *http.Request) { fail(w, 404, "Unknown endpoint") })
	go a.hub.run(ctx)
	go a.maintenance(ctx)
	return a
}

func (a *app) close() { a.cancel(); <-a.done; <-a.hub.done; a.mailWG.Wait() }

func (a *app) maintenance(ctx context.Context) {
	defer close(a.done)
	t := time.NewTicker(time.Minute)
	defer t.Stop()
	for {
		select {
		case <-ctx.Done():
			return
		case now := <-t.C:
			a.mu.Lock()
			for k, s := range a.guests {
				if !now.Before(s.expires) {
					delete(a.guests, k)
				}
			}
			for k, b := range a.rates {
				if now.Sub(b.last) > 10*time.Minute {
					delete(a.rates, k)
				}
			}
			a.mu.Unlock()
			a.db.Exec("DELETE FROM auth_challenges WHERE expires<=$1", now.Unix())
			a.db.Exec("DELETE FROM sessions WHERE expires<=$1", now.Unix())
			a.db.Exec("DELETE FROM link_attempts WHERE expires<=$1", now.Unix())
			a.db.Exec("DELETE FROM upload_receipts WHERE expires<=$1", now.Unix())
			a.db.Exec("DELETE FROM planned WHERE starts_at<=$1", now.Unix()-rideWindow)
			a.db.Exec("DELETE FROM club_invitations WHERE expires<=$1", now.Unix())
			a.db.Exec("DELETE FROM club_links WHERE expires<=$1", now.Unix())
		}
	}
}

func reply(w http.ResponseWriter, status int, v any) {
	w.Header().Set("Content-Type", "application/json")
	w.Header().Set("Cache-Control", "no-store")
	w.Header().Set("X-Content-Type-Options", "nosniff")
	w.WriteHeader(status)
	json.NewEncoder(w).Encode(v)
}

func fail(w http.ResponseWriter, status int, msg string) {
	reply(w, status, map[string]string{"error": msg})
}
func unavailable(w http.ResponseWriter) { fail(w, 503, "Service unavailable") }

func decode(w http.ResponseWriter, r *http.Request, v any) bool {
	body := json.NewDecoder(http.MaxBytesReader(w, r.Body, 2048))
	body.DisallowUnknownFields()
	if body.Decode(v) != nil || body.Decode(new(any)) != io.EOF {
		fail(w, 400, "Invalid JSON request")
		return false
	}
	return true
}

type bucket struct {
	tokens float64
	last   time.Time
}

func (b *bucket) take(now time.Time, burst, perSecond float64) bool {
	if b.last.IsZero() {
		b.tokens = burst
	} else {
		b.tokens = min(burst, b.tokens+now.Sub(b.last).Seconds()*perSecond)
	}
	b.last = now
	if b.tokens < 1 {
		return false
	}
	b.tokens--
	return true
}

func (a *app) allow(w http.ResponseWriter, key string, burst, rate float64) bool {
	a.mu.Lock()
	b, seen := a.rates[key]
	ok := (seen || len(a.rates) < 65536) && b.take(time.Now(), burst, rate)
	if seen || ok {
		a.rates[key] = b
	}
	a.mu.Unlock()
	if !ok {
		w.Header().Set("Retry-After", "30")
		fail(w, 429, "Too many requests. Try again later.")
	}
	return ok
}

func randomName() string {
	first := []string{"Azure", "Rapid", "Velvet", "Cobalt", "Quiet", "Happy", "Coral", "Lime", "Swift", "Copper", "Amber", "Arctic", "Golden", "Alpine", "Silver", "Coastal"}
	last := []string{"Finch", "Swift", "Hare", "Fox", "Falcon", "Otter", "Lynx", "Heron", "Kite", "Puffin", "Comet", "Orca", "Panda", "Ibex", "Owl", "Seal"}
	var b [1]byte
	rand.Read(b[:])
	return first[b[0]>>4] + " " + last[b[0]&15] + " " + randomID(3)
}

func displayName(s string) (string, bool) {
	s = strings.TrimSpace(s)
	if s == "" {
		return randomName(), true
	}
	if utf8.RuneCountInString(s) > 30 || strings.Contains(s, "@") {
		return "", false
	}
	for _, c := range s {
		if !unicode.IsPrint(c) {
			return "", false
		}
	}
	return s, true
}

func (a *app) guest(w http.ResponseWriter, r *http.Request) {
	if !a.allow(w, "guest:"+a.source(r), 30, 0.1) {
		return
	}
	var empty struct{}
	if !decode(w, r, &empty) {
		return
	}
	t, ok := a.makeGuest()
	if !ok {
		unavailable(w)
		return
	}
	reply(w, 200, t)
}

func (a *app) makeGuest() (ticket, bool) {
	t := ticket{identity: identity{ID: randomID(16), Name: randomName(), Guest: true}, Token: randomID(32)}
	hash := sha256.Sum256([]byte(t.Token))
	a.mu.Lock()
	defer a.mu.Unlock()
	if len(a.guests) >= 50000 {
		return ticket{}, false
	}
	a.guests[hash] = session{t.identity, time.Now().Add(12 * time.Hour), hash}
	return t, true
}

func (a *app) auth(next func(http.ResponseWriter, *http.Request, session)) http.HandlerFunc {
	return a.authenticate(next, false)
}

func (a *app) authenticate(next func(http.ResponseWriter, *http.Request, session), optional bool) http.HandlerFunc {
	return func(w http.ResponseWriter, r *http.Request) {
		// Include guest traffic. Creating another guest must not reset the
		// request budget for leaderboard reads or room lookups.
		if !a.allow(w, "api:"+a.source(r), 100, 12) {
			return
		}
		token := sessionToken(r)
		expected := r.Header.Get("X-Rider-ID")
		unauthenticated := func(reason string) {
			if optional && expected == "" {
				reply(w, 200, map[string]bool{"guest": true})
				return
			}
			fail(w, 401, reason)
		}
		if len(token) != 43 {
			unauthenticated("Sign in required")
			return
		}
		digest := sha256.Sum256([]byte(token))
		a.mu.Lock()
		s, found := a.guests[digest]
		a.mu.Unlock()
		now := time.Now()
		if !found {
			var err error
			s, err = a.db.lookup(digest, now)
			if err != nil && !errors.Is(err, sql.ErrNoRows) {
				unavailable(w)
				return
			}
			found = err == nil
		}
		if !found || !now.Before(s.expires) {
			unauthenticated("Session expired. Sign in again.")
			return
		}
		if webClient(r) && expected != "" && expected != s.ID {
			fail(w, 401, "The signed-in rider changed. Refresh this page.")
			return
		}
		if !a.allow(w, "session:"+s.ID, 30, 4) {
			return
		}
		next(w, r, s)
	}
}

func (a *app) logout(w http.ResponseWriter, r *http.Request, s session) {
	if s.Guest {
		a.mu.Lock()
		delete(a.guests, s.digest)
		a.mu.Unlock()
	} else if _, err := a.db.Exec("DELETE FROM sessions WHERE digest=$1", s.digest[:]); err != nil {
		unavailable(w)
		return
	}
	a.hub.revoke(s.ID, s.digest)
	if webClient(r) {
		setSession(w, r, "")
	}
	reply(w, 200, map[string]bool{"ok": true})
}

func readWorld(w http.ResponseWriter, r *http.Request) string {
	world := r.URL.Query().Get("world")
	if world == "" {
		world = "azure"
	}
	if laps[world] == 0 && !trackWorld.MatchString(world) {
		fail(w, 400, "Unknown world")
		return ""
	}
	return world
}

func (a *app) profile(w http.ResponseWriter, r *http.Request, s session) {
	world := readWorld(w, r)
	if world == "" {
		return
	}
	v, err := a.db.stats(s.identity, world)
	if err != nil {
		unavailable(w)
		return
	}
	reply(w, 200, v)
}
func (a *app) leaders(w http.ResponseWriter, r *http.Request, s session) {
	world := readWorld(w, r)
	if world == "" {
		return
	}
	v, err := a.db.leaders(world)
	if err != nil {
		unavailable(w)
		return
	}
	reply(w, 200, v)
}
