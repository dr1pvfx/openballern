package main

import (
	"crypto/rand"
	"database/sql"
	"encoding/base32"
	"errors"
	"net/http"
	"regexp"
	"strings"
	"time"
	"unicode"
	"unicode/utf8"
)

const (
	rideWindow  = 12 * 60 * 60
	rideEarly   = 15 * 60
	maxCalendar = 16
	maxGuests   = 32
)

// This namespace is reserved even after expiry. Guessing a code or using a
// different world with it must never bypass the invitation check.
var reservedRoom = regexp.MustCompile(`^OZE[A-Z2-7]{13}$`)
var scheduledTrack = regexp.MustCompile(`^gpx-[0-9a-f]{32}$`)

func scheduleCode() string {
	var key [9]byte
	rand.Read(key[:])
	return "OZE" + base32.StdEncoding.EncodeToString(key[:])[:13]
}

type attendee struct {
	Username string `json:"username"`
	Name     string `json:"name"`
	RSVP     string `json:"rsvp"`
}

type plannedRide struct {
	ID        string     `json:"id"`
	Title     string     `json:"title"`
	Host      string     `json:"host"`
	World     string     `json:"world"`
	RouteName string     `json:"routeName"`
	StartsAt  int64      `json:"startsAt"`
	Band      bool       `json:"band"`
	RSVP      string     `json:"rsvp"`
	Guests    []attendee `json:"guests"`
	Live      bool       `json:"live"`
}

func (out *socialView) readRides(tx *sql.Tx, id string, now int64) error {
	rows, err := tx.Query(`WITH mine(id,status) AS (
		SELECT id,'host' FROM planned WHERE host=$1
		UNION ALL SELECT ride,rsvp FROM invitations WHERE guest=$2
	)
	SELECT p.id,p.title,h.username,p.world,p.route_name,p.starts_at,p.band,mine.status,
	 COALESCE(g.username,''),COALESCE(g.name,''),COALESCE(i.rsvp,'')
	FROM mine JOIN planned p ON mine.id=p.id JOIN accounts h ON p.host=h.id
	LEFT JOIN invitations i ON i.ride=p.id LEFT JOIN accounts g ON i.guest=g.id
	WHERE p.starts_at>$3 ORDER BY p.starts_at,p.id,g.username`, id, id, now-rideWindow)
	if err != nil {
		return err
	}
	defer rows.Close()
	for rows.Next() {
		var item plannedRide
		var guest attendee
		err = rows.Scan(&item.ID, &item.Title, &item.Host, &item.World, &item.RouteName, &item.StartsAt, &item.Band, &item.RSVP,
			&guest.Username, &guest.Name, &guest.RSVP)
		if err != nil {
			return err
		}
		if len(out.Rides) == 0 || out.Rides[len(out.Rides)-1].ID != item.ID {
			item.Guests = []attendee{}
			out.Rides = append(out.Rides, item)
		}
		if guest.Username != "" {
			current := &out.Rides[len(out.Rides)-1]
			current.Guests = append(current.Guests, guest)
		}
	}
	return rows.Err()
}

type scheduling struct {
	Action    string   `json:"action"`
	ID        string   `json:"id"`
	Title     string   `json:"title"`
	World     string   `json:"world"`
	RouteName string   `json:"routeName"`
	StartsAt  int64    `json:"startsAt"`
	Band      bool     `json:"band"`
	Invitees  []string `json:"invitees"`
	RSVP      string   `json:"rsvp"`
}

func (a *app) schedule(w http.ResponseWriter, r *http.Request, s session) {
	var req scheduling
	if !decode(w, r, &req) {
		return
	}
	var revoke []eviction
	err := a.db.transaction(func(tx *sql.Tx) error {
		now := time.Now().Unix()
		var result sql.Result
		var err error
		switch req.Action {
		case "create":
			return req.create(tx, s.ID, now)
		case "cancel":
			result, err = tx.Exec("DELETE FROM planned WHERE id=$1 AND host=$2", req.ID, s.ID)
			revoke = []eviction{{req.ID, ""}}
		case "rsvp":
			if req.RSVP != "going" && req.RSVP != "declined" {
				return badRequest
			}
			result, err = tx.Exec(`UPDATE invitations SET rsvp=$1 WHERE guest=$2 AND ride=$3 AND
				EXISTS(SELECT 1 FROM planned WHERE id=$4 AND starts_at>$5)`, req.RSVP, s.ID, req.ID, req.ID, now-rideWindow)
			if req.RSVP == "declined" {
				revoke = []eviction{{req.ID, s.ID}}
			}
		default:
			return badRequest
		}
		if err != nil {
			return err
		}
		if n, _ := result.RowsAffected(); n == 0 {
			return unavailableRide
		}
		return nil
	})
	if err == nil {
		err = a.hub.evict(revoke)
	}
	socialReply(w, nil, err)
}

func calendarSpace(tx *sql.Tx, account string, now int64) error {
	var n int
	err := tx.QueryRow(`SELECT
	  (SELECT count(*) FROM planned WHERE host=$1 AND starts_at>$2) +
	  (SELECT count(*) FROM invitations i JOIN planned p ON i.ride=p.id WHERE i.guest=$3 AND p.starts_at>$4)`,
		account, now-rideWindow, account, now-rideWindow).Scan(&n)
	if err != nil {
		return err
	}
	if n >= maxCalendar {
		return problem{409, "A rider’s calendar is full. Limit 16 rides including invitations."}
	}
	return nil
}

func validLabel(s string, limit int) bool {
	return utf8.RuneCountInString(s) <= limit && strings.IndexFunc(s, func(r rune) bool { return !unicode.IsPrint(r) }) < 0
}

func (req scheduling) create(tx *sql.Tx, host string, now int64) error {
	req.Title = strings.TrimSpace(req.Title)
	req.RouteName = strings.TrimSpace(req.RouteName)
	if req.Title == "" || !validLabel(req.Title, 60) || !validLabel(req.RouteName, 80) ||
		(laps[req.World] == 0 && !scheduledTrack.MatchString(req.World)) || len(req.Invitees) > maxGuests {
		return badRequest
	}
	if req.StartsAt < now-60 || req.StartsAt > now+365*86400 {
		return problem{400, "Choose a start time within the next year."}
	}
	if laps[req.World] > 0 {
		req.RouteName = ""
	}
	if err := calendarSpace(tx, host, now); err != nil {
		return err
	}
	id := randomID(16)
	_, err := tx.Exec(`INSERT INTO planned(id,room,host,starts_at,title,world,route_name,band)
		VALUES($1,$2,$3,$4,$5,$6,$7,CASE WHEN $8 THEN 1 ELSE 0 END)`, id, scheduleCode(), host, req.StartsAt, req.Title, req.World, req.RouteName, req.Band)
	if err != nil {
		return err
	}
	seen := map[string]bool{}
	for _, username := range req.Invitees {
		guest, err := findFriend(tx, host, username, true)
		if errors.Is(err, unavailableFriend) {
			return problem{403, "Only confirmed friends can be invited."}
		}
		if err != nil {
			return err
		}
		if seen[guest] {
			return problem{400, "Invite each friend once."}
		}
		seen[guest] = true
		if err = calendarSpace(tx, guest, now); err != nil {
			return err
		}
		if _, err = tx.Exec("INSERT INTO invitations(ride,guest) VALUES($1,$2)", id, guest); err != nil {
			return err
		}
	}
	return nil
}

// An explicit join doubles as the caller's affirmative RSVP. A scheduled
// room still requires authorization on every WebSocket upgrade/reconnect.
func (a *app) joinScheduled(id, ride, friendID string) (joinTarget, error) {
	var target joinTarget
	var host string
	err := a.db.transaction(func(tx *sql.Tx) error {
		var starts int64
		err := tx.QueryRow(`SELECT p.world,p.route_name,p.room,p.band,p.starts_at,p.host
			FROM planned p WHERE p.id=$1 AND (p.host=$2 OR EXISTS
			  (SELECT 1 FROM invitations WHERE ride=p.id AND guest=$3))`, ride, id, id).
			Scan(&target.World, &target.RouteName, &target.Room, &target.Band, &starts, &host)
		if errors.Is(err, sql.ErrNoRows) {
			return unavailableRide
		}
		if err != nil {
			return err
		}
		if friendID != "" {
			// Joining via a friend can accept a pending invitation, but
			// only an explicit calendar action can reverse a decline.
			var eligible bool
			err = tx.QueryRow(`SELECT
				EXISTS (SELECT 1 FROM friendships WHERE first_id=$1 AND second_id=$2 AND confirmed=1)
				AND ($3=$4 OR EXISTS (SELECT 1 FROM invitations WHERE ride=$5 AND guest=$6 AND rsvp<>'declined'))
				AND ($7=$8 OR EXISTS (SELECT 1 FROM invitations WHERE ride=$9 AND guest=$10 AND rsvp='going'))`,
				min(id, friendID), max(id, friendID), id, host, ride, id, friendID, host, ride, friendID).Scan(&eligible)
			if err != nil {
				return err
			}
			if !eligible {
				return unavailableRide
			}
		}
		now := time.Now().Unix()
		if now < starts-rideEarly {
			return problem{409, "The room opens 15 minutes before the start."}
		}
		if now >= starts+rideWindow {
			return unavailableRide
		}
		if host != id {
			_, err = tx.Exec("UPDATE invitations SET rsvp='going' WHERE ride=$1 AND guest=$2", ride, id)
		}
		return err
	})
	if err != nil {
		if friendID != "" && errors.Is(err, unavailableRide) {
			return joinTarget{}, unavailableFriend
		}
		return joinTarget{}, err
	}
	var missing bool
	err = a.hub.inspect(func() {
		now := time.Now()
		p := a.hub.eventLeader(ride, host, now)
		if friendID != "" {
			p = a.hub.users[friendID]
			if !p.joinable(now) || p.schedule != ride || !p.friends {
				missing = true
				return
			}
			target.Band = p.band
		}
		if p != nil {
			target.Distance = p.previous.Distance
			target.Demo = p.demo
		}
	})
	if missing {
		return joinTarget{}, unavailableFriend
	}
	return target, err
}

func (s *store) authorizeRoom(id string, key roomKey, now int64) (string, time.Time, error) {
	var ride string
	var starts int64
	err := s.QueryRow(`SELECT p.id,p.starts_at FROM planned p WHERE room=$1 AND world=$2 AND
		(p.host=$3 OR EXISTS (SELECT 1 FROM invitations WHERE ride=p.id AND guest=$4 AND rsvp='going'))`,
		key.code, key.world, id, id).Scan(&ride, &starts)
	if errors.Is(err, sql.ErrNoRows) || (err == nil && (now < starts-rideEarly || now >= starts+rideWindow)) {
		return "", time.Time{}, unavailableRide
	}
	return ride, time.Unix(starts+rideWindow, 0), err
}
