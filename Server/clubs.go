package main

import (
	"crypto/sha256"
	"database/sql"
	"encoding/base64"
	"errors"
	"net/http"
	"time"
)

func (a *app) clubRoutes() {
	member := func(next func(http.ResponseWriter, *http.Request, session)) http.HandlerFunc {
		return a.auth(func(w http.ResponseWriter, r *http.Request, s session) {
			if s.Guest {
				fail(w, 403, "Sign in to use clubs.")
				return
			}
			next(w, r, s)
		})
	}
	a.HandleFunc("GET /v1/clubs", member(a.listClubs))
	a.HandleFunc("GET /v1/clubs/{id}", member(a.clubRoster))
	a.HandleFunc("POST /v1/clubs", member(a.changeClub))
	a.HandleFunc("POST /v1/club-invite", a.previewClubLink)
	for path, mime := range map[string]string{
		"/club-invite":     "text/html; charset=utf-8",
		"/club-invite.js":  "text/javascript; charset=utf-8",
		"/club-invite.css": "text/css; charset=utf-8",
	} {
		file := path[1:]
		if path == "/club-invite" {
			file += ".html"
		}
		body, err := assets.ReadFile("web/" + file)
		if err != nil {
			panic(err)
		}
		a.HandleFunc("GET "+path, func(w http.ResponseWriter, r *http.Request) {
			w.Header().Set("Content-Type", mime)
			w.Header().Set("Content-Security-Policy", siteCSP)
			w.Write(body)
		})
	}
}

func validClubKey(key string, size int) bool {
	encoding := base64.RawURLEncoding.Strict()
	if len(key) != encoding.EncodedLen(size) {
		return false
	}
	raw, err := encoding.DecodeString(key)
	return err == nil && len(raw) == size
}

func (a *app) listClubs(w http.ResponseWriter, r *http.Request, s session) {
	out, err := a.db.clubs(s.ID, time.Now().Unix())
	socialReply(w, out, err)
}

func (a *app) clubRoster(w http.ResponseWriter, r *http.Request, s session) {
	id := r.PathValue("id")
	if !validClubKey(id, 16) {
		socialReply(w, nil, clubUnavailable)
		return
	}
	out, err := a.db.club(id, s.ID)
	socialReply(w, out, err)
}

func (a *app) previewClubLink(w http.ResponseWriter, r *http.Request) {
	if !a.allow(w, "club-preview:"+a.source(r), 30, 2) {
		return
	}
	var req struct {
		Token string `json:"token"`
	}
	if !decode(w, r, &req) {
		return
	}
	if !validClubKey(req.Token, 32) {
		socialReply(w, nil, inviteUnavailable)
		return
	}
	digest := sha256.Sum256([]byte(req.Token))
	var name string
	err := a.db.QueryRowContext(r.Context(), `SELECT c.name FROM club_links l JOIN clubs c ON c.id=l.club
		WHERE digest=$1 AND expires>$2 AND redeemed_by IS NULL`, digest[:], time.Now().Unix()).Scan(&name)
	if errors.Is(err, sql.ErrNoRows) {
		err = inviteUnavailable
	}
	socialReply(w, map[string]string{"name": name}, err)
}

type clubChange struct {
	Action   string `json:"action"`
	ID       string `json:"id"`
	Name     string `json:"name"`
	Username string `json:"username"`
	Token    string `json:"token"`
}

type clubChangeResult struct {
	OK    bool   `json:"ok"`
	ID    string `json:"id,omitempty"`
	Token string `json:"token,omitempty"`
}

func (a *app) changeClub(w http.ResponseWriter, r *http.Request, s session) {
	var req clubChange
	if !decode(w, r, &req) {
		return
	}
	switch req.Action {
	case "create", "invite", "share", "email":
		if !a.allow(w, "club-invite:"+s.ID, 24, 1.0/15) {
			return
		}
	}
	now := time.Now().Unix()
	out := clubChangeResult{OK: true}
	err := a.db.transaction(func(tx *sql.Tx) error { return req.apply(tx, s.ID, now, &out) })
	socialReply(w, out, err)
}

func (req clubChange) apply(tx *sql.Tx, account string, now int64, out *clubChangeResult) error {
	var err error
	switch req.Action {
	case "create":
		out.ID, err = createClub(tx, account, req.Name)
		return err
	case "join":
		if !validClubKey(req.Token, 32) {
			return inviteUnavailable
		}
		out.ID, err = redeemClubLink(tx, account, req.Token, now)
		return err
	}
	if !validClubKey(req.ID, 16) {
		return badRequest
	}
	switch req.Action {
	case "accept", "decline":
		out.ID = req.ID
		return respondClub(tx, req.ID, account, req.Action == "accept", now)
	case "leave":
		return leaveClub(tx, req.ID, account)
	case "invite", "share", "email", "revoke":
		if err := requireClubOwner(tx, req.ID, account); err != nil {
			return err
		}
		switch req.Action {
		case "invite":
			return inviteClubAccount(tx, req.ID, req.Username, now)
		case "share", "email":
			out.Token, err = createClubLink(tx, req.ID, req.Action == "email", now)
		case "revoke":
			_, err = tx.Exec("DELETE FROM club_links WHERE club=$1", req.ID)
		}
		return err
	}
	return badRequest
}
