package main

import (
	"bytes"
	"crypto/sha256"
	"net/http"
	"net/http/httptest"
	"os"
	"path/filepath"
	"testing"
	"time"
)

func TestMaintenanceGate(t *testing.T) {
	marker := filepath.Join(t.TempDir(), "pause")
	h := maintenanceGate(http.HandlerFunc(func(w http.ResponseWriter, _ *http.Request) { w.WriteHeader(204) }), marker)
	check := func(method, path string, expected int) {
		t.Helper()
		w := httptest.NewRecorder()
		h.ServeHTTP(w, httptest.NewRequest(method, path, nil))
		if w.Code != expected {
			t.Fatalf("%s %s: %d", method, path, w.Code)
		}
	}
	if err := os.WriteFile(marker, nil, 0600); err != nil {
		t.Fatal(err)
	}
	check("GET", "/health", 204)
	check("POST", "/v1/register", 503)
	check("DELETE", "/v1/companion/routes/test", 503)
	check("GET", "/v1/ride?world=azure", 503)
	if err := os.Remove(marker); err != nil {
		t.Fatal(err)
	}
	check("POST", "/v1/register", 204)
}

func TestImportPostgres(t *testing.T) {
	if os.Getenv("OPENBALLERN_TEST_POSTGRES") == "" {
		t.Skip("requires disposable PostgreSQL")
	}
	dst := testStore(t)
	defer dst.Close()
	ctx := t.Context()
	path := filepath.Join(t.TempDir(), "original.sqlite")
	if _, err := importSQLite(ctx, dst, path); err == nil {
		t.Fatal("missing source was accepted")
	}
	src, err := openStore(path)
	if err != nil {
		t.Fatal(err)
	}
	defer src.Close()
	// Include each table, opaque bytes, case-sensitive identifiers, mixed-case
	// file keys, fractional rankings and a session that must survive cutover.
	_, err = src.Exec(`
 INSERT INTO accounts VALUES('A','alpha','Müller',x'00FF',x'FB22',40.75,3.8,90.23,1,1),('z','beta','Other',x'0100',x'FF00',0,0,0,0,0);
 INSERT INTO account_emails VALUES('A','alpha@example.org');
 INSERT INTO clubs VALUES('team','Club','A');
 INSERT INTO club_members VALUES('team','A');
 INSERT INTO calendar_feeds VALUES('A',x'FF00');
 INSERT INTO map_tiles(id,style,x,y,digest,tile,uploader) VALUES(23,'game',1,2,x'0001',x'7B7D','A');
 DROP TABLE hardware_support_tickets;
 INSERT INTO sprints VALUES('A','azure',12.46);
 INSERT INTO friendships VALUES('A','z','A',1);
 INSERT INTO planned VALUES('event','XYZ','A',2000000000,'Test','azure','',1);
 INSERT INTO invitations VALUES('event','z','going');
 INSERT INTO auth_challenges(digest,email,action,created,expires,code_hash,owner,username,name)
 VALUES(x'FF00','alpha@example.org','reset',12,20,x'FF00','A','','');
 INSERT INTO companion(account,kind,id,version,record,file_bytes,fit,csv) VALUES('A','rides','AaBb','v2','{"hasFit":true,"hasCsv":true}',6,x'00FF01','csv');
 INSERT INTO companion(account,kind,id,version,record,file_bytes,gpx) VALUES('A','routes','B2','v1','{}',6,'<gpx/>');
 `)
	if err != nil {
		t.Fatal(err)
	}
	digest := sha256.Sum256([]byte("test-session"))
	if _, err = src.Exec("INSERT INTO sessions VALUES($1,'A',$2)", digest[:], time.Now().Unix()+3600); err != nil {
		t.Fatal(err)
	}
	if n, err := importSQLite(ctx, dst, path); err != nil || n != 15 {
		t.Fatalf("imported %d: %v", n, err)
	}
	if _, err = importSQLite(ctx, dst, path); err == nil {
		t.Fatal("duplicate migration succeeded")
	}
	var oldID, newID int64
	if err := dst.QueryRow("SELECT id FROM map_tiles WHERE uploader='A'").Scan(&oldID); err != nil || oldID != 23 {
		t.Fatal("map review ID changed", err)
	}
	if err := dst.QueryRow("INSERT INTO map_tiles(style,x,y,digest,tile) VALUES('game',3,4,$1,$2) RETURNING id", []byte("new"), []byte("{}")).Scan(&newID); err != nil || newID <= oldID {
		t.Fatal("reused map review ID", err)
	}
	session, err := dst.lookup(digest, time.Now())
	if err != nil || session.ID != "A" || session.Name != "Müller" {
		t.Fatal("session changed", err)
	}
	stats, err := dst.stats(session.identity, "azure")
	if err != nil || stats.Meters != 40.75 || stats.Ascent != 3.8 || stats.Email != "alpha@example.org" {
		t.Fatal("stats changed", err)
	}
	dst.files, err = openLocalFiles(filepath.Join(t.TempDir(), "files"), defaultFileLimit)
	if err != nil {
		t.Fatal(err)
	}
	defer dst.files.Close()
	for i := 0; i < 2; i++ {
		if err := dst.backfillFiles(ctx); err != nil {
			t.Fatal(err)
		}
		if err := dst.verifyFiles(ctx); err != nil {
			t.Fatal(err)
		}
	}
	var key string
	if err := dst.QueryRow("SELECT fit_key FROM companion WHERE id='AaBb' AND fit IS NULL").Scan(&key); err != nil {
		t.Fatal(err)
	}
	got, err := dst.readAttachment(ctx, "A", "aabb", "fit", key, nil)
	if err != nil || !bytes.Equal(got, []byte{0, 255, 1}) {
		t.Fatal("FIT bytes changed", err)
	}
	var old []byte
	if err = src.QueryRow("SELECT fit FROM companion WHERE id='AaBb'").Scan(&old); err != nil || !bytes.Equal(old, got) {
		t.Fatal("SQLite source modified")
	}
}
