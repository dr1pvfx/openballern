package main

import (
	"fmt"
	"net/http"
	"net/http/httptest"
	"strconv"
	"strings"
	"testing"
)

func TestLauncherIsolation(t *testing.T) {
	const host = "127.0.0.1:38000"
	key := launchKey()
	remote := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		if r.Header.Get("Authorization")+r.Header.Get("X-Launcher")+r.Header.Get("X-Forwarded-For") != "" || r.Header.Get("Origin") != "http://"+r.Host || r.Header.Get("X-Companion") != "web" {
			t.Error("unexpected upstream headers")
		}
		if r.URL.Path == "/v1/login" {
			if r.Header.Get("Cookie") != "" {
				t.Error("forwarded local cookie")
			}
			http.SetCookie(w, &http.Cookie{Name: "session", Value: "private", Path: "/", HttpOnly: true})
		} else if r.Header.Get("Cookie") != "session=private" {
			t.Error("missing upstream session")
		}
		fmt.Fprint(w, "{}")
	}))
	defer remote.Close()
	port, _ := strconv.Atoi(strings.TrimPrefix(remote.URL, "http://127.0.0.1:"))
	handler := connected(http.NotFoundHandler(), host, key, t.TempDir(), port)
	check := func(method, path, origin, proof string, want int) {
		req := httptest.NewRequest(method, path, strings.NewReader("{}"))
		req.Host = host
		req.Header.Set("Cookie", "other=local")
		req.Header.Set("Authorization", "Bearer invalid")
		req.Header.Set("Origin", origin)
		req.Header.Set("X-Launcher", proof)
		w := httptest.NewRecorder()
		handler(w, req)
		if w.Code != want || w.Header().Get("Set-Cookie") != "" {
			t.Errorf("%s %s got %d", method, path, w.Code)
		}
	}
	const origin = "http://" + host
	check("POST", "/v1/login", "", key, 403)
	check("POST", "/v1/login", origin, "", 403)
	check("POST", "/v1/login", origin, key, 200)
	check("GET", "/v1/session", "", key, 200)
	check("GET", "/v1/connections", "", key, 200)
	check("POST", "/v1/connections/strava/rides", origin, key, 200)
	check("POST", "/v1/connections/strava/rides", "", key, 403)
	check("POST", "/v1/connections/strava/connect", origin, key, 403)
	check("POST", "/v1/connections/strava/disconnect", origin, key, 403)
	check("POST", "/v1/connections/strava/uploads", origin, key, 403)
	check("GET", "/v1/session", "http://localhost", key, 403)
	check("GET", "/v1/companion", "", launchKey(), 403)
	check("GET", "/v1/companion", "", key, 200)
	check("GET", "/v1/companion/bookmarks", "", key, 200)
	check("POST", "/v1/companion/bookmarks", origin, key, 200)
	check("GET", "/v1/companion/bookmarks", "", "", 403)
	check("POST", "/v1/companion/bookmarks", "", key, 403)
	check("DELETE", "/v1/companion/bookmarks", origin, key, 403)
	check("GET", "/v1/ride?demo=1", origin, key, 403)
	check("POST", "/v1/register", origin, key, 403)
	check("GET", "/library", "", "", 403)
	check("PUT", "/library", origin, key, 204)
	check("GET", "/library", "", key, 200)
}

func TestLauncherAutomaticStrava(t *testing.T) {
	const host = "127.0.0.1:38001"
	const content = "multipart/form-data; boundary=example"
	key := launchKey()
	remote := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		if r.Header.Get("X-Rider-ID") != "rider" || r.Header.Get("X-Launcher") != "" || r.Header.Get("X-Companion") != "web" {
			t.Error("wrong account or leaked local credential")
		}
		switch r.Method + " " + r.URL.Path {
		case "POST " + stravaUploads:
			if r.Header.Get("X-Openballern-Auto-Upload") != "1" || r.Header.Get("Content-Type") != content || r.FormValue("account") != "123" {
				t.Error("missing consent marker or broken multipart upload")
			}
		case "GET " + stravaUploads + "/321":
			if r.Header.Get("X-Openballern-Auto-Upload") != "" || r.Header.Get("Content-Type") != "" {
				t.Error("unexpected receipt headers")
			}
		default:
			t.Error("unexpected upstream path")
		}
		w.WriteHeader(204)
	}))
	defer remote.Close()
	port, _ := strconv.Atoi(strings.TrimPrefix(remote.URL, "http://127.0.0.1:"))
	handler := connected(http.NotFoundHandler(), host, key, t.TempDir(), port)
	check := func(method, path, rider, consent, media string, want int) {
		body := "--example\r\nContent-Disposition: form-data; name=\"account\"\r\n\r\n123\r\n--example--\r\n"
		req := httptest.NewRequest(method, path, strings.NewReader(body))
		req.Host = host
		req.Header.Set("Origin", "http://"+host)
		req.Header.Set("X-Launcher", key)
		req.Header.Set("X-Rider-ID", rider)
		req.Header.Set("X-Openballern-Auto-Upload", consent)
		req.Header.Set("Content-Type", media)
		res := httptest.NewRecorder()
		handler(res, req)
		if res.Code != want {
			t.Errorf("%s %s got %d, want %d", method, path, res.Code, want)
		}
	}
	check("POST", stravaUploads, "rider", "1", content, 204)
	check("POST", stravaUploads, "", "1", content, 403)
	check("POST", stravaUploads, "rider", "", content, 403)
	check("POST", stravaUploads, "rider", "1", "application/json", 403)
	check("POST", stravaUploads, "rider", "1", "multipart/form-data", 403)
	check("POST", "/v1/connections/strava/auto-upload", "rider", "1", content, 403)
	check("GET", stravaUploads+"/321", "rider", "1", content, 204)
	check("GET", stravaUploads+"/321", "", "", "", 403)
	check("GET", stravaUploads+"/000", "rider", "", "", 403)
	check("GET", stravaUploads+"/321?x=1", "rider", "", "", 403)
}

// Older Alpha Stage 2 endpoints accept the JSON upgrade without selecting
// a protocol. The launch key must terminate here even for that handshake.
func TestLegacyRideHandshake(t *testing.T) {
	remote := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		if r.Header.Get("X-Rider-ID") != "demoID" || r.Header.Get("Sec-WebSocket-Protocol") != "openballern.demo.demoID" ||
			r.Header.Get("X-Launcher") != "" || r.URL.Query().Get("demo") != "1" {
			t.Error("wrong ride identity")
		}
		conn, _, err := w.(http.Hijacker).Hijack()
		if err != nil {
			t.Error(err)
			return
		}
		defer conn.Close()
		fmt.Fprint(conn, "HTTP/1.1 101 Switching Protocols\r\nConnection: Upgrade\r\nUpgrade: websocket\r\n\r\n")
	}))
	defer remote.Close()
	port, _ := strconv.Atoi(strings.TrimPrefix(remote.URL, "http://127.0.0.1:"))
	launcher := httptest.NewUnstartedServer(nil)
	key := launchKey()
	launcher.Config.Handler = connected(http.NotFoundHandler(), launcher.Listener.Addr().String(), key, t.TempDir(), port)
	launcher.Start()
	defer launcher.Close()
	req, _ := http.NewRequest("GET", launcher.URL+"/v1/ride?demo=1", nil)
	req.Header.Set("Connection", "Upgrade")
	req.Header.Set("Upgrade", "websocket")
	req.Header.Set("Origin", launcher.URL)
	req.Header.Set("Sec-WebSocket-Protocol", "openballern.demo.demoID, "+key)
	res, err := launcher.Client().Do(req)
	if err != nil {
		t.Fatal(err)
	}
	defer res.Body.Close()
	if res.StatusCode != 101 || res.Header.Get("Sec-WebSocket-Protocol") != "openballern.demo.demoID" {
		t.Fatal("missing local protocol")
	}
}
