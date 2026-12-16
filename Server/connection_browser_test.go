//go:build browsertest

package main

import (
	"fmt"
	"net/http"
	"os"
	"os/exec"
	"testing"
)

// Exercise the real site, browser cookie, callback, database and upload relay.
// Only the third-party endpoints are replaced. No credentials or external
// accounts are required. See the connected apps section in README.md.
func TestConnectionWebsite(t *testing.T) {
	f := withConnections(t, func(r *http.Request) (int, string) {
		if r.URL.Host != "www.strava.com" {
			t.Error("unexpected provider")
			return 400, ""
		}
		switch r.URL.Path {
		case "/oauth/token":
			if r.FormValue("code") != "fixture" {
				t.Error("missing grant")
			}
			return 200, `{"token_type":"Bearer","access_token":"example","refresh_token":"example","expires_at":4102444800,"athlete":{"id":27}}`
		case "/api/v3/athlete/activities":
			if r.URL.Query().Get("page") == "2" {
				return 200, "[]"
			}
			return 200, `[{"id":91,"name":"River loop","sport_type":"Ride","distance":820,"start_latlng":[52,9],"start_date_local":"2026-03-16T08:00:00Z"}]`
		case "/api/v3/activities/91/streams":
			return 200, `{"latlng":{"data":[[52,9],[52,9.012]]},"altitude":{"data":[23,35]}}`
		case "/api/v3/uploads":
			return 201, `{"id":93}`
		case "/api/v3/uploads/93":
			return 200, `{"id":93,"activity_id":35}`
		case "/oauth/revoke":
			return 200, ""
		}
		t.Error("unexpected provider request")
		return 404, ""
	})
	site, err := os.OpenRoot("../Website")
	if err != nil {
		t.Fatal(err)
	}
	defer site.Close()
	f.app.site = site
	f.app.links.origin = f.URL
	// A server with the companion session API uses its existing sign-in flow.
	// Seed a fixture so the test never needs an email or a verification code.
	member := f.member(t, "companion_rider")
	salt := make([]byte, 16)
	if _, err := f.app.db.Exec("UPDATE accounts SET salt=$1,password_hash=$2 WHERE id=$3", salt, passwordHash("example login", salt), member.ID); err != nil {
		t.Fatal(err)
	}
	cmd := exec.CommandContext(t.Context(), "node", "../scripts/tests/connection-flow.cjs", f.URL, fmt.Sprintf("%x", sampleFIT()))
	cmd.Stdout, cmd.Stderr = os.Stdout, os.Stderr
	if err := cmd.Run(); err != nil {
		t.Fatal(err)
	}
}
