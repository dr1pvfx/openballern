package main

import (
	"encoding/json"
	"fmt"
	"math"
	"testing"
	"time"
)

func TestStreetSpaceValidation(t *testing.T) {
	if !validSpace("atlas", atlasWorld, "", false) || !validSpace("grid", gridWorld, "RIDE", false) ||
		validSpace("grid", atlasWorld, "RIDE", false) || validSpace("atlas", gridWorld, "RIDE", false) ||
		validSpace("atlas", "azure", "RIDE", false) || validSpace("atlas", atlasWorld, "RIDE", true) ||
		validSpace("", gridWorld, "", false) || validSpace("other", atlasWorld, "", false) {
		t.Fatal("room boundaries")
	}
	m := markerTick(10)
	heading := 90.0
	m.Heading = &heading
	m.LiveMap = true
	if !m.validPosition("atlas") || m.validPosition("grid") || m.validPosition("") {
		t.Fatal("atlas tick")
	}
	m.GridX = &heading
	if m.validPosition("atlas") {
		t.Fatal("mixed coordinate spaces")
	}
	m.Latitude, m.Longitude, m.LiveMap = nil, nil, false
	m.GridZ = &heading
	if !m.validPosition("grid") || m.validPosition("atlas") {
		t.Fatal("grid tick")
	}
	heading = math.NaN()
	if m.validPosition("grid") {
		t.Fatal("nonfinite grid tick")
	}
}

func TestStreetSpaceNeighbors(t *testing.T) {
	now := time.Now()
	r := room{peers: make(map[string]*peer)}
	add := func(id string, distance, x, z, heading float64) *peer {
		m := sample(distance)
		m.Heading, m.GridX, m.GridZ, m.Voice = &heading, &x, &z, true
		p := &peer{band: true, space: "grid", frames: make(chan []byte, 1), voiceID: "media" + id}
		p.ID, p.Name, p.expires = id, id, now.Add(time.Hour)
		p.advance(m, now, 0)
		r.peers[id] = p
		return p
	}
	me := add("me", 10000, 0, 0, 0)
	front := add("front", 1, 0, -10, 0)
	behind := add("behind", 9999, 0, 65, 0)
	add("far", 10000, 0, 1000, 0)
	add("cross", 10, 2, -2, 90)
	add("parallel", 10, 12, -2, 0)
	add("other", 0, 0, -2, 180)
	type frame struct {
		Pace   float64
		Riders []struct {
			ID, VoiceID    string
			Range, Heading float64
			X, Z           *float64
			Design         *string
		}
	}
	read := func() frame {
		r.publish(now, 0)
		var out frame
		if err := json.Unmarshal(<-me.frames, &out); err != nil {
			t.Fatal(err)
		}
		return out
	}
	front.design = "YWJj"
	behind.band = false
	f := read()
	if f.Pace != 8.8 || len(f.Riders) != 5 {
		t.Fatalf("incorrect spatial group %+v", f)
	}
	for _, v := range f.Riders {
		if v.X == nil || v.Z == nil || (v.Range <= 50) != (v.VoiceID != "") {
			t.Fatal("voice or coordinates", v)
		}
		if v.ID == "front" && (v.Design == nil || *v.Design != front.design) {
			t.Fatal("missing design")
		}
	}
	front.design = ""
	front.previous.RPM = 0
	f = read()
	if f.Pace != 0 {
		t.Fatal("paced a coasting rider")
	}
	for _, v := range f.Riders {
		if v.ID == "front" && (v.Design == nil || *v.Design != "") {
			t.Fatal("no withdrawal")
		}
	}
	front.previous.Paused = true
	behind.at = now.Add(-4 * time.Second)
	if len(read().Riders) != 3 {
		t.Fatal("paused or stale peers visible")
	}
	for i := 1; i <= 20; i++ {
		add(fmt.Sprint(i), 100, float64(i), 0, 0)
	}
	f = read()
	if len(f.Riders) != maxNearby || f.Riders[0].Range != 1 {
		t.Fatal("nearest set")
	}
	me.previous.Paused = true
	if len(read().Riders) > 0 {
		t.Fatal("paused rider received street telemetry")
	}
}

func TestStreetSpaceDateLine(t *testing.T) {
	now := time.Now()
	point := func(lon float64) location {
		heading, lat := 90.0, 60.0
		p := peer{space: "atlas"}
		p.expires = now.Add(time.Minute)
		m := sample(0)
		m.Latitude, m.Longitude, m.Heading, m.LiveMap = &lat, &lon, &heading, true
		p.advance(m, now, 0)
		loc, ok := p.locate(now)
		if !ok {
			t.Fatal("missing fix")
		}
		return loc
	}
	d, gap, lane, dot := point(179.9999).delta(point(-179.9999))
	if math.Abs(d-11.12) > .01 || math.Abs(gap-d) > .01 || lane > .01 || dot < .99 {
		t.Fatal("date line discontinuity", d, gap, lane, dot)
	}
}
