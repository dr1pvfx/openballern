package main

import (
	"os"
	"path/filepath"
	"strings"
	"testing"
)

func TestRideManifest(t *testing.T) {
	a, dir := siteFixture(t)
	for _, name := range []string{"ride/index.html", "ride/scene.gz", "ride/world-7.gz", "ride/fit-4-13.gz", "ride/bike-13.gz", "ride/bike-14.gz", "ride/world-8.gz", "ride/world-23.gz", "ride/world-24.gz", "ride/world-25.gz", "ride/world-184.gz", "ride/world-185.gz", "ride/world-186.gz", "ride/rides.json",
		"ride/session.js", "ride/setup.js", "ride/bike.js", "ride/studio.js", "ride/click.js", "ride/fitting.js", "ride/rider.gz", "ride/style-13.gz", "ride/room.js", "ride/activity.js", "ride/account.js", "ride/library.js", "ride/routes.js", "ride/media.js", "ride/livekit.js", "ride/trainer.js", "ride/garage.js", "ride/Hamburg.gpx", "ride/Private.gpx", "ride/parts-13.gz",
		"ride/road-000.gz", "ride/road-999.gz", "ride/road-1000.gz", "ride/road-2999.gz", "ride/road-3000.gz", "ride/road-3003.gz", "ride/road-3004.gz", "ride/physics.wasm", "ride/ride.js", "ride/private.js",
		"assets/physics.wasm", "assets/scene.gz", "index.html"} {
		file := filepath.Join(dir, name)
		if err := os.MkdirAll(filepath.Dir(file), 0700); err != nil {
			t.Fatal(err)
		}
		if err := os.WriteFile(file, []byte("fixture"), 0600); err != nil {
			t.Fatal(err)
		}
	}
	if err := os.Symlink("private.js", filepath.Join(dir, "ride", "scene.js")); err != nil {
		t.Fatal(err)
	}
	for path, mime := range map[string]string{
		"/ride/": "text/html", "/ride/ride.js": "text/javascript", "/ride/world-7.gz": "application/gzip", "/ride/fit-4-13.gz": "application/gzip", "/ride/bike-13.gz": "application/gzip",
		"/ride/world-8.gz": "application/gzip", "/ride/world-23.gz": "application/gzip", "/ride/world-24.gz": "application/gzip",
		"/ride/world-25.gz": "application/gzip", "/ride/world-184.gz": "application/gzip", "/ride/world-185.gz": "application/gzip",
		"/ride/road-1000.gz": "application/gzip", "/ride/road-2999.gz": "application/gzip",
		"/ride/road-3000.gz": "application/gzip", "/ride/road-3003.gz": "application/gzip",
		"/ride/rides.json": "application/json", "/ride/session.js": "text/javascript", "/ride/setup.js": "text/javascript", "/ride/bike.js": "text/javascript",
		"/ride/click.js": "text/javascript", "/ride/studio.js": "text/javascript", "/ride/fitting.js": "text/javascript",
		"/ride/room.js": "text/javascript", "/ride/activity.js": "text/javascript", "/ride/account.js": "text/javascript", "/ride/library.js": "text/javascript", "/ride/routes.js": "text/javascript", "/ride/media.js": "text/javascript", "/ride/livekit.js": "text/javascript", "/ride/trainer.js": "text/javascript", "/ride/garage.js": "text/javascript", "/ride/Hamburg.gpx": "application/gpx+xml", "/ride/parts-13.gz": "application/gzip",
		"/ride/style-13.gz": "application/gzip", "/ride/rider.gz": "application/gzip", "/ride/road-000.gz": "application/gzip", "/ride/road-999.gz": "application/gzip", "/ride/physics.wasm": "application/wasm", "/": "text/html",
	} {
		w := request(a, "GET", path, "")
		policy := w.Header().Get("Content-Security-Policy")
		if w.Code != 200 || !strings.HasPrefix(w.Header().Get("Content-Type"), mime) || strings.Contains(policy, "'wasm-unsafe-eval'") != (path == "/ride/") || strings.Contains(policy, "'unsafe-eval'") {
			t.Errorf("%s: %d %v", path, w.Code, w.Header())
		}
	}
	for _, path := range []string{"/ride/private.js", "/ride/Private.gpx", "/ride/bike-14.gz", "/ride/scene.gz", "/ride/world-186.gz", "/ride/scene.js", "/ride/road-3004.gz", "/ride/sub/ride.js", "/assets/physics.wasm", "/assets/scene.gz"} {
		if w := request(a, "GET", path, ""); w.Code != 404 {
			t.Errorf("%s: %d", path, w.Code)
		}
	}
	if w := request(a, "GET", "/ride", ""); w.Code != 307 || w.Header().Get("Location") != "/ride/" {
		t.Errorf("ride redirect %d %v", w.Code, w.Header())
	}
}
