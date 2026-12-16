package main

import (
	"bytes"
	"context"
	"encoding/json"
	"math"
	"strings"
	"testing"
	"time"

	"github.com/coder/websocket/wsjson"
)

func TestPublicRoutePresence(t *testing.T) {
	f := local(t)
	a, b, outsider := f.member(t, "Alice"), f.member(t, "Bob"), f.member(t, "Carol")
	f.pair(t, a, b)
	f.friendship(t, a, outsider, "request", 200)
	world := "gpx-" + strings.Repeat("a", 32)
	m := markerTick(917)
	m.LiveMap, m.PublicRide, m.Paused = true, true, true
	*m.Latitude, *m.Longitude = 54.123, -3.456
	degrees := 0.0
	m.RouteBearing = &degrees
	// No friends=1 query or separate visibility setting is needed.
	socket := f.rider(t, a, "world="+world+"&room=CLUB&band=1", m)
	row := f.view(t, b).Friends[0]
	if !row.Live || row.LiveWorld != world || !row.LiveRoutePosition || row.LiveRoam || !row.LiveBand {
		t.Fatal("expected a joinable paused GPX with a virtual street fallback")
	}
	var raw json.RawMessage
	f.api(t, "/v1/social", nil, b.Token, 200, &raw)
	for _, field := range []string{"latitude", "longitude", "bearing", "room", "club"} {
		if bytes.Contains(bytes.ToLower(raw), []byte(field)) {
			t.Fatal("join-only data in friend list", field)
		}
	}
	if f.view(t, outsider).Friends[0].Live {
		t.Fatal("pending friendship had live visibility")
	}
	f.target(t, outsider, "username", a.Name, 404)
	target := f.target(t, b, "username", a.Name, 200)
	if target.World != world || target.Room != "CLUB" || !target.Band || target.Distance != m.Distance ||
		target.RouteLatitude == nil || *target.RouteLatitude != *m.Latitude || target.RouteLongitude == nil ||
		*target.RouteLongitude != *m.Longitude || target.RouteBearing == nil || *target.RouteBearing != 0 ||
		target.RoamLatitude != nil {
		t.Fatal("expected both the exact route offset and the current virtual point")
	}
	ctx, cancel := context.WithTimeout(t.Context(), 3*time.Second)
	defer cancel()
	if err := wsjson.Write(ctx, socket, message{Type: "finish"}); err != nil {
		t.Fatal(err)
	}
	expectClosed(t, socket)
	f.target(t, b, "username", a.Name, 404)
}

func TestPublicRoamNeedsNoRoom(t *testing.T) {
	f := local(t)
	a, b := f.member(t, "Alice"), f.member(t, "Bob")
	f.pair(t, a, b)
	world := "gpx-" + strings.Repeat("b", 32)
	if !validSpace("atlas", world, "", false) {
		t.Fatal("portable client cannot join native open roam")
	}
	m := roamTick(345, 90)
	m.LiveMap, m.PublicRide, m.Paused = true, true, true
	f.rider(t, a, "world="+world, m)
	if row := f.view(t, b).Friends[0]; !row.LiveRoam || !row.Live || row.LiveRoutePosition {
		t.Fatal("free roam misclassified")
	}
	target := f.target(t, b, "username", a.Name, 200)
	if target.Room != "" || target.World != world || target.Distance != 0 || target.RoamBearing == nil ||
		*target.RoamBearing != 90 || target.RoamLatitude == nil || target.RoamLongitude == nil || target.RouteLatitude != nil {
		t.Fatal("missing open roam join position")
	}
	f.friendship(t, a, b, "remove", 200)
	f.target(t, b, "username", a.Name, 404)
}

func TestPublicRideMapsAndCapabilities(t *testing.T) {
	for _, world := range []string{"azure", "gpx-" + strings.Repeat("c", 32)} {
		t.Run(world, func(t *testing.T) {
			now := time.Now()
			h := newHub(nil)
			add := func(id, code string, public bool) *peer {
				m := sample(8100)
				if laps[world] == 0 {
					m = markerTick(305)
				}
				m.LiveMap, m.Paused, m.PublicRide = true, true, public
				p := testPeer(id, roomKey{world, code})
				p.mapFrames = make(chan []byte, 1)
				p.Guest = id == "guest"
				if id == "event" {
					p.schedule = "invited"
				}
				h.apply(event{kind: "join", p: p, when: now})
				h.apply(event{kind: "tick", p: p, msg: m, when: now})
				return p
			}
			named := add("named", "TEAM", true)
			open := add("open", "", true)
			add("legacy", "OLD", false)
			add("guest", "GUEST", true)
			add("event", "OZEAAAAAAAAAAAAA", true)
			h.publishLocations(now)
			for _, r := range h.rooms {
				r.publish(now, laps[world])
			}
			for id, p := range h.users {
				if len(p.frames) != 1 || len(p.mapFrames) != 1 {
					t.Fatal("expected a state and map frame for", id)
				}
				var frame struct {
					PublicRide, RoamJoin bool
					Count                int
				}
				if err := json.Unmarshal(<-p.frames, &frame); err != nil {
					t.Fatal(err)
				}
				supported := id != "guest" && id != "event"
				if frame.Count != 1 || frame.PublicRide != supported || frame.RoamJoin != (supported && laps[world] == 0) {
					t.Fatal("incorrect capability or road crossed room boundaries", id, frame)
				}
				data := <-p.mapFrames
				if p == named || p == open {
					if !p.listed(now) || p.listed(now.Add(3*time.Second)) || !bytes.Contains(data, []byte("named")) ||
						!bytes.Contains(data, []byte("open")) || bytes.Contains(data, []byte("TEAM")) {
						t.Fatal("missing public map presence or exposed a room code", id)
					}
					for _, private := range []string{"guest", "event", "legacy"} {
						if bytes.Contains(data, []byte(private)) {
							t.Fatal("private marker on public map", private)
						}
					}
				} else if p.listed(now) || !bytes.Contains(data, []byte(id)) || bytes.Contains(data, []byte("open")) {
					t.Fatal("guest, event or legacy privacy changed", id)
				}
			}
		})
	}
}

func TestPublicRouteBearingPolicy(t *testing.T) {
	for _, change := range []func(*message){
		func(m *message) { m.PublicRide = false },
		func(m *message) { m.LiveMap = false },
		func(m *message) { m.Latitude = nil },
		func(m *message) { m.Longitude = nil },
		func(m *message) { *m.RouteBearing = math.NaN() },
		func(m *message) { *m.RouteBearing = 361 },
		func(m *message) { *m.RouteBearing = -0.5 },
		func(m *message) { m.Heading = m.RouteBearing },
		func(m *message) { m.RoamBearing = m.RouteBearing },
		func(m *message) { m.Type = "finish" },
	} {
		m := roamTick(90, 360)
		m.PublicRide, m.LiveMap, m.RouteBearing, m.RoamBearing = true, true, m.RoamBearing, nil
		if !m.valid() {
			t.Fatal("valid route tick rejected")
		}
		change(&m)
		if m.valid() {
			t.Fatal("invalid route bearing accepted")
		}
	}
}

func TestPublicGridMapAndJoin(t *testing.T) {
	f := local(t)
	a, b, legacy := f.member(t, "Alice"), f.member(t, "Bob"), f.member(t, "Carol")
	f.pair(t, a, b)
	m := sample(16)
	x, z, heading := 3.25, -19.0, 40.0
	m.Paused, m.GridX, m.GridZ, m.Heading = true, &x, &z, &heading
	const grid = "world=" + gridWorld + "&space=grid"
	f.rider(t, legacy, grid+"&room=PRIVATE", m)
	m.PublicRide = true
	f.rider(t, a, grid+"&room=BLUE", m)
	socket := f.rider(t, b, grid, m)
	target := f.target(t, b, "username", a.Name, 200)
	if target.GridX == nil || *target.GridX != x || target.GridZ == nil || *target.GridZ != z ||
		target.RoamBearing == nil || *target.RoamBearing != heading || target.Room != "BLUE" || target.RoamLatitude != nil {
		t.Fatal("expected a paused grid join in the host's room")
	}
	ctx, cancel := context.WithTimeout(t.Context(), 3*time.Second)
	defer cancel()
	for {
		var frame struct {
			Type string
			Grid []struct {
				ID   string
				X, Z float64
			}
			Locations, Course json.RawMessage
		}
		if err := wsjson.Read(ctx, socket, &frame); err != nil {
			t.Fatal(err)
		}
		if frame.Type != "map" {
			continue
		}
		if len(frame.Grid) != 2 || frame.Locations != nil || frame.Course != nil {
			t.Fatal("grid map must contain only public grid riders")
		}
		for _, marker := range frame.Grid {
			if marker.X != x || marker.Z != z || (marker.ID != a.ID && marker.ID != b.ID) {
				t.Fatal("wrong public grid position")
			}
		}
		break
	}
}
