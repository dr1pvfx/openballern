package main

import (
	"crypto/sha256"
	"encoding/json"
	"fmt"
	"net/http"
	"sync"
	"time"
)

// Cache one public snapshot per server. Never query the demand log or
// pending submissions. Two styles at the same address count as one cell.
func (a *app) coverage() http.HandlerFunc {
	var mu sync.Mutex
	var expires time.Time
	var data []byte
	var tag string
	snapshot := func(r *http.Request) ([]byte, string, error) {
		mu.Lock()
		defer mu.Unlock()
		if time.Now().Before(expires) {
			return data, tag, nil
		}
		rows, err := a.db.QueryContext(r.Context(), `SELECT DISTINCT x,y FROM map_tiles WHERE uploader IS NULL ORDER BY x,y`)
		if err != nil {
			return nil, "", err
		}
		defer rows.Close()
		cells := make([][2]int, 0)
		for rows.Next() {
			var cell [2]int
			if err := rows.Scan(&cell[0], &cell[1]); err != nil {
				return nil, "", err
			}
			cells = append(cells, cell)
		}
		if err := rows.Err(); err != nil {
			return nil, "", err
		}
		data, err = json.Marshal(cells)
		if err != nil {
			return nil, "", err
		}
		tag = fmt.Sprintf(`"%x"`, sha256.Sum256(data))
		expires = time.Now().Add(time.Minute)
		return data, tag, nil
	}
	return func(w http.ResponseWriter, r *http.Request) {
		body, etag, err := snapshot(r)
		if err != nil {
			unavailable(w)
			return
		}
		w.Header().Set("Cache-Control", "no-cache")
		w.Header().Set("ETag", etag)
		w.Header().Set("Content-Type", "application/json")
		if r.Header.Get("If-None-Match") == etag {
			w.WriteHeader(http.StatusNotModified)
			return
		}
		w.Write(body)
	}
}
