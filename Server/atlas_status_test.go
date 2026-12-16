package main

import (
	"crypto/sha256"
	"net/http/httptest"
	"strings"
	"testing"
	"time"
)

func TestAtlasActivity(t *testing.T) {
	token := strings.Repeat("b", 64)
	s := atlasArchive{key: sha256.Sum256([]byte(token)), publicJobs: map[[2]int]bool{{4, 5}: true}, classicCells: [][2]int{{4, 5}}, cells: map[[2]int]bool{}}
	post := func(key, body string, want int) {
		t.Helper()
		r := httptest.NewRequest("POST", "/v1/atlas-status", strings.NewReader(body))
		r.Header.Set("Authorization", "Bearer "+key)
		w := httptest.NewRecorder()
		s.reportActivity(w, r)
		if w.Code != want {
			t.Fatalf("status %d expected %d", w.Code, want)
		}
	}
	check := func(want string) {
		t.Helper()
		w := httptest.NewRecorder()
		s.status(w, httptest.NewRequest("GET", "/v1/atlas-status", nil))
		if strings.TrimSpace(w.Body.String()) != want || w.Header().Get("Cache-Control") != "no-store" {
			t.Fatalf("unexpected status %q %v", w.Body.String(), w.Header())
		}
	}
	post("wrong", "{}", 401)
	post(token, `{"requested":[[9,8],[4,5]]}`, 204)
	check(`{"active":[[4,5]],"queued":[],"recent":[]}`)
	post(token, `{"active":[[1,2]],"queued":[[1,2],[2,3],[2,3]]}`, 204)
	for _, bad := range []string{"[1]", "[0,16384]", "[null,0]", "[-1,0]", "[1,2,3]", "[1,2],[2,3],[3,4]"} {
		post(token, `{"active":[`+bad+`]}`, 400)
	}
	check(`{"active":[[1,2]],"queued":[[2,3],[4,5]],"recent":[]}`)
	s.cells[[2]int{1, 2}] = true
	s.recent = append(s.recent, [2]int{1, 2})
	check(`{"active":[],"queued":[[2,3],[4,5]],"recent":[[1,2]]}`)
	s.activity.expires = time.Now()
	check(`{"active":[],"queued":[[4,5]],"recent":[[1,2]]}`)
}
