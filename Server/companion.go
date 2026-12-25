package main

import (
	"database/sql"
	"encoding/json"
	"errors"
	"io"
	"net/http"
	"strings"
	"time"
)

// The private library is separate from leaderboard credit and the data sent
// to peers. Summaries and attachments are committed as a single unit. Reads of
// the library never select attachment columns.
const companionSchema = `
CREATE TABLE IF NOT EXISTS companion (
 account TEXT NOT NULL REFERENCES accounts(id) ON DELETE CASCADE,
 kind TEXT NOT NULL, id TEXT NOT NULL COLLATE NOCASE,
 version TEXT NOT NULL, record TEXT NOT NULL, file_bytes INTEGER NOT NULL,
 gpx TEXT, fit BLOB, csv TEXT,
 gpx_key TEXT, fit_key TEXT, csv_key TEXT,
 PRIMARY KEY(account,kind,id)
);
`

const (
	companionPath = "/v1/companion"
	maxFileBytes  = 8 << 20
)

var (
	missingItem = problem{404, "Item not found."}
	staleItem   = problem{409, "This item changed on another device. Refresh before editing it again."}
)

func (a *app) companion() {
	// Limit concurrent large JSON bodies independently of the small API
	// request budget, including slow uploads and downloads.
	slots := 2
	if a.db.postgres || a.db.files != nil {
		slots = 4
	}
	transfers := make(chan struct{}, slots)
	transfer := func(fn func(http.ResponseWriter, *http.Request, session)) http.HandlerFunc {
		return a.member(func(w http.ResponseWriter, r *http.Request, s session) {
			select {
			case transfers <- struct{}{}:
				defer func() { <-transfers }()
			default:
				fail(w, 503, "Transfers busy. Try again shortly.")
				return
			}
			controller := http.NewResponseController(w)
			if r.Method == "POST" {
				_ = controller.SetReadDeadline(time.Now().Add(2 * time.Minute))
			}
			_ = controller.SetWriteDeadline(time.Now().Add(3 * time.Minute))
			fn(w, r, s)
		})
	}
	a.HandleFunc("GET "+companionPath, a.member(a.library))
	a.HandleFunc("GET "+companionPath+"/bookmarks", a.member(a.bookmarks))
	a.HandleFunc("POST "+companionPath+"/bookmarks", a.member(a.bookmarks))
	for _, kind := range []string{"profile", "garage", "workouts", "plans", "routes", "rides"} {
		post := func(w http.ResponseWriter, r *http.Request, s session) {
			a.saveItem(w, r, s, kind)
		}
		handler := a.member(post)
		if kind == "routes" || kind == "rides" {
			handler = transfer(post)
		}
		a.HandleFunc("POST "+companionPath+"/"+kind, handler)
		if kind != "profile" && kind != "garage" {
			a.HandleFunc("DELETE "+companionPath+"/"+kind+"/{id}", a.member(func(w http.ResponseWriter, r *http.Request, s session) {
				a.removeItem(w, r, s, kind)
			}))
		}
	}
	a.HandleFunc("POST "+companionPath+"/routes/{id}/map", transfer(a.mapRoute))
	a.HandleFunc("GET "+companionPath+"/routes/{id}", transfer(a.routeFile))
	a.HandleFunc("GET "+companionPath+"/rides/{id}/{file}", transfer(a.rideFile))
}

type libraryView struct {
	AtlasEnabled bool              `json:"atlasEnabled,omitempty"`
	Profile      json.RawMessage   `json:"profile"`
	Garage       json.RawMessage   `json:"garage"`
	Workouts     []json.RawMessage `json:"workouts"`
	Plans        []json.RawMessage `json:"plans"`
	Routes       []json.RawMessage `json:"routes"`
	Rides        []json.RawMessage `json:"rides"`
	Versions     map[string]string `json:"versions"`
}

func (a *app) library(w http.ResponseWriter, r *http.Request, s session) {
	v := libraryView{
		AtlasEnabled: a.atlasEnabled,
		Workouts:     []json.RawMessage{}, Plans: []json.RawMessage{},
		Routes: []json.RawMessage{}, Rides: []json.RawMessage{},
		Versions: make(map[string]string),
	}
	rows, err := a.db.QueryContext(r.Context(), `SELECT kind,id,version,record FROM companion
		WHERE account=$1 ORDER BY rowid DESC`, s.ID)
	if err != nil {
		unavailable(w)
		return
	}
	defer rows.Close()
	for rows.Next() {
		var kind, id, revision string
		var record []byte
		if err = rows.Scan(&kind, &id, &revision, &record); err != nil {
			unavailable(w)
			return
		}
		switch kind {
		case "profile":
			v.Profile = record
			v.Versions[kind] = revision
		case "garage":
			var kit map[string]string
			if err = json.Unmarshal(record, &kit); err != nil {
				unavailable(w)
				return
			}
			for key, value := range kit {
				kit[key] = canonicalGarageOption(key, value)
			}
			v.Garage, _ = json.Marshal(kit)
			v.Versions[kind] = revision
		case "workouts":
			v.Workouts = append(v.Workouts, record)
			v.Versions[kind+"/"+id] = revision
		case "plans":
			v.Plans = append(v.Plans, record)
			v.Versions[kind+"/"+id] = revision
		case "routes":
			v.Routes = append(v.Routes, record)
		case "rides":
			v.Rides = append(v.Rides, record)
		}
	}
	socialReply(w, v, rows.Err())
}

type libraryItem struct {
	id     string
	record any
	gpx    string
	csv    string
	fit    []byte
}

func (a *app) saveItem(w http.ResponseWriter, r *http.Request, s session, kind string) {
	var limit int64 = 64 << 10
	if kind == "routes" || kind == "rides" {
		limit = 12 << 20
	}
	decoder := json.NewDecoder(http.MaxBytesReader(w, r.Body, limit))
	decoder.DisallowUnknownFields()
	item, err := readItem(kind, decoder)
	if err == nil {
		if trailing := decoder.Decode(new(any)); trailing != io.EOF {
			err = badRequest
		}
	}
	if err != nil {
		var sizeErr *http.MaxBytesError
		var p problem
		switch {
		case errors.As(err, &sizeErr):
			fail(w, 413, "Request too large.")
		case errors.As(err, &p):
			fail(w, p.status, p.msg)
		default:
			fail(w, 400, "Invalid JSON request.")
		}
		return
	}
	if route, ok := item.record.(savedRoute); ok && route.Atlas != "" && !a.atlasEnabled {
		fail(w, 503, "Mapping unavailable. Import privately instead.")
		return
	}
	a.storeItem(w, r, s, kind, item)
}

func (a *app) storeItem(w http.ResponseWriter, r *http.Request, s session, kind string, item libraryItem) {
	revision := randomID(12)
	err := a.db.writeAttachments(r.Context(), s.ID, item, func(tx *sql.Tx, keys fileKeys) error {
		// Preserve settings that older Mac clients don't know how to send.
		version := r.URL.Query().Get("version")
		if profile, ok := item.record.(riderProfile); ok && version != "" && (profile.SpeedSettings == nil || profile.ShowGhost == nil) {
			var raw string
			err := tx.QueryRow("SELECT record FROM companion WHERE account=$1 AND kind='profile' AND version=$2", s.ID, version).Scan(&raw)
			if errors.Is(err, sql.ErrNoRows) {
				return staleItem
			}
			if err != nil {
				return err
			}
			var previous riderProfile
			if err := json.Unmarshal([]byte(raw), &previous); err != nil {
				return err
			}
			if profile.SpeedSettings == nil {
				profile.SpeedSettings = previous.SpeedSettings
			}
			if profile.ShowGhost == nil {
				profile.ShowGhost = previous.ShowGhost
			}
			item.record = profile
		}
		return item.save(tx, s.ID, kind, version, revision, keys)
	})
	if err == nil {
		w.Header().Set("ETag", `"`+revision+`"`)
	}
	socialReply(w, item.record, err)
}

// One revision per editable item: saving a workout won't invalidate an
// unrelated profile form. IDs are case-insensitive to interoperate with
// UUIDs from both web crypto and Foundation.
func (item libraryItem) save(tx *sql.Tx, account, kind, expected, next string, keys fileKeys) error {
	var current string
	err := tx.QueryRow("SELECT version FROM companion WHERE account=$1 AND kind=$2 AND lower(id)=lower($3)",
		account, kind, item.id).Scan(&current)
	if err != nil && !errors.Is(err, sql.ErrNoRows) {
		return err
	}
	if current != "" && (kind == "routes" || kind == "rides") {
		return problem{409, "Already in your library."}
	}
	if current != expected {
		return staleItem
	}

	record, err := json.Marshal(item.record)
	if err != nil {
		return err
	}
	fileBytes := item.byteCount()
	var count, size, files int
	err = tx.QueryRow(`SELECT count(*) FILTER(WHERE kind=$1), coalesce(sum(octet_length(record)),0), coalesce(sum(file_bytes),0)
		FROM companion WHERE account=$2 AND NOT (kind=$3 AND lower(id)=lower($4))`,
		kind, account, kind, item.id).Scan(&count, &size, &files)
	if err != nil {
		return err
	}
	limit := 100
	if kind == "rides" {
		limit = 1000
	}
	if count >= limit || size+len(record) > 2<<20 || files+fileBytes > 128<<20 {
		return problem{409, "Library full. Remove unused items before saving more."}
	}

	switch value := item.record.(type) {
	case riderProfile:
		// Only the display name is public. Keep it in sync with future
		// logins, rankings and social cards, never changing the handle.
		if _, err := tx.Exec("UPDATE accounts SET name=$1 WHERE id=$2", value.Name, account); err != nil {
			return err
		}
	case workoutPlan:
		if err := value.checkReferences(tx, account); err != nil {
			return err
		}
	}
	var result sql.Result
	if current != "" {
		result, err = tx.Exec(`UPDATE companion SET id=$1,version=$2,record=$3
			WHERE account=$4 AND kind=$5 AND lower(id)=lower($6) AND version=$7`,
			item.id, next, string(record), account, kind, item.id, expected)
	} else {
		if keys != (fileKeys{}) {
			item.gpx, item.fit, item.csv = "", nil, ""
		}
		result, err = tx.Exec(`INSERT INTO companion(account,kind,id,version,record,file_bytes,gpx,fit,csv,gpx_key,fit_key,csv_key)
			VALUES($1,$2,$3,$4,$5,$6,NULLIF($7,''),$8,NULLIF($9,''),NULLIF($10,''),NULLIF($11,''),NULLIF($12,'')) ON CONFLICT DO NOTHING`,
			account, kind, item.id, next, string(record), fileBytes, item.gpx, item.fit, item.csv, keys.gpx, keys.fit, keys.csv)
	}
	if err == nil {
		if n, _ := result.RowsAffected(); n != 1 {
			return staleItem
		}
	}
	return err
}

func checkPlanUse(tx *sql.Tx, account, kind, id string) error {
	rows, err := tx.Query("SELECT record FROM companion WHERE account=$1 AND kind='plans'", account)
	if err != nil {
		return err
	}
	defer rows.Close()
	for rows.Next() {
		var raw []byte
		if err := rows.Scan(&raw); err != nil {
			return err
		}
		var plan workoutPlan
		if err := json.Unmarshal(raw, &plan); err != nil {
			return err
		}
		for _, entry := range plan.Sessions {
			if kind == "workouts" && strings.EqualFold(entry.WorkoutID, id) || kind == "routes" && strings.EqualFold(entry.World, "gpx-"+id) {
				return problem{409, "Edit or remove the training plan that uses this item first."}
			}
		}
	}
	return rows.Err()
}

func (a *app) removeItem(w http.ResponseWriter, r *http.Request, s session, kind string) {
	id := r.PathValue("id")
	err := a.db.libraryTransaction(s.ID, func(tx *sql.Tx) error {
		var revision string
		err := tx.QueryRow("SELECT version FROM companion WHERE account=$1 AND kind=$2 AND lower(id)=lower($3)", s.ID, kind, id).Scan(&revision)
		if errors.Is(err, sql.ErrNoRows) {
			return missingItem
		}
		if err != nil {
			return err
		}
		if (kind == "workouts" || kind == "plans") && r.URL.Query().Get("version") != revision {
			return staleItem
		}
		if kind == "workouts" || kind == "routes" {
			if err := checkPlanUse(tx, s.ID, kind, id); err != nil {
				return err
			}
		}
		_, err = tx.Exec("DELETE FROM companion WHERE account=$1 AND kind=$2 AND lower(id)=lower($3)", s.ID, kind, id)
		return err
	})
	socialReply(w, nil, err)
}

func (a *app) routeFile(w http.ResponseWriter, r *http.Request, s session) {
	route, _, err := a.readRoute(r, s)
	socialReply(w, route, err)
}

func (a *app) readRoute(r *http.Request, s session) (savedRoute, string, error) {
	var version string
	var record, inline []byte
	var route savedRoute
	var key string
	id := r.PathValue("id")
	err := a.db.QueryRowContext(r.Context(), `SELECT version,record,gpx,coalesce(gpx_key,'') FROM companion
		WHERE account=$1 AND kind='routes' AND lower(id)=lower($2)`, s.ID, id).Scan(&version, &record, &inline, &key)
	if errors.Is(err, sql.ErrNoRows) {
		err = missingItem
	}
	if err == nil {
		err = json.Unmarshal(record, &route)
	}
	if err == nil {
		var data []byte
		data, err = a.db.readAttachment(r.Context(), s.ID, id, "gpx", key, inline)
		if len(data) == 0 {
			err = errObject
		}
		route.GPX = string(data)
	}
	return route, version, err
}

func (a *app) rideFile(w http.ResponseWriter, r *http.Request, s session) {
	id, ext := r.PathValue("id"), r.PathValue("file")
	if !uuidPattern.MatchString(id) || (ext != "fit" && ext != "csv") {
		socialReply(w, nil, missingItem)
		return
	}
	var data []byte
	var key string
	query := "SELECT fit,coalesce(fit_key,'')"
	if ext == "csv" {
		query = "SELECT csv,coalesce(csv_key,'')"
	}
	err := a.db.QueryRowContext(r.Context(), query+` FROM companion
		WHERE account=$1 AND kind='rides' AND lower(id)=lower($2)`, s.ID, id).Scan(&data, &key)
	if err == nil {
		data, err = a.db.readAttachment(r.Context(), s.ID, id, ext, key, data)
	}
	if errors.Is(err, sql.ErrNoRows) || (err == nil && len(data) == 0) {
		socialReply(w, nil, missingItem)
		return
	}
	if err != nil {
		unavailable(w)
		return
	}
	contentType := "application/octet-stream"
	if ext == "csv" {
		contentType = "text/csv; charset=utf-8"
	}
	w.Header().Set("Content-Type", contentType)
	w.Header().Set("Content-Disposition", `attachment; filename="openballern-`+strings.ToLower(id)+"."+ext+`"`)
	w.Write(data)
}
