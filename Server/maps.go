package main

import (
	"crypto/sha256"
	"crypto/subtle"
	"database/sql"
	"encoding/json"
	"errors"
	"io"
	"net/http"
	"os"
	"regexp"
	"strconv"
	"strings"
)

// Pending and approved tiles share the same content digest. An id must never
// be reused, even if an old decision arrives after the queue was emptied.
const mapSchema = demandSchema + `
CREATE TABLE IF NOT EXISTS map_tiles (
 id INTEGER PRIMARY KEY AUTOINCREMENT,
 style TEXT NOT NULL, x INTEGER NOT NULL, y INTEGER NOT NULL,
 digest BLOB NOT NULL UNIQUE, tile BLOB NOT NULL,
 uploader TEXT REFERENCES accounts(id) ON DELETE CASCADE
);
CREATE UNIQUE INDEX IF NOT EXISTS map_approved ON map_tiles(style,x,y) WHERE uploader IS NULL;
CREATE INDEX IF NOT EXISTS map_queued ON map_tiles(id) WHERE uploader IS NOT NULL;
CREATE INDEX IF NOT EXISTS map_quota ON map_tiles(uploader) WHERE uploader IS NOT NULL;
`

func (a *app) mapRoutes() {
	a.atlasRoutes()
	// No review key means no new submissions. Previously approved maps
	// remain readable. Only this process and the operator need the key.
	key := os.Getenv("OPENBALLERN_MAP_REVIEW_TOKEN")
	enabled := regexp.MustCompile(`^[A-Za-z0-9._~+/-]{32,512}={0,2}$`).MatchString(key)
	expected := sha256.Sum256([]byte(key))
	uploads := make(chan struct{}, 3)
	a.HandleFunc("POST /v1/maps", a.auth(func(w http.ResponseWriter, r *http.Request, s session) {
		if s.Guest {
			fail(w, 403, "Sign in to share maps.")
			return
		}
		if !enabled {
			fail(w, 503, "This server is not accepting maps.")
			return
		}
		select {
		case uploads <- struct{}{}:
			defer func() { <-uploads }()
		default:
			unavailable(w)
			return
		}
		a.submitMap(w, r, s)
	}))
	a.HandleFunc("GET /v1/maps/{style}/{x}/{y}", a.publicMap)
	operator := func(next http.HandlerFunc) http.HandlerFunc {
		return func(w http.ResponseWriter, r *http.Request) {
			if !a.allow(w, "map-review:"+a.source(r), 20, 2) {
				return
			}
			token, ok := strings.CutPrefix(r.Header.Get("Authorization"), "Bearer ")
			actual := sha256.Sum256([]byte(token))
			if !enabled || !ok || len(r.Header.Values("Authorization")) != 1 || subtle.ConstantTimeCompare(actual[:], expected[:]) != 1 {
				fail(w, 403, "Map review unavailable.")
				return
			}
			next(w, r)
		}
	}
	if enabled {
		a.hub.demand = make(chan int, 4096)
	}
	a.HandleFunc("GET /v1/map-demand", operator(a.mapDemand))
	a.HandleFunc("POST /v1/map-demand", operator(a.completeDemand))
	a.HandleFunc("GET /v1/map-reviews", operator(a.nextMap))
	a.HandleFunc("POST /v1/map-reviews", operator(a.decideMap))
}

func (a *app) submitMap(w http.ResponseWriter, r *http.Request, s session) {
	raw, err := io.ReadAll(http.MaxBytesReader(w, r.Body, maxMapBytes))
	var tile mapTile
	if err != nil || !tile.read(raw) {
		fail(w, 400, "Invalid map tile.")
		return
	}
	data, err := json.Marshal(tile)
	if err != nil || len(data) > maxMapBytes {
		fail(w, 400, "Map tile exceeds 2 MiB.")
		return
	}
	digest := sha256.Sum256(data)
	err = a.db.transaction(func(tx *sql.Tx) error {
		var known bool
		if err := tx.QueryRow("SELECT EXISTS(SELECT 1 FROM map_tiles WHERE digest=$1)", digest[:]).Scan(&known); err != nil || known {
			return err
		}
		var pending, mine int
		if err := tx.QueryRow(`SELECT COUNT(*), (SELECT COUNT(*) FROM map_tiles WHERE uploader=$1)
				FROM map_tiles WHERE uploader IS NOT NULL`, s.ID).Scan(&pending, &mine); err != nil {
			return err
		}
		if pending >= 1024 || mine >= 128 {
			return problem{429, "Map review queue full. Try again after review."}
		}
		_, err := tx.Exec("INSERT INTO map_tiles(style,x,y,digest,tile,uploader) VALUES($1,$2,$3,$4,$5,$6)",
			tile.Style, *tile.X, *tile.Y, digest[:], data, s.ID)
		return err
	})
	if err != nil {
		socialReply(w, nil, err)
		return
	}
	reply(w, 202, map[string]bool{"ok": true})
}

func (a *app) publicMap(w http.ResponseWriter, r *http.Request) {
	if !a.allow(w, "map-read:"+a.source(r), 40, 8) {
		return
	}
	first := r.PathValue("style")
	second := first
	if first == "auto" {
		// The approved index sorts game before realistic.
		first, second = "game", "realistic"
	}
	x, errX := strconv.Atoi(r.PathValue("x"))
	y, errY := strconv.Atoi(r.PathValue("y"))
	if errX != nil || errY != nil || !mapAddress(first, x, y) {
		fail(w, 404, "Map unavailable.")
		return
	}
	// A full tile can be much larger than an ordinary API response. Count
	// reads against the download budget until the response is written.
	select {
	case a.downloads <- struct{}{}:
		defer func() { <-a.downloads }()
	default:
		unavailable(w)
		return
	}
	var tile []byte
	err := a.db.QueryRowContext(r.Context(),
		`SELECT tile FROM map_tiles WHERE style IN ($1,$2) AND x=$3 AND y=$4 AND uploader IS NULL
		 ORDER BY style LIMIT 1`, first, second, x, y).Scan(&tile)
	if errors.Is(err, sql.ErrNoRows) {
		fail(w, 404, "Map unavailable.")
		return
	}
	if err != nil {
		unavailable(w)
		return
	}
	w.Header().Set("Content-Type", "application/json")
	w.Write(tile)
}

type mapComparison struct {
	ID        int64           `json:"id"`
	Candidate json.RawMessage `json:"candidate"`
	CurrentID int64           `json:"currentID"`
	Current   json.RawMessage `json:"current"`
}

const mapPair = ` FROM map_tiles p LEFT JOIN map_tiles c
	ON p.style=c.style AND p.x=c.x AND p.y=c.y AND c.uploader IS NULL
	WHERE p.uploader IS NOT NULL`

func (a *app) nextMap(w http.ResponseWriter, r *http.Request) {
	var after int64
	if value := r.URL.Query().Get("after"); value != "" {
		var err error
		if after, err = strconv.ParseInt(value, 10, 64); err != nil || after < 0 {
			fail(w, 400, "Invalid queue position.")
			return
		}
	}
	var result mapComparison
	var current []byte
	err := a.db.QueryRowContext(r.Context(), "SELECT p.id,p.tile,COALESCE(c.id,0),c.tile"+mapPair+
		" AND p.id>$1 ORDER BY p.id LIMIT 1", after).Scan(&result.ID, &result.Candidate, &result.CurrentID, &current)
	if errors.Is(err, sql.ErrNoRows) {
		w.WriteHeader(204)
		return
	}
	result.Current = current
	socialReply(w, result, err)
}

func (a *app) decideMap(w http.ResponseWriter, r *http.Request) {
	var decision struct {
		ID        int64  `json:"id"`
		CurrentID *int64 `json:"currentID"`
		Decision  string `json:"decision"`
	}
	if !decode(w, r, &decision) {
		return
	}
	if decision.ID <= 0 || decision.CurrentID == nil || *decision.CurrentID < 0 ||
		(decision.Decision != "approve" && decision.Decision != "reject") {
		fail(w, 400, "Review the map pair before deciding.")
		return
	}
	err := a.db.transaction(func(tx *sql.Tx) error {
		var current int64
		err := tx.QueryRow("SELECT COALESCE(c.id,0)"+mapPair+" AND p.id=$1", decision.ID).Scan(&current)
		if errors.Is(err, sql.ErrNoRows) || (err == nil && current != *decision.CurrentID) {
			return problem{409, "Map pair changed. Review again."}
		}
		if err != nil {
			return err
		}
		if decision.Decision == "reject" {
			_, err := tx.Exec("DELETE FROM map_tiles WHERE id=$1", decision.ID)
			return err
		}
		if current != 0 {
			if _, err := tx.Exec("DELETE FROM map_tiles WHERE id=$1", current); err != nil {
				return err
			}
		}
		// Drop the uploader link at publication.
		_, err = tx.Exec("UPDATE map_tiles SET uploader=NULL WHERE id=$1", decision.ID)
		return err
	})
	socialReply(w, nil, err)
}
