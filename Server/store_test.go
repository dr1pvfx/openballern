package main

import (
	"os"
	"path/filepath"
	"testing"
)

func TestLocalRoomDatabasePath(t *testing.T) {
	path := filepath.Join(t.TempDir(), "Rides #1 100% + Köln.db")
	for i := 0; i < 2; i++ {
		db, err := openStore(path)
		if err != nil {
			t.Fatal(err)
		}
		if db.files != nil {
			t.Fatal("unexpected external file store")
		}
		var seq int
		var file, schema string
		err = db.QueryRow("PRAGMA database_list").Scan(&seq, &schema, &file)
		db.Close()
		if err != nil {
			t.Fatal(err)
		}
		want, err := os.Stat(path)
		if err != nil {
			t.Fatal(err)
		}
		actual, err := os.Stat(file)
		if err != nil || want.Size() == 0 || !os.SameFile(want, actual) {
			t.Fatalf("SQLite opened %q instead of %q", file, path)
		}
	}
}
