package main

import (
	"database/sql"
	"errors"
	"net/http"
	"time"
)

// Additive migration. Preserve all accounts, sessions and credits on upgrade.
// One ordered pair prevents competing requests in opposite directions.
const socialSchema = `
CREATE TABLE IF NOT EXISTS friendships (
 first_id TEXT NOT NULL REFERENCES accounts(id) ON DELETE CASCADE,
 second_id TEXT NOT NULL REFERENCES accounts(id) ON DELETE CASCADE,
 sender TEXT NOT NULL CHECK(sender IN(first_id,second_id)),
 confirmed INTEGER NOT NULL DEFAULT 0 CHECK(confirmed IN(0,1)),
 CHECK(first_id<second_id), PRIMARY KEY(first_id,second_id)
);
CREATE INDEX IF NOT EXISTS friends_reverse ON friendships(second_id,first_id);
CREATE TABLE IF NOT EXISTS planned (
 id TEXT PRIMARY KEY, room TEXT NOT NULL UNIQUE,
 host TEXT NOT NULL REFERENCES accounts(id) ON DELETE CASCADE,
 starts_at INTEGER NOT NULL, title TEXT NOT NULL, world TEXT NOT NULL,
 route_name TEXT NOT NULL, band INTEGER NOT NULL
);
CREATE INDEX IF NOT EXISTS host_calendar ON planned(host,starts_at);
CREATE INDEX IF NOT EXISTS ride_expiry ON planned(starts_at);
CREATE TABLE IF NOT EXISTS invitations (
 ride TEXT NOT NULL REFERENCES planned(id) ON DELETE CASCADE,
 guest TEXT NOT NULL REFERENCES accounts(id) ON DELETE CASCADE,
 rsvp TEXT NOT NULL DEFAULT 'pending' CHECK(rsvp IN ('pending','going','declined')),
 PRIMARY KEY(ride,guest)
);
CREATE INDEX IF NOT EXISTS guest_calendar ON invitations(guest,ride);
CREATE TABLE IF NOT EXISTS calendar_feeds (
 account TEXT PRIMARY KEY REFERENCES accounts(id) ON DELETE CASCADE,
 digest BLOB NOT NULL UNIQUE
);
` + mapSchema

type problem struct {
	status int
	msg    string
}

func (e problem) Error() string { return e.msg }

var (
	badRequest        = problem{400, "Check the request fields."}
	unavailableRide   = problem{404, "Ride unavailable or invitation required."}
	unavailableFriend = problem{404, "No joinable ride for this friend."}
)

func socialReply(w http.ResponseWriter, v any, err error) {
	if err == nil {
		if v == nil {
			v = map[string]bool{"ok": true}
		}
		reply(w, 200, v)
		return
	}
	var p problem
	if errors.As(err, &p) {
		fail(w, p.status, p.msg)
	} else {
		unavailable(w)
	}
}

func (a *app) member(next func(http.ResponseWriter, *http.Request, session)) http.HandlerFunc {
	return a.auth(func(w http.ResponseWriter, r *http.Request, s session) {
		if s.Guest {
			fail(w, 403, "Sign in with a rider account to continue.")
			return
		}
		next(w, r, s)
	})
}

type socialView struct {
	Username string        `json:"username"`
	Friends  []friend      `json:"friends"`
	Rides    []plannedRide `json:"rides"`
}

func (a *app) social(w http.ResponseWriter, r *http.Request, s session) {
	var out socialView
	err := a.db.transaction(func(tx *sql.Tx) error {
		out = socialView{Friends: []friend{}, Rides: []plannedRide{}}
		if err := tx.QueryRow("SELECT username FROM accounts WHERE id=$1", s.ID).Scan(&out.Username); err != nil {
			return err
		}
		if err := out.readFriends(tx, s.ID); err != nil {
			return err
		}
		return out.readRides(tx, s.ID, time.Now().Unix())
	})
	if err == nil {
		err = a.hub.inspect(func() { out.addPresence(a.hub, time.Now()) })
	}
	socialReply(w, out, err)
}

type joinTarget struct {
	World     string  `json:"world"`
	RouteName string  `json:"routeName"`
	Room      string  `json:"room"`
	Band      bool    `json:"band"`
	Distance  float64 `json:"distance"`
	Demo      bool    `json:"demo"`

	// Only an accepted friend's explicit join can return a current virtual fix.
	GridX          *float64 `json:"gridX,omitempty"`
	GridZ          *float64 `json:"gridZ,omitempty"`
	RoamLatitude   *float64 `json:"roamLatitude,omitempty"`
	RoamLongitude  *float64 `json:"roamLongitude,omitempty"`
	RoamBearing    *float64 `json:"roamBearing,omitempty"`
	RouteLatitude  *float64 `json:"routeLatitude,omitempty"`
	RouteLongitude *float64 `json:"routeLongitude,omitempty"`
	RouteBearing   *float64 `json:"routeBearing,omitempty"`
}

func (a *app) join(w http.ResponseWriter, r *http.Request, s session) {
	var req struct {
		Username string `json:"username"`
		ID       string `json:"id"`
	}
	if !decode(w, r, &req) {
		return
	}
	if (req.Username == "") == (req.ID == "") {
		socialReply(w, nil, badRequest)
		return
	}
	var target joinTarget
	var err error
	if req.ID != "" {
		target, err = a.joinScheduled(s.ID, req.ID, "")
	} else {
		target, err = a.joinFriend(s.ID, req.Username)
	}
	socialReply(w, target, err)
}
