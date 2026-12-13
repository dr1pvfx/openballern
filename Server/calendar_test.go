package main

import (
	"bytes"
	"crypto/sha256"
	"io"
	"net/http"
	"strings"
	"testing"
	"time"
	"unicode/utf8"
)

func calendarFixture(t *testing.T) *fixture {
	return local(t, func(a *app) {
		original := a.ServeMux
		a.ServeMux = http.NewServeMux()
		a.calendar()
		a.Handle("/", original)
	})
}

func (f *fixture) subscription(t *testing.T, who ticket, action string, active bool) string {
	t.Helper()
	var body any
	if action != "" {
		body = map[string]string{"action": action}
	}
	var out calendarLink
	f.api(t, "/v1/calendar", body, who.Token, 200, &out)
	if out.Active != active || (out.Path != "") != (action == "rotate") {
		t.Fatal("wrong subscription status or secret disclosure")
	}
	if action == "rotate" {
		key, ok := strings.CutPrefix(out.Path, "/calendar.ics?key=")
		if !ok || len(key) != 43 {
			t.Fatal("unexpected subscription path")
		}
		var stored []byte
		err := f.app.db.QueryRow("SELECT digest FROM calendar_feeds WHERE account=?", who.ID).Scan(&stored)
		digest := sha256.Sum256([]byte(key))
		if err != nil || !bytes.Equal(stored, digest[:]) {
			t.Fatal("missing subscription digest", err)
		}
	}
	return out.Path
}

func (f *fixture) feed(t *testing.T, path string, events int) string {
	t.Helper()
	resp, err := f.Client().Get(f.URL + path)
	if err != nil {
		t.Fatal("calendar request failed")
	}
	defer resp.Body.Close()
	b, err := io.ReadAll(resp.Body)
	if err != nil || resp.StatusCode != 200 || resp.Header.Get("Cache-Control") != "no-store" ||
		resp.Header.Get("Content-Type") != "text/calendar; charset=utf-8" {
		t.Fatal("invalid feed response", err)
	}
	s := string(b)
	if !strings.HasPrefix(s, "BEGIN:VCALENDAR\r\nVERSION:2.0\r\n") || !strings.HasSuffix(s, "END:VCALENDAR\r\n") ||
		strings.Count(s, "BEGIN:VEVENT\r\n") != events || strings.Count(s, "CLASS:PRIVATE\r\nEND:VEVENT\r\n") != events {
		t.Fatal("invalid calendar or unexpected event count")
	}
	for line := range strings.SplitSeq(s, "\r\n") {
		if len(line) > 75 || !utf8.ValidString(line) || strings.ContainsAny(line, "\r\n") {
			t.Fatal("invalid line folding")
		}
	}
	return strings.ReplaceAll(s, "\r\n ", "")
}

func TestCalendarCredentials(t *testing.T) {
	f := calendarFixture(t)
	a, b := f.member(t, "Alice"), f.member(t, "Bert")
	var guest ticket
	f.api(t, "/v1/guest", struct{}{}, "", 200, &guest)
	for _, body := range []any{nil, map[string]string{"action": "rotate"}} {
		f.api(t, "/v1/calendar", body, "", 401, nil)
		f.api(t, "/v1/calendar", body, guest.Token, 403, nil)
	}
	f.api(t, "/v1/calendar", map[string]string{"action": "bogus"}, a.Token, 400, nil)
	f.subscription(t, a, "", false)
	path := f.subscription(t, a, "rotate", true)
	f.subscription(t, a, "", true)
	f.subscription(t, b, "", false)
	f.subscription(t, b, "revoke", false)
	f.feed(t, path, 0)
	f.api(t, "/calendar.ics", nil, a.Token, 404, nil)
	f.api(t, "/calendar.ics?key="+a.Token, nil, "", 404, nil)
	f.api(t, path+"&key=duplicate", nil, "", 404, nil)
	f.api(t, "/v1/me", nil, strings.TrimPrefix(path, "/calendar.ics?key="), 401, nil)
	next := f.subscription(t, a, "rotate", true)
	f.api(t, path, nil, "", 404, nil)
	f.feed(t, next, 0)
	f.subscription(t, a, "revoke", false)
	f.api(t, next, nil, "", 404, nil)
	f.subscription(t, a, "", false)
}

func TestCalendarScheduledRides(t *testing.T) {
	f := calendarFixture(t)
	host, guest := f.member(t, "Alice"), f.member(t, "Bert")
	f.pair(t, host, guest)
	mine := f.subscription(t, host, "rotate", true)
	theirs := f.subscription(t, guest, "rotate", true)
	emoji := strings.Repeat("🚴", 47)
	start := time.Now().UTC().Add(time.Minute)
	req := scheduling{Action: "create", Title: `A,B;C\D` + emoji, StartsAt: start.Unix(), Invitees: []string{"Bert"},
		World: "gpx-" + strings.Repeat("0123", 8), RouteName: "From home"}
	f.api(t, "/v1/schedule", req, host.Token, 200, nil)
	id := f.view(t, host).Rides[0].ID
	room := f.target(t, host, "id", id, 200).Room
	body := f.feed(t, mine, 1)
	if !strings.Contains(body, "DTSTART:"+start.Format("20060102T150405Z")+"\r\n") ||
		!strings.Contains(body, `SUMMARY:A\,B\;C\\D`+emoji+"\r\n") {
		t.Fatal("incorrect UTC ride start or title encoding")
	}
	for _, secret := range []string{room, req.World, req.RouteName, host.Name, guest.Name, id, host.Token, strings.TrimPrefix(mine, "/calendar.ics?key=")} {
		if strings.Contains(body, secret) {
			t.Fatal("exposed private ride information")
		}
	}
	f.feed(t, theirs, 0)
	rsvp := scheduling{Action: "rsvp", ID: id, RSVP: "going"}
	f.api(t, "/v1/schedule", rsvp, guest.Token, 200, nil)
	accepted := f.feed(t, theirs, 1)
	_, after, ok := strings.Cut(body, "\r\nUID:")
	uid, _, _ := strings.Cut(after, "\r\n")
	if !ok || uid == "" || !strings.Contains(accepted, "\r\nUID:"+uid+"\r\n") {
		t.Fatal("missing or inconsistent event identifier")
	}
	rsvp.RSVP = "declined"
	f.api(t, "/v1/schedule", rsvp, guest.Token, 200, nil)
	f.feed(t, theirs, 0)
	f.feed(t, mine, 1)
	f.api(t, "/v1/schedule", scheduling{Action: "cancel", ID: id}, host.Token, 200, nil)
	f.feed(t, mine, 0)
}
