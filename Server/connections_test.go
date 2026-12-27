package main

import (
	"bytes"
	"crypto/sha256"
	"encoding/base64"
	"encoding/json"
	"fmt"
	"io"
	"net/http"
	"net/http/httptest"
	"net/url"
	"strings"
	"testing"
	"time"
)

type fakeService func(*http.Request) (int, string)

func (f fakeService) RoundTrip(req *http.Request) (*http.Response, error) {
	code, body := f(req)
	header := make(http.Header)
	if code == 307 {
		header.Set("Location", "https://elsewhere.test/redirect")
	}
	return &http.Response{StatusCode: code, Header: header, Body: io.NopCloser(strings.NewReader(body)), Request: req}, nil
}

func connectionEnv() map[string]string {
	return map[string]string{
		"OPENBALLERN_ORIGIN":           "https://rides.test",
		"OPENBALLERN_CONNECTION_KEY":   base64.StdEncoding.EncodeToString(bytes.Repeat([]byte{7}, 32)),
		"OPENBALLERN_STRAVA_CLIENT_ID": "123", "OPENBALLERN_STRAVA_CLIENT_SECRET": "example-secret",
		"OPENBALLERN_INTERVALS_CLIENT_ID": "abc", "OPENBALLERN_INTERVALS_CLIENT_SECRET": "example-secret",
		"OPENBALLERN_RIDEWITHGPS_CLIENT_ID": "def", "OPENBALLERN_RIDEWITHGPS_CLIENT_SECRET": "example-secret",
	}
}

func withConnections(t *testing.T, service fakeService) *fixture {
	t.Helper()
	return local(t, func(a *app) {
		env := connectionEnv()
		if err := a.links.configure(func(k string) string { return env[k] }); err != nil {
			t.Fatal(err)
		}
		a.links.client.Transport = service
	})
}

func TestConnectionSettingsAndAccess(t *testing.T) {
	for k, v := range map[string]string{
		"OPENBALLERN_ORIGIN":               "http://rides.test",
		"OPENBALLERN_CONNECTION_KEY":       "short",
		"OPENBALLERN_STRAVA_CLIENT_SECRET": "",
	} {
		env := connectionEnv()
		env[k] = v
		if newConnections().configure(func(k string) string { return env[k] }) == nil {
			t.Fatalf("accepted invalid %s", k)
		}
	}
	f := local(t)
	m := f.member(t, "member")
	g, _ := f.app.makeGuest()
	var listing struct{ Providers []linkStatus }
	f.api(t, "/v1/connections", nil, "", 401, nil)
	f.api(t, "/v1/connections", nil, g.Token, 403, nil)
	f.api(t, "/v1/connections", nil, m.Token, 200, &listing)
	if len(listing.Providers) != 3 {
		t.Fatal("missing providers")
	}
	for _, p := range listing.Providers {
		if p.Connected || p.Available || p.Account != "" {
			t.Fatal("unexpected active connection")
		}
	}
	for _, action := range []string{"connect", "disconnect", "uploads"} {
		f.api(t, "/v1/connections/strava/"+action, struct{}{}, g.Token, 403, nil)
	}
	f.api(t, "/v1/connections/strava/connect", struct{}{}, m.Token, 503, nil)
	f.api(t, "/v1/connections/other/connect", struct{}{}, m.Token, 404, nil)
}

func beginLink(t *testing.T, f *fixture, m ticket, id string) (*url.URL, *http.Cookie) {
	t.Helper()
	r := httptest.NewRequest("POST", "https://rides.test/v1/connections/"+id+"/connect", strings.NewReader("{}"))
	r.Header.Set("Authorization", "Bearer "+m.Token)
	w := httptest.NewRecorder()
	f.app.ServeHTTP(w, r)
	var start struct{ URL string }
	if w.Code != 200 || json.Unmarshal(w.Body.Bytes(), &start) != nil {
		t.Fatalf("connect HTTP %d", w.Code)
	}
	dest, err := url.Parse(start.URL)
	if err != nil || dest.Scheme != "https" || dest.Path != "/oauth/authorize" || dest.Query().Get("redirect_uri") != "https://rides.test/v1/connections/"+id+"/callback" ||
		len(dest.Query().Get("state")) != 43 || strings.Contains(start.URL, m.Token) || strings.Contains(start.URL, "example-secret") {
		t.Fatal("bad provider URL")
	}
	cookies := w.Result().Cookies()
	if len(cookies) != 1 || !cookies[0].HttpOnly || !cookies[0].Secure || cookies[0].SameSite != http.SameSiteLaxMode || !strings.HasPrefix(cookies[0].Name, "__Host-") {
		t.Fatal("expected browser-bound request")
	}
	return dest, cookies[0]
}

func finishLink(t *testing.T, f *fixture, dest *url.URL, cookie *http.Cookie, extra, want string) {
	t.Helper()
	r := httptest.NewRequest("GET", dest.Query().Get("redirect_uri")+"?state="+dest.Query().Get("state")+extra, nil)
	if cookie != nil {
		r.AddCookie(cookie)
	}
	w := httptest.NewRecorder()
	f.app.ServeHTTP(w, r)
	if w.Code != 303 || w.Header().Get("Location") != "/connections/result?status="+want || w.Header().Get("Cache-Control") != "no-store" {
		t.Fatalf("callback expected %s, got %d %q", want, w.Code, w.Header().Get("Location"))
	}
}

func TestBrowserBindingAndSessionExpiry(t *testing.T) {
	f := withConnections(t, func(r *http.Request) (int, string) { t.Fatal("unexpected exchange"); return 500, "" })
	m := f.member(t, "casey")
	f.api(t, "/v1/connections/strava/connect", struct{}{}, m.Token, 400, nil) // wrong host
	const granted = "&code=ok&scope=activity:write"
	link, cookie := beginLink(t, f, m, "strava")
	finishLink(t, f, link, nil, granted, "invalid")
	finishLink(t, f, link, cookie, granted+"&state=other", "invalid")
	finishLink(t, f, link, cookie, "&code=ok&scope=read", "denied")
	finishLink(t, f, link, cookie, granted, "invalid")
	link, cookie = beginLink(t, f, m, "strava")
	finishLink(t, f, link, cookie, "&error=access_denied", "denied")
	link, cookie = beginLink(t, f, m, "strava")
	if _, err := f.app.db.Exec("UPDATE link_attempts SET expires=0"); err != nil {
		t.Fatal(err)
	}
	finishLink(t, f, link, cookie, granted, "invalid")
	link, cookie = beginLink(t, f, m, "strava")
	f.api(t, "/v1/logout", struct{}{}, m.Token, 200, nil)
	finishLink(t, f, link, cookie, granted, "invalid")
}

func TestProviderOAuth(t *testing.T) {
	for _, test := range []struct{ id, host, tokenPath, revokePath, athlete, scope, tokenJSON string }{
		{"strava", "www.strava.com", "/oauth/token", "/oauth/revoke", "42", "activity:write",
			fmt.Sprintf(`"scope":"read activity:write","athlete":{"id":42},"expires_at":%d,"refresh_token":"rotating-refresh"`, time.Now().Unix()+300)},
		{"intervals", "intervals.icu", "/api/oauth/token", "/api/v1/disconnect-app", "i27", "ACTIVITY:WRITE",
			`"scope":"ACTIVITY:WRITE","athlete":{"id":"i27"}`},
		{"ridewithgps", "ridewithgps.com", "/oauth/token.json", "/oauth/revoke.json", "74", "",
			`"scope":"user","user_id":74`},
	} {
		t.Run(test.id, func(t *testing.T) {
			var verifier string
			f := withConnections(t, func(r *http.Request) (int, string) {
				if r.URL.Host != test.host || r.URL.Scheme != "https" || r.URL.RawQuery != "" {
					t.Error("unexpected provider endpoint")
				}
				switch r.URL.Path {
				case test.tokenPath:
					if r.Method != "POST" {
						t.Error("token must use POST")
					}
					if test.id == "ridewithgps" {
						var fields map[string]string
						if json.NewDecoder(r.Body).Decode(&fields) != nil || fields["redirect_uri"] != "https://rides.test/v1/connections/ridewithgps/callback" || fields["code"] != "example" {
							t.Error("bad OAuth JSON")
						}
					} else if r.FormValue("client_secret") != "example-secret" || r.FormValue("code") != "example" ||
						(test.id == "intervals" && r.FormValue("code_verifier") != verifier) {
						t.Error("bad token form")
					}
					return 200, `{"access_token":"private-access","token_type":"Bearer",` + test.tokenJSON + "}"
				case test.revokePath:
					switch test.id {
					case "intervals":
						if r.Method != "DELETE" || r.Header.Get("Authorization") != "Bearer private-access" {
							t.Error("missing intervals disconnect")
						}
					case "strava":
						u, p, ok := r.BasicAuth()
						if !ok || u != "123" || p != "example-secret" || r.FormValue("token") != "rotating-refresh" {
							t.Error("bad Strava revocation")
						}
					case "ridewithgps":
						var fields map[string]string
						if json.NewDecoder(r.Body).Decode(&fields) != nil || fields["token"] != "private-access" {
							t.Error("bad revocation")
						}
					}
					return 200, ""
				}
				t.Error("unexpected provider request")
				return 500, ""
			})
			m := f.member(t, "rider")
			link, cookie := beginLink(t, f, m, test.id)
			if link.Host != test.host || link.Query().Get("scope") != test.scope {
				t.Fatal("bad scope or destination")
			}
			verifier = cookie.Value
			if test.id == "intervals" {
				hash := sha256.Sum256([]byte(verifier))
				if link.Query().Get("code_challenge") != base64.RawURLEncoding.EncodeToString(hash[:]) || link.Query().Get("code_challenge_method") != "S256" {
					t.Fatal("bad PKCE")
				}
			}
			finishLink(t, f, link, cookie, "&code=example&scope=read,activity:write", "connected")
			finishLink(t, f, link, cookie, "&code=example&scope=read,activity:write", "invalid")
			var listing struct{ Providers []linkStatus }
			f.api(t, "/v1/connections", nil, m.Token, 200, &listing)
			found := false
			for _, p := range listing.Providers {
				if p.ID == test.id {
					found = p.Available && p.Connected && p.Account == test.athlete
				}
			}
			if !found {
				t.Fatal("missing account")
			}
			var sealed []byte
			if err := f.app.db.QueryRow("SELECT credentials FROM connections").Scan(&sealed); err != nil ||
				bytes.Contains(sealed, []byte("private-access")) || bytes.Contains(sealed, []byte("rotating-refresh")) {
				t.Fatal("missing encryption")
			}
			var res struct{ Ok, Revoked bool }
			f.api(t, "/v1/connections/"+test.id+"/disconnect", struct{}{}, m.Token, 200, &res)
			if !res.Ok || !res.Revoked {
				t.Fatal("failed to disconnect")
			}
			var n int
			if err := f.app.db.QueryRow("SELECT count(*) FROM connections").Scan(&n); err != nil || n != 0 {
				t.Fatal("retained credentials")
			}
		})
	}
}

func TestSavedStravaAutoUploadSetting(t *testing.T) {
	for saved, want := range map[string]bool{
		`{"AutoUpload":true,"Athlete":"123"}`:  true,
		`{"AutoUpload":false,"Athlete":"123"}`: false,
		`{"Athlete":"123"}`:                    false,
	} {
		var token providerToken
		if err := json.Unmarshal([]byte(saved), &token); err != nil || token.AutoUpload != want || token.Athlete != "123" {
			t.Fatalf("did not preserve the saved Strava connection %s", saved)
		}
	}
}

func TestStravaAutoUploadConsent(t *testing.T) {
	f := withConnections(t, func(r *http.Request) (int, string) {
		switch r.URL.Path {
		case "/oauth/token":
			return 200, fmt.Sprintf(`{"access_token":"new","refresh_token":"rotated","expires_at":%d,"token_type":"Bearer"}`, time.Now().Unix()+3600)
		case "/api/v3/uploads":
			checkStravaUpload(t, r)
			return 201, `{"id":777,"activity_id":42}`
		case "/oauth/revoke":
			return 200, "{}"
		}
		t.Errorf("unexpected path %s", r.URL.Path)
		return 500, ""
	})
	m := f.member(t, "alice")
	other := f.member(t, "other")
	p := addLink(t, f, m, "strava")
	check := func(want bool) {
		t.Helper()
		var listing struct{ Providers []linkStatus }
		f.api(t, "/v1/connections", nil, m.Token, 200, &listing)
		item := listing.Providers[0]
		if item.AutoUpload == nil || *item.AutoUpload != want {
			t.Fatal("wrong consent")
		}
	}
	const path = "/v1/connections/strava/auto-upload"
	on := map[string]any{"account": "123", "enabled": true}
	check(false)
	postFIT(t, f, m, "strava", "123", sampleFIT(), 403, true)
	f.api(t, path, on, other.Token, 409, nil)
	f.api(t, path, map[string]any{"account": "456", "enabled": true}, m.Token, 409, nil)
	f.api(t, path, map[string]string{"account": "123"}, m.Token, 400, nil)
	f.api(t, path, on, m.Token, 200, nil)
	check(true)
	postFIT(t, f, m, "strava", "123", sampleFIT(), 200, true)
	check(true) // Token rotation kept consent.
	f.api(t, path, map[string]any{"account": "123", "enabled": false}, m.Token, 200, nil)
	check(false)
	postFIT(t, f, m, "strava", "123", sampleFIT(), 403, true)
	f.api(t, path, on, m.Token, 200, nil)
	f.api(t, "/v1/connections/strava/disconnect", struct{}{}, m.Token, 200, nil)
	addLink(t, f, m, "strava")
	check(false)
	grant, err := f.app.credentials(m.ID, p)
	if err != nil {
		t.Fatal(err)
	}
	grant.ImportOnly = true
	if _, err = f.app.db.Exec("UPDATE connections SET credentials=$1 WHERE account=$2", f.app.links.seal(m.ID, p, grant), m.ID); err != nil {
		t.Fatal(err)
	}
	f.api(t, path, on, m.Token, 403, nil)
}
