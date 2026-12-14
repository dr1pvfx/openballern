package main

import (
	"crypto/sha256"
	"database/sql"
	"encoding/base64"
	"errors"
	"io"
	"net/http"
	"strings"
	"time"
	"unicode/utf8"
)

func (a *app) calendar() {
	a.HandleFunc("GET /v1/calendar", a.member(a.calendarStatus))
	a.HandleFunc("POST /v1/calendar", a.member(a.changeCalendar))
	a.HandleFunc("GET /calendar.ics", a.calendarFeed)
}

type calendarLink struct {
	Active bool   `json:"active"`
	Path   string `json:"path,omitempty"`
}

func (a *app) calendarStatus(w http.ResponseWriter, r *http.Request, s session) {
	var out calendarLink
	err := a.db.QueryRow("SELECT EXISTS(SELECT 1 FROM calendar_feeds WHERE account=$1)", s.ID).Scan(&out.Active)
	socialReply(w, out, err)
}

// The subscription is a separate, read-only credential. Only the response
// that created it contains the secret. Never put it in a path or a log.
func (a *app) changeCalendar(w http.ResponseWriter, r *http.Request, s session) {
	var req struct {
		Action string `json:"action"`
	}
	if !decode(w, r, &req) {
		return
	}
	var out calendarLink
	var err error
	switch req.Action {
	case "rotate":
		key := randomID(32)
		digest := sha256.Sum256([]byte(key))
		_, err = a.db.Exec(`INSERT INTO calendar_feeds(account,digest) VALUES($1,$2)
			ON CONFLICT(account) DO UPDATE SET digest=excluded.digest`, s.ID, digest[:])
		out = calendarLink{true, "/calendar.ics?key=" + key}
	case "revoke":
		_, err = a.db.Exec("DELETE FROM calendar_feeds WHERE account=$1", s.ID)
	default:
		err = badRequest
	}
	socialReply(w, out, err)
}

func (a *app) calendarFeed(w http.ResponseWriter, r *http.Request) {
	if !a.allow(w, "calendar:"+a.source(r), 100, 12) {
		return
	}
	keys := r.URL.Query()["key"]
	if len(keys) != 1 || len(keys[0]) != 43 {
		fail(w, 404, "Calendar unavailable")
		return
	}
	digest := sha256.Sum256([]byte(keys[0]))
	var account string
	err := a.db.QueryRowContext(r.Context(), "SELECT account FROM calendar_feeds WHERE digest=$1", digest[:]).Scan(&account)
	if errors.Is(err, sql.ErrNoRows) {
		fail(w, 404, "Calendar unavailable")
		return
	}
	if err != nil {
		unavailable(w)
		return
	}
	if !a.allow(w, "feed:"+account, 30, 4) {
		return
	}
	// Only read the fields we want calendar clients to retain. The
	// scheduler knows a start time, not an expected ride duration.
	now := time.Now().UTC()
	rows, err := a.db.QueryContext(r.Context(), `WITH mine(id) AS (
		SELECT id FROM planned WHERE host=$1
		UNION ALL SELECT ride FROM invitations WHERE guest=$2 AND rsvp='going'
	)
	SELECT p.id,p.title,p.starts_at FROM mine JOIN planned p ON mine.id=p.id
	WHERE p.starts_at>$3 ORDER BY p.starts_at,p.id`, account, account, now.Unix()-rideWindow)
	if err != nil {
		unavailable(w)
		return
	}
	defer rows.Close()
	const stamp = "20060102T150405Z"
	var body strings.Builder
	body.WriteString("BEGIN:VCALENDAR\r\nVERSION:2.0\r\nPRODID:-//openballern//Scheduled rides//EN\r\nX-WR-CALNAME:openballern\r\n")
	for rows.Next() {
		var id, title string
		var starts int64
		if err := rows.Scan(&id, &title, &starts); err != nil {
			unavailable(w)
			return
		}
		uid := sha256.Sum256([]byte(id))
		body.WriteString("BEGIN:VEVENT\r\nUID:" + base64.RawURLEncoding.EncodeToString(uid[:]) + "@openballern\r\n")
		body.WriteString("DTSTAMP:" + now.Format(stamp) + "\r\nDTSTART:" + time.Unix(starts, 0).UTC().Format(stamp) + "\r\n")
		calendarSummary(&body, title)
		body.WriteString("CLASS:PRIVATE\r\nEND:VEVENT\r\n")
	}
	if rows.Err() != nil {
		unavailable(w)
		return
	}
	body.WriteString("END:VCALENDAR\r\n")
	w.Header().Set("Content-Type", "text/calendar; charset=utf-8")
	w.Header().Set("Content-Disposition", `attachment; filename="openballern.ics"`)
	io.WriteString(w, body.String())
}

// RFC 5545 TEXT escaping and 75-octet folding, including the continuation
// space. Never split a UTF-8 character.
var calendarEscape = strings.NewReplacer(`\`, `\\`, ",", `\,`, ";", `\;`, "\r\n", `\n`, "\r", `\n`, "\n", `\n`)

func calendarSummary(body *strings.Builder, title string) {
	line := "SUMMARY:" + calendarEscape.Replace(title)
	for len(line) > 75 {
		end := 75
		for !utf8.RuneStart(line[end]) {
			end--
		}
		body.WriteString(line[:end] + "\r\n")
		line = " " + line[end:]
	}
	body.WriteString(line + "\r\n")
}
