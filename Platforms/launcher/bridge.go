package main

import (
	"crypto/rand"
	"crypto/subtle"
	"encoding/hex"
	"encoding/json"
	"errors"
	"fmt"
	"io"
	"mime"
	"net/http"
	"net/http/cookiejar"
	"net/http/httputil"
	"net/url"
	"os"
	"path/filepath"
	"regexp"
	"strings"
	"sync"
	"time"
)

// A fresh capability for each launcher process. Never give upstream cookies
// to the browser: loopback cookies are shared across unrelated local ports.
func launchKey() string {
	var key [32]byte
	if _, err := rand.Read(key[:]); err != nil {
		panic(err)
	}
	return hex.EncodeToString(key[:])
}

var publicMap = regexp.MustCompile("^/v1/(atlas-classics(/[a-z0-9-]{1,60})?|(atlas-tiles|maps/game)/[0-9]{1,5}/[0-9]{1,5})$")
var routePath = regexp.MustCompile("^/v1/companion/routes/[0-9a-f]{32}$")
var riderProtocol = regexp.MustCompile("^openballern[.](demo|measured)[.][a-zA-Z0-9_-]{1,32}$")

const stravaUploads = "/v1/connections/strava/uploads"

var stravaReceipt = regexp.MustCompile("^" + stravaUploads + "/[1-9][0-9]{0,19}$")

func connected(files http.Handler, host, key, storage string, testPort int) http.HandlerFunc {
	origin := "https://ballern.finn.wtf"
	if testPort != 0 {
		origin = fmt.Sprintf("http://127.0.0.1:%d", testPort)
	}
	upstream, _ := url.Parse(origin)
	jar, _ := cookiejar.New(nil)
	transport := http.DefaultTransport.(*http.Transport).Clone()
	transport.ResponseHeaderTimeout = 30 * time.Second
	// Upgrade requests use HTTP/1.1. The proxy never follows redirects.
	transport.ForceAttemptHTTP2 = false
	proxy := &httputil.ReverseProxy{
		Transport: transport,
		Rewrite: func(req *httputil.ProxyRequest) {
			req.SetURL(upstream)
			req.Out.Host = upstream.Host
			h := make(http.Header)
			h.Set("Origin", origin)
			h.Set("X-Companion", "web")
			if id := req.In.Header.Get("X-Rider-ID"); id != "" {
				h.Set("X-Rider-ID", id)
			}
			if req.In.URL.Path == "/v1/ride" {
				for _, name := range []string{"Connection", "Upgrade", "Sec-WebSocket-Key", "Sec-WebSocket-Version"} {
					h.Set(name, req.In.Header.Get(name))
				}
				protocol, _, _ := strings.Cut(req.In.Header.Get("Sec-WebSocket-Protocol"), ",")
				h.Set("Sec-WebSocket-Protocol", protocol)
				// Alpha 2 validates the account via X-Rider-ID. Newer servers
				// also validate the matching WebSocket subprotocol.
				h.Set("X-Rider-ID", protocol[strings.LastIndexByte(protocol, '.')+1:])
			} else if req.In.URL.Path == stravaUploads {
				// This bridge exposes automatic submission only. The server
				// verifies current consent, rider and athlete at submission.
				h.Set("Content-Type", req.In.Header.Get("Content-Type"))
				h.Set("X-Openballern-Auto-Upload", "1")
			} else if req.In.Method == "POST" {
				h.Set("Content-Type", "application/json")
			}
			req.Out.Header = h
			req.Out.Trailer = nil
			if publicMap.MatchString(req.In.URL.Path) {
				h.Del("X-Companion")
				h.Del("X-Rider-ID")
				return
			}
			for _, cookie := range jar.Cookies(upstream) {
				req.Out.AddCookie(cookie)
			}
		},
		ModifyResponse: func(r *http.Response) error {
			if r.StatusCode >= 300 && r.StatusCode < 400 {
				return errors.New("unexpected redirect")
			}
			if r.StatusCode == http.StatusSwitchingProtocols && r.Request.URL.Path == "/v1/ride" {
				// Older servers speak the same JSON frames but select no
				// protocol. Negotiate the browser-facing leg here.
				offered := r.Request.Header.Get("Sec-WebSocket-Protocol")
				selected := r.Header.Get("Sec-WebSocket-Protocol")
				if !riderProtocol.MatchString(offered) || (selected == "" && strings.HasPrefix(offered, "openballern.measured.")) || (selected != "" && selected != offered) {
					return errors.New("unexpected ride protocol")
				}
				r.Header.Set("Sec-WebSocket-Protocol", offered)
			}
			if r.Request.URL.Path == "/v1/login" || r.Request.URL.Path == "/v1/logout" {
				jar.SetCookies(upstream, r.Cookies())
			}
			r.Header.Del("Set-Cookie")
			r.Header.Del("Location")
			r.Header.Set("Cache-Control", "no-store")
			return nil
		},
		ErrorHandler: func(w http.ResponseWriter, _ *http.Request, _ error) { http.Error(w, "Companion unavailable", 502) },
	}
	var disk sync.Mutex
	return func(w http.ResponseWriter, r *http.Request) {
		w.Header().Set("Referrer-Policy", "same-origin")
		p := r.URL.Path
		if !strings.HasPrefix(p, "/v1/") && p != "/library" {
			files.ServeHTTP(w, r)
			return
		}
		w.Header().Set("Cache-Control", "no-store")
		w.Header().Set("X-Content-Type-Options", "nosniff")
		deny := func() { http.Error(w, "Unavailable", http.StatusForbidden) }
		if r.Host != host || r.URL.IsAbs() || r.URL.RawPath != "" || len(r.Header.Values("Origin")) > 1 ||
			(r.Header.Get("Origin") != "http://"+host && (r.Header.Get("Origin") != "" || r.Method != "GET" || p == "/v1/ride")) ||
			(r.Header.Get("Sec-Fetch-Site") != "" && r.Header.Get("Sec-Fetch-Site") != "same-origin") {
			deny()
			return
		}
		proof := r.Header.Get("X-Launcher")
		if p == "/v1/ride" {
			protocol, part, ok := strings.Cut(r.Header.Get("Sec-WebSocket-Protocol"), ",")
			flag := "1"
			if strings.HasPrefix(protocol, "openballern.measured.") {
				flag = "0"
			}
			q, err := url.ParseQuery(r.URL.RawQuery)
			if err != nil || len(q["demo"]) != 1 || !ok || !riderProtocol.MatchString(protocol) || len(r.Header.Values("Sec-WebSocket-Protocol")) != 1 ||
				!strings.EqualFold(r.Header.Get("Upgrade"), "websocket") || q.Get("demo") != flag {
				deny()
				return
			}
			proof = strings.TrimSpace(part)
		} else if r.URL.RawQuery != "" || r.Header.Get("Upgrade") != "" {
			deny()
			return
		}
		if key == "" || subtle.ConstantTimeCompare([]byte(key), []byte(proof)) != 1 {
			deny()
			return
		}
		switch r.Method + " " + p {
		case "POST " + stravaUploads:
			kind, params, err := mime.ParseMediaType(r.Header.Get("Content-Type"))
			if err != nil || kind != "multipart/form-data" || params["boundary"] == "" ||
				r.Header.Get("X-Rider-ID") == "" || r.Header.Get("X-Openballern-Auto-Upload") != "1" {
				deny()
				return
			}
			r.Body = http.MaxBytesReader(w, r.Body, (8<<20)+16384)
		case "GET /library", "PUT /library":
			disk.Lock()
			defer disk.Unlock()
			localLibrary(w, r, storage)
			return
		case "GET /v1/connections", "GET /v1/social", "GET /v1/session", "GET /v1/companion", "GET /v1/companion/bookmarks", "GET /v1/ride":
		case "POST /v1/connections/strava/rides", "POST /v1/join", "POST /v1/schedule", "POST /v1/friends", "POST /v1/login", "POST /v1/logout", "POST /v1/companion/rides", "POST /v1/companion/workouts", "POST /v1/companion/bookmarks":
			r.Body = http.MaxBytesReader(w, r.Body, 32<<20)
		default:
			receipt := stravaReceipt.MatchString(p) && r.Header.Get("X-Rider-ID") != ""
			if r.Method != "GET" || (!routePath.MatchString(p) && !publicMap.MatchString(p) && !receipt) {
				deny()
				return
			}
		}
		proxy.ServeHTTP(w, r)
	}
}

// The browser origin changes on each launch. Keep the opt-in device library
// at one fixed path, never accepting filenames or account secrets from JS.
func localLibrary(w http.ResponseWriter, r *http.Request, dir string) {
	fail := func() { http.Error(w, "Device library unavailable", 503) }
	if dir == "" {
		fail()
		return
	}
	filename := filepath.Join(dir, "rides.json")
	if r.Method == "GET" {
		data, err := os.ReadFile(filename)
		if os.IsNotExist(err) {
			data = []byte("{}")
		} else if err != nil {
			fail()
			return
		}
		w.Header().Set("Content-Type", "application/json")
		w.Write(data)
		return
	}
	data, err := io.ReadAll(http.MaxBytesReader(w, r.Body, 16<<20))
	if err != nil || !json.Valid(data) || len(data) == 0 || data[0] != '{' {
		http.Error(w, "Invalid library", 400)
		return
	}
	if os.MkdirAll(dir, 0700) != nil {
		fail()
		return
	}
	tmp, err := os.CreateTemp(dir, ".rides-*")
	if err != nil {
		fail()
		return
	}
	defer os.Remove(tmp.Name())
	_, err = tmp.Write(data)
	if tmp.Close() != nil || err != nil || os.Rename(tmp.Name(), filename) != nil {
		fail()
		return
	}
	w.WriteHeader(204)
}
