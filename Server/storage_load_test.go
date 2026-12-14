package main

import (
	"crypto/sha256"
	"database/sql"
	"fmt"
	"os"
	"path/filepath"
	"strconv"
	"sync"
	"sync/atomic"
	"testing"
	"time"
)

// Optional closed database workload. Each synthetic account performs an
// authenticated read, saves a profile and ride credit, then reads its rank.
// Every tenth rider also saves a private 64 KiB synthetic ride attachment.
// This exercises the pool and transaction contention, not socket capacity.
func TestStorageBurst(t *testing.T) {
	raw := os.Getenv("OB_STORAGE_RIDERS")
	if raw == "" || os.Getenv("OPENBALLERN_TEST_POSTGRES") == "" {
		t.Skip("requires disposable PG and OB_STORAGE_RIDERS")
	}
	n, err := strconv.Atoi(raw)
	if err != nil || n < 1 || n > 5000 {
		t.Fatal("choose 1–5000 test accounts")
	}
	db := testStore(t)
	defer db.Close()
	db.files, err = openLocalFiles(filepath.Join(t.TempDir(), "objects"), defaultFileLimit)
	if err != nil {
		t.Fatal(err)
	}
	defer db.files.Close()
	type synthetic struct {
		id     string
		digest [32]byte
	}
	users := make([]synthetic, n)
	tx, err := db.Begin()
	if err != nil {
		t.Fatal(err)
	}
	defer tx.Rollback()
	for i := range users {
		id := randomID(16)
		hash := sha256.Sum256([]byte(id))
		users[i] = synthetic{id, hash}
		if _, err := tx.Exec("INSERT INTO accounts(id,username,name,salt,password_hash) VALUES($1,$2,'test',$3,$4)", id, fmt.Sprintf("rider_%d", i), hash[:16], hash[:]); err != nil {
			t.Fatal(err)
		}
		if _, err := tx.Exec("INSERT INTO sessions(account,digest,expires) VALUES($1,$2,$3)", id, hash[:], time.Now().Unix()+3600); err != nil {
			t.Fatal(err)
		}
	}
	if err := tx.Commit(); err != nil {
		t.Fatal(err)
	}
	run := func(i int) error {
		u := users[i]
		who, err := db.lookup(u.digest, time.Now())
		if err != nil {
			return err
		}
		if who.ID != u.id {
			return fmt.Errorf("incorrect session")
		}
		profile := libraryItem{record: riderProfile{Name: "Test", Weight: 70, Height: 180, FTP: 250, WeeklyMinutes: 90, PreferredWorld: "azure"}}
		if err = db.writeAttachments(t.Context(), u.id, profile, func(tx *sql.Tx, k fileKeys) error { return profile.save(tx, u.id, "profile", "", "v1", k) }); err != nil {
			return fmt.Errorf("profile: %w", err)
		}
		if err = db.save([]credit{{id: u.id, world: "azure", meters: 1000, seconds: 90, rides: 1, best: 30}}); err != nil {
			return fmt.Errorf("ride: %w", err)
		}
		if i%10 == 0 {
			id := "efb6d412-42dc-4581-8091-bc21d03d2e8e"
			item := libraryItem{id: id, fit: make([]byte, 64<<10), record: rideSummary{ID: id, HasFit: true}}
			if err = db.writeAttachments(t.Context(), u.id, item, func(tx *sql.Tx, k fileKeys) error { return item.save(tx, u.id, "rides", "", "v1", k) }); err != nil {
				return fmt.Errorf("attachment: %w", err)
			}
		}
		stats, err := db.stats(who.identity, "azure")
		if err != nil {
			return err
		}
		if stats.Rides != 1 || stats.Meters != 1000 {
			return fmt.Errorf("lost or duplicated credit")
		}
		return nil
	}
	var wg sync.WaitGroup
	var bad atomic.Int64
	started := time.Now()
	for worker := range 32 {
		wg.Go(func() {
			for i := worker; i < n; i += 32 {
				if err := run(i); err != nil && bad.Add(1) <= 3 {
					t.Errorf("worker: %v", err)
				}
			}
		})
	}
	wg.Wait()
	t.Logf("%d synthetic riders, 32 workers, %d failures in %v, %d open connections at finish", n, bad.Load(), time.Since(started), db.Stats().OpenConnections)
	if err = db.verifyFiles(t.Context()); err != nil {
		t.Fatal(err)
	}
}

// Concurrent editors starting at the same version must agree on one winner.
func TestConcurrentProfileEdits(t *testing.T) {
	db := testStore(t)
	defer db.Close()
	id := randomID(16)
	user := fixtureAccount(identity{ID: id, Name: "Initial"}, "initial")
	if _, err := db.issue(user, true, time.Now()); err != nil {
		t.Fatal(err)
	}
	const writers = 20
	start := make(chan struct{})
	results := make(chan error, writers)
	for i := range writers {
		go func() {
			<-start
			version := fmt.Sprintf("v%d", i)
			item := libraryItem{record: riderProfile{Name: version, Weight: 70, Height: 180, FTP: 250, WeeklyMinutes: 90, PreferredWorld: "azure"}}
			results <- db.writeAttachments(t.Context(), id, item, func(tx *sql.Tx, keys fileKeys) error {
				return item.save(tx, id, "profile", "", version, keys)
			})
		}()
	}
	close(start)
	successes := 0
	for range writers {
		switch err := <-results; err {
		case nil:
			successes++
		case staleItem:
		default:
			t.Error(err)
		}
	}
	if successes != 1 {
		t.Fatalf("got %d successful edits, want 1", successes)
	}
	var name, version string
	if err := db.QueryRow("SELECT a.name,c.version FROM accounts a JOIN companion c ON c.account=a.id WHERE a.id=$1 AND c.kind='profile'", id).Scan(&name, &version); err != nil || name != version {
		t.Fatalf("public name and profile revision disagree: %q, %q, %v", name, version, err)
	}
}
