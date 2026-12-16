package main

import (
	"bytes"
	"compress/flate"
	"crypto/sha256"
	"fmt"
	"io"
	"net/http"
	"os"
	"path/filepath"
	"strings"
	"testing"
)

func TestAtlasStream(t *testing.T) {
	root := t.TempDir()
	token := strings.Repeat("c", 64)
	t.Setenv("OPENBALLERN_ATLAS_DIRECTORY", root)
	t.Setenv("OPENBALLERN_ATLAS_WRITER_SHA256", fmt.Sprintf("%x", sha256.Sum256([]byte(token))))
	t.Setenv("OPENBALLERN_ATLAS_STREAM", "")
	private := local(t)
	t.Setenv("OPENBALLERN_ATLAS_STREAM", "1")
	public := local(t)
	const path = "/v1/atlas-tiles/123/456"
	check := func(f *fixture, suffix string, status int, want []byte) {
		t.Helper()
		res, err := f.Client().Get(f.URL + suffix)
		if err != nil {
			t.Fatal(err)
		}
		defer res.Body.Close()
		data, err := io.ReadAll(res.Body)
		if err != nil || res.StatusCode != status {
			t.Fatalf("%s: %v, %d", suffix, err, res.StatusCode)
		}
		if want != nil && (!bytes.Equal(data, want) || res.Header.Get("X-Atlas-SHA256") != fmt.Sprintf("%x", sha256.Sum256(want)) || res.ContentLength != int64(len(want))) {
			t.Fatal("incorrect stream")
		}
		if status == 200 && res.Header.Get("Cache-Control") != "no-store" {
			t.Fatal("location cached")
		}
	}
	check(public, path, 404, nil)
	for _, bad := range []string{"-1/0", "0/16384", "0123/456", "0/classics.json"} {
		check(public, "/v1/atlas-tiles/"+bad, 404, nil)
	}
	var buf bytes.Buffer
	writer, _ := flate.NewWriter(&buf, 6)
	fmt.Fprintf(writer, `{"version":1,"tile":{"version":1,"style":"game","x":123,"y":456,"heights":[%s0]}}`, strings.Repeat("0,", 4224))
	writer.Close()
	data := buf.Bytes()
	req, _ := http.NewRequest("POST", public.URL+"/v1/atlas-sync", bytes.NewReader(data))
	req.Header.Set("Authorization", "Bearer "+token)
	req.Header.Set("X-Atlas-SHA256", fmt.Sprintf("%x", sha256.Sum256(data)))
	result, err := public.Client().Do(req)
	if err != nil {
		t.Fatal(err)
	}
	result.Body.Close()
	if result.StatusCode != 201 {
		t.Fatal(result.StatusCode)
	}
	check(public, path, 200, data)
	check(private, path, 404, nil)
	check(local(t), path, 200, data)
	if err := os.WriteFile(filepath.Join(root, "123", "456.atlas"), []byte("wrong file"), 0600); err != nil {
		t.Fatal(err)
	}
	check(public, path, 503, nil)
}
