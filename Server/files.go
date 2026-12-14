package main

import (
	"bytes"
	"context"
	"crypto/sha256"
	"database/sql"
	"encoding/hex"
	"encoding/json"
	"errors"
	"fmt"
	"io/fs"
	"log"
	"strings"
	"sync"
	"time"
)

const (
	defaultFileLimit int64 = 16 << 30
	maxStoredBytes         = 12 << 20 // A normalized GPX can be larger than its original upload.
	orphanGrace            = 24 * time.Hour
)

var (
	errObject     = errors.New("private attachment unavailable or corrupt")
	fileStoreFull = problem{507, "The server's file storage is full. Try again later."}
)

// Keys are opaque and immutable. A future remote adapter must provide
// create-only publication and return fs.ErrNotExist for absent keys.
type objectStore interface {
	Put(context.Context, string, []byte) error
	Get(context.Context, string) ([]byte, error)
	Delete(context.Context, string) error
	Walk(context.Context, func(string, int64) error) error
	Close() error
}

type privateFiles struct {
	objects     objectStore
	mu          sync.Mutex // publication through DB commit, accounting, and GC
	limit, used int64
	orphans     map[string]time.Time
}

func (f *privateFiles) Close() error {
	f.mu.Lock()
	defer f.mu.Unlock()
	return f.objects.Close()
}

func (f *privateFiles) recount() error {
	var size int64
	if err := f.objects.Walk(context.Background(), func(_ string, n int64) error {
		size += n
		return nil
	}); err != nil {
		return err
	}
	f.used = size
	return nil
}

func ensureCompanionColumns(db *sql.DB) error {
	for _, column := range []string{"gpx_key", "fit_key", "csv_key"} {
		var exists bool
		if err := db.QueryRow("SELECT EXISTS(SELECT 1 FROM pragma_table_info('companion') WHERE name=$1)", column).Scan(&exists); err != nil {
			return err
		}
		if !exists {
			if _, err := db.Exec("ALTER TABLE companion ADD COLUMN " + column + " TEXT"); err != nil {
				return err
			}
		}
	}
	return nil
}

// Domain separation prevents swapping files across riders, activities or
// formats. No account identifier or client filename appears in a path.
func objectKey(account, id, format string, data []byte) string {
	h := sha256.New()
	fmt.Fprintf(h, "openballern/v1\x00%s\x00%s\x00%s\x00", account, strings.ToLower(id), format)
	h.Write(data)
	digest := hex.EncodeToString(h.Sum(nil))
	return "v1/" + digest[:2] + "/" + digest
}

func validObjectKey(key string) bool {
	if len(key) != 70 || !strings.HasPrefix(key, "v1/") || key[5] != '/' || key[3:5] != key[6:8] {
		return false
	}
	for _, c := range key[6:] {
		if !(c >= '0' && c <= '9' || c >= 'a' && c <= 'f') {
			return false
		}
	}
	return true
}

type fileKeys struct{ gpx, fit, csv string }

func (s *store) readAttachment(ctx context.Context, account, id, format, key string, inline []byte) ([]byte, error) {
	if key == "" {
		return inline, nil
	}
	if s.files == nil || !validObjectKey(key) || len(inline) > 0 {
		return nil, errObject
	}
	data, err := s.files.objects.Get(ctx, key)
	if err != nil || len(data) == 0 || len(data) > maxStoredBytes || objectKey(account, id, format, data) != key {
		return nil, errObject
	}
	return data, nil
}

// Publish before SQL so retries never repeat external writes. Holding mu
// through the commit prevents GC or another writer from racing the decision.
// A callback error means the transaction rolled back. Ambiguous commit errors
// leave objects for the ordinary reachability check instead.
func (s *store) writeAttachments(ctx context.Context, account string, item libraryItem, save func(*sql.Tx, fileKeys) error) error {
	f := s.files
	if f == nil || item.byteCount() == 0 {
		return s.libraryTransaction(account, func(tx *sql.Tx) error { return save(tx, fileKeys{}) })
	}
	f.mu.Lock()
	defer f.mu.Unlock()
	added := map[string]int64{}
	var keys fileKeys
	possiblyCommitted := false
	defer func() {
		if possiblyCommitted {
			return
		}
		for key, size := range added {
			// A repeat upload can repair a previously missing object. Never
			// discard it on a duplicate-row error if a reference exists.
			var referenced bool
			err := s.QueryRow(`SELECT EXISTS(SELECT 1 FROM companion WHERE gpx_key=$1 OR fit_key=$2 OR csv_key=$3)`, key, key, key).Scan(&referenced)
			if err == nil && !referenced && f.objects.Delete(context.Background(), key) == nil {
				f.used -= size
			}
		}
	}()
	for _, file := range []struct {
		format string
		data   []byte
		key    *string
	}{{"gpx", []byte(item.gpx), &keys.gpx}, {"fit", item.fit, &keys.fit}, {"csv", []byte(item.csv), &keys.csv}} {
		if len(file.data) == 0 {
			continue
		}
		key := objectKey(account, item.id, file.format, file.data)
		*file.key = key
		existing, err := f.objects.Get(ctx, key)
		switch {
		case err == nil:
			if !bytes.Equal(existing, file.data) {
				return errObject
			}
		case !errors.Is(err, fs.ErrNotExist):
			return err
		default:
			size := int64(len(file.data))
			if size > f.limit-f.used {
				return fileStoreFull
			}
			// Reserve the full amount before creating even a temporary file.
			f.used += size
			if err := f.objects.Put(ctx, key, file.data); err != nil {
				// An I/O error can leave a published object or a staging file.
				// Stop further uploads if we cannot establish actual usage.
				if scanErr := f.recount(); scanErr != nil {
					f.used = f.limit
				}
				return err
			}
			added[key] = size
		}
		// Re-adding an item starts a new backup grace period on deletion.
		delete(f.orphans, key)
	}
	return s.libraryTransaction(account, func(tx *sql.Tx) error {
		if err := ctx.Err(); err != nil {
			return err
		}
		err := save(tx, keys)
		if err == nil {
			possiblyCommitted = true
		}
		return err
	})
}

func (item libraryItem) byteCount() int { return len(item.gpx) + len(item.csv) + len(item.fit) }

// Migrate one committed record at a time. Interrupted copies are reusable,
// and data in the source SQLite database is never changed by a PG import.
func (s *store) backfillFiles(ctx context.Context) error {
	if s.files == nil {
		return errors.New("backfill requires a file store")
	}
	var row int64
	for {
		var owner, version string
		var item libraryItem
		var size int
		err := s.QueryRowContext(ctx, `SELECT rowid,account,id,version,file_bytes,coalesce(gpx,''),fit,coalesce(csv,'') FROM companion
			WHERE rowid>$1 AND file_bytes>0 AND gpx_key IS NULL AND fit_key IS NULL AND csv_key IS NULL
			ORDER BY rowid LIMIT 1`, row).Scan(&row, &owner, &item.id, &version, &size, &item.gpx, &item.fit, &item.csv)
		if errors.Is(err, sql.ErrNoRows) {
			return nil
		}
		if err != nil {
			return err
		}
		if size != item.byteCount() || size > maxStoredBytes {
			return errObject
		}
		err = s.writeAttachments(ctx, owner, item, func(tx *sql.Tx, keys fileKeys) error {
			res, err := tx.Exec(`UPDATE companion SET gpx=NULL,fit=NULL,csv=NULL,
				gpx_key=NULLIF($1,''),fit_key=NULLIF($2,''),csv_key=NULLIF($3,'')
				WHERE rowid=$4 AND version=$5 AND gpx_key IS NULL AND fit_key IS NULL AND csv_key IS NULL`,
				keys.gpx, keys.fit, keys.csv, row, version)
			if err != nil {
				return err
			}
			if n, _ := res.RowsAffected(); n != 1 {
				return staleItem
			}
			return nil
		})
		if err != nil {
			return err
		}
	}
}

// Check a consistent reference query and hash each object before accepting
// a migration or a restored backup. Include metadata flags in the check.
func (s *store) verifyFiles(ctx context.Context) error {
	if s.files == nil {
		return errors.New("verification requires a file store")
	}
	s.files.mu.Lock()
	defer s.files.mu.Unlock()
	rows, err := s.QueryContext(ctx, `SELECT account,kind,id,file_bytes,record,coalesce(gpx_key,''),coalesce(fit_key,''),coalesce(csv_key,''),
		coalesce(octet_length(gpx),0)+coalesce(octet_length(fit),0)+coalesce(octet_length(csv),0)
		FROM companion WHERE kind IN ('routes','rides') OR file_bytes<>0 OR gpx_key IS NOT NULL OR fit_key IS NOT NULL OR csv_key IS NOT NULL`)
	if err != nil {
		return err
	}
	defer rows.Close()
	for rows.Next() {
		var owner, kind, id string
		var record []byte
		var keys fileKeys
		var size, inline int
		if err := rows.Scan(&owner, &kind, &id, &size, &record, &keys.gpx, &keys.fit, &keys.csv, &inline); err != nil {
			return err
		}
		var ride rideSummary
		if inline != 0 || kind != "rides" && kind != "routes" || (keys.gpx != "") != (kind == "routes") ||
			kind == "rides" && json.Unmarshal(record, &ride) != nil || (keys.fit != "") != ride.HasFit || (keys.csv != "") != ride.HasCsv {
			return errObject
		}
		for format, key := range map[string]string{"gpx": keys.gpx, "fit": keys.fit, "csv": keys.csv} {
			if key == "" {
				continue
			}
			data, err := s.readAttachment(ctx, owner, id, format, key, nil)
			if err != nil {
				return err
			}
			size -= len(data)
		}
		if size != 0 {
			return errObject
		}
	}
	return rows.Err()
}

func (s *store) collectFiles(ctx context.Context) {
	if s.files == nil {
		return
	}
	ticker := time.NewTicker(time.Hour)
	defer ticker.Stop()
	for {
		if err := s.sweepFiles(ctx, time.Now()); err != nil && ctx.Err() == nil {
			log.Print("Private file cleanup failed. Retaining uncollected files.")
		}
		select {
		case <-ctx.Done():
			return
		case <-ticker.C:
		}
	}
}

// Back up the DB first, then its immutable files within orphanGrace. Track
// time since first observed unreferenced, never creation time. A restart
// extends retention. Unreferenced data still counts against the hard cap.
func (s *store) sweepFiles(ctx context.Context, now time.Time) error {
	f := s.files
	f.mu.Lock()
	defer f.mu.Unlock()
	rows, err := s.QueryContext(ctx, `SELECT coalesce(gpx_key,''),coalesce(fit_key,''),coalesce(csv_key,'')
		FROM companion WHERE gpx_key IS NOT NULL OR fit_key IS NOT NULL OR csv_key IS NOT NULL`)
	if err != nil {
		return err
	}
	defer rows.Close()
	live := map[string]bool{}
	for rows.Next() {
		var keys fileKeys
		if err := rows.Scan(&keys.gpx, &keys.fit, &keys.csv); err != nil {
			return err
		}
		for _, key := range []string{keys.gpx, keys.fit, keys.csv} {
			if key == "" {
				continue
			}
			if !validObjectKey(key) {
				return errObject
			}
			live[key] = true
			delete(f.orphans, key)
		}
	}
	if err := rows.Err(); err != nil {
		return err
	}
	return f.objects.Walk(ctx, func(key string, size int64) error {
		if live[key] {
			return nil
		}
		since, seen := f.orphans[key]
		if !seen {
			f.orphans[key] = now
		} else if now.Sub(since) >= orphanGrace {
			if err := f.objects.Delete(ctx, key); err != nil {
				return err
			}
			f.used -= size
			delete(f.orphans, key)
		}
		return nil
	})
}
