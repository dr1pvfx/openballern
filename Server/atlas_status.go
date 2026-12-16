package main

import (
	"encoding/json"
	"io"
	"net/http"
	"time"
)

// Only the trusted writer knows which jobs came from the ordinary spiral.
// Requested cells may also come from a private GPX. Keep only matches in
// the independent, public classics catalog, before retaining any state.
type atlasActivity struct {
	active, queued [][2]int
	expires        time.Time
}

type atlasStatus struct {
	Active [][2]int `json:"active"`
	Queued [][2]int `json:"queued"`
	Recent [][2]int `json:"recent"`
}

func (s *atlasArchive) reportActivity(w http.ResponseWriter, r *http.Request) {
	if !s.authorized(r) {
		fail(w, 401, "Writer required")
		return
	}
	var body struct {
		Active, Queued, Requested [][]*int
	}
	data, err := io.ReadAll(http.MaxBytesReader(w, r.Body, 2048))
	if err != nil || json.Unmarshal(data, &body) != nil || len(body.Active)+len(body.Requested) > 2 || len(body.Queued) > 4 {
		fail(w, 400, "Invalid activity")
		return
	}
	var next atlasActivity
	for i, rows := range [][][]*int{body.Active, body.Queued, body.Requested} {
		for _, row := range rows {
			if len(row) != 2 || row[0] == nil || row[1] == nil || *row[0] < 0 || *row[1] < 0 || *row[0] >= 16384 || *row[1] >= 16384 {
				fail(w, 400, "Invalid address")
				return
			}
			cell := [2]int{*row[0], *row[1]}
			if i == 1 {
				next.queued = append(next.queued, cell)
			} else if i == 0 || s.publicJobs[cell] {
				next.active = append(next.active, cell)
			}
		}
	}
	s.mu.Lock()
	next.expires = time.Now().Add(20 * time.Second)
	s.activity = next
	s.mu.Unlock()
	w.WriteHeader(http.StatusNoContent)
}

func (s *atlasArchive) status(w http.ResponseWriter, r *http.Request) {
	s.mu.Lock()
	out := atlasStatus{Active: [][2]int{}, Queued: [][2]int{}, Recent: append([][2]int{}, s.recent...)}
	seen := make(map[[2]int]bool)
	add := func(dst *[][2]int, cell [2]int) {
		if !s.cells[cell] && !seen[cell] {
			*dst = append(*dst, cell)
			seen[cell] = true
		}
	}
	if time.Now().Before(s.activity.expires) {
		for _, cell := range s.activity.active {
			add(&out.Active, cell)
		}
		for _, cell := range s.activity.queued {
			add(&out.Queued, cell)
		}
	}
	for _, cell := range s.classicCells {
		add(&out.Queued, cell)
	}
	s.mu.Unlock()
	w.Header().Set("Cache-Control", "no-store")
	reply(w, 200, out)
}
