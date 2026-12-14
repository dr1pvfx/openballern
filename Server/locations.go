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
	return p.previous.Latitude != nil && p.previous.Longitude != nil && p.mapFresh(now)
}

func (p *peer) mapFresh(now time.Time) bool {
	return !p.at.IsZero() && now.Sub(p.at) < 3*time.Second && now.Before(p.expires)
}

// Unlike nearby riders, map markers can cross tracks. Construct this view
// from live coordinates, with each audience scoped to its room code.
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

// Encode the full map once per audience. It travels separately from road
// frames so large rooms don't duplicate the map payload per rider in memory.
// Existing clients continue receiving their bounded list on state frames.
func (h *hub) publishLocations(now time.Time) map[string][]mapMarker {
	groups := h.locationFrames(now)
	snapshots := make(map[roomKey][]byte)
	for _, p := range h.users {
		if !p.previous.LiveMap || !p.mapFresh(now) {
			continue
		}
		key := p.key
		if laps[key.world] == 0 {
			if !p.sharing(now) {
				continue
			}
			key.world = ""
		}
		data := snapshots[key]
		if data == nil {
			if key.world == "" {
				data = []byte(`{"type":"map","locations":[`)
				for i, marker := range groups[key.code] {
					if i > 0 {
						data = append(data, ',')
					}
					data = append(data, marker.data...)
				}
				data = append(data, ']', '}')
			} else {
				data = h.rooms[key].courseMapFrame(now)
			}
			snapshots[key] = data
		}
		select {
		case p.mapFrames <- data:
		default:
		}
	}
	return groups
}

func (r *room) courseMapFrame(now time.Time) []byte {
	type marker struct {
		ID       string  `json:"id"`
		Name     string  `json:"name"`
		Distance float64 `json:"distance"`
	}
	positions := make([]marker, 0, len(r.peers))
	for _, p := range r.peers {
		if p.mapFresh(now) {
			positions = append(positions, marker{p.ID, p.Name, p.position})
		}
	}
	slices.SortFunc(positions, func(a, b marker) int { return cmp.Compare(a.ID, b.ID) })
	data, _ := json.Marshal(struct {
		Type   string   `json:"type"`
		Course []marker `json:"course"`
	}{"map", positions})
	return data
}
