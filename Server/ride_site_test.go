package main

import (
	"os"
	"path/filepath"
	"strings"
	"testing"
)

func TestRideManifest(t *testing.T) {
	a, dir := siteFixture(t)
	for _, name := range []string{"ride/index.html", "ride/scene.gz", "ride/coast-00.gz", "ride/coast-79.gz", "ride/coast-80.gz", "ride/physics.wasm", "ride/ride.js", "ride/private.js", "assets/physics.wasm", "assets/scene.gz", "index.html"} {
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
		"/ride/": "text/html", "/ride/ride.js": "text/javascript", "/ride/scene.gz": "application/gzip",
		"/ride/coast-00.gz": "application/gzip", "/ride/coast-79.gz": "application/gzip", "/ride/physics.wasm": "application/wasm", "/": "text/html",
	} {
		w := request(a, "GET", path, "")
		policy := w.Header().Get("Content-Security-Policy")
		if w.Code != 200 || !strings.HasPrefix(w.Header().Get("Content-Type"), mime) || strings.Contains(policy, "'wasm-unsafe-eval'") != (path == "/ride/") || strings.Contains(policy, "'unsafe-eval'") {
			t.Errorf("%s: %d %v", path, w.Code, w.Header())
		}
	}
	for _, path := range []string{"/ride/private.js", "/ride/scene.js", "/ride/coast-80.gz", "/ride/sub/ride.js", "/assets/physics.wasm", "/assets/scene.gz"} {
		if w := request(a, "GET", path, ""); w.Code != 404 {
			t.Errorf("%s: %d", path, w.Code)
		}
	}
	if w := request(a, "GET", "/ride", ""); w.Code != 307 || w.Header().Get("Location") != "/ride/" {
		t.Errorf("ride redirect %d %v", w.Code, w.Header())
	}
}
