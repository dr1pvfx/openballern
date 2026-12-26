package main

import (
	"context"
	"encoding/json"
	"fmt"
	"math"
	"slices"
	"strings"
	"testing"
	"time"
	"unicode/utf8"

	"github.com/coder/websocket/wsjson"
)

func TestBotsOnPublicLoops(t *testing.T) {
	now := time.Unix(1750000000, 0)
	for world, lap := range laps {
		t.Run(world, func(t *testing.T) {
			start := lap - 5
			pack := newBotPack(world, lap, start, now)
			names, ids := map[string]bool{}, map[string]bool{}
			for _, b := range pack.order {
				if !b.Bot || !b.Demo || b.Green || !strings.HasPrefix(b.Name, "Bot · ") ||
					utf8.RuneCountInString(b.Name) > 30 || len(b.ID) > 32 || !strings.HasPrefix(b.ID, "bot-") ||
					names[b.Name] || ids[b.ID] || !bikePattern.MatchString(b.Bike) || b.Color > 0xffffff {
					t.Fatal("invalid or duplicate bot", b.publicRider)
				}
				names[b.Name], ids[b.ID] = true, true
			}
			for _, position := range []float64{start, 0, lap / 3, lap / 2} {
				buf := pack.appendNearby([]byte("["), position, 0, nil)
				var riders []publicRider
				if err := json.Unmarshal(append(buf, ']'), &riders); err != nil {
					t.Fatal(err)
				}
				if len(riders) < 5 || len(riders) > maxNearby {
					t.Fatal("bad nearby population", len(riders))
				}
				seen := map[string]bool{}
				last, closestAhead := 0.0, math.Inf(1)
				for _, b := range riders {
					gap := math.Remainder(b.Distance-position, lap)
					if seen[b.ID] || math.Abs(gap) < last || math.Abs(gap) > interestRange {
						t.Fatal("invalid nearby order", gap, b.ID)
					}
					if gap > 0 {
						closestAhead = min(closestAhead, gap)
					}
					seen[b.ID], last = true, math.Abs(gap)
				}
				if closestAhead > 120 || position == start && closestAhead > 38 {
					t.Fatal("no company in view", closestAhead)
				}
			}
		})
	}
}

func TestBotsShareMotionWithoutPresence(t *testing.T) {
	h := newHub(nil)
	now := time.Unix(1750000000, 0)
	key := roomKey{world: "azure"}
	join := func(id string, position float64) *peer {
		p := testPeer(id, key)
		h.apply(event{kind: "join", p: p, when: now})
		h.apply(event{kind: "tick", p: p, when: now, msg: sample(position)})
		return p
	}
	a := join("one", 7997)
	r := h.rooms[key]
	r.publish(now, 8000)
	first := readFrame(t, a)
	if first.Count != 1 || first.Pace != 0 || first.Green || first.Leader != "" || len(first.Riders) == 0 || r.takesLead(a, now) {
		t.Fatal(first)
	}
	id := first.Riders[0].ID
	h.apply(event{kind: "cheer", p: a, when: now, msg: message{ID: id}})
	if !a.lastCheer.IsZero() || len(a.notices) > 0 {
		t.Fatal("bot interacted")
	}
	now = now.Add(broadcastInterval)
	b := join("two", 7997)
	b.demo = true
	r.publish(now, 8000)
	x, y := readFrame(t, a), readFrame(t, b)
	if x.Count != 2 || x.Pace != 0 || y.Pace != 0 || x.Riders[0].ID != b.ID || y.Riders[0].ID != a.ID ||
		!slices.Equal(x.Riders[1:], y.Riders[1:]) {
		t.Fatal("co-located riders disagree", x, y)
	}
	i := slices.IndexFunc(x.Riders, func(r publicRider) bool { return r.ID == id })
	if i < 1 || x.Riders[i].Distance <= first.Riders[0].Distance {
		t.Fatal("bot reset on second join")
	}
	if h.online.Load() != 2 || len(h.users) != 2 || len(r.peers) != 2 || strings.Contains(string(h.courseMapFrame(key, now)), "bot-") {
		t.Fatal("bot counted as a person")
	}
	for i := range maxNearby {
		join(fmt.Sprint(i), 100+float64(i))
	}
	r.publish(now, 8000)
	crowded := readFrame(t, a)
	if len(crowded.Riders) != maxNearby || slices.ContainsFunc(crowded.Riders, func(r publicRider) bool { return r.Bot }) {
		t.Fatal("bot displaced a person", crowded)
	}
	for _, p := range r.peers {
		h.apply(event{kind: "leave", p: p, when: now})
	}
	if h.online.Load() != 0 || len(h.rooms) != 0 || len(h.writes) != 0 {
		t.Fatal("room, activity or presence outlived peers")
	}
}

func TestBotsStayOffOtherRoads(t *testing.T) {
	for _, key := range []roomKey{{"azure", "PRIVATE"}, {"glenmore", "OZEAAAAAAAAAAAAA"}, {"gpx-abc", ""}, {atlasWorld, ""}, {gridWorld, ""}} {
		h := newHub(nil)
		now := time.Now()
		p := testPeer("one", key)
		h.apply(event{kind: "join", p: p, when: now})
		h.apply(event{kind: "tick", p: p, when: now, msg: sample(0)})
		if h.rooms[key].bots != nil {
			t.Fatal("bots in", key)
		}
	}
}

func TestBotWorkoutsAndGravity(t *testing.T) {
	start := time.Unix(1750000000, 0)
	flat := newBotPack("glenmore", 400, 0, start)
	var easy, intervals, wrapped bool
	for _, b := range flat.order {
		easy = easy || b.work == 0
		intervals = intervals || b.work > 0
	}
	if !easy || !intervals {
		t.Fatal("missing workout variety")
	}
	for i := range 4 * 300 {
		flat.advance(start.Add(time.Duration(i+1) * broadcastInterval))
		for _, b := range flat.order {
			if !(b.Speed > 4 && b.Speed < 15 && b.RPM >= 55 && b.RPM <= 115 && b.Watts > 30 && b.Watts < 500) {
				t.Fatal(b.publicRider)
			}
			if b.work == 0 && math.Abs(b.power-b.baseWatts) > 0.1*b.baseWatts {
				t.Fatal("endurance rider surging")
			}
			if b.work > 0 && i > 60 {
				phase := math.Mod(b.seconds, b.work+b.recovery)
				if phase > 15 && phase < b.work && b.power < 1.3*b.baseWatts || phase > b.work+15 && b.power > 0.85*b.baseWatts {
					t.Fatal("missing effort or recovery")
				}
			}
			wrapped = wrapped || b.Distance > 400 && b.position < 2
		}
	}
	if !wrapped {
		t.Fatal("lap never wrapped")
	}
	climb := newBotPack("summitpass", laps["summitpass"], 0, start)
	var uphill, downhill bool
	for _, b := range climb.order {
		grade := climb.rise(b.position)
		uphill = uphill || grade > 0.06 && b.Speed < 6 && b.Watts > 0
		downhill = downhill || grade < -0.07 && b.Speed > 15 && b.Watts == 0 && b.RPM == 0
	}
	if !uphill || !downhill {
		t.Fatal("missing climb or coasting")
	}
}

func TestBotCoastingThresholds(t *testing.T) {
	b := rideBot{baseWatts: 180, cadence: 85}
	b.Speed = 14
	b.pedal(0, 0)
	if b.RPM == 0 {
		t.Fatal("stationary cranks on the flat")
	}
	b.Speed = 15.1
	b.pedal(-0.04, 0.25)
	for _, speed := range []float64{14.9, 14, 14.1, 13.9, 12.6} {
		b.Speed = speed
		b.pedal(-0.04, 0.25)
		if b.RPM != 0 || b.Watts != 0 {
			t.Fatal("intermittent pedaling while coasting", speed)
		}
	}
	b.Speed = 12.4
	b.pedal(-0.04, 0.25)
	if b.RPM == 0 || b.Watts <= 0 || b.Watts > 50 {
		t.Fatal("did not ease back into pedaling", b.publicRider)
	}
}

func TestBotWebSocket(t *testing.T) {
	f := local(t)
	var guest ticket
	f.api(t, "/v1/guest", struct{}{}, "", 200, &guest)
	c := f.rider(t, guest, "world=azure&band=1&demo=1", sample(0))
	ctx, cancel := context.WithTimeout(t.Context(), 4*time.Second)
	defer cancel()
	var frame testFrame
	if err := wsjson.Read(ctx, c, &frame); err != nil {
		t.Fatal(err)
	}
	if frame.Count != 1 || frame.Pace != 0 || len(frame.Riders) == 0 || !frame.Riders[0].Bot {
		t.Fatal(frame)
	}
	var health struct{ Online int }
	f.api(t, "/health", nil, "", 200, &health)
	if health.Online != 1 {
		t.Fatal(health)
	}
}
