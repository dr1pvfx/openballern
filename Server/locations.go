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
	p.previous.RouteBearing = nil
}

func (p *peer) sharing(now time.Time) bool {
	return p.previous.Latitude != nil && p.previous.Longitude != nil && p.mapFresh(now)
}

func (p *peer) mapFresh(now time.Time) bool {
	return !p.at.IsZero() && now.Sub(p.at) < 3*time.Second && now.Before(p.expires)
}

// Public rides share a map even when their road and chat use a code.
// Never expose the code to a map viewer.
func (p *peer) mapRoom() string {
	if p.publicRide() {
		return ""
	}
	return p.key.code
}

// Unlike nearby riders, map markers can cross tracks.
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
			marker := mapMarker{p.ID, data}
			groups[p.key.code] = append(groups[p.key.code], marker)
			if p.key.code != p.mapRoom() {
				// Keep the room's copy for older clients and guests.
				groups[""] = append(groups[""], marker)
			}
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
		grid := p.space == "grid" && p.publicRide()
		if (!p.previous.LiveMap && !grid) || !p.mapFresh(now) {
			continue
		}
		key := roomKey{world: p.key.world, code: p.mapRoom()}
		if !grid && laps[key.world] == 0 {
			if !p.sharing(now) {
				continue
			}
			key.world = ""
		}
		data := snapshots[key]
		if data == nil {
			if grid {
				data = h.gridMapFrame(now)
			} else if key.world == "" {
				data = []byte(`{"type":"map","locations":[`)
				for i, marker := range groups[key.code] {
					if i > 0 {
						data = append(data, ',')
					}
					data = append(data, marker.data...)
				}
				data = append(data, ']', '}')
			} else {
				data = h.courseMapFrame(key, now)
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

// The portable grid has no geographic coordinates. Keep its markers
// separate from both real-world fixes and built-in lap distances.
func (h *hub) gridMapFrame(now time.Time) []byte {
	type marker struct {
		ID   string  `json:"id"`
		Name string  `json:"name"`
		X    float64 `json:"x"`
		Z    float64 `json:"z"`
	}
	positions := []marker{}
	for _, p := range h.users {
		if p.space == "grid" && p.publicRide() && p.listed(now) {
			positions = append(positions, marker{p.ID, p.Name, *p.previous.GridX, *p.previous.GridZ})
		}
	}
	slices.SortFunc(positions, func(a, b marker) int { return cmp.Compare(a.ID, b.ID) })
	data, _ := json.Marshal(struct {
		Type string   `json:"type"`
		Grid []marker `json:"grid"`
	}{"map", positions})
	return data
}

func (h *hub) courseMapFrame(key roomKey, now time.Time) []byte {
	type marker struct {
		ID       string  `json:"id"`
		Name     string  `json:"name"`
		Distance float64 `json:"distance"`
	}
	// Each built-in world gets one shared public map. Room-only maps
	// still scan just their own peers, including on legacy clients.
	peers := h.users
	if key.code != "" {
		peers = h.rooms[key].peers
	}
	positions := []marker{}
	for _, p := range peers {
		if p.key.world == key.world && (p.key.code == key.code || p.mapRoom() == key.code) && p.mapFresh(now) {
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
