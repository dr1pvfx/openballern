package main

import (
	"net/http"
	"net/http/httptest"
	"os"
	"path/filepath"
	"strings"
	"testing"
)

func siteFixture(t *testing.T) (*app, string) {
	t.Helper()
	dir := t.TempDir()
	root, err := os.OpenRoot(dir)
	if err != nil {
		t.Fatal(err)
	}
	t.Cleanup(func() { root.Close() })
	return local(t, func(a *app) { a.site = root }).app, dir
}

func request(a *app, method, path, byteRange string) *httptest.ResponseRecorder {
	r := httptest.NewRequest(method, path, nil)
	if byteRange != "" {
		r.Header.Set("Range", byteRange)
	}
	w := httptest.NewRecorder()
	a.ServeHTTP(w, r)
	return w
}

func TestSiteBoundaryAndHeaders(t *testing.T) {
	a, dir := siteFixture(t)
	for _, name := range []string{"index.html", "connections.html", "style.css", "ride.js", "assets/photo.png", "assets/font.woff2",
		".env", "assets/.hidden/key.js", "assets/db.sqlite", "private.js", "v1/me", "health", "status"} {
		file := filepath.Join(dir, name)
		if err := os.MkdirAll(filepath.Dir(file), 0700); err != nil {
			t.Fatal(err)
		}
		if err := os.WriteFile(file, []byte("fixture:"+name), 0600); err != nil {
			t.Fatal(err)
		}
	}
	for link, target := range map[string]string{"assets/in.js": "../private.js", "assets/out.js": filepath.Join(t.TempDir(), "out.js"), "assets/hidden": ".hidden"} {
		if err := os.Symlink(target, filepath.Join(dir, link)); err != nil {
			t.Fatal(err)
		}
	}
	for _, path := range []string{"/", "/index.html", "/connections", "/style.css", "/ride.js", "/assets/photo.png", "/assets/font.woff2"} {
		w := request(a, "GET", path, "")
		if w.Code != 200 || !strings.HasPrefix(w.Body.String(), "fixture:") ||
			!strings.Contains(w.Header().Get("Content-Security-Policy"), "script-src 'self'") ||
			w.Header().Get("Referrer-Policy") != "no-referrer" || w.Header().Get("X-Content-Type-Options") != "nosniff" {
			t.Fatalf("unsafe or missing site response %s (HTTP %d)", path, w.Code)
		}
	}
	for _, path := range []string{"/.env", "/connections.html", "/assets/", "/assets/.hidden/key.js", "/assets/%2ehidden/key.js", "/assets/db.sqlite",
		"/assets/../private.js", "/assets/%2e%2e/private.js", "/assets/%2e%2e%2fprivate.js", "/private.js", "/assets/in.js",
		"/assets/out.js", "/assets/hidden/key.js", "/v1/unknown", "/" + releaseFile} {
		if got := request(a, "GET", path, ""); got.Code != 404 {
			t.Fatalf("exposed %s (HTTP %d)", path, got.Code)
		}
	}
	for path, status := range map[string]int{"/health": 200, "/status": 200, "/status/": 200, "/status/status.js": 200, "/status/pack.png": 200, "/v1/me": 401} {
		w := request(a, "GET", path, "")
		if w.Code != status || strings.HasPrefix(w.Body.String(), "fixture:") {
			t.Fatalf("route collision %s", path)
		}
	}
}

func TestDownloadAndReleaseFallback(t *testing.T) {
	a, dir := siteFixture(t)
	for _, method := range []string{"GET", "HEAD"} {
		w := request(a, method, "/download", "")
		if w.Code != http.StatusFound || w.Header().Get("Location") != releaseURL {
			t.Fatalf("missing release redirect for %s", method)
		}
	}
	file := filepath.Join(dir, releaseFile)
	if err := os.WriteFile(file, []byte("0123456789"), 0600); err != nil {
		t.Fatal(err)
	}
	for _, method := range []string{"GET", "HEAD"} {
		w := request(a, method, "/download", "")
		if w.Code != 200 || w.Header().Get("Content-Length") != "10" || w.Header().Get("Content-Type") != "application/zip" ||
			w.Header().Get("Content-Disposition") != "attachment; filename=\""+releaseFile+"\"" || (method == "HEAD") != (w.Body.Len() == 0) {
			t.Fatalf("unexpected %s response: %v", method, w.Header())
		}
	}
	w := request(a, "GET", "/download", "bytes=1-3")
	if w.Code != 206 || w.Header().Get("Content-Range") != "bytes 1-3/10" || w.Body.String() != "123" {
		t.Fatal("broken byte range")
	}
	if request(a, "GET", "/download", "bytes=25-").Code != 416 {
		t.Fatal("invalid range accepted")
	}
	if request(a, "POST", "/download", "").Code == 200 {
		t.Fatal("unexpected POST download")
	}
}
