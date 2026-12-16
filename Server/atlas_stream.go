package main

import (
	"crypto/sha256"
	"fmt"
	"io"
	"net/http"
	"os"
	"path/filepath"
	"strconv"
)

// The operator must explicitly enable distribution. The only public objects
// are complete, immutable cells in the archive index, never worker sidecars.
func (a *app) streamAtlas(s *atlasArchive) http.HandlerFunc {
	return func(w http.ResponseWriter, r *http.Request) {
		w.Header().Set("Cache-Control", "no-store")
		if !a.allow(w, "map-read:"+a.source(r), 40, 8) {
			return
		}
		var cell [2]int
		for i, name := range []string{"x", "y"} {
			raw := r.PathValue(name)
			n, err := strconv.Atoi(raw)
			if err != nil || n < 0 || n >= 16384 || strconv.Itoa(n) != raw {
				fail(w, 404, "Map unavailable.")
				return
			}
			cell[i] = n
		}
		s.mu.Lock()
		published := s.cells[cell]
		s.mu.Unlock()
		if !published {
			fail(w, 404, "Map unavailable.")
			return
		}
		select {
		case a.downloads <- struct{}{}:
			defer func() { <-a.downloads }()
		default:
			unavailable(w)
			return
		}
		path := filepath.Join(s.root, strconv.Itoa(cell[0]), strconv.Itoa(cell[1])+".atlas")
		// Read into a bounded buffer and verify the envelope against the address.
		// Never send a partial file or a swapped object from an offline restore.
		f, err := os.Open(path)
		if err != nil {
			unavailable(w)
			return
		}
		defer f.Close()
		info, err := f.Stat()
		if err != nil || !info.Mode().IsRegular() || info.Size() < 1 || info.Size() > 2<<20 {
			unavailable(w)
			return
		}
		data, err := io.ReadAll(io.LimitReader(f, (2<<20)+1))
		if err != nil || int64(len(data)) != info.Size() {
			unavailable(w)
			return
		}
		if id, ok := atlasAddress(data); !ok || id != cell {
			unavailable(w)
			return
		}
		checksum := fmt.Sprintf("%x", sha256.Sum256(data))
		w.Header().Set("X-Atlas-SHA256", checksum)
		w.Header().Set("Content-Type", "application/octet-stream")
		w.Header().Set("X-Content-Type-Options", "nosniff")
		w.Header().Set("Content-Length", strconv.Itoa(len(data)))
		w.Write(data)
	}
}
