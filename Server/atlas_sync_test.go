package main

import (
	"bytes"
	"compress/flate"
	"crypto/sha256"
	"encoding/binary"
	"fmt"
	"net/http"
	"net/http/httptest"
	"strings"
	"testing"
)

func TestAtlasSync(t *testing.T) {
	root := t.TempDir()
	token := strings.Repeat("a", 64)
	key := sha256.Sum256([]byte(token))
	s, err := openAtlas(root, key)
	if err != nil {
		t.Fatal(err)
	}
	makeTile := func(x int, atg bool) []byte {
		b := new(bytes.Buffer)
		w, _ := flate.NewWriter(b, 6)
		body := fmt.Sprintf(`{"version":1,"tile":{"version":1,"x":%d,"y":2,"style":"game","heights":[%s0]},"ground":"private"}`, x, strings.Repeat("0,", 4224))
		if atg {
			w.Write([]byte("ATG2"))
			binary.Write(w, binary.LittleEndian, uint32(len(body)))
			body = strings.Replace(body, "[0,", "[\x01,", 1) + "\x00"
		}
		w.Write([]byte(body))
		w.Close()
		return b.Bytes()
	}
	push := func(key string, b []byte, want int) {
		t.Helper()
		r := httptest.NewRequest("POST", "/v1/atlas-sync", bytes.NewReader(b))
		r.Header.Set("Authorization", "Bearer "+key)
		r.Header.Set("X-Atlas-SHA256", fmt.Sprintf("%x", sha256.Sum256(b)))
		w := httptest.NewRecorder()
		s.receive(w, r)
		if w.Code != want {
			t.Fatalf("status %d expected %d", w.Code, want)
		}
	}
	coverage := func(tag string, status int, want string) string {
		t.Helper()
		r := httptest.NewRequest(http.MethodGet, "/v1/atlas-coverage", nil)
		r.Header.Set("If-None-Match", tag)
		w := httptest.NewRecorder()
		s.coverage(w, r)
		if w.Code != status || w.Body.String() != want {
			t.Fatalf("unexpected coverage %d %q", w.Code, w.Body.String())
		}
		return w.Header().Get("ETag")
	}
	b := makeTile(4, true)
	push("wrong", b, 401)
	push(token, []byte("broken"), 400)
	push(token, makeTile(16384, false), 400)
	push(token, append(b, 0), 400)
	empty := coverage("", 200, "[]")
	push(token, b, 201)
	push(token, b, 200)
	push(token, makeTile(4, false), 409)
	tag := coverage(empty, 200, "[[4,2]]")
	coverage(tag, 304, "")
	push(token, makeTile(3, false), 201)
	s, err = openAtlas(root, key)
	if err != nil {
		t.Fatal(err)
	}
	coverage(tag, 200, "[[3,2],[4,2]]")
	s.size = atlasMaxBytes
	push(token, makeTile(6, true), 507)
}
