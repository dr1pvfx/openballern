package main

import (
	"bytes"
	"compress/flate"
	"crypto/sha256"
	"crypto/subtle"
	"encoding/binary"
	"encoding/hex"
	"encoding/json"
	"fmt"
	"io"
	"log"
	"net/http"
	"os"
	"path/filepath"
	"sort"
	"strconv"
	"strings"
	"sync"
	"time"
)

// A dedicated operator can add immutable scenery. By default only sorted tile
// addresses leave this store. It never writes to the community review tables.
type atlasArchive struct {
	streaming    bool
	publicJobs   map[[2]int]bool
	classicCells [][2]int
	recent       [][2]int
	activity     atlasActivity
	root         string
	key          [32]byte
	writing      chan struct{}
	mu           sync.Mutex
	size         int64
	cells        map[[2]int]bool
	cached       []byte
	tag          string
}

const atlasMaxBytes = 8 << 30
const atlasMaxCells = 180000

func openAtlas(root string, key [32]byte) (*atlasArchive, error) {
	s := &atlasArchive{root: root, key: key, writing: make(chan struct{}, 1), cells: make(map[[2]int]bool)}
	folders, err := os.ReadDir(root)
	if err != nil {
		return nil, err
	}
	for _, f := range folders {
		x, err := strconv.Atoi(f.Name())
		if err != nil || x < 0 || x >= 16384 || strconv.Itoa(x) != f.Name() || !f.IsDir() {
			continue
		}
		files, err := os.ReadDir(filepath.Join(root, f.Name()))
		if err != nil {
			return nil, err
		}
		for _, file := range files {
			y, err := strconv.Atoi(strings.TrimSuffix(file.Name(), ".atlas"))
			if err != nil || y < 0 || y >= 16384 || strconv.Itoa(y)+".atlas" != file.Name() || !file.Type().IsRegular() {
				continue
			}
			info, err := file.Info()
			if err != nil {
				return nil, err
			}
			s.cells[[2]int{x, y}] = true
			s.size += info.Size()
		}
	}
	return s, nil
}

func (a *app) atlasRoutes() {
	digest, err := hex.DecodeString(os.Getenv("OPENBALLERN_ATLAS_WRITER_SHA256"))
	root := os.Getenv("OPENBALLERN_ATLAS_DIRECTORY")
	if err != nil || len(digest) != 32 || !filepath.IsAbs(root) {
		return
	}
	s, err := openAtlas(root, [32]byte(digest))
	if err != nil {
		log.Print("Atlas directory unavailable")
		return
	}
	routes, err := loadClassics(root)
	if err != nil {
		log.Print("Atlas classics unavailable")
		routes = []classic{}
	}
	a.atlasEnabled = true
	a.atlasQueue(s, routes)
	s.publicJobs = make(map[[2]int]bool)
	for _, route := range routes {
		for _, cell := range route.Cells {
			if !s.publicJobs[cell] {
				s.publicJobs[cell] = true
				s.classicCells = append(s.classicCells, cell)
			}
		}
	}
	a.HandleFunc("GET /v1/atlas-status", s.status)
	a.HandleFunc("POST /v1/atlas-status", s.reportActivity)
	s.streaming = os.Getenv("OPENBALLERN_ATLAS_STREAM") == "1"
	if s.streaming {
		a.HandleFunc("GET /v1/atlas-tiles/{x}/{y}", a.streamAtlas(s))
	}
	a.HandleFunc("GET /v1/atlas-coverage", s.coverage)
	a.HandleFunc("POST /v1/atlas-sync", s.receive)
}

// Check the native envelope and recover its address without materializing
// geometry. The trusted packer validates the geometry before compression.
func atlasAddress(data []byte) ([2]int, bool) {
	var zero [2]int
	compressed := bytes.NewReader(data)
	reader := flate.NewReader(compressed)
	defer reader.Close()
	plain, err := io.ReadAll(io.LimitReader(reader, (8<<20)+1))
	if err != nil || compressed.Len() != 0 || len(plain) > 8<<20 {
		return zero, false
	}
	if bytes.HasPrefix(plain, []byte("ATG2")) {
		if len(plain) < 8 {
			return zero, false
		}
		n := int64(binary.LittleEndian.Uint32(plain[4:]))
		if n > int64(len(plain)-8) {
			return zero, false
		}
		plain = plain[8 : 8+n]
		for i, b := range plain {
			if b >= 1 && b <= 7 {
				plain[i] = '0'
			}
		}
	}
	var header struct {
		Version int
		Tile    struct {
			X, Y    *int
			Style   string
			Version int
			Heights []json.RawMessage
		}
	}
	if json.Unmarshal(plain, &header) != nil {
		return zero, false
	}
	t := header.Tile
	if header.Version != 1 || t.Version != 1 || t.Style != "game" || t.X == nil || t.Y == nil || *t.X < 0 || *t.Y < 0 || *t.X >= 16384 || *t.Y >= 16384 || len(t.Heights) != 4225 {
		return zero, false
	}
	return [2]int{*t.X, *t.Y}, true
}

func (s *atlasArchive) authorized(r *http.Request) bool {
	auth := r.Header.Get("Authorization")
	key := sha256.Sum256([]byte(strings.TrimPrefix(auth, "Bearer ")))
	return strings.HasPrefix(auth, "Bearer ") && len(auth) == 71 && subtle.ConstantTimeCompare(key[:], s.key[:]) == 1
}
func (s *atlasArchive) receive(w http.ResponseWriter, r *http.Request) {
	if !s.authorized(r) {
		fail(w, 401, "Writer required")
		return
	}
	select {
	case s.writing <- struct{}{}:
		defer func() { <-s.writing }()
	default:
		unavailable(w)
		return
	}
	_ = http.NewResponseController(w).SetReadDeadline(time.Now().Add(20 * time.Second))
	data, err := io.ReadAll(http.MaxBytesReader(w, r.Body, 2<<20))
	if err != nil {
		fail(w, 413, "Invalid tile size")
		return
	}
	digest := fmt.Sprintf("%x", sha256.Sum256(data))
	if digest != r.Header.Get("X-Atlas-SHA256") {
		fail(w, 400, "Invalid checksum")
		return
	}
	cell, ok := atlasAddress(data)
	if !ok {
		fail(w, 400, "Invalid atlas envelope")
		return
	}
	status := s.store(cell, data)
	if status >= 400 {
		fail(w, status, "Tile could not be stored")
		return
	}
	reply(w, status, map[string]any{"cell": cell, "sha256": digest})
}

func (s *atlasArchive) store(cell [2]int, data []byte) int {
	s.mu.Lock()
	defer s.mu.Unlock()
	dir := filepath.Join(s.root, strconv.Itoa(cell[0]))
	target := filepath.Join(dir, strconv.Itoa(cell[1])+".atlas")
	if s.cells[cell] {
		saved, err := os.ReadFile(target)
		if err != nil {
			return 503
		}
		if !bytes.Equal(saved, data) {
			return 409
		}
		return 200
	}
	if s.size+int64(len(data)) > atlasMaxBytes || len(s.cells) >= atlasMaxCells {
		return 507
	}
	if os.MkdirAll(dir, 0700) != nil {
		return 503
	}
	f, err := os.CreateTemp(dir, ".upload-")
	if err != nil {
		return 503
	}
	defer os.Remove(f.Name())
	_, err = f.Write(data)
	if err == nil {
		err = f.Sync()
	}
	if closeErr := f.Close(); err != nil || closeErr != nil || os.Link(f.Name(), target) != nil {
		return 503
	}
	s.cells[cell] = true
	// Bridge the interval between full coverage refreshes in the browser.
	s.recent = append(s.recent, cell)
	if len(s.recent) > 32 {
		s.recent = s.recent[1:]
	}
	s.size += int64(len(data))
	s.cached = nil
	return 201
}

func (s *atlasArchive) coverage(w http.ResponseWriter, r *http.Request) {
	s.mu.Lock()
	if s.cached == nil {
		out := make([][2]int, 0, len(s.cells))
		for c := range s.cells {
			out = append(out, c)
		}
		sort.Slice(out, func(i, j int) bool { return out[i][0] < out[j][0] || out[i][0] == out[j][0] && out[i][1] < out[j][1] })
		s.cached, _ = json.Marshal(out)
		s.tag = fmt.Sprintf(`"%x"`, sha256.Sum256(s.cached))
	}
	body, tag := s.cached, s.tag
	s.mu.Unlock()
	if s.streaming {
		w.Header().Set("X-Atlas-Streaming", "1")
	}
	w.Header().Set("Content-Type", "application/json")
	w.Header().Set("Cache-Control", "no-cache")
	w.Header().Set("ETag", tag)
	if r.Header.Get("If-None-Match") == tag {
		w.WriteHeader(304)
		return
	}
	w.Write(body)
}
