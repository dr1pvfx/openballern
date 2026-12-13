package main

import (
	"bytes"
	"context"
	"encoding/json"
	"fmt"
	"math"
	"strings"
	"testing"
	"time"

	"github.com/coder/websocket"
	"github.com/coder/websocket/wsjson"
)

func markerTick(at float64) message {
	m := sample(at)
	lat, lon := 0.0, 0.0
	m.Latitude, m.Longitude = &lat, &lon
	return m
}

type markerFrame struct {
	testFrame
	MapAvailable bool
	Locations    []struct{ ID, Name, TrackID string }
}

func TestGPXMarkerPolicy(t *testing.T) {
	f := local(t)
	var guest ticket
	f.api(t, "/v1/guest", struct{}{}, "", 200, &guest)
	for _, id := range []string{"", "Z", "FF", "abcx", strings.Repeat("a", 33)} {
		f.api(t, "/v1/ride?world=gpx-"+id, nil, guest.Token, 400, nil)
	}
	for _, query := range []string{"world=azure&room=TEST", "world=gpx-abc123", "world=azure"} {
		ctx, cancel := context.WithTimeout(t.Context(), 3*time.Second)
		c, err := f.dial(ctx, guest.Token, query)
		if err != nil {
			cancel()
			t.Fatal(err)
		}
		if err := wsjson.Write(ctx, c, markerTick(10)); err != nil {
			cancel()
			t.Fatal(err)
		}
		_, _, err = c.Read(ctx)
		cancel()
		c.CloseNow()
		if websocket.CloseStatus(err) != websocket.StatusPolicyViolation {
			t.Fatal("expected rejection outside a private route")
		}
	}

	if !markerTick(5).valid() {
		t.Fatal("zero-valued coordinates are valid")
	}
	paused := markerTick(5)
	paused.Paused, paused.LiveMap = true, true
	if !paused.valid() {
		t.Fatal("live map coordinates must remain valid while paused")
	}
	for _, change := range []func(*message){
		func(m *message) { m.Paused = true },
		func(m *message) { m.Latitude = nil },
		func(m *message) { m.Longitude = nil },
		func(m *message) { *m.Latitude = math.NaN() },
		func(m *message) { *m.Latitude = -90.01 },
		func(m *message) { *m.Longitude = 180.01 },
		func(m *message) { m.Type = "finish" },
	} {
		m := markerTick(5)
		change(&m)
		if m.valid() {
			t.Fatal("invalid position accepted")
		}
	}
}

func TestLiveMapRoomSnapshots(t *testing.T) {
	now := time.Now()
	h := newHub(nil)
	add := func(id, world, code string, m message) *peer {
		p := testPeer(id, roomKey{world, code})
		p.mapFrames = make(chan []byte, 1)
		h.apply(event{kind: "join", p: p, when: now})
		h.apply(event{kind: "tick", p: p, msg: m, when: now})
		return p
	}
	point := markerTick(77)
	point.LiveMap, point.Paused = true, true
	public := add("public", "gpx-abc", "", point)
	private := add("private", "gpx-abc", "ONE", point)
	for i := range maxMarkers + 12 {
		add(fmt.Sprintf("public%03d", i), "gpx-def", "", point)
	}
	lap := sample(8060)
	lap.LiveMap, lap.Paused = true, true
	course := add("course", "azure", "", lap)
	add("far", "azure", "", sample(4100))
	add("differentCourse", "dunes", "", lap)
	add("differentRoom", "azure", "ONE", lap)

	read := func(p *peer) []byte {
		t.Helper()
		select {
		case data := <-p.mapFrames:
			return data
		default:
			t.Fatal("no map frame")
			return nil
		}
	}
	h.publishLocations(now)
	var geographic markerFrame
	if err := json.Unmarshal(read(public), &geographic); err != nil {
		t.Fatal(err)
	}
	if len(geographic.Locations) != maxMarkers+13 || geographic.Locations[0].ID != "public" {
		t.Fatal("public map must show all geographic riders across routes")
	}
	if data := read(private); bytes.Contains(data, []byte(`"id":"public"`)) ||
		!bytes.Contains(data, []byte(`"id":"private"`)) {
		t.Fatal("private geographic room leaked")
	}
	var virtual struct {
		Course []struct {
			ID       string
			Distance float64
		}
	}
	if err := json.Unmarshal(read(course), &virtual); err != nil {
		t.Fatal(err)
	}
	if len(virtual.Course) != 2 || virtual.Course[0].ID != "course" || virtual.Course[0].Distance != 60 ||
		virtual.Course[1].ID != "far" || virtual.Course[1].Distance != 4100 {
		t.Fatal("course map must include distant and paused riders in the same room and world")
	}
	now = now.Add(3 * time.Second)
	h.apply(event{kind: "tick", p: public, msg: point, when: now})
	h.publishLocations(now)
	if data := read(public); bytes.Contains(data, []byte(`"id":"public000"`)) {
		t.Fatal("expired positions are still on the map")
	}
}

func TestLiveMapPublicPausedSocket(t *testing.T) {
	f := local(t)
	var guest ticket
	f.api(t, "/v1/guest", struct{}{}, "", 200, &guest)
	ctx, cancel := context.WithTimeout(t.Context(), 3*time.Second)
	defer cancel()
	c, err := f.dial(ctx, guest.Token, "world=gpx-abc123")
	if err != nil {
		t.Fatal(err)
	}
	defer c.CloseNow()
	tick := markerTick(5)
	if err := wsjson.Write(ctx, c, sample(5)); err != nil {
		t.Fatal(err)
	}
	var state struct {
		Type    string
		LiveMap bool
	}
	if err := wsjson.Read(ctx, c, &state); err != nil || state.Type != "state" || !state.LiveMap {
		t.Fatalf("public state lacks live map capability: %+v, %v", state, err)
	}
	tick.Paused, tick.LiveMap = true, true
	if err := wsjson.Write(ctx, c, tick); err != nil {
		t.Fatal(err)
	}
	for {
		var frame struct {
			Type      string
			Locations []struct{ ID string }
		}
		if err := wsjson.Read(ctx, c, &frame); err != nil {
			t.Fatal(err)
		}
		if frame.Type == "map" {
			if len(frame.Locations) != 1 || frame.Locations[0].ID != guest.ID {
				t.Fatal("paused public rider missing from the map")
			}
			break
		}
	}
}

func TestGPXMapAndRoadIsolation(t *testing.T) {
	now := time.Now()
	h := newHub(nil)
	add := func(id, world, code string, m message) *peer {
		p := testPeer(id, roomKey{world, code})
		h.apply(event{kind: "join", p: p, when: now})
		h.apply(event{kind: "tick", p: p, msg: m, when: now})
		return p
	}
	a := add("a", "gpx-abc", "ONE", markerTick(2))
	b := add("b", "gpx-abc", "ONE", sample(5))
	c := add("c", "gpx-def", "ONE", markerTick(2))
	d := add("d", "gpx-abc", "TWO", markerTick(2))
	e := add("e", "gpx-abc", "ONE", markerTick(7998))
	f := add("f", "gpx-abc", "", sample(2))
	g := add("g", "azure", "ONE", sample(2))

	publish := func() map[string]markerFrame {
		t.Helper()
		groups := h.locationFrames(now)
		for k, r := range h.rooms {
			r.publish(now, laps[k.world], groups[k.code]...)
		}
		frames := map[string]markerFrame{}
		for id, p := range h.users {
			var frame markerFrame
			select {
			case data := <-p.frames:
				if err := json.Unmarshal(data, &frame); err != nil {
					t.Fatal(err)
				}
			default:
				t.Fatal("no state frame")
			}
			frames[id] = frame
		}
		return frames
	}
	frames := publish()
	x := frames[a.ID]
	if x.Count != 3 || len(x.Riders) != 1 || x.Riders[0].ID != b.ID || !(x.Pace > 0) || len(frames[e.ID].Riders) != 0 {
		t.Fatal("nearby riders must share the room and track without wrapping")
	}
	if !x.MapAvailable || len(x.Locations) != 2 || x.Locations[0].ID != c.ID || x.Locations[0].TrackID != "def" || x.Locations[1].ID != e.ID {
		t.Fatal("missing or misplaced consenting markers")
	}
	if !frames[b.ID].MapAvailable || frames[b.ID].Locations != nil || len(frames[d.ID].Locations) != 0 ||
		frames[f.ID].MapAvailable || frames[g.ID].MapAvailable || frames[g.ID].Locations != nil {
		t.Fatal("map audience not limited to consenting private route peers")
	}
	if frames[c.ID].Count != 1 || frames[c.ID].Pace != 0 || len(frames[c.ID].Riders) != 0 {
		t.Fatal("cross-route markers affected the road")
	}
	h.apply(event{kind: "cheer", p: a, when: now, msg: message{ID: e.ID}})
	h.apply(event{kind: "cheer", p: a, when: now, msg: message{ID: c.ID}})
	if len(e.notices) > 0 || len(c.notices) > 0 {
		t.Fatal("cheer left the track or interest range")
	}
	now = now.Add(time.Second)
	h.apply(event{kind: "tick", p: c, when: now, msg: sample(7)})
	h.apply(event{kind: "tick", p: e, when: now, msg: message{Type: "tick", Bike: "terraRace", Paused: true}})
	frames = publish()
	if len(frames[a.ID].Locations) > 0 || len(frames[c.ID].Locations) > 0 || len(frames[e.ID].Locations) > 0 {
		t.Fatal("withdrawal or pause left a map position")
	}
	if seen := frames[a.ID].Riders; len(seen) != 1 || seen[0].ID != b.ID || len(frames[e.ID].Riders) != 0 {
		t.Fatal("paused GPX distance visible in nearby rider data")
	}
	now = now.Add(2 * time.Second)
	h.apply(event{kind: "tick", p: c, when: now, msg: markerTick(12)})
	frames = publish()
	if a.previous.Latitude != nil || len(frames[c.ID].Locations) > 0 {
		t.Fatal("inactive map position retained")
	}
	h.apply(event{kind: "leave", p: c, when: now})
	if c.previous.Latitude != nil || c.previous.Longitude != nil {
		t.Fatal("position retained on departure")
	}
}

func TestGPXLinearPacingAndStats(t *testing.T) {
	now := time.Now()
	k := roomKey{"gpx-00", "ONE"}
	p, q := testPeer("p", k), testPeer("q", k)
	p.advance(markerTick(249), now, 0)
	q.advance(sample(251), now, 0)
	var band peloton
	band.add(p, 0)
	band.add(q, 0)
	if !(band.pace(p, 0) > 8 && band.pace(q, 0) < 8) {
		t.Fatal("linear pacing disabled by a fictional sprint")
	}
	for i := 1; i < 100; i++ {
		if p.advance(markerTick(249+float64(i)*2.5), now.Add(time.Duration(i)*broadcastInterval), 0) {
			t.Fatal("unexpected GPX sprint")
		}
	}
	h := newHub(nil)
	h.save(p, nil)
	select {
	case j := <-h.writes:
		if j.credit.world != "" || j.credit.best != 0 || j.credit.meters != 247.5 || j.credit.rides != 1 {
			t.Fatal("GPX stats must be global aggregates")
		}
	default:
		t.Fatal("no aggregate credit")
	}
}

func TestGPXMarkerLimit(t *testing.T) {
	now := time.Now()
	h := newHub(nil)
	k := roomKey{"gpx-a", "ROOM"}
	for i := range maxMarkers + 12 {
		p := testPeer(fmt.Sprintf("test%03d", i), k)
		p.advance(markerTick(0), now, 0)
		h.users[p.ID] = p
	}
	data := appendLocations([]byte(`{"test":true`), h.locationFrames(now)[k.code], "test000")
	var frame markerFrame
	if err := json.Unmarshal(append(data, '}'), &frame); err != nil {
		t.Fatal(err)
	}
	if len(frame.Locations) != maxMarkers || bytes.Contains(data, []byte("test000")) {
		t.Fatal("expected bounded markers excluding self")
	}
}
