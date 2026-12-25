package main

import (
	"fmt"
	"net/http"
	"net/http/httptest"
	"strings"
	"testing"
	"testing/fstest"
)

func testBundle() fstest.MapFS {
	files := fstest.MapFS{
		"index.html":    {Data: []byte("ride")},
		"ride.js":       {Data: []byte("start()")},
		"rides.json":    {Data: []byte{0, 1, 2}},
		"font/ui.woff2": {Data: []byte("font")},
		"physics.wasm":  {Data: []byte("wasm")},
		".private.json": {Data: []byte("hidden")},
		"README.md":     {Data: []byte("internal")},
	}
	for _, name := range []string{"scene.js", "session.js", "setup.js", "bike.js", "room.js", "activity.js", "account.js", "library.js", "routes.js", "media.js", "livekit.js", "trainer.js", "garage.js", "rider.gz", "studio.js", "click.js", "fitting.js", "Nikolausfahrt.gpx", "Hausrunde.gpx", "Deichrundfahrt.gpx", "Sonntagsrunde50.gpx", "Sonntagsrunde100.gpx", "Hamburg.gpx", "ride.css", "mark.svg"} {
		files[name] = &fstest.MapFile{Data: []byte("fixture")}
	}
	for i := 0; i < 14; i++ {
		files[fmt.Sprintf("bike-%02d.gz", i)] = &fstest.MapFile{Data: []byte{1}}
		files[fmt.Sprintf("parts-%02d.gz", i)] = &fstest.MapFile{Data: []byte{1}}
		files[fmt.Sprintf("style-%02d.gz", i)] = &fstest.MapFile{Data: []byte{1}}
		for fit := 1; fit <= 4; fit++ {
			files[fmt.Sprintf("fit-%d-%02d.gz", fit, i)] = &fstest.MapFile{Data: []byte{1}}
		}
	}
	for i := 0; i < 186; i++ {
		files[fmt.Sprintf("world-%d.gz", i)] = &fstest.MapFile{Data: []byte{1}}
	}
	for i := 0; i < 3004; i++ {
		files[fmt.Sprintf("road-%03d.gz", i)] = &fstest.MapFile{Data: []byte{1}}
	}
	return files
}

func TestEmbeddedOnly(t *testing.T) {
	const host = "127.0.0.1:8123"
	serve := handler(testBundle(), host)
	for _, tt := range []struct {
		method, host, path string
		status             int
	}{
		{"GET", host, "/", 200},
		{"GET", host, "/index.html", 200},
		{"HEAD", host, "/ride.js", 200},
		{"GET", host, "/font/ui.woff2", 200},
		{"GET", host, "/physics.wasm", 200},
		{"GET", host, "/font/", 404},
		{"GET", host, "/%2e%2e/index.html", 404},
		{"GET", host, "/%2eprivate.json", 404},
		{"GET", host, "/README.md", 404},
		{"GET", host, "/missing.js", 404},
		{"POST", host, "/", 405},
		{"GET", "127.0.0.1:8124", "/", 403},
		{"GET", "other.example", "/", 403},
	} {
		req := httptest.NewRequest(tt.method, tt.path, nil)
		req.Host = tt.host
		w := httptest.NewRecorder()
		serve(w, req)
		if w.Code != tt.status {
			t.Errorf("%s %s%s returned %d, want %d", tt.method, tt.host, tt.path, w.Code, tt.status)
		}
		if w.Code != http.StatusOK {
			continue
		}
		if tt.method == "HEAD" && w.Body.Len() != 0 || tt.path == "/" && w.Body.String() != "ride" {
			t.Errorf("unexpected response body for %s %s", tt.method, tt.path)
		}
		csp := w.Header().Get("Content-Security-Policy")
		if w.Header().Get("Cache-Control") != "no-store" || !strings.Contains(csp, "default-src 'none'") || strings.Contains(csp, "'unsafe-inline'") {
			t.Errorf("unexpected headers for %s: %v", tt.path, w.Header())
		}
	}
}

func TestWasmPolicy(t *testing.T) {
	files := testBundle()
	for _, present := range []bool{true, false} {
		if !present {
			delete(files, "physics.wasm")
		}
		req := httptest.NewRequest("GET", "/", nil)
		w := httptest.NewRecorder()
		handler(files, req.Host)(w, req)
		csp := w.Header().Get("Content-Security-Policy")
		if strings.Contains(csp, "'wasm-unsafe-eval'") != present || strings.Contains(csp, "'unsafe-eval'") {
			t.Errorf("physics.wasm present=%v with unexpected policy %q", present, csp)
		}
	}
}

func TestLoopbackCheck(t *testing.T) {
	for _, invalid := range []string{"", "index.html", "ride.js", "rides.json", "world-23.gz", "road-2999.gz", "world-24.gz", "world-184.gz", "world-185.gz", "road-3003.gz"} {
		files := testBundle()
		if invalid == "rides.json" {
			files[invalid].Data = nil
		} else {
			delete(files, invalid)
		}
		server := httptest.NewUnstartedServer(nil)
		server.Config.Handler = handler(files, server.Listener.Addr().String())
		server.Start()
		err := checkAssets(server.URL + "/")
		server.Close()
		if invalid == "" && err != nil || invalid != "" && (err == nil || !strings.Contains(err.Error(), invalid)) {
			t.Errorf("invalid file %q produced %v", invalid, err)
		}
	}
}
