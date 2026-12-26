package main

import (
	"cmp"
	"context"
	"encoding/json"
	"log"
	"math"
	"slices"
	"strconv"
	"sync/atomic"
	"time"
)

const (
	maxNearby         = 12
	interestRange     = 400
	broadcastInterval = 250 * time.Millisecond
	heartbeatLimit    = 32 * time.Second
)

type roomKey struct{ world, code string }

// Designs are optional client-validated cosmetics. No design data goes to
// persistent storage. Keep only the previous visible set for delta delivery.
type visibleDesign struct{ id, data string }

type peer struct {
	session
	rideState
	votes                       tileVotes
	key                         roomKey
	demo, band, friends         bool
	offeredPacer                string
	schedule                    string
	roaming                     bool
	space                       string
	cancel                      context.CancelFunc
	frames                      chan []byte
	mapFrames                   chan []byte
	notices                     chan []byte
	joined, lastCheer, nextSave time.Time
	public                      []byte
	design                      string
	visible                     [maxNearby]visibleDesign
	hasDesigns                  bool
	voiceID                     string
	voiceBudget                 bucket
}

func (p *peer) moving() bool {
	m := p.previous
	return p.band && !m.Paused && m.Speed > 0.1 && m.Watts > 0
}
func (p *peer) ranked() bool { return !p.demo && !p.Guest }
func (p *peer) class() int {
	if p.demo {
		return 1
	}
	return 0
}

type room struct {
	bots      *botPack
	peers     map[string]*peer
	order     []*peer
	voiceRoom string
}

type event struct {
	kind    string
	account string
	p       *peer
	when    time.Time
	msg     message
	digest  [32]byte
	ack     chan bool
	inspect func()
}

type resume struct {
	key          roomKey
	until        time.Time
	meters       float64
	counted, won bool
}

type job struct {
	credit credit
	ack    chan bool
}

type hub struct {
	demand     chan int
	voice      *voiceConfig
	events     chan event
	done       chan struct{}
	online     atomic.Int64
	storeError atomic.Bool
	db         *store
	writes     chan job
	rooms      map[roomKey]*room
	scheduled  map[string]*room
	users      map[string]*peer
	resume     map[string]resume
}

func newHub(db *store) *hub {
	voice, err := voiceFromEnv()
	if err != nil {
		log.Printf("Voice disabled. %v", err)
	}
	return &hub{voice: voice, events: make(chan event, 16384), done: make(chan struct{}), db: db,
		writes: make(chan job, 8192), rooms: make(map[roomKey]*room),
		scheduled: make(map[string]*room), users: make(map[string]*peer), resume: make(map[string]resume)}
}

func (h *hub) revoke(id string, digest [32]byte) {
	select {
	case h.events <- event{kind: "logout", account: id, digest: digest, when: time.Now()}:
	case <-h.done:
	}
}

// A bounded, ordered write queue batches coincident disconnects and
// checkpoints. An explicit finish waits for its own WAL commit.
func (h *hub) persist(done chan struct{}) {
	defer close(done)
	for first := range h.writes {
		batch := []credit{first.credit}
		waiters := []chan bool{first.ack}
		for len(batch) < 256 && len(h.writes) > 0 {
			next := <-h.writes
			batch = append(batch, next.credit)
			waiters = append(waiters, next.ack)
		}
		err := h.db.save(batch)
		// PostgreSQL retries proven aborts inside the transaction. Replaying a
		// lost commit acknowledgement could credit the same distance twice.
		for retry := 1; err != nil && !h.db.postgres && retry <= 3; retry++ {
			time.Sleep(time.Duration(retry) * 100 * time.Millisecond)
			err = h.db.save(batch)
		}
		if err != nil {
			h.storeError.Store(true)
			log.Print("Activity commit failed after retries")
		}
		for _, ack := range waiters {
			if ack != nil {
				ack <- err == nil
			}
		}
	}
}

func (h *hub) save(p *peer, ack chan bool) {
	c := p.pending
	p.pending = credit{}
	// Even an empty final delta must wait behind recent checkpoints.
	if p.ranked() && (c.seconds > 0 || c.best > 0 || c.wins > 0 || ack != nil && p.counted) {
		c.id = p.ID
		if laps[p.key.world] > 0 {
			c.world = p.key.world
		}
		h.writes <- job{c, ack}
	} else if ack != nil {
		ack <- true
	}
}

func (h *hub) detach(p *peer, now time.Time, ack chan bool) {
	p.clearLocation()
	delete(h.users, p.ID)
	h.online.Add(-1)
	r := h.rooms[p.key]
	delete(r.peers, p.ID)
	if len(r.peers) == 0 {
		delete(h.rooms, p.key)
		if p.schedule != "" {
			delete(h.scheduled, p.schedule)
		}
	}
	if ack == nil {
		if p.ranked() && p.counted {
			h.resume[p.ID] = resume{p.key, now.Add(2 * time.Minute), p.previous.Distance, p.counted, p.won}
		}
		p.cancel()
	} else {
		delete(h.resume, p.ID)
	}
	h.save(p, ack)
}

func (h *hub) apply(e event) {
	p := e.p
	switch e.kind {
	case "inspect":
		e.inspect()
		return
	case "logout":
		if active := h.users[e.account]; active != nil && active.digest == e.digest {
			h.detach(active, e.when, nil)
		}
		return
	case "join":
		if old := h.users[p.ID]; old != nil {
			h.detach(old, e.when, nil)
		}
		r := h.rooms[p.key]
		if r == nil {
			r = &room{peers: make(map[string]*peer)}
			h.rooms[p.key] = r
			if p.schedule != "" {
				h.scheduled[p.schedule] = r
			}
		}
		r.peers[p.ID] = p
		if h.voice != nil {
			p.voiceID = randomID(16)
		}
		h.users[p.ID] = p
		p.votes.enabled = h.demand != nil && p.ranked() && p.key.code == "" && p.schedule == "" && trackWorld.MatchString(p.key.world)
		p.joined = e.when
		p.nextSave = e.when.Add(30 * time.Second)
		h.online.Add(1)
		return
	}
	// A late message from a replaced connection cannot affect the new rider.
	if h.users[p.ID] != p {
		if e.ack != nil {
			e.ack <- false
		}
		return
	}
	switch e.kind {
	case "leave", "finish":
		h.detach(p, e.when, e.ack)
	case "tick":
		// A bot ID visible on the road is not itself an invitation. Only
		// accept a selection made against this socket's recent offer.
		if e.msg.PacerID != p.offeredPacer || e.when.Sub(p.at) >= 3*time.Second {
			e.msg.PacerID = ""
		}
		if e.msg.Friends != nil && !p.Guest && p.schedule == "" {
			p.friends = *e.msg.Friends
		}
		if e.msg.RoamBearing != nil && p.space == "" {
			// A withdrawn fix must never downgrade a roaming session to
			// a joinable ordinary GPX room with the same random track ID.
			p.roaming = true
			p.band = false
		}
		if e.msg.Design != nil {
			p.design = *e.msg.Design
		}
		if p.at.IsZero() && p.ranked() {
			if prev, ok := h.resume[p.ID]; ok && prev.key == p.key && e.when.Before(prev.until) && e.msg.Distance >= prev.meters {
				p.counted, p.won = prev.counted, prev.won
			}
			delete(h.resume, p.ID)
		}
		prev, before := p.previous, p.pending.meters
		lap := laps[p.key.world]
		result := p.advance(e.msg, e.when, lap)
		// Only public, fixed loops have a shared lap and a known road.
		r := h.rooms[p.key]
		if r.bots == nil && lap > 0 && p.key.code == "" && p.schedule == "" && p.space == "" {
			r.bots = newBotPack(p.key.world, lap, p.position, e.when)
		}
		p.votes.observe(prev, e.msg, p.pending.meters-before, h.demand)
		if result && p.ranked() {
			if !p.won && r.takesLead(p, e.when) {
				p.won = true
				p.pending.wins++
			}
			h.save(p, nil)
		}
		if e.msg.VoiceToken && h.voice != nil {
			h.voice.offer(r, p, e.when)
		}
	case "cheer":
		target := h.rooms[p.key].peers[e.msg.ID]
		if target != nil && target != p && !target.at.IsZero() && !p.at.IsZero() && e.when.Sub(p.lastCheer) >= 2*time.Second {
			d := target.position - p.position
			if p.space != "" || target.space != "" {
				a, ok := p.locate(e.when)
				b, other := target.locate(e.when)
				if !ok || !other || target.space != p.space {
					return
				}
				d, _, _, _ = a.delta(b)
			} else if lap := laps[p.key.world]; lap > 0 {
				d = math.Remainder(d, lap)
			}
			if math.Abs(d) > interestRange {
				return
			}
			p.lastCheer = e.when
			b, _ := json.Marshal(map[string]string{"type": "cheer", "id": p.ID, "name": p.Name})
			select {
			case target.notices <- b:
			default:
			}
		}
	}
}

// A win requires passing at least one other active registered rider's time.
// Finishing alone or inheriting a vacant lead grants no win.
func (r *room) takesLead(p *peer, now time.Time) bool {
	opponent := false
	for _, other := range r.peers {
		if other == p || !other.ranked() || other.best == 0 || !other.active(now) {
			continue
		}
		if other.best <= p.best {
			return false
		}
		opponent = true
	}
	return opponent
}

func (p *peer) active(now time.Time) bool {
	return !p.previous.Paused && !p.at.IsZero() && now.Sub(p.at) < 3*time.Second
}

func (h *hub) run(ctx context.Context) {
	dbDone := make(chan struct{})
	go h.persist(dbDone)
	defer close(h.done)
	if h.demand != nil {
		done := make(chan struct{})
		go h.collectDemand(done)
		defer func() { close(h.demand); <-done }()
	}
	t := time.NewTicker(broadcastInterval)
	defer t.Stop()
	for {
		select {
		case <-ctx.Done():
			for _, p := range h.users {
				h.detach(p, time.Now(), nil)
			}
			close(h.writes)
			<-dbDone
			return
		case e := <-h.events:
			h.apply(e)
		case now := <-t.C:
			for id, retry := range h.resume {
				if !now.Before(retry.until) {
					delete(h.resume, id)
				}
			}
			markers := h.publishLocations(now)
			for key, r := range h.rooms {
				for _, p := range r.peers {
					last := p.at
					if last.IsZero() {
						last = p.joined
					}
					if now.Sub(last) > heartbeatLimit || !now.Before(p.expires) {
						h.detach(p, now, nil)
						continue
					}
					if !now.Before(p.nextSave) {
						h.save(p, nil)
						p.nextSave = now.Add(30 * time.Second)
					}
				}
				r.publish(now, laps[key.world], markers[key.code]...)
			}
		}
	}
}

func (r *room) publish(now time.Time, lap float64, markers ...mapMarker) {
	if r.bots != nil {
		r.bots.advance(now)
	}
	var leaders [2]*peer
	var band [2]peloton
	var streets spatialIndex
	clear(r.order)
	r.order = r.order[:0]
	for _, p := range r.peers {
		if p.at.IsZero() {
			continue
		}
		r.order = append(r.order, p)
		if !p.active(now) {
			continue
		}
		t := p.class()
		if p.space == "" {
			band[t].add(p, lap)
		} else if pos, ok := p.locate(now); ok {
			if streets == nil {
				streets = make(spatialIndex)
			}
			cell := pos.cell()
			streets[cell] = append(streets[cell], spatialRider{p, pos})
		}
		best := leaders[t]
		if p.best > 0 && (best == nil || p.best < best.best || p.best == best.best && p.ID < best.ID) {
			leaders[t] = p
		}
	}
	// Sort only once per room and tick. Each recipient then merges two
	// neighbor lists, capped independently of total room population.
	slices.SortFunc(r.order, func(a, b *peer) int {
		if i := cmp.Compare(a.position, b.position); i != 0 {
			return i
		}
		return cmp.Compare(a.ID, b.ID)
	})
	for _, p := range r.order {
		m := p.previous
		if !p.active(now) {
			// A GPX distance identifies a position to riders who have the
			// track. Hide paused and stale fixes on the road as well as the map.
			if lap == 0 {
				p.public = nil
				continue
			}
			m.Speed = 0
			m.Watts = 0
			m.RPM = 0
		}
		v := publicRider{ID: p.ID, Name: p.Name, Distance: m.Distance, Speed: m.Speed, Watts: m.Watts,
			RPM: m.RPM, Bike: m.Bike, Color: m.Color, Green: leaders[p.class()] == p, Demo: p.demo}
		p.public, _ = json.Marshal(v)
	}
	var prefix [2][]byte
	for tier, leader := range leaders {
		v := struct {
			Type     string  `json:"type"`
			Count    int     `json:"count"`
			Leader   string  `json:"leader"`
			LeaderID string  `json:"leaderID,omitempty"`
			Best     float64 `json:"best"`
		}{Type: "state", Count: len(r.peers)}
		if leader != nil {
			v.Leader, v.LeaderID = leader.Name, leader.ID
			v.Best = leader.best
		}
		raw, _ := json.Marshal(v)
		prefix[tier] = raw[:len(raw)-1]
	}
	for i, p := range r.order {
		if len(p.frames) > 0 {
			continue
		}
		tier := p.class()
		pace := 0.0
		var nearby []neighbor
		if p.space != "" {
			if pos, ok := p.locate(now); ok {
				nearby = streets.closest(p, pos)
				pace = streetPace(p, nearby)
			}
		} else if p.active(now) {
			pace = band[tier].pace(p, lap)
		}
		size := 180 + min(maxNearby, len(r.order)-1)*195
		if r.bots != nil {
			size = 180 + maxNearby*195
		}
		b := make([]byte, 0, size)
		b = append(b, prefix[tier]...)
		b = append(b, `,"designs":true,"green":`...)
		b = strconv.AppendBool(b, leaders[tier] == p)
		b = append(b, `,"last":`...)
		b = strconv.AppendFloat(b, p.last, 'f', -1, 64)
		b = append(b, `,"liveMap":true`...)
		if p.supportsPublicRide() {
			b = append(b, `,"publicRide":true`...)
		}
		if p.votes.enabled {
			b = append(b, `,"mapDemand":true`...)
		}
		if p.allowsRoamJoin() {
			b = append(b, `,"roamJoin":true`...)
		}
		if p.key.privateTrack() {
			b = append(b, `,"mapAvailable":true`...)
			if !p.previous.LiveMap && p.sharing(now) {
				b = appendLocations(b, markers, p.ID)
			}
		}
		if p.voiceID != "" {
			b = append(b, `,"voiceAvailable":true`...)
		}
		b = append(b, `,"riders":[`...)
		var offer *pacerOffer
		if p.space != "" {
			b = streetRiders(b, p, nearby, now)
		} else {
			b, offer = r.neighbors(b, i, lap, now)
		}
		b = append(b, ']')
		p.offeredPacer = ""
		if offer != nil {
			p.offeredPacer = offer.ID
			data, _ := json.Marshal(offer)
			b = append(b, `,"pacer":`...)
			b = append(b, data...)
			pace = offer.pace(p, lap, now)
		}
		if p.previous.PacerID != p.offeredPacer {
			p.previous.PacerID = ""
		}
		b = append(b, `,"pace":`...)
		b = strconv.AppendFloat(b, pace, 'f', 2, 64)
		b = append(b, '}')
		select {
		case p.frames <- b:
		default:
		}
	}
}

func (r *room) neighbors(b []byte, i int, lap float64, now time.Time) ([]byte, *pacerOffer) {
	order := r.order
	n := len(order)
	me := order[i]
	var visible [maxNearby]visibleDesign
	hasDesigns := false
	if me.public == nil {
		me.visible, me.hasDesigns = visible, false
		return b, nil
	}
	written := 0

	left, right := (i+n-1)%n, (i+1)%n
	for k := 0; k < min(maxNearby, n-1); k++ {
		back := order[i].position - order[left].position
		ahead := order[right].position - order[i].position
		if lap == 0 {
			if left >= i {
				back = math.Inf(1)
			}
			if right <= i {
				ahead = math.Inf(1)
			}
		} else {
			if back < 0 {
				back += lap
			}
			if ahead < 0 {
				ahead += lap
			}
		}
		if min(back, ahead) > interestRange {
			break
		}
		p := order[right]
		if back < ahead || back == ahead && k%2 == 0 {
			p = order[left]
			left = (left + n - 1) % n
		} else {
			right = (right + 1) % n
		}
		if p.public == nil || p.space != "" {
			continue
		}
		if written > 0 {
			b = append(b, ',')
		}
		written++
		b = append(b, p.public...)
		b = appendDetails(b, me, p, min(back, ahead), now, &visible[k])
		hasDesigns = hasDesigns || p.design != ""
	}
	me.visible = visible
	me.hasDesigns = hasDesigns
	// A bot never displaces a person, their design delta or their voice ID.
	if r.bots != nil && written < maxNearby {
		group, offer := r.bots.offer(me, now)
		return r.bots.appendNearby(b, me.position, written, group), offer
	}
	return b, nil
}

func appendDetails(b []byte, me, p *peer, distance float64, now time.Time, visible *visibleDesign) []byte {
	if me.inVoice(now) && distance <= voiceRange && p.inVoice(now) {
		// voiceID is server-generated, URL-safe base64.
		b = append(b[:len(b)-1], `,"voiceID":"`...)
		b = append(b, p.voiceID...)
		b = append(b, '"', '}')
	}
	if p.design == "" && !me.hasDesigns {
		return b
	}
	previous := ""
	for _, v := range me.visible {
		if v.id == p.ID {
			previous = v.data
			break
		}
	}
	if p.design != "" {
		*visible = visibleDesign{p.ID, p.design}
	}
	if previous != p.design {
		// Only base64 characters are allowed by message.valid().
		b = append(b[:len(b)-1], `,"design":"`...)
		b = append(b, p.design...)
		b = append(b, '"', '}')
	}
	return b
}
