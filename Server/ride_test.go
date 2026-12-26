package main

import (
	"encoding/json"
	"fmt"
	"math"
	"testing"
	"time"
)

func TestSprintClock(t *testing.T) {
	for world, lap := range laps {
		t.Run(world, func(t *testing.T) {
			var s rideState
			start := time.Now()
			results := 0
			for i := range 92 {
				m := sample(lap + sprintStart(lap) - 10.75 + float64(i)*2.5)
				m.SoloSpeed = m.Speed
				m.Ascent = 500 + float64(i)*0.1
				if !m.valid() {
					t.Fatal("valid frame rejected")
				}
				if s.advance(m, start.Add(time.Duration(i)*broadcastInterval), lap) {
					results++
				}
			}
			if results != 1 || s.best != 20 || s.last != 20 || s.pending.best != 20 {
				t.Fatal(results, s)
			}
			if s.pending.rides != 1 || s.pending.seconds != 22.75 || s.pending.meters != 227.5 || math.Abs(s.pending.ascent-9.1) > 1e-6 {
				t.Fatal("wrong incremental credit", s.pending)
			}
		})
	}
}

func TestGlenmoreFlying200(t *testing.T) {
	lap := laps["glenmore"]
	if lap != 400 {
		t.Fatal("wrong velodrome length", lap)
	}
	start := time.Now()
	p := testPeer("one", roomKey{world: "glenmore"})
	group := peloton{count: 2, x: 2, speed: 20}
	// Pass the gates twice, once on the exact line and once 1 m into
	// the next lap. The second effort is quicker and should replace the PB.
	for i := range 261 {
		at := float64(i) * 2.5
		m := sample(at)
		if i > 160 {
			m.Distance = 400 + float64(i-160)*4.01
			m.Speed = 16.04
		}
		m.SoloSpeed = m.Speed
		newBest := p.advance(m, start.Add(time.Duration(i)*broadcastInterval), lap)
		if newBest != (i == 160 || i == 260) {
			t.Fatalf("unexpected result at %g m", m.Distance)
		}
		if (group.pace(p, lap) == 0) != (math.Mod(m.Distance, 400) >= 150) {
			t.Fatalf("wrong pace exclusion at %g m", m.Distance)
		}
		if i == 160 && (p.best != 20 || p.position != 0) {
			t.Fatal("missed first finish", p.best, p.position)
		}
	}
	if p.best != 12.469 || p.pending.best != p.best || p.position != 1 || p.pending.rides != 1 {
		t.Fatal("wrong second finish", p.best, p.position, p.pending)
	}
}

func TestSprintRejectsBadSegments(t *testing.T) {
	for _, mode := range []string{"paused", "jump", "gap", "backwards", "no-power", "mismatched-speed", "climb", "mid-segment-join", "assisted"} {
		t.Run(mode, func(t *testing.T) {
			var s rideState
			start := time.Now()
			for i := range 92 {
				m := sample(239.25 + float64(i)*2.5)
				m.SoloSpeed = 0
				switch mode {
				case "assisted":
					if i == 30 {
						m.SoloSpeed = 8
					}
				case "paused":
					m.Paused = i == 30
				case "jump":
					if i == 30 {
						m.Distance += 100
					}
				case "gap":
					if i == 30 {
						start = start.Add(4 * time.Second)
					}
				case "backwards":
					if i == 30 {
						m.Distance -= 10
					}
				case "no-power":
					m.Watts = 0
				case "mismatched-speed":
					m.Speed = 4
				case "climb":
					if i == 30 {
						m.Ascent = 100
					}
				case "mid-segment-join":
					if i < 8 {
						continue
					}
				}
				if s.advance(m, start.Add(time.Duration(i)*broadcastInterval), 8000) {
					t.Fatalf("invalid result for %s", mode)
				}
			}
			if s.last != 0 || s.pending.best != 0 {
				t.Fatal("invalid result credited")
			}
		})
	}
}

func TestTickInput(t *testing.T) {
	good := sample(0)
	good.RPM = 300
	if !good.valid() {
		t.Fatal("high cadence rejected")
	}
	for _, change := range []func(*message){
		func(m *message) { m.Speed = 46 },
		func(m *message) { m.Distance = -1 },
		func(m *message) { m.RPM = 301 },
		func(m *message) { m.Ascent = math.NaN() },
		func(m *message) { m.Bike = " " },
		func(m *message) { m.Color = 1 << 24 },
		func(m *message) { m.Type = "sprint" },
	} {
		bad := good
		change(&bad)
		if bad.valid() {
			t.Fatal("invalid sample accepted", bad)
		}
	}
}

func testPeer(name string, key roomKey) *peer {
	return &peer{session: session{identity: identity{ID: name, Name: name}, expires: time.Now().Add(time.Hour)},
		cancel: func() {}, key: key, band: true, frames: make(chan []byte, 1), notices: make(chan []byte, 4)}
}

func TestPacingAcrossSeam(t *testing.T) {
	var b peloton
	p := testPeer("one", roomKey{})
	q := testPeer("two", roomKey{})
	p.advance(sample(7999), time.Now(), 8000)
	q.advance(sample(1), time.Now(), 8000)
	b.add(p, 8000)
	if b.pace(p, 8000) != 0 {
		t.Fatal("solo rider should be unassisted")
	}
	b.add(q, 8000)
	assertNear := func(v, w float64) {
		t.Helper()
		if math.Abs(v-w) > 1e-6 {
			t.Fatalf("pace %g, wanted %g", v, w)
		}
	}
	assertNear(b.pace(p, 8000), 8.16)
	assertNear(b.pace(q, 8000), 7.84)
	for _, value := range []float64{0, -1, 46} {
		q.previous.SoloSpeed = value
		var x peloton
		x.add(q, 8000)
		assertNear(x.speed, 10)
	}
	for _, pos := range []float64{200, 260, 395, 450} {
		p.position = pos
		assertNear(b.pace(p, 8000), 0)
	}
	p.position = 500
	p.previous.Paused = true
	assertNear(b.pace(p, 8000), 0)
}

type testFrame struct {
	Type, Leader     string
	Count            int
	Green            bool
	Pace, Best, Last float64
	Riders           []publicRider
}

func readFrame(t *testing.T, p *peer) testFrame {
	t.Helper()
	select {
	case data := <-p.frames:
		var v testFrame
		if err := json.Unmarshal(data, &v); err != nil {
			t.Fatal(err)
		}
		if v.Type != "state" {
			t.Fatal(v)
		}
		return v
	default:
		t.Fatal("missing frame")
	}
	return testFrame{}
}

func TestBoundedInterest(t *testing.T) {
	k := roomKey{world: "azure"}
	r := room{peers: make(map[string]*peer)}
	start := time.Now()
	for i := range 1000 {
		name := fmt.Sprintf("%04d", i)
		p := testPeer(name, k)
		p.advance(sample(float64(i*8)), start, 8000)
		r.peers[p.ID] = p
	}
	r.publish(start, 8000)
	r.publish(start, 8000)
	for i, p := range r.peers {
		v := readFrame(t, p)
		if len(v.Riders) != 12 || v.Count != 1000 {
			t.Fatal(v.Count, len(v.Riders))
		}
		seen := map[string]bool{}
		for _, x := range v.Riders {
			gap := math.Abs(math.Remainder(x.Distance-p.position, 8000))
			if seen[x.ID] || x.ID == i || gap > 48 {
				t.Fatal("invalid neighbor across seam", i, x.ID, gap)
			}
			seen[x.ID] = true
		}
		if len(p.frames) != 0 {
			t.Fatal("stale snapshot queue")
		}
	}
}

func TestRoomIsolationAndLeaders(t *testing.T) {
	h := newHub(nil)
	now := time.Now()
	k := roomKey{world: "azure"}
	join := func(id string, key roomKey, distance, best float64) *peer {
		p := testPeer(id, key)
		h.apply(event{kind: "join", p: p, when: now})
		h.apply(event{kind: "tick", p: p, when: now, msg: sample(distance)})
		p.best = best
		return p
	}
	a := join("one", k, 2, 20)
	b := join("two", k, 7999, 17)
	d := join("demo", k, 1, 16)
	d.demo = true
	f := join("far", k, 850, 24)
	other := join("separate", roomKey{"azure", "PRIVATE"}, 50, 9)
	h.rooms[k].publish(now, 8000)
	v := readFrame(t, a)
	if v.Count != 4 || len(v.Riders) < 2 || v.Riders[0].ID != d.ID || v.Riders[1].ID != b.ID || v.Best != 17 || v.Leader != b.Name || v.Green {
		t.Fatal(v)
	}
	for _, extra := range v.Riders[2:] {
		if !extra.Bot {
			t.Fatal("unexpected peer in room", extra.ID)
		}
	}
	if !readFrame(t, b).Green {
		t.Fatal("best real time not green")
	}
	if view := readFrame(t, d); !view.Green || view.Best != 16 || view.Leader != d.Name {
		t.Fatal(view)
	}
	if !h.rooms[k].takesLead(b, now) || h.rooms[k].takesLead(a, now) {
		t.Fatal("winner classification")
	}
	for _, p := range []*peer{f, other, b, b} {
		h.apply(event{kind: "cheer", p: a, msg: message{ID: p.ID}, when: now})
	}
	if len(f.notices)+len(other.notices) != 0 || len(b.notices) != 1 {
		t.Fatal("cheer bounds or cooldown")
	}
	b.previous.Paused = true
	h.rooms[k].publish(now, 8000)
	if !readFrame(t, a).Green {
		t.Fatal("green still held by paused rider")
	}
}

func TestReconnectAndReplacement(t *testing.T) {
	h := newHub(nil)
	now := time.Now()
	key := roomKey{world: "azure"}
	makeConnection := func() *peer {
		p := testPeer("rider", key)
		h.apply(event{kind: "join", p: p, when: now})
		return p
	}
	tick := func(p *peer, meter float64) {
		h.apply(event{kind: "tick", p: p, msg: sample(meter), when: now})
		now = now.Add(time.Second)
	}
	first := makeConnection()
	tick(first, 500)
	tick(first, 510)
	h.apply(event{kind: "leave", p: first, when: now})
	second := makeConnection()
	tick(second, 540)
	tick(second, 550)
	third := makeConnection()
	h.apply(event{kind: "leave", p: second, when: now})
	tick(third, 550)
	tick(third, 560)
	if h.online.Load() != 1 || h.users["rider"] != third {
		t.Fatal("old socket removed current rider")
	}
	h.apply(event{kind: "finish", p: third, when: now, ack: make(chan bool, 1)})
	if len(h.writes) != 3 || len(h.rooms) > 0 || len(h.resume) > 0 || h.online.Load() != 0 {
		t.Fatal("incomplete cleanup")
	}
	for i := range 3 {
		c := (<-h.writes).credit
		if c.meters != 10 || c.seconds != 1 || c.rides != map[int]int{0: 1}[i] {
			t.Fatal("duplicate or lost credit", c)
		}
	}
}

func TestSessionWinAndGuestExclusion(t *testing.T) {
	h := newHub(nil)
	now := time.Now()
	key := roomKey{world: "azure"}
	a := testPeer("person", key)
	b := testPeer("rival", key)
	g := testPeer("guest", key)
	g.Guest = true
	for _, p := range []*peer{a, b, g} {
		h.apply(event{kind: "join", p: p, when: now})
	}
	run := func(lap, speed, opponentBest float64) {
		b.best = opponentBest
		for i := range 100 {
			for _, p := range []*peer{a, b, g} {
				m := sample(lap*8000 + 232 + speed*0.25*float64(i))
				m.SoloSpeed = m.Speed
				m.Speed = speed
				m.SoloSpeed = speed
				if p == b {
					m = sample(525)
				}
				h.apply(event{kind: "tick", p: p, when: now, msg: m})
			}
			now = now.Add(broadcastInterval)
		}
	}
	run(0, 10, 0)
	run(1, 11, 21)
	run(2, 12, 19)
	if len(h.writes) != 3 {
		t.Fatal("unexpected persisted sprints", len(h.writes))
	}
	wins := 0
	for i := range 3 {
		c := (<-h.writes).credit
		if c.id != a.ID || c.best <= 0 {
			t.Fatal("bad sprint record", c)
		}
		if (i == 1) != (c.wins == 1) {
			t.Fatal("wrong winner", c)
		}
		wins += c.wins
	}
	if wins != 1 {
		t.Fatal("wins", wins)
	}
}

func TestDesignDelta(t *testing.T) {
	key := roomKey{world: "azure"}
	a, b := testPeer("a", key), testPeer("b", key)
	r := room{peers: map[string]*peer{"a": a, "b": b}}
	start := time.Now()
	ma, mb := sample(40), sample(60)
	a.advance(ma, start, 8000)
	b.advance(mb, start, 8000)
	for _, bad := range []string{"abc\"}", "abc\n", string(make([]byte, 6145))} {
		ma.Design = &bad
		if ma.valid() {
			t.Fatal("bad design accepted")
		}
	}
	want := func(expected string, sent bool) {
		t.Helper()
		r.publish(start, 8000)
		var frame struct {
			Designs bool
			Riders  []struct{ Design *string }
		}
		if err := json.Unmarshal(<-a.frames, &frame); err != nil {
			t.Fatal(err)
		}
		<-b.frames
		if !frame.Designs || len(frame.Riders) != 1 {
			t.Fatal("missing peer")
		}
		got := frame.Riders[0].Design
		if sent != (got != nil) || sent && *got != expected {
			t.Errorf("design delta %v for expected %s, sent=%t", got, expected, sent)
		}
	}
	want("", false)
	b.design = "YXNkZg=="
	want(b.design, true)
	want("", false)
	b.design = "dGVzdA=="
	want(b.design, true)
	b.position = 900
	r.publish(start, 8000)
	<-a.frames
	<-b.frames
	b.position = 60
	want(b.design, true)
	b.design = ""
	want("", true)
	want("", false)
}
