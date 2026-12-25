package main

import (
	"database/sql"
	"encoding/json"
	"errors"
	"io"
	"net/http"
	"slices"
	"strings"
)

// Built-in workouts already have stable IDs on every client. Keep these
// references separate from the editable workout records used by plans.
const (
	maxBookmarks  = 1000
	bookmarkQuery = "SELECT version,record FROM companion WHERE account=$1 AND kind='bookmarks' AND id=''"
)

type workoutBookmarks struct {
	AccountID string   `json:"accountID"`
	IDs       []string `json:"ids"`
}

func (b *workoutBookmarks) read(row *sql.Row) (string, error) {
	var version string
	var record []byte
	b.IDs = []string{}
	err := row.Scan(&version, &record)
	if errors.Is(err, sql.ErrNoRows) {
		return "", nil
	}
	if err != nil {
		return "", err
	}
	return version, json.Unmarshal(record, &b.IDs)
}

type bookmarkDelta struct {
	AccountID string   `json:"accountID"`
	Add       []string `json:"add"`
	Remove    []string `json:"remove"`
}

func (a *app) bookmarks(w http.ResponseWriter, r *http.Request, s session) {
	b := workoutBookmarks{AccountID: s.ID}
	if r.Method != http.MethodPost {
		_, err := b.read(a.db.QueryRowContext(r.Context(), bookmarkQuery, s.ID))
		socialReply(w, b, err)
		return
	}

	var delta bookmarkDelta
	body := json.NewDecoder(http.MaxBytesReader(w, r.Body, 64<<10))
	body.DisallowUnknownFields()
	if body.Decode(&delta) != nil || body.Decode(new(any)) != io.EOF || delta.AccountID == "" {
		fail(w, 400, "Invalid workout bookmark request.")
		return
	}
	if delta.AccountID != s.ID {
		fail(w, 409, "The signed-in rider changed. Refresh your workouts.")
		return
	}
	changes := make(map[string]bool)
	for _, id := range delta.Add {
		if !uuidPattern.MatchString(id) {
			fail(w, 400, "Invalid workout ID.")
			return
		}
		changes[strings.ToLower(id)] = true
	}
	for _, id := range delta.Remove {
		if !uuidPattern.MatchString(id) || changes[strings.ToLower(id)] {
			fail(w, 400, "Invalid or conflicting workout ID.")
			return
		}
		changes[strings.ToLower(id)] = false
	}

	// Read inside the per-account lock. Another device may have added or
	// removed unrelated bookmarks since the caller last read the collection.
	err := a.db.libraryTransaction(s.ID, func(tx *sql.Tx) error {
		version, err := b.read(tx.QueryRowContext(r.Context(), bookmarkQuery, s.ID))
		if err != nil {
			return err
		}
		ids, err := b.merge(changes)
		if err != nil {
			return err
		}
		if slices.Equal(ids, b.IDs) {
			return nil
		}
		b.IDs = ids
		item := libraryItem{record: ids}
		return item.save(tx, s.ID, "bookmarks", version, randomID(12), fileKeys{})
	})
	socialReply(w, b, err)
}

func (b workoutBookmarks) merge(changes map[string]bool) ([]string, error) {
	saved := make(map[string]bool)
	for _, id := range b.IDs {
		saved[id] = true
	}
	for id, add := range changes {
		if add {
			saved[id] = true
		} else {
			delete(saved, id)
		}
	}
	if len(saved) > maxBookmarks {
		return nil, problem{409, "My Workouts is full. Remove a bookmark before adding more."}
	}
	ids := make([]string, 0, len(saved))
	for id := range saved {
		ids = append(ids, id)
	}
	slices.Sort(ids)
	return ids, nil
}
