package main

import (
	"bytes"
	"encoding/json"
	"net/http"
	"os"
	"path/filepath"
	"strings"
	"testing"
)

func TestCompanionPageRoutes(t *testing.T) {
	a, dir := siteFixture(t)
	const shell = "<!doctype html><title>Companion</title>"
	if err := os.WriteFile(filepath.Join(dir, "companion.html"), []byte(shell), 0600); err != nil {
		t.Fatal(err)
	}
	for _, path := range []string{"/signup", "/login", "/verify", "/reset", "/companion"} {
		w := request(a, "GET", path, "")
		if w.Code != 200 || w.Body.String() != shell || w.Header().Get("Cache-Control") != "no-cache" ||
			!strings.HasPrefix(w.Header().Get("Content-Type"), "text/html") || w.Header().Get("Content-Security-Policy") != siteCSP {
			t.Fatalf("missing companion page or headers at %s", path)
		}
		if w = request(a, "POST", path, ""); w.Code == 200 {
			t.Fatalf("unexpected POST on %s", path)
		}
	}
	// The HTML shell is public. Private data always goes through the API.
	if request(a, "GET", "/v1/companion", "").Code != 401 || request(a, "GET", "/v1/companion/unknown", "").Code != 404 {
		t.Fatal("companion page intercepted a private API path")
	}
	catalog := request(a, "GET", "/assets/catalog.json", "")
	if catalog.Code != 200 || !json.Valid(catalog.Body.Bytes()) || !bytes.Equal(catalog.Body.Bytes(), designCatalogJSON) ||
		catalog.Header().Get("Content-Type") != "application/json" {
		t.Fatal("web and server garage catalogs disagree")
	}
}

func TestCompanionVideoRanges(t *testing.T) {
	a, dir := siteFixture(t)
	if err := os.Mkdir(filepath.Join(dir, "assets"), 0700); err != nil {
		t.Fatal(err)
	}
	const path = "/assets/traffic.mp4"
	if err := os.WriteFile(filepath.Join(dir, "assets", "traffic.mp4"), []byte("0123456789"), 0600); err != nil {
		t.Fatal(err)
	}
	w := request(a, "HEAD", path, "")
	if w.Code != 200 || w.Body.Len() != 0 || w.Header().Get("Content-Type") != "video/mp4" || w.Header().Get("Accept-Ranges") != "bytes" {
		t.Fatal("missing video metadata")
	}
	for span, want := range map[string]string{"0-1": "01", "3-": "3456789", "-2": "89"} {
		w := request(a, "GET", path, "bytes="+span)
		if w.Code != http.StatusPartialContent || w.Body.String() != want || !strings.HasSuffix(w.Header().Get("Content-Range"), "/10") {
			t.Fatalf("bad playback range %s", span)
		}
	}
	if request(a, "GET", path, "bytes=10-").Code != http.StatusRequestedRangeNotSatisfiable {
		t.Fatal("served nonexistent video range")
	}
}
