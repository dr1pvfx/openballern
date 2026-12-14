package main

import (
	"crypto/rand"
	"database/sql"
	"encoding/hex"
	"errors"
	"net/url"
	"os"
	"path/filepath"
	"sync"
	"testing"
	"time"

	"github.com/jackc/pgx/v5"
)

// Set OPENBALLERN_TEST_POSTGRES to a disposable database URL with CREATE
// privilege to run the HTTP suite against PostgreSQL. Each test gets a fresh
// private schema. A second URL in OPENBALLERN_TEST_POSTGRES_RUNTIME exercises
// the application with DML-only grants after the owner creates the tables.
func testStore(t *testing.T) *store {
	t.Helper()
	dsn := os.Getenv("OPENBALLERN_TEST_POSTGRES")
	if dsn == "" {
		db, err := openStore(filepath.Join(t.TempDir(), "state.db"))
		if err != nil {
			t.Fatal(err)
		}
		return db
	}
	var id [12]byte
	rand.Read(id[:])
	schema := "test_ob_" + hex.EncodeToString(id[:])
	withSchema := func(raw string) string {
		u, err := url.Parse(raw)
		if err != nil || (u.Scheme != "postgres" && u.Scheme != "postgresql") {
			t.Fatal("PostgreSQL tests require a database URL")
		}
		q := u.Query()
		q.Set("search_path", schema)
		u.RawQuery = q.Encode()
		return u.String()
	}
	owner := withSchema(dsn)
	admin, err := postgresPool(owner)
	if err != nil {
		t.Fatal(err)
	}
	t.Cleanup(func() { admin.Close() })
	if _, err = admin.Exec("CREATE SCHEMA " + schema); err != nil {
		t.Fatal(err)
	}
	t.Cleanup(func() {
		if _, err := admin.Exec("DROP SCHEMA " + schema + " CASCADE"); err != nil {
			t.Error(err)
		}
	})
	if err = migratePostgres(owner); err != nil {
		t.Fatal(err)
	}
	runtime := owner
	if raw := os.Getenv("OPENBALLERN_TEST_POSTGRES_RUNTIME"); raw != "" {
		runtime = withSchema(raw)
		cfg, err := pgx.ParseConfig(runtime)
		if err != nil {
			t.Fatal("invalid PostgreSQL runtime URL")
		}
		role := pgx.Identifier{cfg.User}.Sanitize()
		if _, err = admin.Exec("GRANT USAGE ON SCHEMA " + schema + " TO " + role +
			"; GRANT SELECT, INSERT, UPDATE, DELETE ON ALL TABLES IN SCHEMA " + schema + " TO " + role +
			"; GRANT USAGE ON ALL SEQUENCES IN SCHEMA " + schema + " TO " + role); err != nil {
			t.Fatal(err)
		}
	}
	db, err := openPostgres(runtime)
	if err != nil {
		t.Fatal(err)
	}
	return db
}

func TestStoreHealth(t *testing.T) {
	f := local(t)
	f.api(t, "/health", nil, "", 200, nil)
	f.app.hub.storeError.Store(true)
	f.api(t, "/health", nil, "", 503, nil)
	if f.app.db.postgres {
		f.app.hub.storeError.Store(false)
		f.app.db.Close()
		f.api(t, "/health", nil, "", 503, nil)
	}
}

func TestPostgresNoDDL(t *testing.T) {
	if os.Getenv("OPENBALLERN_TEST_POSTGRES") == "" || os.Getenv("OPENBALLERN_TEST_POSTGRES_RUNTIME") == "" {
		t.Skip("requires separate migration and application roles")
	}
	db := testStore(t)
	defer db.Close()
	var allowed bool
	if err := db.QueryRow("SELECT has_schema_privilege(current_schema(), 'CREATE')").Scan(&allowed); err != nil {
		t.Fatal(err)
	}
	if allowed {
		t.Fatal("runtime role can change the test schema")
	}
}

func TestStoreCreditPrecision(t *testing.T) {
	db := testStore(t)
	defer db.Close()
	user := fixtureAccount(identity{ID: randomID(16), Name: "Éva"}, "eva")
	if _, err := db.issue(user, true, time.Now()); err != nil {
		t.Fatal(err)
	}
	const meters, sprint = 1048576.03125, 28.0000001
	if err := db.save([]credit{
		{id: user.ID, world: "azure", meters: meters, seconds: 60.75, best: sprint + 1},
		{id: user.ID, world: "azure", best: sprint},
		{id: user.ID, world: "azure", best: sprint + 2},
	}); err != nil {
		t.Fatal(err)
	}
	stats, err := db.stats(user.identity, "azure")
	if err != nil || stats.Meters != meters || stats.Seconds != 60 {
		t.Fatalf("unexpected precision or rounding: %+v, %v", stats, err)
	}
	board, err := db.leaders("azure")
	if err != nil || len(board["sprint"]) != 1 || board["sprint"][0] != (rank{Name: user.Name, Value: sprint}) {
		t.Fatalf("unexpected sprint rank: %+v, %v", board, err)
	}
}

func TestConcurrentSessionLimit(t *testing.T) {
	db := testStore(t)
	defer db.Close()
	user := fixtureAccount(identity{ID: randomID(16), Name: "Nova"}, "nova")
	now := time.Now()
	for i := 0; i < 8; i++ {
		if _, err := db.issue(user, i == 0, now); err != nil {
			t.Fatal(err)
		}
	}
	var group sync.WaitGroup
	for range 8 {
		group.Go(func() {
			if _, err := db.issue(user, false, now); err != nil {
				t.Error(err)
			}
		})
	}
	group.Wait()
	var active int
	if err := db.QueryRow("SELECT count(*) FROM sessions").Scan(&active); err != nil || active != 8 {
		t.Fatalf("concurrent sessions %d, error %v", active, err)
	}
}

func TestConcurrentCalendarCapacity(t *testing.T) {
	db := testStore(t)
	defer db.Close()
	user := fixtureAccount(identity{ID: randomID(16), Name: "Nova"}, "nova")
	now := time.Now()
	if _, err := db.issue(user, true, now); err != nil {
		t.Fatal(err)
	}
	req := scheduling{Title: "Morning ride", StartsAt: now.Unix() + 600, World: "azure", Band: true}
	create := func(tx *sql.Tx) error { return req.create(tx, user.ID, now.Unix()) }
	for i := 0; i < maxCalendar-1; i++ {
		if err := db.transaction(create); err != nil {
			t.Fatal(err)
		}
	}
	errs := make(chan error, 2)
	for range 2 {
		go func() { errs <- db.transaction(create) }()
	}
	var succeeded int
	for range 2 {
		err := <-errs
		if err == nil {
			succeeded++
			continue
		}
		var p problem
		if !errors.As(err, &p) || p.status != 409 {
			t.Fatalf("expected calendar limit, got %v", err)
		}
	}
	if succeeded != 1 {
		t.Fatalf("%d bookings for the remaining calendar slot", succeeded)
	}
}
