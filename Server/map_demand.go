package main

import (
	"database/sql"
	"log"
	"math"
	"net/http"
	"time"
)

// No account, room, route, order or observation time. The high-water mark lets
// an operator complete an improvement without clearing newer requests.
const demandSchema = `
CREATE TABLE IF NOT EXISTS map_demand (
 x INTEGER NOT NULL CHECK(x BETWEEN 0 AND 16383),
 y INTEGER NOT NULL CHECK(y BETWEEN 0 AND 16383),
 visits BIGINT NOT NULL CHECK(visits > 0),
 completed BIGINT NOT NULL DEFAULT 0 CHECK(completed BETWEEN 0 AND visits),
 PRIMARY KEY(x,y)
);
CREATE INDEX IF NOT EXISTS demand_priority ON map_demand ((visits-completed) DESC,x,y)
 WHERE visits>completed;
`

type tileVotes struct {
	enabled  bool
	cell     int
	distance float64
	seen     map[int]bool
}

func demandCell(m message) (int, bool) {
	if !m.MapDemand || !m.LiveMap || m.Paused || m.Latitude == nil || m.Longitude == nil ||
		!(math.Abs(*m.Latitude) <= 85.051128 && math.Abs(*m.Longitude) <= 180) {
		return 0, false
	}
	x := int((*m.Longitude+180)*16384/360) % 16384
	y := int((1 - math.Asinh(math.Tan(*m.Latitude*math.Pi/180))/math.Pi) * 8192)
	return x*16384 + y, true
}

// Credits come from rideState.advance, so a first fix, pause, jump or stale
// connection cannot vote. Ignore boundary jitter and repeated laps.
func (v *tileVotes) observe(prev, now message, meters float64, out chan<- int) {
	if !v.enabled || len(v.seen) >= 512 {
		return
	}
	cell, ok := demandCell(now)
	if !ok {
		v.distance = 0
		return
	}
	if cell != v.cell {
		v.distance = 0
		v.cell = cell
	}
	if meters <= 0 || v.seen[cell] {
		return
	}
	if last, valid := demandCell(prev); !valid || last != cell {
		return
	}
	v.distance += meters
	if v.distance < 25 {
		return
	}
	select {
	case out <- cell:
		if v.seen == nil {
			v.seen = make(map[int]bool)
		}
		v.seen[cell] = true
	default: // Never block a ride on optional statistics. Retry on movement.
	}
}

func (s *store) addDemand(batch map[int]int) error {
	return s.transaction(func(tx *sql.Tx) error {
		for cell, n := range batch {
			_, err := tx.Exec(`INSERT INTO map_demand(x,y,visits) VALUES($1,$2,$3)
              ON CONFLICT(x,y) DO UPDATE SET visits=map_demand.visits+excluded.visits`,
				cell/16384, cell%16384, n)
			if err != nil {
				return err
			}
		}
		return nil
	})
}

// Mix observations across sessions, separately from account writes.
func (h *hub) collectDemand(done chan struct{}) {
	defer close(done)
	counts := make(map[int]int)
	flush := func() {
		if len(counts) == 0 {
			return
		}
		if err := h.db.addDemand(counts); err != nil {
			log.Print("Map demand batch could not be committed")
		}
		// A lost commit acknowledgement must not cause a duplicate batch.
		clear(counts)
	}
	ticker := time.NewTicker(30 * time.Second)
	defer ticker.Stop()
	for {
		select {
		case cell, ok := <-h.demand:
			if !ok {
				flush()
				return
			}
			counts[cell]++
			if len(counts) >= 1024 {
				flush()
			}
		case <-ticker.C:
			flush()
		}
	}
}

type enhancement struct {
	X       int   `json:"x"`
	Y       int   `json:"y"`
	Visits  int64 `json:"visits"`
	Pending int64 `json:"pending"`
}

func (a *app) mapDemand(w http.ResponseWriter, r *http.Request) {
	rows, err := a.db.QueryContext(r.Context(), `SELECT x,y,visits,visits-completed
      FROM map_demand WHERE visits>completed ORDER BY visits-completed DESC,x,y LIMIT 1024`)
	if err != nil {
		unavailable(w)
		return
	}
	defer rows.Close()
	items := []enhancement{}
	for rows.Next() {
		var item enhancement
		if rows.Scan(&item.X, &item.Y, &item.Visits, &item.Pending) != nil {
			unavailable(w)
			return
		}
		items = append(items, item)
	}
	socialReply(w, items, rows.Err())
}

func (a *app) completeDemand(w http.ResponseWriter, r *http.Request) {
	var item struct {
		X      *int  `json:"x"`
		Y      *int  `json:"y"`
		Visits int64 `json:"visits"`
	}
	if !decode(w, r, &item) {
		return
	}
	if item.X == nil || item.Y == nil || *item.X < 0 || *item.X >= 16384 ||
		*item.Y < 0 || *item.Y >= 16384 || item.Visits <= 0 {
		fail(w, 400, "Expected a tile and positive visit count.")
		return
	}
	result, err := a.db.ExecContext(r.Context(), `UPDATE map_demand SET completed=$1
      WHERE x=$2 AND y=$3 AND completed<$1 AND visits>=$1`, item.Visits, *item.X, *item.Y)
	if err != nil {
		unavailable(w)
		return
	}
	if n, _ := result.RowsAffected(); n != 1 {
		fail(w, 409, "Refresh the enhancement list.")
		return
	}
	socialReply(w, nil, nil)
}
