package main

import (
	"context"
	"encoding/json"
	"net/http"
	"net/url"
	"strings"
	"time"

	"github.com/coder/websocket"
)

const webRideProtocol = "openballern.demo."
const measuredProtocol = "openballern.measured."

// A browser cannot send Authorization on a WebSocket. Use its existing
// HttpOnly session only for same-origin rides. The public rider ID
// pins the account shown in the join dialog even if another tab logs in.
func (a *app) rideHandler() http.HandlerFunc {
	authorized := a.auth(a.ride)
	return func(w http.ResponseWriter, r *http.Request) {
		if len(r.Header.Values("Authorization")) > 0 {
			authorized(w, r)
			return
		}
		scheme := "https://"
		if r.TLS == nil && localAddress(r) {
			scheme = "http://"
		}
		protocol := r.Header.Get("Sec-WebSocket-Protocol")
		id, ok := strings.CutPrefix(protocol, webRideProtocol)
		if !ok {
			id, ok = strings.CutPrefix(protocol, measuredProtocol)
		}
		if len(r.Header.Values("Origin")) != 1 || r.Header.Get("Origin") != scheme+r.Host ||
			len(r.Header.Values("Sec-WebSocket-Protocol")) != 1 || !ok || id == "" ||
			len(id) > 32 || strings.ContainsAny(id, ", ") {
			fail(w, http.StatusForbidden, "Use a same-origin ride session.")
			return
		}
		r.Header.Set("X-Companion", "web")
		r.Header.Set("X-Rider-ID", id)
		authorized(w, r)
	}
}

func (a *app) ride(w http.ResponseWriter, r *http.Request, s session) {
	// URL.Query silently drops malformed parameters. A malformed private
	// room must never turn into a join of the default public room.
	q, err := url.ParseQuery(r.URL.RawQuery)
	if err != nil {
		fail(w, 400, "Invalid ride options")
		return
	}
	for k, values := range q {
		switch k {
		case "world", "room", "friends", "band", "demo", "space":
			if len(values) == 1 {
				continue
			}
		}
		fail(w, 400, "Invalid ride options")
		return
	}
	world := readWorld(w, r)
	if world == "" {
		return
	}
	code := q.Get("room")
	validFlag := func(s string) bool { return s == "" || s == "0" || s == "1" }
	if !roomPattern.MatchString(code) || !validFlag(q.Get("band")) || !validFlag(q.Get("demo")) || !validFlag(q.Get("friends")) {
		fail(w, 400, "Invalid ride options")
		return
	}
	space := q.Get("space")
	if !validSpace(space, world, code, s.Guest) {
		fail(w, 400, "Invalid free roam room")
		return
	}
	key := roomKey{world, code}
	friends := q.Get("friends") == "1"
	if s.Guest && (friends || reservedRoom.MatchString(code)) {
		fail(w, 403, "Sign in to use friends and scheduled rides.")
		return
	}
	var schedule string
	if reservedRoom.MatchString(code) {
		ride, end, err := a.db.authorizeRoom(s.ID, key, time.Now().Unix())
		if err != nil {
			socialReply(w, nil, err)
			return
		}
		schedule = ride
		if end.Before(s.expires) {
			s.expires = end
		}
	}
	var options *websocket.AcceptOptions
	if webClient(r) {
		// Both the negotiated protocol and an explicit flag must agree.
		// As with native clients, power source is self-reported.
		protocol := r.Header.Get("Sec-WebSocket-Protocol")
		demo := protocol == webRideProtocol+s.ID && q.Get("demo") == "1"
		measured := protocol == measuredProtocol+s.ID && q.Get("demo") == "0"
		if (!demo && !measured) || (laps[world] == 0 && len(world) != 36) || s.Guest {
			fail(w, http.StatusForbidden, "Browser sessions require a signed-in ride on a built-in world or complete route fingerprint.")
			return
		}
		options = &websocket.AcceptOptions{Subprotocols: []string{protocol}}
	}
	c, err := websocket.Accept(w, r, options)
	if err != nil {
		return
	}
	defer c.CloseNow()
	c.SetReadLimit(8192)
	// A hijacked connection lives independently of the HTTP request.
	ctx, cancel := context.WithCancel(context.Background())
	defer cancel()
	p := &peer{session: s, space: space, roaming: space != "", key: key, schedule: schedule, friends: friends, demo: q.Get("demo") == "1", band: q.Get("band") == "1", cancel: cancel,
		frames: make(chan []byte, 1), mapFrames: make(chan []byte, 1), notices: make(chan []byte, 4)}
	submit := func(kind string, m message, ack chan bool) bool {
		select {
		case a.hub.events <- event{kind: kind, p: p, when: time.Now(), msg: m, ack: ack}:
			return true
		case <-ctx.Done():
		case <-a.hub.done:
		}
		return false
	}
	if !submit("join", message{}, nil) {
		return
	}
	finished := false
	defer func() {
		if finished {
			return
		}
		select {
		case a.hub.events <- event{kind: "leave", p: p, when: time.Now()}:
		case <-a.hub.done:
		}
	}()
	// A logout or session eviction could have raced with the HTTP upgrade.
	// Verify once after queuing the join. Later revocations use the same queue.
	if s.Guest {
		a.mu.Lock()
		_, ok := a.guests[s.digest]
		a.mu.Unlock()
		if !ok {
			return
		}
	} else if _, err := a.db.lookup(s.digest, time.Now()); err != nil {
		return
	}
	// Covers cancellation or RSVP changes racing the HTTP upgrade.
	if schedule != "" {
		if id, _, err := a.db.authorizeRoom(s.ID, key, time.Now().Unix()); err != nil || id != schedule {
			return
		}
	}
	go writePump(ctx, c, p, a.hub.done)
	var budget, designs bucket
	lastDesign := ""
	for {
		typ, raw, err := c.Read(ctx)
		if err != nil {
			return
		}
		var m message
		if typ != websocket.MessageText || !budget.take(time.Now(), 24, 12) || json.Unmarshal(raw, &m) != nil || !m.valid() || !m.validPosition(space) ||
			(m.Latitude != nil && (!trackWorld.MatchString(world) || (code == "" && !m.LiveMap))) ||
			(m.RoamBearing != nil && !p.allowsRoamJoin()) || (m.RouteBearing != nil && !p.supportsPublicRide()) {
			c.Close(websocket.StatusPolicyViolation, "Invalid ride message or rate")
			return
		}
		// A full kit fans out to nearby riders. Limit changes separately
		// from motion, but always allow immediately withdrawing a kit.
		if m.Type == "tick" && m.Design != nil {
			if *m.Design != "" && *m.Design != lastDesign && !designs.take(time.Now(), 4, 0.5) {
				c.Close(websocket.StatusPolicyViolation, "Too many design changes")
				return
			}
			lastDesign = *m.Design
		}
		if m.Type == "finish" {
			ack := make(chan bool, 1)
			if !submit("finish", m, ack) {
				return
			}
			finished = true
			select {
			case ok := <-ack:
				if ok {
					c.Close(websocket.StatusNormalClosure, "Ride finished")
				} else {
					c.Close(websocket.StatusInternalError, "Storage unavailable")
				}
			case <-ctx.Done():
			case <-a.hub.done:
			}
			return
		}
		if !submit(m.Type, m, nil) {
			return
		}
	}
}

func writePump(ctx context.Context, c *websocket.Conn, p *peer, shutdown <-chan struct{}) {
	defer p.cancel()
	ping := time.NewTicker(15 * time.Second)
	defer ping.Stop()
	for {
		var data []byte
		select {
		case <-ctx.Done():
			return
		case <-shutdown:
			return
		case data = <-p.frames:
		case data = <-p.mapFrames:
		case data = <-p.notices:
		case <-ping.C:
		}
		op, cancel := context.WithTimeout(ctx, 4*time.Second)
		var err error
		if data == nil {
			err = c.Ping(op)
		} else {
			err = c.Write(op, websocket.MessageText, data)
		}
		cancel()
		if err != nil {
			return
		}
	}
}
