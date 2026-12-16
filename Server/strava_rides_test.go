package main

import (
	"encoding/json"
	"net/http"
	"strings"
	"testing"
)

func TestStravaRidesToCompanion(t *testing.T) {
	f := withConnections(t, func(r *http.Request) (int, string) {
		if r.URL.Path == "/oauth/token" {
			return 200, `{"token_type":"Bearer","access_token":"rotated","refresh_token":"next","expires_at":4102444800}`
		}
		if r.Method != "GET" || r.Header.Get("Authorization") != "Bearer rotated" || r.URL.Host != "www.strava.com" {
			t.Error("unexpected request")
		}
		switch r.URL.Path {
		case "/api/v3/athlete/activities":
			if r.URL.Query().Get("page") != "2" || r.URL.Query().Get("per_page") != "30" {
				t.Error("wrong page")
			}
			return 200, `[{"id":9007199254740999,"name":"Sunday","sport_type":"GravelRide","distance":1112,"map":{"summary_polyline":"private"},"start_date_local":"2025-11-12T10:00:00Z"},
				{"id":2,"type":"Run","distance":1112,"start_latlng":[0,0]},
				{"id":3,"type":"Ride","distance":1112,"start_latlng":[0,0],"trainer":true},
				{"id":4,"type":"Ride","distance":1112,"start_latlng":[]}]`
		case "/api/v3/activities/9007199254740999/streams":
			if r.URL.Query().Get("keys") != "latlng,altitude" || r.URL.Query().Get("key_by_type") != "true" {
				t.Error("unexpected stream request")
			}
			return 200, `{"latlng":{"data":[[0,0],[0,0.01]]},"altitude":{"data":[10,60]},"heartrate":{"data":[179,180]}}`
		}
		t.Error("unexpected provider path")
		return 500, ""
	})
	m, other := f.member(t, "rider"), f.member(t, "other")
	g, _ := f.app.makeGuest()
	const path = "/v1/connections/strava/rides"
	browse := map[string]any{"account": "123", "page": 2}
	f.api(t, path, browse, g.Token, 403, nil)
	f.api(t, path, browse, m.Token, 409, nil)
	p := addLink(t, f, m, "strava")
	f.api(t, path, browse, m.Token, 409, nil) // Existing upload-only grant.
	for user, athlete := range map[string]string{m.ID: "123", other.ID: "456"} {
		token := providerToken{Athlete: athlete, Refresh: "old", ReadRides: true}
		_, err := f.app.db.Exec(`INSERT INTO connections(account,provider,athlete,credentials) VALUES ($1,$2,$3,$4)
			ON CONFLICT(account,provider) DO UPDATE SET credentials=excluded.credentials`, user, p.id, athlete, f.app.links.seal(user, p, token))
		if err != nil {
			t.Fatal(err)
		}
	}
	var page stravaPage
	f.api(t, path, browse, m.Token, 200, &page)
	if len(page.Rides) != 1 || page.Rides[0].Date != "2025-11-12" || !page.More || len(f.library(t, m).Routes) != 0 {
		t.Fatal("wrong list or automatic import")
	}
	grant, err := f.app.credentials(m.ID, p)
	if err != nil || !grant.ReadRides || grant.Refresh != "next" {
		t.Fatal("missing rotated permission")
	}
	choice := page.Rides[0].Selection
	f.api(t, path, map[string]string{"selection": choice, "account": "456"}, other.Token, 409, nil)
	f.api(t, path, map[string]string{"selection": choice, "account": "456"}, m.Token, 409, nil)
	f.api(t, path, map[string]string{"selection": "AA", "account": "123"}, m.Token, 400, nil)
	save := map[string]string{"selection": choice, "account": "123"}
	var route, full savedRoute
	f.api(t, path, save, m.Token, 200, &route)
	f.api(t, path, save, m.Token, 409, nil)
	f.api(t, companionPath+"/routes/"+route.ID, nil, other.Token, 404, nil)
	f.api(t, companionPath+"/routes/"+route.ID, nil, m.Token, 200, &full)
	again, _, err := importGPX(full.Name, full.GPX)
	if err != nil || again != route || full.Ascent != 50 || full.Name != "Sunday" || strings.Contains(full.GPX, "179") {
		t.Fatal("incorrect route or leaked sensor data")
	}
}

func TestStravaStreamsValidation(t *testing.T) {
	for _, raw := range []string{
		`{}`, `{"latlng":{"data":[[1,2],[null,3]]}}`, `{"latlng":{"data":[[1,2],[91,3]]}}`,
		`{"latlng":{"data":[[1,2],[1,2.01]]},"altitude":{"data":[10]}}`,
		`{"latlng":{"data":[[1,2],[1,2.01]]},"altitude":{"data":[10,9001]}}`,
	} {
		var s stravaStreams
		if err := json.Unmarshal([]byte(raw), &s); err != nil {
			t.Fatal(err)
		}
		if _, err := s.route("Test"); err == nil {
			t.Fatal("accepted malformed track")
		}
	}
}

func TestStravaImportOnlyGrant(t *testing.T) {
	f := withConnections(t, func(r *http.Request) (int, string) {
		switch r.URL.Path {
		case "/oauth/token":
			return 200, `{"token_type":"Bearer","access_token":"read","scope":"activity:read","refresh_token":"next","athlete":{"id":12},"expires_at":4102444800}`
		case "/api/v3/athlete/activities":
			return 200, "[]"
		}
		t.Error("unexpected provider request")
		return 500, ""
	})
	m := f.member(t, "reader")
	link, cookie := beginLink(t, f, m, "strava")
	finishLink(t, f, link, cookie, "&code=ok&scope=activity:read", "connected")
	var listing struct{ Providers []linkStatus }
	f.api(t, "/v1/connections", nil, m.Token, 200, &listing)
	if !listing.Providers[0].ReadRides || !listing.Providers[0].ImportOnly {
		t.Fatal("wrong grants")
	}
	var page stravaPage
	f.api(t, "/v1/connections/strava/rides", map[string]any{"account": "12", "page": 1}, m.Token, 200, &page)
	if page.More {
		t.Fatal("empty page should end pagination")
	}
	postFIT(t, f, m, "strava", "12", sampleFIT(), 403)
}
