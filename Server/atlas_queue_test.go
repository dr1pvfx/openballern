package main

import (
	"crypto/sha256"
	"encoding/json"
	"fmt"
	"io"
	"os"
	"path/filepath"
	"slices"
	"strings"
	"testing"
)

func TestAtlasFootprint(t *testing.T) {
	for _, test := range []struct {
		a, b  float64
		width int
	}{{179.98, -179.98, 4}, {0, 0.2, 11}} {
		keys, err := atlasFootprint([]gpxPoint{{0, test.a, 0}, {0, test.b, 0}})
		if err != nil {
			t.Fatal(err)
		}
		xs := map[int]bool{}
		for _, cell := range atlasCells(keys) {
			xs[cell[0]] = true
		}
		if len(xs) != test.width {
			t.Fatalf("missing or extra cells %v", xs)
		}
	}
	if _, err := atlasFootprint([]gpxPoint{{86, 0, 0}}); err == nil {
		t.Fatal("polar projection")
	}
}

func TestAtlasQueue(t *testing.T) {
	root := t.TempDir()
	token := strings.Repeat("a", 64)
	t.Setenv("OPENBALLERN_ATLAS_DIRECTORY", root)
	t.Setenv("OPENBALLERN_ATLAS_WRITER_SHA256", fmt.Sprintf("%x", sha256.Sum256([]byte(token))))
	data, _ := json.Marshal([]map[string]string{{"id": "mount", "name": "Climb & descent", "country": "Test", "gpx": strings.ReplaceAll(testGPX, `lon="0"`, `lon="11"`)}})
	if err := os.WriteFile(filepath.Join(root, "classics.json"), data, 0600); err != nil {
		t.Fatal(err)
	}
	if err := os.Mkdir(filepath.Join(root, "8192"), 0700); err != nil {
		t.Fatal(err)
	}
	if err := os.WriteFile(filepath.Join(root, "8192", "8192.atlas"), []byte("existing"), 0600); err != nil {
		t.Fatal(err)
	}
	f := local(t)
	a, b := f.member(t, "Alpha"), f.member(t, "Beta")
	var routes []classic
	f.api(t, "/v1/atlas-classics", nil, "", 200, &routes)
	if len(routes) != 1 || len(routes[0].Cells) == 0 {
		t.Fatal(routes)
	}
	res, err := f.Client().Get(f.URL + "/v1/atlas-classics/mount")
	if err != nil {
		t.Fatal(err)
	}
	defer res.Body.Close()
	raw, _ := io.ReadAll(res.Body)
	if classicRoute, _, err := importGPX("sample", string(raw)); err != nil || classicRoute.ID != routes[0].TrackID ||
		strings.Contains(string(raw), "DO_NOT_KEEP") || !strings.Contains(string(raw), "OpenStreetMap") {
		t.Fatal(string(raw))
	}
	f.api(t, "/v1/atlas-jobs", nil, a.Token, 401, nil)
	jobs := func() [][2]int {
		var q [][2]int
		f.api(t, "/v1/atlas-jobs", nil, token, 200, &q)
		return q
	}
	var route savedRoute
	upload := map[string]any{"name": "Private", "gpx": testGPX}
	f.api(t, companionPath+"/routes", upload, a.Token, 200, &route)
	if route.Atlas != "" || !slices.Equal(jobs(), routes[0].Cells) {
		t.Fatal("private upload leaked")
	}
	path := "/routes/" + route.ID
	f.api(t, companionPath+path+"/map", map[string]any{}, b.Token, 404, nil)
	f.api(t, companionPath+path+"/map", map[string]any{}, a.Token, 200, &route)
	requested := atlasCells(route.Atlas)
	if len(requested) != 4 {
		t.Fatal(requested)
	}
	want := append(slices.DeleteFunc(requested, func(c [2]int) bool { return c == [2]int{8192, 8192} }), routes[0].Cells...)
	if !slices.Equal(jobs(), want) {
		t.Fatal(jobs(), want)
	}
	f.api(t, "/v1/atlas-classics/"+route.ID, nil, "", 404, nil)
	upload["map"] = true
	f.api(t, companionPath+"/routes", upload, b.Token, 200, &route)
	if route.Atlas == "" || !slices.Equal(jobs(), want) {
		t.Fatal("duplicate job")
	}
	for _, owner := range []ticket{a, b} {
		v := f.library(t, owner)
		f.libraryRequest(t, "DELETE", path+"?version="+v.Versions["routes/"+route.ID], owner, 200)
	}
	if !slices.Equal(jobs(), routes[0].Cells) {
		t.Fatal("stale job")
	}
}

func TestClassicCredits(t *testing.T) {
	root := t.TempDir()
	for _, tc := range []struct{ source, want, omit string }{
		{"osrm", "FOSSGIS", "RSVE"},
		{"osm", "OpenStreetMap", "FOSSGIS"},
		{"rsve", "RSVE", "Mapzen"},
	} {
		data, err := json.Marshal([]map[string]string{{"id": "test", "name": "Ride", "country": "Test", "source": tc.source, "gpx": testGPX}})
		if err != nil {
			t.Fatal(err)
		}
		if err := os.WriteFile(filepath.Join(root, "classics.json"), data, 0600); err != nil {
			t.Fatal(err)
		}
		rows, err := loadClassics(root)
		if err != nil || len(rows) != 1 || !strings.Contains(rows[0].gpx, tc.want) || strings.Contains(rows[0].gpx, tc.omit) {
			t.Fatalf("incorrect credits for %s: %v", tc.source, err)
		}
	}
}

// Validate staged operator data before a rollout without checking GPX files in.
func TestStagedClassics(t *testing.T) {
	root := os.Getenv("OPENBALLERN_TEST_CLASSICS_DIRECTORY")
	if root == "" {
		t.Skip("no staged operator catalog")
	}
	routes, err := loadClassics(root)
	if err != nil || len(routes) == 0 {
		t.Fatal("empty or invalid catalog", err)
	}
	index, err := json.Marshal(routes)
	if err != nil || len(index) >= 1<<20 || len(routes) > 256 {
		t.Fatal("catalog exceeds native client limits", err)
	}
	seen := map[string]bool{}
	for _, v := range routes {
		if seen[v.TrackID] {
			t.Fatalf("duplicate course %s", v.ID)
		}
		seen[v.TrackID] = true
		route, _, err := importMappedGPX(v.Name, v.gpx, true)
		if err != nil || route.ID != v.TrackID || len(v.Cells) == 0 || !slices.Equal(v.Cells, atlasCells(route.Atlas)) {
			t.Fatalf("invalid download %q: %v", v.ID, err)
		}
		t.Log(v.ID, v.Metres, len(v.Cells))
	}
}
