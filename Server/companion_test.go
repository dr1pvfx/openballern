package main

import (
	"bytes"
	"encoding/json"
	"io"
	"math"
	"net/http"
	"strings"
	"testing"
	"time"
)

func (f *fixture) library(t *testing.T, who ticket) libraryView {
	t.Helper()
	var v libraryView
	f.api(t, companionPath, nil, who.Token, 200, &v)
	if v.Workouts == nil || v.Plans == nil || v.Routes == nil || v.Rides == nil || v.Versions == nil {
		t.Fatal("library must include empty collections")
	}
	return v
}

func (f *fixture) libraryRequest(t *testing.T, method, path string, who ticket, want int) ([]byte, http.Header) {
	t.Helper()
	req, err := http.NewRequestWithContext(t.Context(), method, f.URL+companionPath+path, nil)
	if err != nil {
		t.Fatal(err)
	}
	req.Header.Set("Authorization", "Bearer "+who.Token)
	r, err := f.Client().Do(req)
	if err != nil {
		t.Fatal(err)
	}
	defer r.Body.Close()
	body, err := io.ReadAll(r.Body)
	if err != nil || r.StatusCode != want || r.Header.Get("Cache-Control") != "no-store" {
		t.Fatalf("%s %s: %v, status %v, want %v", method, path, err, r.StatusCode, want)
	}
	return body, r.Header
}

func TestCompanionGarageRenamedParts(t *testing.T) {
	f := local(t)
	a := f.member(t, "Rider")
	legacy := []byte(`{"groupset":"SRAM RED AXS","rearWheel":"Zipp 858","rimName":"Zipp 858"}`)
	_, err := f.app.db.Exec("INSERT INTO companion(account, kind, id, version, record, file_bytes) VALUES ($1, 'garage', '', 'old', $2, 0)", a.ID, legacy)
	if err != nil {
		t.Fatal(err)
	}
	stored := f.library(t, a)
	var garage map[string]string
	if err := json.Unmarshal(stored.Garage, &garage); err != nil {
		t.Fatal(err)
	}
	if garage["groupset"] != "Larm Blue" || garage["rearWheel"] != "Kivaro Wave 85" || garage["rimName"] != "Zipp 858" {
		t.Fatalf("Unexpected migrated garage: %v", garage)
	}
	garage["groupset"] = "Shimano Dura-Ace Di2"
	garage["frontRimName"] = "Night Shift"
	garage["crankName"] = "Fast Club"
	f.api(t, companionPath+"/garage?version="+stored.Versions["garage"], garage, a.Token, 200, &garage)
	if garage["groupset"] != "Baniyes Pura-Base" || garage["frontRimName"] != "Night Shift" || garage["crankName"] != "Fast Club" {
		t.Fatalf("Unexpected saved garage: %v", garage)
	}
}

func TestCompanionRideSettings(t *testing.T) {
	f := local(t)
	who := f.member(t, "Calibrated")
	ghost, mass, drag, rolling := true, 10.1, 0.32, 0.005
	speed := speedSettings{Position: "Drops", Surface: "loose", Meter: "Pedals / crank", BikeKg: &mass, CdA: &drag, Crr: &rolling}
	p := riderProfile{Name: "Test", FTP: 220, Height: 178, Weight: 75, WeeklyMinutes: 90, PreferredWorld: "azure", SpeedSettings: &speed, ShowGhost: &ghost}
	const path = companionPath + "/profile"
	for _, entry := range []*float64{&mass, &drag, &rolling} {
		original := *entry
		*entry = 0
		f.api(t, path, p, who.Token, 400, nil)
		*entry = original
	}
	speed.Position = "unknown"
	f.api(t, path, p, who.Token, 400, nil)
	speed.Position = "Aero"
	f.api(t, path, p, who.Token, 200, nil)
	p.SpeedSettings, p.ShowGhost = nil, nil
	p.FTP = 240
	p.PreferredWorld = "desertstraight"
	var saved riderProfile
	f.api(t, path+"?version="+f.library(t, who).Versions["profile"], p, who.Token, 200, &saved)
	if saved.FTP != 240 || saved.PreferredWorld != p.PreferredWorld || saved.ShowGhost == nil || !*saved.ShowGhost ||
		saved.SpeedSettings == nil || saved.SpeedSettings.CdA == nil || *saved.SpeedSettings.CdA != drag {
		t.Fatal("legacy edit lost settings")
	}
	speed.CdA, ghost = nil, false
	p.PreferredWorld = "glenmore"
	p.SpeedSettings, p.ShowGhost = &speed, &ghost
	f.api(t, path+"?version="+f.library(t, who).Versions["profile"], p, who.Token, 200, nil)
	var cleared riderProfile
	if err := json.Unmarshal(f.library(t, who).Profile, &cleared); err != nil || cleared.ShowGhost == nil || *cleared.ShowGhost ||
		cleared.SpeedSettings == nil || cleared.SpeedSettings.CdA != nil || cleared.PreferredWorld != p.PreferredWorld {
		t.Fatal("explicit reset lost")
	}
}

func TestCompanionProfileAndGarage(t *testing.T) {
	f := local(t)
	a, b := f.member(t, "Rider1"), f.member(t, "Rider2")
	var guest ticket
	f.api(t, "/v1/guest", struct{}{}, "", 200, &guest)
	f.api(t, companionPath, nil, guest.Token, 403, nil)
	f.api(t, companionPath+"/profile", map[string]string{}, "", 401, nil)
	f.api(t, companionPath+"/garage", map[string]string{}, guest.Token, 403, nil)
	v := f.library(t, a)
	if string(v.Profile) != "null" || string(v.Garage) != "null" || len(v.Versions) != 0 {
		t.Fatal("new riders must not overwrite Mac defaults")
	}
	p := riderProfile{Name: "Lukas", Weight: 71.2, Height: 173, FTP: 39, WeeklyMinutes: 240, TrafficEnabled: true, PreferredWorld: "azure"}
	f.api(t, companionPath+"/profile", p, a.Token, 400, nil)
	p.FTP = 210
	f.api(t, companionPath+"/profile", p, a.Token, 200, nil)
	f.api(t, companionPath+"/profile", p, a.Token, 409, nil)
	v = f.library(t, a)
	if v.Versions["profile"] == "" {
		t.Fatal("missing version")
	}
	for _, kit := range []map[string]string{
		{"shouldNotExist": ""}, {"frameColor": "#123"}, {"groupset": "x"}, {"frameLogo": "mask:abc"},
	} {
		f.api(t, companionPath+"/garage", kit, a.Token, 400, nil)
	}
	var catalog struct {
		Defaults map[string]string
		Logos    map[string]string
		Presets  map[string]map[string]string
	}
	if err := json.Unmarshal(designCatalogJSON, &catalog); err != nil {
		t.Fatal(err)
	}
	kit := catalog.Defaults
	for k, value := range catalog.Presets["Apex"] {
		kit[k] = value
	}
	kit["frameLogo"] = catalog.Logos["Peak"]
	f.api(t, companionPath+"/garage", kit, a.Token, 200, nil)
	p.FTP = 220
	update := companionPath + "/profile?version=" + v.Versions["profile"]
	f.api(t, update, p, a.Token, 200, nil)
	p.Name = "Stale"
	f.api(t, update, p, a.Token, 409, nil)
	got := f.library(t, a)
	if !bytes.Contains(got.Profile, []byte(`"ftp":220`)) || !bytes.Contains(got.Garage, []byte("mask:")) {
		t.Fatal("settings lost")
	}
	var st stats
	f.api(t, "/v1/me", nil, a.Token, 200, &st)
	if st.Name != "Lukas" || f.view(t, a).Username != "rider1" {
		t.Fatal("display name and login handle must be independent")
	}
	if other := f.library(t, b); len(other.Versions) != 0 || string(other.Profile) != "null" || string(other.Garage) != "null" {
		t.Fatal("cross-account leak")
	}
}

func TestCompanionGarageReplacesRetiredDecals(t *testing.T) {
	const oldMask = "mask:AAAfAAAAPwAAAH4AAAB+AAAA/AAAAfwAAAP4AAAD+AAAB/AAAA/wAAAP8AAAH+AAAD/gAAA//8AAf/+AAP//AAD//wAB//4AA//8AAAH/AAAB/gAAA/wAAAP8AAAD+AAAB/AAAAfwAAAP4AAAD8AAAB+AAAAfgAAAPwAAAD4AAA="
	f := local(t)
	a := f.member(t, "Rider")
	kit := map[string]string{
		"sleeveLogo": "Bolt", "jerseyLogo": oldMask, "frameLogo": "Peak", "jerseyName": "Bolt",
	}
	check := func(v libraryView) {
		t.Helper()
		var got map[string]string
		if err := json.Unmarshal(v.Garage, &got); err != nil {
			t.Fatal(err)
		}
		if got["sleeveLogo"] != "OpenBallern" || got["jerseyLogo"] != "OpenBallern" ||
			got["frameLogo"] != "Peak" || got["jerseyName"] != "Bolt" {
			t.Fatal("garage logo upgrade did not preserve the rest of the kit")
		}
	}
	f.api(t, companionPath+"/garage", kit, a.Token, 200, nil)
	before := f.library(t, a)
	check(before)

	old, err := json.Marshal(kit)
	if err != nil {
		t.Fatal(err)
	}
	if _, err := f.app.db.Exec("UPDATE companion SET record=$1 WHERE account=$2 AND kind='garage'", string(old), a.ID); err != nil {
		t.Fatal(err)
	}
	after := f.library(t, a)
	check(after)
	if before.Versions["garage"] != after.Versions["garage"] {
		t.Fatal("reading a legacy garage changed its revision")
	}
}

const (
	workoutUUID = "11b0a7d2-8edd-492f-850b-a07db4677d10"
	planUUID    = "f9a37039-7514-4473-9ab8-afa5bec7a5a8"
	blockUUID   = "ba3b79bc-0ae4-4650-a3be-42cc06355dbb"
)

func TestCompanionTrainingPlan(t *testing.T) {
	f := local(t)
	a, b := f.member(t, "One"), f.member(t, "Two")
	workout := customWorkout{workoutUUID, "Steady effort", []intervalBlock{
		{blockUUID, "Build", 180, 90, false},
		{planUUID, "Sprint", 15, 650, true},
	}}
	create := companionPath + "/workouts"
	workout.Blocks[1].Absolute = false
	f.api(t, create, workout, a.Token, 400, nil)
	workout.Blocks[1].Absolute = true
	f.api(t, create, workout, a.Token, 200, nil)
	f.api(t, create, workout, a.Token, 409, nil)
	uploaded := map[string]string{"name": "Loop", "gpx": testGPX}
	var route savedRoute
	f.api(t, companionPath+"/routes", uploaded, a.Token, 200, &route)
	expected := "gpx-" + route.ID
	ts := time.Now().Add(time.Hour).Unix()
	plan := workoutPlan{planUUID, "Weekend block", []trainingSession{
		{ts, strings.ToUpper(workoutUUID), "azure"},
		{ts + 86400, workoutUUID, expected},
		{ts + 172800, workoutUUID, "petalpath"},
	}}
	f.api(t, companionPath+"/plans", plan, b.Token, 409, nil)
	f.api(t, create, workout, b.Token, 200, nil)
	f.api(t, companionPath+"/plans", plan, b.Token, 409, nil)
	f.api(t, companionPath+"/plans", plan, a.Token, 200, nil)
	v := f.library(t, a)
	if len(v.Plans) != 1 || len(v.Workouts) != 1 || len(v.Routes) != 1 {
		t.Fatal("missing records")
	}
	// The calendar also supports solo rides on a newly imported GPX.
	f.api(t, "/v1/schedule", scheduling{Action: "create", Title: "Lunch", StartsAt: ts, World: expected, RouteName: route.Name}, a.Token, 200, nil)
	if rides := f.view(t, a).Rides; len(rides) != 1 || rides[0].World != expected || len(rides[0].Guests) != 0 {
		t.Fatal("missing scheduled solo ride")
	}
	wpath := "/workouts/" + workoutUUID + "?version=" + v.Versions["workouts/"+workoutUUID]
	ppath := "/plans/" + planUUID + "?version=" + v.Versions["plans/"+planUUID]
	rpath := "/routes/" + route.ID
	f.libraryRequest(t, "DELETE", wpath, a, 409)
	f.libraryRequest(t, "DELETE", rpath, a, 409)
	f.libraryRequest(t, "DELETE", ppath, b, 404)
	f.libraryRequest(t, "DELETE", ppath, a, 200)
	f.libraryRequest(t, "DELETE", wpath+"stale", a, 409)
	f.libraryRequest(t, "DELETE", wpath, a, 200)
	f.libraryRequest(t, "DELETE", rpath, a, 200)
	after := f.library(t, a)
	if len(after.Plans)+len(after.Workouts)+len(after.Routes) != 0 || len(f.library(t, b).Workouts) != 1 {
		t.Fatal("wrong records removed")
	}
}

// Same geometry as RealTrackTests.testNamespacedTrackGeometryIDAndRunout.
const testGPX = `<?xml version="1.0"?>
<g:gpx xmlns:g="http://www.topografix.com/GPX/1/1" xmlns:custom="urn:example">
  <g:metadata><g:name>DO_NOT_KEEP</g:name></g:metadata>
  <g:trk><g:trkseg>
    <g:trkpt lat="0" lon="0"><g:ele><![CDATA[100]]></g:ele><g:time>2023-01-02T03:04:05Z</g:time></g:trkpt>
    <g:trkpt lat="0" lon="0"><g:ele>907</g:ele></g:trkpt>
    <g:trkpt lat="0.01" lon="0"><g:ele>150</g:ele>
      <g:extensions><custom:ele>400</custom:ele><g:trkpt lat="60" lon="14"/></g:extensions>
    </g:trkpt>
  </g:trkseg></g:trk>
</g:gpx>`

func TestCompanionGPX(t *testing.T) {
	f := local(t)
	a, b := f.member(t, "One"), f.member(t, "Two")
	upload := map[string]string{"name": "Sample", "gpx": testGPX}
	var route savedRoute
	f.api(t, companionPath+"/routes", upload, a.Token, 200, &route)
	if route.ID != "8c814c46eefefdaf221b7593715ad0a1" || math.Abs(route.Distance-1111.95) > 0.02 || route.Ascent != 50 || route.GPX != "" {
		t.Fatalf("unexpected geometry %+v", route)
	}
	f.api(t, companionPath+"/routes", upload, a.Token, 409, nil)
	path := companionPath + "/routes/" + route.ID
	f.api(t, path, nil, b.Token, 404, nil)
	var full savedRoute
	f.api(t, path, nil, a.Token, 200, &full)
	for _, s := range []string{"2023", "DO_NOT_KEEP", "907", "400", "extensions"} {
		if strings.Contains(full.GPX, s) {
			t.Fatal("GPX metadata persisted")
		}
	}
	reimport, _, err := importGPX(full.Name, full.GPX)
	if err != nil || reimport != route {
		t.Fatal("GPX ID changed on re-import")
	}
	segments := `<gpx><trk>
	<trkseg><trkpt lat="40" lon="7"/><trkpt lat="40.002" lon="7"/></trkseg>
	<trkseg><trkpt lat="0" lon="0"/><trkpt lat="0" lon=".01"/></trkseg>
	<trkseg><trkpt lat="0" lon=".01001"/><trkpt lat="0" lon=".012"/></trkseg>
	</trk></gpx>`
	best, _, err := importGPX("Multiple", segments)
	if err != nil || math.Abs(best.Distance-1334.34) > 0.05 {
		t.Fatal("unexpected segment choice")
	}
	_, _, err = importGPX("Route", `<gpx><rte><rtept lat="0" lon="179.99"/><rtept lat="0" lon="-179.99"/></rte></gpx>`)
	if err != nil {
		t.Fatal(err)
	}
	for _, source := range []string{
		`<!DOCTYPE gpx>` + testGPX, testGPX + "<gpx/>", testGPX + "text", "<gpx>", "<gpx/>",
		strings.Replace(testGPX, `lat="0"`, `lat="91"`, 1),
		strings.Replace(testGPX, `lat="0"`, `lat="NaN"`, 1),
		strings.Replace(testGPX, `lat="0.01"`, `lat="6"`, 1),
	} {
		upload["gpx"] = source
		f.api(t, companionPath+"/routes", upload, a.Token, 400, nil)
	}
}

func TestCompanionRideExports(t *testing.T) {
	f := local(t)
	a, b := f.member(t, "Alice"), f.member(t, "Bob")
	fixture := []byte{14, 0x20, 0, 0, 1, 0, 0, 0, '.', 'F', 'I', 'T', 0, 0, 0, 0, 0}
	csv := rideCSVHeader + "\n1,200,90,,5.50,19.80,-2.00,10,\n"
	upload := map[string]any{"id": workoutUUID, "date": time.Now().Unix(), "title": "Fjord", "courseName": "Fjord", "duration": 60,
		"distance": 500.0, "ascent": 12.5, "average": 200, "peak": 300, "input": "Bluetooth", "fit": fixture, "csv": csv}
	path := companionPath + "/rides"
	upload["csv"] = strings.Replace(csv, "200", "=1+1", 1)
	f.api(t, path, upload, a.Token, 400, nil)
	upload["csv"] = csv
	upload["fit"] = []byte("not fit")
	f.api(t, path, upload, a.Token, 400, nil)
	upload["fit"] = fixture
	f.api(t, path, upload, a.Token, 200, nil)
	f.api(t, path, upload, a.Token, 409, nil)
	v := f.library(t, a)
	if len(v.Rides) != 1 || !bytes.Contains(v.Rides[0], []byte(`"hasFit":true`)) || bytes.Contains(v.Rides[0], []byte(rideCSVHeader)) || len(f.library(t, b).Rides) != 0 {
		t.Fatal("ride summary contains raw files or lost attachments")
	}
	item := "/rides/" + workoutUUID
	for ext, want := range map[string][]byte{"fit": fixture, "csv": []byte(csv)} {
		f.libraryRequest(t, "GET", item+"/"+ext, b, 404)
		data, h := f.libraryRequest(t, "GET", item+"/"+ext, a, 200)
		if !bytes.Equal(data, want) || !strings.HasPrefix(h.Get("Content-Disposition"), "attachment;") {
			t.Fatalf("incorrect %s export", ext)
		}
	}
	var stats stats
	f.api(t, "/v1/me", nil, a.Token, 200, &stats)
	if stats.Meters != 0 || stats.Rides != 0 {
		t.Fatal("history changed leaderboard")
	}
	f.libraryRequest(t, "DELETE", item, b, 404)
	f.libraryRequest(t, "DELETE", item, a, 200)
	f.libraryRequest(t, "GET", item+"/csv", a, 404)
}
