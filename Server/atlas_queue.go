package main

import (
	"database/sql"
	"encoding/json"
	"errors"
	"html"
	"math"
	"net/http"
	"os"
	"path/filepath"
	"regexp"
	"strconv"
	"strings"
)

// Store only the tile footprint alongside the owner's route. The record's
// transaction and lifetime are also those of the request. No second GPX copy.
func atlasFootprint(points []gpxPoint) (string, error) {
	const n = 16384
	seen := map[int]bool{}
	var keys []string
	for i, p := range points {
		q := points[max(0, i-1)]
		steps := max(1, int(math.Ceil(q.distance(p)/40)))
		for j := 1; j <= steps; j++ {
			t := float64(j) / float64(steps)
			lat := (q.lat + (p.lat-q.lat)*t) * math.Pi / 180
			if math.Abs(lat) > math.Atan(math.Sinh(math.Pi)) {
				return "", problem{400, "Outside Atlas coverage. Import privately instead."}
			}
			lon := q.lon + math.Remainder(p.lon-q.lon, 360)*t
			x, y := (lon+180)*n/360, (1-math.Asinh(math.Tan(lat))/math.Pi)*n/2
			r := 525 * n / (40075016.686 * math.Cos(lat))
			for u := int(math.Floor(x - r)); u <= int(math.Floor(x+r)); u++ {
				for v := max(0, int(math.Floor(y-r))); v <= min(n-1, int(math.Floor(y+r))); v++ {
					dx, dy := max(0, math.Abs(x-float64(u)-0.5)-0.5), max(0, math.Abs(y-float64(v)-0.5)-0.5)
					if dx*dx+dy*dy > r*r {
						continue
					}
					key := ((u+n)%n)*n + v
					if !seen[key] {
						seen[key] = true
						keys = append(keys, strconv.Itoa(key))
						if len(keys) > 4096 {
							return "", problem{400, "Atlas route too large. Import privately or split the track."}
						}
					}
				}
			}
		}
	}
	return strings.Join(keys, "."), nil
}

func atlasCells(keys string) [][2]int {
	var cells [][2]int
	for part := range strings.SplitSeq(keys, ".") {
		key, err := strconv.Atoi(part)
		if err == nil && key >= 0 && key < 16384*16384 {
			cells = append(cells, [2]int{key / 16384, key % 16384})
		}
	}
	return cells
}

// Public downloads come exclusively from the operator catalog. Never serve
// attachments from the personal library through this handler.
type classic struct {
	ID      string   `json:"id"`
	TrackID string   `json:"trackID"`
	Name    string   `json:"name"`
	Country string   `json:"country"`
	Metres  int      `json:"metres"`
	Cells   [][2]int `json:"cells"`
	gpx     string
}

func loadClassics(root string) ([]classic, error) {
	data, err := os.ReadFile(filepath.Join(root, "classics.json"))
	routes := []classic{}
	if errors.Is(err, os.ErrNotExist) {
		return routes, nil
	}
	if err != nil {
		return nil, err
	}
	var input []struct{ ID, Name, Country, Source, GPX string }
	if err = json.Unmarshal(data, &input); err != nil {
		return nil, err
	}
	safe := regexp.MustCompile("^[a-z0-9-]{1,60}$")
	used := map[string]bool{}
	for _, v := range input {
		if !safe.MatchString(v.ID) || used[v.ID] || !named(v.Name, 80) || !named(v.Country, 80) {
			return nil, invalidGPX
		}
		used[v.ID] = true
		route, clean, err := importMappedGPX(v.Name, v.GPX, true)
		if err != nil {
			return nil, err
		}
		// Rebuild credits from trusted text, never from uploaded GPX metadata.
		const osm = "© OpenStreetMap contributors (ODbL) via Protomaps. Terrain via Mapzen (https://github.com/tilezen/joerd/blob/master/docs/attribution.md)."
		credit, link := osm, "https://www.openstreetmap.org/copyright"
		switch v.Source {
		case "", "osrm":
			credit += " Routing via FOSSGIS OSRM."
		case "osm":
		case "rsve":
			credit, link = "RSVE Süderelbe club plan with GPX elevations.", "https://rsve.finn.wtf/rides"
		default:
			return nil, errors.New("unknown Atlas classic source")
		}
		meta := "<metadata><name>" + html.EscapeString(v.Name) + "</name><desc>Virtual ride. " + credit + `</desc><link href="` + link + `"/></metadata>`
		routes = append(routes, classic{
			ID: v.ID, TrackID: route.ID, Name: v.Name, Country: v.Country,
			Metres: int(math.Round(route.Distance)), Cells: atlasCells(route.Atlas),
			gpx: strings.Replace(clean, ">", ">"+meta, 1),
		})
	}
	return routes, nil
}

func (a *app) atlasQueue(s *atlasArchive, routes []classic) {
	a.HandleFunc("GET /v1/atlas-classics", func(w http.ResponseWriter, r *http.Request) { reply(w, 200, routes) })
	a.HandleFunc("GET /v1/atlas-classics/{id}", func(w http.ResponseWriter, r *http.Request) {
		for _, v := range routes {
			if v.ID == r.PathValue("id") {
				w.Header().Set("Content-Type", "application/gpx+xml")
				w.Header().Set("Content-Disposition", "attachment; filename="+v.ID+".gpx")
				_, _ = w.Write([]byte(v.gpx))
				return
			}
		}
		fail(w, 404, "Unknown route")
	})
	a.HandleFunc("GET /v1/atlas-jobs", func(w http.ResponseWriter, r *http.Request) {
		if !s.authorized(r) {
			fail(w, 401, "Writer required")
			return
		}
		// The archive doubles as the completion ledger. Send a bounded window
		// of missing addresses, with uploads before operator routes.
		const limit = 512
		jobs := make([][2]int, 0, limit)
		seen := map[[2]int]bool{}
		add := func(cells [][2]int) {
			s.mu.Lock()
			defer s.mu.Unlock()
			for _, cell := range cells {
				if len(jobs) == limit {
					return
				}
				if !s.cells[cell] && !seen[cell] {
					seen[cell] = true
					jobs = append(jobs, cell)
				}
			}
		}
		rows, err := a.db.QueryContext(r.Context(), `SELECT record FROM companion WHERE kind='routes' AND record LIKE '%"atlas":%' ORDER BY rowid`)
		if err != nil {
			unavailable(w)
			return
		}
		defer rows.Close()
		for len(jobs) < limit && rows.Next() {
			var raw []byte
			var route savedRoute
			if rows.Scan(&raw) != nil || json.Unmarshal(raw, &route) != nil {
				unavailable(w)
				return
			}
			add(atlasCells(route.Atlas))
		}
		if rows.Err() != nil {
			unavailable(w)
			return
		}
		for _, v := range routes {
			add(v.Cells)
		}
		reply(w, 200, jobs)
	})
}

func (a *app) mapRoute(w http.ResponseWriter, r *http.Request, s session) {
	if !a.atlasEnabled {
		unavailable(w)
		return
	}
	route, version, err := a.readRoute(r, s)
	if err == nil && route.Atlas == "" {
		var mapped savedRoute
		mapped, _, err = importMappedGPX(route.Name, route.GPX, true)
		if err == nil {
			route.Atlas = mapped.Atlas
			route.GPX = ""
			err = a.db.libraryTransaction(s.ID, func(tx *sql.Tx) error {
				record, err := json.Marshal(route)
				if err != nil {
					return err
				}
				var size int
				if err = tx.QueryRow("SELECT coalesce(sum(octet_length(record)),0) FROM companion WHERE account=$1 AND NOT(kind='routes' AND id=$2)", s.ID, route.ID).Scan(&size); err != nil {
					return err
				}
				if size+len(record) > 2<<20 {
					return problem{409, "Library full."}
				}
				result, err := tx.Exec("UPDATE companion SET record=$1,version=$2 WHERE account=$3 AND kind='routes' AND id=$4 AND version=$5", string(record), randomID(12), s.ID, route.ID, version)
				if err != nil {
					return err
				}
				if n, err := result.RowsAffected(); err != nil {
					return err
				} else if n != 1 {
					return staleItem
				}
				return nil
			})
		}
	}
	route.GPX = ""
	socialReply(w, route, err)
}
