package main

import (
	"encoding/base64"
	"net/http/httptest"
	"os"
	"path/filepath"
	"testing"
)

func TestAtlasPage(t *testing.T) {
	a, dir := siteFixture(t)
	if err := os.Mkdir(filepath.Join(dir, "assets"), 0700); err != nil {
		t.Fatal(err)
	}
	for name, path := range map[string]string{"atlas.html": "/atlas", "assets/atlas.json": "/assets/atlas.json", "assets/previews.json": "/assets/previews.json", "assets/jobs.json": "/assets/jobs.json"} {
		if err := os.WriteFile(filepath.Join(dir, name), []byte("fixture"), 0600); err != nil {
			t.Fatal(err)
		}
		w := request(a, "GET", path, "")
		if name == "assets/jobs.json" {
			if w.Code != 404 {
				t.Fatal("exposed arbitrary JSON")
			}
			continue
		}
		if w.Code != 200 || w.Header().Get("Cache-Control") != "no-cache" || w.Header().Get("Content-Security-Policy") != siteCSP {
			t.Fatal(path, w.Code, w.Header())
		}
	}
}

func TestPublicCoverage(t *testing.T) {
	key := randomID(32)
	t.Setenv("OPENBALLERN_MAP_REVIEW_TOKEN", key)
	f := local(t)
	var user ticket
	f.api(t, "/v1/register", credentials{Username: "survey", Password: "fixture password", Name: "Private name", Email: "survey@example.invalid"}, "", 200, &user)
	tile := testMap()
	f.api(t, "/v1/maps", tile, user.Token, 202, nil)
	const path = "/v1/coverage"
	if w := request(f.app, "GET", path, ""); w.Code != 200 || w.Body.String() != "[]" {
		t.Fatal("pending tile exposed", w.Body)
	}
	for _, style := range []string{"game", "realistic"} {
		if style == "realistic" {
			tile["style"] = style
			tile["photo"] = base64.StdEncoding.EncodeToString(make([]byte, 256*256*3))
			f.api(t, "/v1/maps", tile, user.Token, 202, nil)
		}
		var pair mapComparison
		f.api(t, "/v1/map-reviews", nil, key, 200, &pair)
		f.api(t, "/v1/map-reviews", map[string]any{"id": pair.ID, "currentID": 0, "decision": "approve"}, key, 200, nil)
	}
	// Fresh snapshot, equivalent to expiry of the one-minute cache.
	h := f.app.coverage()
	r := httptest.NewRequest("GET", path, nil)
	w := httptest.NewRecorder()
	h(w, r)
	if w.Code != 200 || w.Body.String() != "[[8646,5300]]" {
		t.Fatal(w.Code, w.Body)
	}
	r.Header.Set("If-None-Match", w.Header().Get("ETag"))
	w = httptest.NewRecorder()
	h(w, r)
	if w.Code != 304 || w.Body.Len() != 0 {
		t.Fatal(w.Code)
	}
}
