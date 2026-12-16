package main

import (
	"database/sql"
	"errors"
	"net/http"
	"strings"
)

const maxConnections = 128

var (
	missingRider      = problem{404, "No rider with that username."}
	friendshipChanged = problem{409, "Friendship already changed. Refresh your list."}
)

type friend struct {
	id        string
	Username  string `json:"username"`
	Name      string `json:"name"`
	Status    string `json:"status"`
	Live      bool   `json:"live"`
	LiveWorld string `json:"liveWorld,omitempty"`
	LiveDemo  bool   `json:"liveDemo"`

	LiveDistance      float64 `json:"liveDistance"`
	LiveBand          bool    `json:"liveBand"`
	LiveRoam          bool    `json:"liveRoam"`
	LiveRoutePosition bool    `json:"liveRoutePosition,omitempty"`
	LiveEvent         string  `json:"liveEvent,omitempty"`
}

func (out *socialView) readFriends(tx *sql.Tx, id string) error {
	rows, err := tx.Query(`SELECT a.id,a.username,a.name,
	  CASE WHEN f.confirmed=1 THEN 'friend' WHEN f.sender=$1 THEN 'outgoing' ELSE 'incoming' END
	  FROM friendships f JOIN accounts a ON a.id=CASE WHEN f.first_id=$2 THEN f.second_id ELSE f.first_id END
	  WHERE f.first_id=$3 OR f.second_id=$4 ORDER BY a.username`, id, id, id, id)
	if err != nil {
		return err
	}
	defer rows.Close()
	for rows.Next() {
		var f friend
		if err = rows.Scan(&f.id, &f.Username, &f.Name, &f.Status); err != nil {
			return err
		}
		out.Friends = append(out.Friends, f)
	}
	return rows.Err()
}

func findFriend(tx *sql.Tx, id, username string, confirmed bool) (string, error) {
	if !usernamePattern.MatchString(username) {
		return "", badRequest
	}
	var other string
	err := tx.QueryRow("SELECT id FROM accounts WHERE username=$1", strings.ToLower(username)).Scan(&other)
	if err != nil && !errors.Is(err, sql.ErrNoRows) {
		return "", err
	}
	if !confirmed {
		if other == id {
			return "", problem{400, "Choose another rider."}
		}
		if other == "" {
			return "", missingRider
		}
		return other, nil
	}
	var ok bool
	err = tx.QueryRow("SELECT EXISTS(SELECT 1 FROM friendships WHERE first_id=$1 AND second_id=$2 AND confirmed=1)", min(id, other), max(id, other)).Scan(&ok)
	if err != nil {
		return "", err
	}
	if !ok {
		return "", unavailableFriend
	}
	return other, nil
}

func (a *app) friends(w http.ResponseWriter, r *http.Request, s session) {
	var req struct {
		Action   string `json:"action"`
		Username string `json:"username"`
	}
	if !decode(w, r, &req) {
		return
	}
	switch req.Action {
	case "request", "accept", "decline", "remove":
	default:
		fail(w, 400, badRequest.msg)
		return
	}
	if req.Action == "request" && !a.allow(w, "friend:"+s.ID, 20, 1.0/15) {
		return
	}
	var revoke []eviction
	err := a.db.transaction(func(tx *sql.Tx) error {
		other, err := findFriend(tx, s.ID, req.Username, false)
		// Only the rate-limited request action may look up a new rider.
		// Stale responses never disclose whether a stranger has an account.
		if req.Action != "request" && errors.Is(err, missingRider) {
			return friendshipChanged
		}
		if err != nil {
			return err
		}
		left, right := min(s.ID, other), max(s.ID, other)
		var result sql.Result
		switch req.Action {
		case "request":
			for _, id := range []string{s.ID, other} {
				var n int
				err = tx.QueryRow("SELECT COUNT(*) FROM friendships WHERE first_id=$1 OR second_id=$2", id, id).Scan(&n)
				if err != nil {
					return err
				}
				if n >= maxConnections {
					return problem{409, "Friend list full."}
				}
			}
			result, err = tx.Exec("INSERT INTO friendships(first_id,second_id,sender) VALUES($1,$2,$3) ON CONFLICT DO NOTHING", left, right, s.ID)
		case "accept":
			result, err = tx.Exec("UPDATE friendships SET confirmed=1 WHERE first_id=$1 AND second_id=$2 AND confirmed=0 AND sender=$3", left, right, other)
		case "decline":
			result, err = tx.Exec("DELETE FROM friendships WHERE first_id=$1 AND second_id=$2 AND confirmed=0 AND sender=$3", left, right, other)
		case "remove":
			result, err = tx.Exec("DELETE FROM friendships WHERE first_id=$1 AND second_id=$2 AND (confirmed=1 OR sender=$3)", left, right, s.ID)
		default:
			return badRequest
		}
		if err != nil {
			return err
		}
		if n, _ := result.RowsAffected(); n == 0 {
			return friendshipChanged
		}
		if req.Action == "remove" {
			revoke, err = removeInvitations(tx, left, right)
		}
		return err
	})
	if err == nil {
		err = a.hub.evict(revoke)
	}
	socialReply(w, nil, err)
}

// Removing a friend also revokes invitations directly between that pair.
// Neither party may cancel an invitation from a different host.
func removeInvitations(tx *sql.Tx, first, second string) ([]eviction, error) {
	var list []eviction
	for _, pair := range [][2]string{{first, second}, {second, first}} {
		rows, err := tx.Query(`DELETE FROM invitations WHERE guest=$1 AND ride IN
			(SELECT id FROM planned WHERE host=$2) RETURNING ride`, pair[1], pair[0])
		if err != nil {
			return nil, err
		}
		for rows.Next() {
			var ride string
			if err = rows.Scan(&ride); err != nil {
				rows.Close()
				return nil, err
			}
			list = append(list, eviction{ride, pair[1]})
		}
		if err = rows.Err(); err != nil {
			return nil, err
		}
	}
	return list, nil
}

func (a *app) joinFriend(id, username string) (joinTarget, error) {
	var other string
	err := a.db.transaction(func(tx *sql.Tx) error {
		var err error
		other, err = findFriend(tx, id, username, true)
		return err
	})
	if err != nil {
		return joinTarget{}, err
	}
	target, ride, err := a.hub.friendTarget(other)
	if err != nil {
		return joinTarget{}, err
	}
	if ride != "" {
		// Codes for scheduled rides are never handed out through friendship
		// alone. Check this rider's invitation, even for an active host.
		return a.joinScheduled(id, ride, other)
	}
	return target, nil
}
