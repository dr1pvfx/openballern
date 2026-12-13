package main

import (
	"context"
	"database/sql"
	"path/filepath"
	"strings"
	"testing"
	"time"

	"github.com/coder/websocket"
	"github.com/coder/websocket/wsjson"
)

// Issue synthetic signed-in sessions against the disposable test DB.
// The full registration and password path is covered in TestAccounts.
func (f *fixture) member(t *testing.T, name string) ticket {
	t.Helper()
	v, err := f.app.db.issue(identity{ID: randomID(16), Name: name}, strings.ToLower(name), make([]byte, 16), make([]byte, 32), time.Now())
	if err != nil {
		t.Fatal(err)
	}
	return v
}

func (f *fixture) friendship(t *testing.T, from, to ticket, action string, status int) {
	t.Helper()
	f.api(t, "/v1/friends", map[string]string{"action": action, "username": to.Name}, from.Token, status, nil)
}

func (f *fixture) pair(t *testing.T, from, to ticket) {
	t.Helper()
	f.friendship(t, from, to, "request", 200)
	f.friendship(t, to, from, "accept", 200)
}

func (f *fixture) view(t *testing.T, who ticket) socialView {
	t.Helper()
	var v socialView
	f.api(t, "/v1/social", nil, who.Token, 200, &v)
	if v.Username != strings.ToLower(who.Name) || v.Friends == nil || v.Rides == nil {
		t.Fatal("invalid social response")
	}
	return v
}

func (f *fixture) target(t *testing.T, who ticket, key, value string, status int) joinTarget {
	t.Helper()
	var target joinTarget
	f.api(t, "/v1/join", map[string]string{key: value}, who.Token, status, &target)
	return target
}

func (f *fixture) rider(t *testing.T, user ticket, opts string, initial message) *websocket.Conn {
	t.Helper()
	ctx, cancel := context.WithTimeout(t.Context(), 4*time.Second)
	defer cancel()
	c, err := f.dial(ctx, user.Token, opts)
	if err != nil {
		t.Fatal(err)
	}
	t.Cleanup(func() { c.CloseNow() })
	if err = wsjson.Write(ctx, c, initial); err != nil {
		t.Fatal(err)
	}
	if _, _, err = c.Read(ctx); err != nil {
		t.Fatal(err)
	}
	return c
}

func expectClosed(t *testing.T, c *websocket.Conn) {
	t.Helper()
	ctx, cancel := context.WithTimeout(t.Context(), 2*time.Second)
	defer cancel()
	for {
		if _, _, err := c.Read(ctx); err != nil {
			if ctx.Err() != nil {
				t.Fatal("revoked socket remained open")
			}
			return
		}
	}
}

func TestFriendLifecycle(t *testing.T) {
	f := local(t)
	a, b := f.member(t, "Alice"), f.member(t, "Bob")
	var guest ticket
	f.api(t, "/v1/guest", struct{}{}, "", 200, &guest)
	f.api(t, "/v1/social", nil, "", 401, nil)
	f.api(t, "/v1/social", nil, guest.Token, 403, nil)
	for _, path := range []string{"friends", "schedule", "join"} {
		f.api(t, "/v1/"+path, struct{}{}, guest.Token, 403, nil)
	}
	f.api(t, "/v1/ride?friends=1", nil, guest.Token, 403, nil)
	f.api(t, "/v1/ride?friends=2", nil, a.Token, 400, nil)
	f.friendship(t, a, a, "request", 400)
	f.friendship(t, a, ticket{identity: identity{Name: "Unknown"}}, "request", 404)
	f.friendship(t, a, b, "request", 200)
	f.friendship(t, a, b, "accept", 409)
	f.friendship(t, b, a, "request", 409)
	if x, y := f.view(t, a), f.view(t, b); len(x.Friends) != 1 || x.Friends[0].Status != "outgoing" || x.Friends[0].Username != "bob" || y.Friends[0].Status != "incoming" {
		t.Fatal("incorrect request direction")
	}
	f.friendship(t, b, a, "decline", 200)
	if len(f.view(t, a).Friends) != 0 {
		t.Fatal("decline not applied")
	}
	f.friendship(t, b, a, "request", 200)
	f.friendship(t, b, a, "remove", 200)
	f.pair(t, a, b)
	if x, y := f.view(t, a), f.view(t, b); x.Friends[0].Status != "friend" || y.Friends[0].Status != "friend" {
		t.Fatal("not mutual")
	}
	f.friendship(t, a, b, "remove", 200)
	if len(f.view(t, b).Friends) > 0 {
		t.Fatal("friendship persisted")
	}
}

func TestFriendJoinPrivacyAndOffset(t *testing.T) {
	f := local(t)
	a, b, c := f.member(t, "Alice"), f.member(t, "Bob"), f.member(t, "Charlie")
	f.pair(t, a, b)
	const opts = "world=azure&room=FRIENDS&band=1&demo=1"
	f.rider(t, a, opts, sample(8200))
	f.target(t, b, "username", "ALICE", 404)
	if f.view(t, b).Friends[0].Live {
		t.Fatal("unlisted ride appeared")
	}
	rider := f.rider(t, a, opts+"&friends=1", sample(8235))
	f.target(t, c, "username", "Alice", 404)
	f.friendship(t, a, c, "request", 200)
	f.target(t, c, "username", "Alice", 404)
	if f.view(t, c).Friends[0].Live {
		t.Fatal("pending friendship had live visibility")
	}
	x := f.view(t, b).Friends[0]
	if !x.Live || !x.LiveDemo || x.LiveWorld != "azure" {
		t.Fatal("live badge missing")
	}
	target := f.target(t, b, "username", "Alice", 200)
	if target.Room != "FRIENDS" || !target.Band || !target.Demo || target.World != "azure" || target.Distance != 8235 {
		t.Fatal("wrong join target")
	}
	// A fresh join must read current progress rather than the earlier list.
	if err := f.app.hub.inspect(func() {
		f.app.hub.users[a.ID].advance(sample(8360), time.Now(), 8000)
	}); err != nil {
		t.Fatal(err)
	}
	target = f.target(t, b, "username", "alice", 200)
	if target.Distance != 8360 {
		t.Fatal("stale distance")
	}
	late := f.rider(t, b, "world=azure&room=FRIENDS", sample(target.Distance))
	ctx, cancel := context.WithTimeout(t.Context(), 3*time.Second)
	defer cancel()
	time.Sleep(100 * time.Millisecond)
	if err := wsjson.Write(ctx, late, sample(target.Distance+2)); err != nil {
		t.Fatal(err)
	}
	if err := wsjson.Write(ctx, late, message{Type: "finish"}); err != nil {
		t.Fatal(err)
	}
	expectClosed(t, late)
	var st stats
	f.api(t, "/v1/me", nil, b.Token, 200, &st)
	if st.Meters != 2 || st.Rides != 1 || st.Wins != 0 {
		t.Fatal("starting offset was credited", st)
	}
	for _, phase := range []string{"paused", "stale"} {
		if err := f.app.hub.inspect(func() {
			p := f.app.hub.users[a.ID]
			p.previous.Paused = phase == "paused"
			if phase == "stale" {
				p.at = time.Now().Add(-4 * time.Second)
			}
		}); err != nil {
			t.Fatal(err)
		}
		f.target(t, b, "username", "Alice", 404)
		x = f.view(t, b).Friends[0]
		if x.Live || x.LiveWorld != "" || x.LiveDemo {
			t.Fatal("presence leaked for " + phase)
		}
	}
	rider.CloseNow()
	f.rider(t, a, opts+"&friends=1", sample(8380))
	f.friendship(t, b, a, "remove", 200)
	f.target(t, b, "username", "alice", 404)
}

func TestScheduledAuthorizationAndRevocation(t *testing.T) {
	f := local(t)
	a, b, c := f.member(t, "Host"), f.member(t, "Rider"), f.member(t, "Other")
	f.pair(t, a, b)
	f.pair(t, a, c)
	var guest ticket
	f.api(t, "/v1/guest", struct{}{}, "", 200, &guest)
	req := scheduling{Action: "create", World: "gpx-" + strings.Repeat("deadbeef", 4), RouteName: "Sample", Title: "Afternoon ride", StartsAt: time.Now().Unix() + 120, Band: true, Invitees: []string{"RidEr"}}
	f.api(t, "/v1/schedule", req, a.Token, 200, nil)
	mine := f.view(t, a).Rides[0]
	if mine.RSVP != "host" || mine.Host != "host" || len(mine.Guests) != 1 || mine.Guests[0].RSVP != "pending" || mine.Title != req.Title || mine.RouteName != "Sample" {
		t.Fatal("wrong schedule")
	}
	if f.view(t, b).Rides[0].RSVP != "pending" || len(f.view(t, c).Rides) > 0 {
		t.Fatal("invalid invitation scope")
	}
	id := mine.ID
	cancel := scheduling{Action: "cancel", ID: id}
	going := scheduling{Action: "rsvp", ID: id, RSVP: "going"}
	f.api(t, "/v1/schedule", cancel, b.Token, 404, nil)
	f.api(t, "/v1/schedule", going, c.Token, 404, nil)
	f.target(t, c, "id", id, 404)
	first := f.target(t, a, "id", id, 200)
	if !reservedRoom.MatchString(first.Room) || first.Distance != 0 || first.Demo || !first.Band || first.RouteName != "Sample" {
		t.Fatal("wrong scheduled start")
	}
	opts := "world=" + req.World + "&room=" + first.Room + "&band=1&friends=1"
	f.api(t, "/v1/ride?"+opts, nil, b.Token, 404, nil)
	f.api(t, "/v1/ride?"+opts, nil, c.Token, 404, nil)
	f.api(t, "/v1/ride?world="+req.World+"&room="+first.Room, nil, guest.Token, 403, nil)
	f.api(t, "/v1/ride?world=azure&room="+first.Room, nil, a.Token, 404, nil)
	host := f.rider(t, a, opts, sample(5023))
	if f.view(t, c).Friends[0].Live {
		t.Fatal("friendship bypassed invite-only visibility")
	}
	f.target(t, c, "username", "host", 404)
	if x := f.view(t, b); !x.Rides[0].Live || !x.Friends[0].Live {
		t.Fatal("missing scheduled presence")
	}
	late := f.target(t, b, "username", "host", 200)
	if late.Room != first.Room || late.Distance != 5023 || late.RouteName != "Sample" {
		t.Fatal("bad friend offset")
	}
	if f.view(t, b).Rides[0].RSVP != "going" {
		t.Fatal("join did not accept invitation")
	}
	peer := f.rider(t, b, opts, sample(late.Distance))
	f.api(t, "/v1/schedule", scheduling{Action: "rsvp", ID: id, RSVP: "declined"}, b.Token, 200, nil)
	expectClosed(t, peer)
	f.api(t, "/v1/ride?"+opts, nil, b.Token, 404, nil)
	f.api(t, "/v1/schedule", going, b.Token, 200, nil)
	if g := f.view(t, a).Rides[0].Guests[0]; g.Username != "rider" || g.RSVP != "going" {
		t.Fatal("RSVP missing")
	}
	late = f.target(t, b, "id", id, 200)
	if late.Distance != 5023 {
		t.Fatal("wrong late-join offset")
	}
	peer = f.rider(t, b, opts, sample(late.Distance))
	f.friendship(t, b, a, "remove", 200)
	expectClosed(t, peer)
	if len(f.view(t, b).Rides) != 0 || len(f.view(t, a).Rides[0].Guests) != 0 {
		t.Fatal("paired invites retained")
	}
	f.target(t, b, "id", id, 404)
	f.api(t, "/v1/ride?"+opts, nil, b.Token, 404, nil)
	f.api(t, "/v1/schedule", cancel, a.Token, 200, nil)
	expectClosed(t, host)
	f.api(t, "/v1/ride?"+opts, nil, a.Token, 404, nil)
	if len(f.view(t, a).Rides) > 0 {
		t.Fatal("cancelled event retained")
	}
}

func TestSocialMigrationAndPersistence(t *testing.T) {
	path := filepath.Join(t.TempDir(), "activities.db")
	old, err := sql.Open("sqlite", path)
	if err != nil {
		t.Fatal(err)
	}
	if _, err = old.Exec(schema + `INSERT INTO accounts(id,username,name,salt,password_hash,meters)
		VALUES('a','alice','Alice',X'00',X'00',1430),('b','bob','Bob',X'00',X'00',0)`); err != nil {
		t.Fatal(err)
	}
	if err = old.Close(); err != nil {
		t.Fatal(err)
	}
	db, err := openStore(path)
	if err != nil {
		t.Fatal(err)
	}
	now := time.Now().Unix()
	err = db.transaction(func(tx *sql.Tx) error {
		if _, err := tx.Exec("INSERT INTO friendships VALUES ('a','b','b',1)"); err != nil {
			return err
		}
		return (scheduling{World: "fjord", Title: "Test ride", StartsAt: now, Invitees: []string{"BOB"}}).create(tx, "a", now)
	})
	if err != nil {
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
	st, err := db.stats(identity{ID: "a"}, "fjord")
	if err != nil || st.Meters != 1430 {
		t.Fatal("account migration lost activity", err)
	}
	var v socialView
	err = db.transaction(func(tx *sql.Tx) error {
		if err := v.readFriends(tx, "b"); err != nil {
			return err
		}
		return v.readRides(tx, "b", now)
	})
	if err != nil || len(v.Friends) != 1 || v.Friends[0].Username != "alice" || len(v.Rides) != 1 || v.Rides[0].RSVP != "pending" {
		t.Fatal("social data did not survive reopen", err)
	}
}

func TestScheduledTimeAndFallback(t *testing.T) {
	f := local(t)
	a, b := f.member(t, "Alice"), f.member(t, "Bob")
	f.pair(t, a, b)
	starts := time.Now().Unix() + 3600
	req := scheduling{Action: "create", World: "fjord", Title: "Test starts", StartsAt: starts, Invitees: []string{"Bob"}}
	f.api(t, "/v1/schedule", req, a.Token, 200, nil)
	id := f.view(t, b).Rides[0].ID
	f.target(t, b, "id", id, 409)
	if f.view(t, b).Rides[0].RSVP != "pending" {
		t.Fatal("failed early join changed attendance")
	}
	var key roomKey
	if err := f.app.db.QueryRow("SELECT world,room FROM planned WHERE id=?", id).Scan(&key.world, &key.code); err != nil {
		t.Fatal(err)
	}
	for _, tc := range []struct {
		offset int64
		open   bool
	}{{-901, false}, {-900, true}, {0, true}, {43199, true}, {43200, false}} {
		ride, _, err := f.app.db.authorizeRoom(a.ID, key, starts+tc.offset)
		if tc.open != (err == nil && ride == id) {
			t.Fatalf("incorrect boundary at %d seconds", tc.offset)
		}
	}
	if _, err := f.app.db.Exec("UPDATE planned SET starts_at=? WHERE id=?", time.Now().Unix()-3600, id); err != nil {
		t.Fatal(err)
	}
	zero := f.target(t, b, "id", id, 200)
	if zero.Distance != 0 || zero.Demo || zero.Room != key.code {
		t.Fatal("first attendee must start at zero")
	}
	opts := "world=fjord&room=" + key.code
	f.rider(t, b, opts+"&demo=1", sample(8700))
	group := f.target(t, a, "id", id, 200)
	if group.Distance != 8700 || !group.Demo {
		t.Fatal("did not find active attendee")
	}
	atHost := sample(8740)
	allow := true
	atHost.Friends = &allow // Scheduled rides ignore live friend toggles.
	host := f.rider(t, a, opts, atHost)
	group = f.target(t, b, "id", id, 200)
	if group.Distance != 8740 || group.Demo {
		t.Fatal("did not prefer host")
	}
	if f.view(t, b).Friends[0].Live {
		t.Fatal("unlisted scheduled rider leaked friend presence")
	}
	f.target(t, b, "username", "Alice", 404)
	f.api(t, "/v1/schedule", scheduling{Action: "cancel", ID: id}, a.Token, 200, nil)
	expectClosed(t, host)
}

func TestScheduleValidationAndLimits(t *testing.T) {
	f := local(t)
	a, b, c := f.member(t, "Alice"), f.member(t, "Bob"), f.member(t, "Other")
	f.pair(t, a, b)
	now := time.Now().Unix()
	valid := scheduling{Action: "create", Title: "Night ride", World: "azure", StartsAt: now + 3600, Invitees: []string{"Bob"}}
	for _, mutate := range []func(*scheduling){
		func(x *scheduling) { x.Title = " " },
		func(x *scheduling) { x.Title = "bad\ntitle" },
		func(x *scheduling) { x.Title = strings.Repeat("a", 61) },
		func(x *scheduling) { x.RouteName = strings.Repeat("x", 81) },
		func(x *scheduling) { x.StartsAt = now - 120 },
		func(x *scheduling) { x.StartsAt = now + 366*86400 },
		func(x *scheduling) { x.World = "gpx-CAPITAL" },
		func(x *scheduling) { x.World = "gpx-a" },
		func(x *scheduling) { x.World = "gpx-" + strings.Repeat("A", 32) },
		func(x *scheduling) { x.World = "gpx-" + strings.Repeat("0", 31) },
		func(x *scheduling) { x.Invitees = []string{"Bob", "BOB"} },
		func(x *scheduling) { x.Invitees = make([]string, 33) },
	} {
		req := valid
		mutate(&req)
		f.api(t, "/v1/schedule", req, a.Token, 400, nil)
	}
	forbidden := valid
	forbidden.Invitees = []string{"Bob", c.Name}
	f.api(t, "/v1/schedule", forbidden, a.Token, 403, nil)
	f.api(t, "/v1/schedule", map[string]any{"action": "create", "latitude": 0, "longitude": 0}, a.Token, 400, nil)
	if len(f.view(t, b).Rides) > 0 {
		t.Fatal("partial invitations survived failed create")
	}
	// Warm calendars are capped independently for hosts and guests.
	for i := range maxCalendar {
		req := valid
		req.StartsAt += int64(maxCalendar - i)
		if err := f.app.db.transaction(func(tx *sql.Tx) error { return req.create(tx, a.ID, now) }); err != nil {
			t.Fatal(err)
		}
	}
	f.api(t, "/v1/schedule", valid, a.Token, 409, nil)
	valid.Invitees = nil
	f.api(t, "/v1/schedule", valid, b.Token, 409, nil)
	rides := f.view(t, b).Rides
	if len(rides) != maxCalendar || rides[0].StartsAt != now+3601 || rides[0].RouteName != "" {
		t.Fatal("calendar bound or ordering incorrect")
	}
	f.api(t, "/v1/schedule", valid, c.Token, 200, nil)
	if len(f.view(t, c).Rides[0].Guests) != 0 {
		t.Fatal("empty schedule had attendees")
	}
}

func TestLiveFriendsToggle(t *testing.T) {
	f := local(t)
	a, b := f.member(t, "Alice"), f.member(t, "Bob")
	f.pair(t, a, b)
	c := f.rider(t, a, "world=azure", sample(10))
	f.target(t, b, "username", "alice", 404)
	ctx, cancel := context.WithTimeout(t.Context(), 4*time.Second)
	defer cancel()
	send := func(distance float64, choice *bool) {
		t.Helper()
		m := sample(distance)
		m.Friends = choice
		if err := wsjson.Write(ctx, c, m); err != nil {
			t.Fatal(err)
		}
		for ctx.Err() == nil {
			var received bool
			if err := f.app.hub.inspect(func() {
				p := f.app.hub.users[a.ID]
				received = p != nil && p.previous.Distance == distance
			}); err != nil {
				t.Fatal(err)
			}
			if received {
				return
			}
			time.Sleep(time.Millisecond)
		}
		t.Fatal("toggle frame not received")
	}
	on, off := true, false
	send(11, &on)
	if j := f.target(t, b, "username", "alice", 200); j.Distance != 11 {
		t.Fatal("toggle failed to reveal fresh position")
	}
	send(12, nil)
	if !f.view(t, b).Friends[0].Live {
		t.Fatal("omission reset visibility")
	}
	send(13, &off)
	f.target(t, b, "username", "alice", 404)
	if f.view(t, b).Friends[0].Live {
		t.Fatal("toggle failed to hide rider")
	}
	if (message{Type: "finish", Friends: &on}).valid() {
		t.Fatal("toggle accepted outside a tick")
	}

	var guest ticket
	f.api(t, "/v1/guest", struct{}{}, "", 200, &guest)
	m := sample(5)
	m.Friends = &on
	f.rider(t, guest, "world=azure", m)
	var applied bool
	if err := f.app.hub.inspect(func() { applied = f.app.hub.users[guest.ID].friends }); err != nil || applied {
		t.Fatal("guest changed visibility", err)
	}
}
