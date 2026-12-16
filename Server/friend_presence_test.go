package main

import (
	"bytes"
	"context"
	"encoding/json"
	"math"
	"strings"
	"testing"
	"time"

	"github.com/coder/websocket"
	"github.com/coder/websocket/wsjson"
)

func roamTick(distance, bearing float64) message {
	m := markerTick(distance)
	share := true
	m.Friends, m.RoamBearing = &share, &bearing
	return m
}

func TestRoamJoinTickPolicy(t *testing.T) {
	if !roamTick(5, 0).valid() || !roamTick(5, 360).valid() {
		t.Fatal("valid bearing rejected")
	}
	for _, change := range []func(*message){
		func(m *message) { m.Friends = nil },
		func(m *message) { *m.Friends = false },
		func(m *message) { m.Latitude = nil },
		func(m *message) { m.Longitude = nil },
		func(m *message) { *m.Longitude = math.Inf(1) },
		func(m *message) { *m.RoamBearing = math.NaN() },
		func(m *message) { *m.RoamBearing = -0.01 },
		func(m *message) { *m.RoamBearing = 360.1 },
		func(m *message) { m.Paused = true },
		func(m *message) { m.Type = "finish" },
	} {
		m := roamTick(10, 30)
		change(&m)
		if m.valid() {
			t.Fatal("invalid or unconsented roam fix accepted")
		}
	}

	f := local(t)
	a := f.member(t, "Rider")
	var guest ticket
	f.api(t, "/v1/guest", struct{}{}, "", 200, &guest)
	world := "gpx-" + strings.Repeat("a", 32)
	f.api(t, "/v1/schedule", scheduling{Action: "create", Title: "Test", World: world, StartsAt: time.Now().Unix()}, a.Token, 200, nil)
	planned := f.target(t, a, "id", f.view(t, a).Rides[0].ID, 200)
	for _, tc := range []struct {
		who     ticket
		query   string
		capable bool
		legacy  bool // The test tick has no liveMap flag.
	}{
		{a, "world=azure&room=FRIENDS", false, false},
		{a, "world=" + world, true, false},
		{a, "world=" + world + "&room=" + planned.Room + "&friends=1", false, false},
		{guest, "world=" + world + "&room=CITY", false, false},
		{a, "world=" + world + "&room=CITY", true, true},
	} {
		ctx, cancel := context.WithTimeout(t.Context(), 4*time.Second)
		c, err := f.dial(ctx, tc.who.Token, tc.query)
		if err != nil {
			cancel()
			t.Fatal(err)
		}
		if err := wsjson.Write(ctx, c, sample(0)); err != nil {
			cancel()
			t.Fatal(err)
		}
		var state struct{ RoamJoin bool }
		if err := wsjson.Read(ctx, c, &state); err != nil || state.RoamJoin != tc.capable {
			cancel()
			t.Fatal("wrong capability for connection", err)
		}
		if err := wsjson.Write(ctx, c, roamTick(1, 180)); err != nil {
			cancel()
			t.Fatal(err)
		}
		_, _, err = c.Read(ctx)
		cancel()
		c.CloseNow()
		if tc.legacy && err != nil || !tc.legacy && websocket.CloseStatus(err) != websocket.StatusPolicyViolation {
			t.Fatal("incorrect roam-bearing policy", err)
		}
	}
}

func TestLiveRoamPresenceAndWithdrawal(t *testing.T) {
	f := local(t)
	a, b, c := f.member(t, "Alice"), f.member(t, "Bob"), f.member(t, "Charlie")
	f.pair(t, a, b)
	f.friendship(t, a, c, "request", 200)
	world := "gpx-" + strings.Repeat("b", 32)
	f.rider(t, a, "world="+world+"&room=PRIVATE&band=1&demo=1", roamTick(814, 90))
	row := f.view(t, b).Friends[0]
	if !row.Live || !row.LiveRoam || row.LiveWorld != world || row.LiveDistance != 814 ||
		row.LiveBand || !row.LiveDemo || row.LiveEvent != "" {
		t.Fatal("bad roam presence")
	}
	var raw json.RawMessage
	f.api(t, "/v1/social", nil, b.Token, 200, &raw)
	for _, key := range []string{"latitude", "longitude", "bearing", "room", "private", "liveevent"} {
		if bytes.Contains(bytes.ToLower(raw), []byte(key)) {
			t.Fatal("private field in friend list", key)
		}
	}
	if x := f.view(t, c).Friends[0]; x.Live || x.LiveRoam || x.LiveWorld != "" || x.LiveDistance != 0 {
		t.Fatal("unconfirmed friend received presence")
	}
	f.target(t, c, "username", a.Name, 404)
	// Apply subsequent ticks synchronously on the actual room loop.
	tick := func(m message) {
		t.Helper()
		if err := f.app.hub.inspect(func() {
			f.app.hub.apply(event{kind: "tick", p: f.app.hub.users[a.ID], msg: m, when: time.Now()})
		}); err != nil {
			t.Fatal(err)
		}
	}
	fix := roamTick(817, 0)
	*fix.Latitude, *fix.Longitude = 12.125, -23.75
	tick(fix)
	x := f.target(t, b, "username", a.Name, 200)
	if x.Room != "PRIVATE" || x.World != world || x.Band || !x.Demo || x.Distance != 0 ||
		x.RoamLatitude == nil || *x.RoamLatitude != 12.125 || x.RoamLongitude == nil ||
		*x.RoamLongitude != -23.75 || x.RoamBearing == nil || *x.RoamBearing != 0 {
		t.Fatal("join did not use latest fix, heading and zero offset")
	}
	hidden := func() {
		t.Helper()
		row := f.view(t, b).Friends[0]
		if row.Live || row.LiveWorld != "" || row.LiveDistance != 0 || row.LiveBand || row.LiveRoam || row.LiveEvent != "" {
			t.Fatal("withdrawn fix leaked presence or fell back to ordinary GPX")
		}
		f.target(t, b, "username", a.Name, 404)
	}
	withdrawn, paused := markerTick(819), sample(822)
	off := false
	withdrawn.Friends = &off
	paused.Paused = true
	for _, m := range []message{withdrawn, paused, markerTick(823), sample(824)} {
		tick(fix)
		tick(m)
		hidden()
	}
	tick(fix)
	var cleared bool
	if err := f.app.hub.inspect(func() {
		p := f.app.hub.users[a.ID]
		p.at = time.Now().Add(-4 * time.Second)
		f.app.hub.locationFrames(time.Now())
		cleared = p.previous.Latitude == nil && p.previous.Longitude == nil && p.previous.RoamBearing == nil
	}); err != nil || !cleared {
		t.Fatal("stale roam fix retained", err)
	}
	hidden()
	tick(fix)
	f.friendship(t, b, a, "remove", 200)
	f.target(t, b, "username", a.Name, 404)
}

func TestOrdinaryGPXFriendDoesNotShareCoordinates(t *testing.T) {
	f := local(t)
	a, b := f.member(t, "Alice"), f.member(t, "Bob")
	f.pair(t, a, b)
	f.rider(t, a, "world=gpx-abc&room=GPX&band=1&friends=1", markerTick(834.5))
	row := f.view(t, b).Friends[0]
	if !row.Live || !row.LiveBand || row.LiveRoam || row.LiveDistance != 834.5 || row.LiveEvent != "" {
		t.Fatal("ordinary GPX presence incorrect")
	}
	tr := f.target(t, b, "username", a.Name, 200)
	if !tr.Band || tr.Distance != 834.5 || tr.RoamLatitude != nil || tr.RoamLongitude != nil || tr.RoamBearing != nil {
		t.Fatal("ordinary GPX join leaked coordinates")
	}
}

func TestFriendEventVisibilityAndDeclinedInvitations(t *testing.T) {
	f := local(t)
	host, rider, viewerFriend := f.member(t, "Host"), f.member(t, "Rider"), f.member(t, "Friend")
	f.pair(t, host, rider)
	f.pair(t, host, viewerFriend)
	f.pair(t, rider, viewerFriend)
	req := scheduling{Action: "create", Title: "Meet up", World: "azure", StartsAt: time.Now().Unix(), Invitees: []string{rider.Name, viewerFriend.Name}}
	f.api(t, "/v1/schedule", req, host.Token, 200, nil)
	id := f.view(t, host).Rides[0].ID
	target := f.target(t, rider, "id", id, 200)
	f.rider(t, rider, "world=azure&room="+target.Room+"&friends=1&band=1", sample(8154))
	row := func(viewer ticket) friend {
		t.Helper()
		for _, x := range f.view(t, viewer).Friends {
			if x.Username == "rider" {
				return x
			}
		}
		t.Fatal("missing friend")
		return friend{}
	}
	for _, viewer := range []ticket{host, viewerFriend} {
		x := row(viewer)
		if !x.Live || x.LiveEvent != id || !x.LiveBand || x.LiveDistance != 8154 || x.LiveRoam {
			t.Fatal("host or pending invitee could not see live guest")
		}
	}
	f.api(t, "/v1/schedule", scheduling{Action: "rsvp", ID: id, RSVP: "declined"}, viewerFriend.Token, 200, nil)
	if x := row(viewerFriend); x.Live || x.LiveEvent != "" || x.LiveDistance != 0 || x.LiveBand {
		t.Fatal("decline did not remove friend presence")
	}
	f.target(t, viewerFriend, "username", rider.Name, 404)
	if ride := f.view(t, viewerFriend).Rides[0]; ride.RSVP != "declined" || ride.Live {
		t.Fatal("friend join changed a declined invitation")
	}
	// The separate calendar action still lets the invitee explicitly opt in.
	f.target(t, viewerFriend, "id", id, 200)
	late := f.target(t, viewerFriend, "username", rider.Name, 200)
	if late.Room != target.Room || late.Distance != 8154 || !late.Band {
		t.Fatal("incorrect event friend join")
	}
}
