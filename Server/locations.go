package main

import (
	"cmp"
	"encoding/json"
	"slices"
	"strings"
	"time"
)

const maxMarkers = 64

func (k roomKey) privateTrack() bool {
	return k.code != "" && trackWorld.MatchString(k.world)
}

func (p *peer) clearLocation() {
	p.previous.Latitude, p.previous.Longitude, p.previous.RoamBearing = nil, nil, nil
}

func (p *peer) sharing(now time.Time) bool {
	return p.previous.Latitude != nil && p.previous.Longitude != nil &&
		p.key.privateTrack() && p.active(now) && now.Before(p.expires)
}

// Unlike nearby riders, map markers can cross tracks. Construct this view
// from this tick's consenting peers only, never from an activity or resume.
type mapMarker struct {
	id   string
	data []byte
}

func (h *hub) locationFrames(now time.Time) map[string][]mapMarker {
	var groups map[string][]mapMarker
	for _, p := range h.users {
		if p.previous.Latitude == nil {
			continue
		}
		if !p.sharing(now) {
			p.clearLocation()
			continue
		}
		if groups == nil {
			groups = make(map[string][]mapMarker)
		}
		data, err := json.Marshal(struct {
			ID        string  `json:"id"`
			Name      string  `json:"name"`
			Latitude  float64 `json:"latitude"`
			Longitude float64 `json:"longitude"`
			TrackID   string  `json:"trackID"`
		}{p.ID, p.Name, *p.previous.Latitude, *p.previous.Longitude, strings.TrimPrefix(p.key.world, "gpx-")})
		if err == nil {
			groups[p.key.code] = append(groups[p.key.code], mapMarker{p.ID, data})
		}
	}
	for _, markers := range groups {
		slices.SortFunc(markers, func(a, b mapMarker) int { return cmp.Compare(a.id, b.id) })
	}
	return groups
}

func appendLocations(b []byte, markers []mapMarker, recipient string) []byte {
	b = append(b, `,"locations":[`...)
	n := 0
	for _, marker := range markers {
		if marker.id == recipient {
			continue
		}
		if n > 0 {
			b = append(b, ',')
		}
		b = append(b, marker.data...)
		n++
		if n == maxMarkers {
			break
		}
	}
	return append(b, ']')
}
