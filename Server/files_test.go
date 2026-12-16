package main

import (
	"bytes"
	"database/sql"
	"encoding/json"
	"errors"
	"io/fs"
	"os"
	"path/filepath"
	"runtime"
	"strings"
	"sync"
	"testing"
	"time"
)

func testFiles(t *testing.T, limit int64) (*privateFiles, string) {
	t.Helper()
	if runtime.GOOS == "windows" {
		t.Skip("the separate object directory requires Unix permissions and locking")
	}
	dir := filepath.Join(t.TempDir(), "objects")
	files, err := openLocalFiles(dir, limit)
	if err != nil {
		t.Fatal(err)
	}
	t.Cleanup(func() { files.Close() })
	return files, dir
}

func TestFilesLocalPrivacyAndLock(t *testing.T) {
	files, dir := testFiles(t, defaultFileLimit)
	if other, err := openLocalFiles(dir, defaultFileLimit); err == nil {
		other.Close()
		t.Fatal("second simultaneous writer")
	}
	obj := files.objects
	ctx := t.Context()
	data := []byte("synthetic track")
	key := objectKey("one", "123", "gpx", data)
	if !validObjectKey(key) || key == objectKey("two", "123", "gpx", data) || key == objectKey("one", "123", "csv", data) {
		t.Fatal("object key not scoped")
	}
	if err := obj.Put(ctx, key, data); err != nil {
		t.Fatal(err)
	}
	if err := obj.Put(ctx, key, []byte("replacement")); !errors.Is(err, fs.ErrExist) {
		t.Fatal("overwritten object", err)
	}
	for _, bad := range []string{"", "..", "/etc/passwd", "v1/00/../tmp", "v1/aa/" + strings.Repeat("/", 64), key[:69] + "."} {
		if _, err := obj.Get(ctx, bad); err == nil {
			t.Fatal("read unsafe key")
		}
		if err := obj.Put(ctx, bad, data); err == nil {
			t.Fatal("wrote unsafe key")
		}
		if err := obj.Delete(ctx, bad); err == nil {
			t.Fatal("deleted unsafe key")
		}
	}
	for _, file := range []string{dir, filepath.Join(dir, "v1"), filepath.Dir(filepath.Join(dir, key)), filepath.Join(dir, key)} {
		st, err := os.Stat(file)
		if err != nil || st.Mode().Perm()&0077 != 0 {
			t.Fatal("permissions", err)
		}
	}
	tmp := filepath.Join(dir, filepath.Dir(key), ".upload-"+randomID(16))
	if err := os.WriteFile(tmp, data, 0600); err != nil {
		t.Fatal(err)
	}
	if err := files.Close(); err != nil {
		t.Fatal(err)
	}
	reopened, err := openLocalFiles(dir, defaultFileLimit)
	if err != nil {
		t.Fatal(err)
	}
	defer reopened.Close()
	if _, err = os.Stat(tmp); !errors.Is(err, os.ErrNotExist) || reopened.used != int64(len(data)) {
		t.Fatal("restart accounting", err, reopened.used)
	}
	loaded, err := reopened.objects.Get(ctx, key)
	if err != nil || !bytes.Equal(loaded, data) {
		t.Fatal("original object changed")
	}
	linked := filepath.Join(dir, filepath.Dir(key), key[6:8]+strings.Repeat("a", 62))
	if err = os.Symlink(filepath.Base(key), linked); err != nil {
		t.Fatal(err)
	}
	if _, err = reopened.objects.Get(ctx, filepath.Dir(key)+"/"+filepath.Base(linked)); err == nil {
		t.Fatal("followed symlink")
	}
}

func fileRide() map[string]any {
	return map[string]any{"id": workoutUUID, "date": time.Now().Unix(), "title": "Fjord", "courseName": "Fjord", "duration": 60,
		"distance": 500.0, "ascent": 12.5, "average": 200, "peak": 300, "input": "Bluetooth",
		"fit": []byte{14, 0x20, 0, 0, 1, 0, 0, 0, '.', 'F', 'I', 'T', 0, 0, 0, 0, 0},
		"csv": rideCSVHeader + "\n1,200,90,,5.50,19.80,-2.00,10,\n"}
}

func TestFilesPrivateExports(t *testing.T) {
	files, dir := testFiles(t, defaultFileLimit)
	f := local(t, func(a *app) { a.db.files = files })
	db := f.app.db
	user, other := f.member(t, "Rider"), f.member(t, "Another")
	upload := fileRide()
	f.api(t, companionPath+"/rides", upload, user.Token, 200, nil)
	f.api(t, companionPath+"/rides", upload, user.Token, 409, nil)
	routeUpload := map[string]string{"name": "Sample", "gpx": testGPX}
	var route savedRoute
	f.api(t, companionPath+"/routes", routeUpload, user.Token, 200, &route)
	var gpx, fit, csv string
	if err := db.QueryRow("SELECT gpx_key FROM companion WHERE kind='routes' AND gpx IS NULL").Scan(&gpx); err != nil {
		t.Fatal(err)
	}
	if err := db.QueryRow("SELECT fit_key,csv_key FROM companion WHERE kind='rides' AND fit IS NULL AND csv IS NULL").Scan(&fit, &csv); err != nil {
		t.Fatal(err)
	}
	library, err := json.Marshal(f.library(t, user))
	if err != nil || bytes.Contains(library, []byte("v1/")) {
		t.Fatal("attachment key in index", err)
	}
	if err = db.verifyFiles(t.Context()); err != nil {
		t.Fatal(err)
	}
	var full savedRoute
	path := "/routes/" + strings.ToUpper(route.ID)
	f.libraryRequest(t, "GET", path, other, 404)
	f.api(t, companionPath+path, nil, user.Token, 200, &full)
	_, clean, err := importGPX("Sample", testGPX)
	if err != nil || full.GPX != clean {
		t.Fatal("normalized geometry missing", err)
	}
	ridePath := "/rides/" + strings.ToUpper(workoutUUID) + "/"
	for format, want := range map[string][]byte{"fit": upload["fit"].([]byte), "csv": []byte(upload["csv"].(string))} {
		f.libraryRequest(t, "GET", ridePath+format, other, 404)
		data, _ := f.libraryRequest(t, "GET", ridePath+format, user, 200)
		if !bytes.Equal(data, want) {
			t.Fatal("changed export", format)
		}
	}
	if _, err := db.readAttachment(t.Context(), other.ID, route.ID, "gpx", gpx, nil); err == nil {
		t.Fatal("accepted file belonging to another account")
	}
	if _, err := db.Exec("UPDATE companion SET fit_key=$1 WHERE kind='rides'", csv); err != nil {
		t.Fatal(err)
	}
	f.libraryRequest(t, "GET", ridePath+"fit", user, 503)
	if err := db.verifyFiles(t.Context()); err == nil {
		t.Fatal("accepted swapped attachments")
	}
	if _, err := db.Exec("UPDATE companion SET fit_key=$1 WHERE kind='rides'", fit); err != nil {
		t.Fatal(err)
	}
	if err := os.WriteFile(filepath.Join(dir, csv), []byte("tampered"), 0600); err != nil {
		t.Fatal(err)
	}
	f.libraryRequest(t, "GET", ridePath+"csv", user, 503)
	if err := db.verifyFiles(t.Context()); err == nil {
		t.Fatal("accepted tampered bytes")
	}
}

func TestFilesBackfillAndRollback(t *testing.T) {
	f := local(t)
	user := f.member(t, "Rider")
	db := f.app.db
	ride := fileRide()
	f.api(t, companionPath+"/rides", ride, user.Token, 200, nil)
	size := int64(len(ride["fit"].([]byte)) + len(ride["csv"].(string)))
	files, _ := testFiles(t, size-1)
	db.files = files
	ctx := t.Context()
	if err := db.verifyFiles(ctx); err == nil {
		t.Fatal("inline bytes still present")
	}
	if err := db.backfillFiles(ctx); !errors.Is(err, fileStoreFull) {
		t.Fatal("expected second file to exceed budget", err)
	}
	if err := files.recount(); err != nil || files.used != 0 {
		t.Fatal("failed partial upload leaked", err, files.used)
	}
	path := "/rides/" + workoutUUID + "/csv"
	data, _ := f.libraryRequest(t, "GET", path, user, 200)
	if string(data) != ride["csv"].(string) {
		t.Fatal("failed backfill damaged inline data")
	}
	files.limit = size
	for range 2 {
		if err := db.backfillFiles(ctx); err != nil {
			t.Fatal(err)
		}
		if err := db.verifyFiles(ctx); err != nil {
			t.Fatal(err)
		}
		if files.used != size {
			t.Fatal("backfill accounting")
		}
	}
	data, _ = f.libraryRequest(t, "GET", path, user, 200)
	if string(data) != ride["csv"].(string) {
		t.Fatal("wrong backfilled content")
	}
	files.limit = defaultFileLimit
	if _, err := db.Exec("UPDATE companion SET file_bytes=$1", 128<<20); err != nil {
		t.Fatal(err)
	}
	ride["id"] = planUUID
	f.api(t, companionPath+"/rides", ride, user.Token, 409, nil)
	if err := files.recount(); err != nil || files.used != size {
		t.Fatal("account quota rollback leaked", err)
	}
}

func TestFilesBackupGraceAndReuse(t *testing.T) {
	upload := map[string]string{"name": "Loop", "gpx": testGPX}
	route, clean, err := importGPX("Loop", testGPX)
	if err != nil {
		t.Fatal(err)
	}
	size := int64(len(clean))
	files, _ := testFiles(t, size)
	f := local(t, func(a *app) { a.db.files = files })
	user, other := f.member(t, "One"), f.member(t, "Two")
	db := f.app.db
	key := objectKey(user.ID, route.ID, "gpx", []byte(clean))
	start := time.Now()
	sweep := func(at time.Duration, expected int64) {
		t.Helper()
		if err := db.sweepFiles(t.Context(), start.Add(at)); err != nil {
			t.Fatal(err)
		}
		if files.used != expected {
			t.Fatalf("usage %d, want %d", files.used, expected)
		}
	}
	add := func() { f.api(t, companionPath+"/routes", upload, user.Token, 200, nil) }
	remove := func() { f.libraryRequest(t, "DELETE", "/routes/"+route.ID, user, 200) }
	add()
	remove()
	sweep(0, size)
	f.api(t, companionPath+"/routes", upload, other.Token, 507, nil)
	add()
	remove()
	sweep(orphanGrace, size)
	sweep(2*orphanGrace-time.Second, size)
	if _, err := files.objects.Get(t.Context(), key); err != nil {
		t.Fatal("backup lost a file", err)
	}
	sweep(2*orphanGrace, 0)
	if _, err := files.objects.Get(t.Context(), key); !errors.Is(err, fs.ErrNotExist) {
		t.Fatal("retained orphan after grace")
	}
	f.api(t, companionPath+"/routes", upload, other.Token, 200, nil)
	sweep(4*orphanGrace, size)
	if err := db.verifyFiles(t.Context()); err != nil {
		t.Fatal(err)
	}
}

func TestFilesConcurrency(t *testing.T) {
	db := testStore(t)
	defer db.Close()
	route, clean, err := importGPX("Loop", testGPX)
	if err != nil {
		t.Fatal(err)
	}
	item := libraryItem{id: route.ID, record: route, gpx: clean}
	size := int64(len(clean))
	files, _ := testFiles(t, size*2)
	db.files = files
	var group sync.WaitGroup
	results := make(chan error, 8)
	for i := range cap(results) {
		id := string(rune('a' + i))
		if _, err := db.issue(fixtureAccount(identity{ID: id, Name: id}, id), true, time.Now()); err != nil {
			t.Fatal(err)
		}
		group.Go(func() {
			results <- db.writeAttachments(t.Context(), id, item, func(tx *sql.Tx, keys fileKeys) error {
				return item.save(tx, id, "routes", "", "v", keys)
			})
		})
	}
	group.Go(func() {
		if err := db.sweepFiles(t.Context(), time.Now()); err != nil {
			t.Error(err)
		}
	})
	group.Wait()
	close(results)
	count := 0
	for err := range results {
		if err == nil {
			count++
		} else if !errors.Is(err, fileStoreFull) {
			t.Fatal(err)
		}
	}
	if count != 2 || files.used != size*2 {
		t.Fatal("overcommitted quota", count, files.used)
	}
	if err := db.verifyFiles(t.Context()); err != nil {
		t.Fatal(err)
	}
}

func TestFilesSQLiteUpgrade(t *testing.T) {
	path := filepath.Join(t.TempDir(), "legacy.db")
	db, err := sql.Open("sqlite", path)
	if err != nil {
		t.Fatal(err)
	}
	if _, err = db.Exec(strings.Replace(companionSchema, " gpx_key TEXT, fit_key TEXT, csv_key TEXT,", "", 1)); err != nil {
		t.Fatal(err)
	}
	if err = db.Close(); err != nil {
		t.Fatal(err)
	}
	for range 2 {
		updated, err := openStore(path)
		if err != nil {
			t.Fatal(err)
		}
		_, err = updated.Exec("SELECT gpx_key,fit_key,csv_key FROM companion")
		updated.Close()
		if err != nil {
			t.Fatal(err)
		}
	}
}
