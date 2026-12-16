package main

import (
	"crypto/rand"
	"crypto/sha256"
	"database/sql"
	"encoding/base64"
	"errors"
	"fmt"
	"net/url"
	"os"
	"path/filepath"
	"time"

	_ "modernc.org/sqlite"
)

// The live room loop has no SQL in its tick path. Only aggregate deltas
// cross this boundary. SQLite serializes through one WAL connection.
type store struct {
	*sql.DB
	postgres bool
	files    *privateFiles
}

const schema = `
CREATE TABLE IF NOT EXISTS accounts (
 id TEXT PRIMARY KEY, username TEXT NOT NULL UNIQUE, name TEXT NOT NULL,
 salt BLOB NOT NULL, password_hash BLOB NOT NULL,
 meters REAL NOT NULL DEFAULT 0, ascent REAL NOT NULL DEFAULT 0, seconds REAL NOT NULL DEFAULT 0,
 rides INTEGER NOT NULL DEFAULT 0, wins INTEGER NOT NULL DEFAULT 0
);
CREATE INDEX IF NOT EXISTS distance_order ON accounts(meters DESC,id);
CREATE TABLE IF NOT EXISTS account_emails (
 account TEXT PRIMARY KEY REFERENCES accounts(id) ON DELETE CASCADE,
 email TEXT NOT NULL UNIQUE
);
CREATE TABLE IF NOT EXISTS sessions (
 digest BLOB PRIMARY KEY, account TEXT NOT NULL REFERENCES accounts(id) ON DELETE CASCADE,
 expires INTEGER NOT NULL
);
CREATE INDEX IF NOT EXISTS expiry ON sessions(expires);
CREATE INDEX IF NOT EXISTS account_sessions ON sessions(account, expires DESC);
CREATE TABLE IF NOT EXISTS sprints (
 account TEXT NOT NULL REFERENCES accounts(id) ON DELETE CASCADE,
 world TEXT NOT NULL, best REAL NOT NULL, PRIMARY KEY (account,world)
);
CREATE INDEX IF NOT EXISTS sprint_order ON sprints(world,best,account);
`

func openStore(path string) (*store, error) {
	absolute, err := filepath.Abs(path)
	if err != nil {
		return nil, err
	}
	// SQLite derives WAL permissions from the database file.
	file, err := os.OpenFile(absolute, os.O_CREATE|os.O_RDWR, 0600)
	if err != nil {
		return nil, err
	}
	if err = file.Close(); err != nil {
		return nil, err
	}
	// A SQLite file URI uses forward slashes, with a drive letter in
	// the path (file:///C:/...), never in the authority.
	name := filepath.ToSlash(absolute)
	if len(name) >= 3 && name[1:3] == ":/" {
		name = "/" + name
	}
	u := url.URL{Scheme: "file", Path: name}
	u.RawQuery = "_pragma=busy_timeout(5000)&_pragma=foreign_keys(1)&_pragma=synchronous(NORMAL)"
	db, err := sql.Open("sqlite", u.String())
	if err != nil {
		return nil, err
	}
	db.SetMaxOpenConns(1)
	var mode string
	if err = db.QueryRow("PRAGMA journal_mode=WAL").Scan(&mode); err != nil || mode != "wal" {
		db.Close()
		return nil, fmt.Errorf("sqlite: WAL unavailable (%s): %v", mode, err)
	}
	if _, err = db.Exec(schema + socialSchema + connectionSchema + companionSchema + verificationSchema + clubSchema + shiftingCalibrationSchema + hardwareSupportSchema); err != nil {
		db.Close()
		return nil, err
	}
	if err = ensureCompanionColumns(db); err != nil {
		db.Close()
		return nil, err
	}
	return &store{DB: db}, nil
}

// Keep callbacks replayable. PostgreSQL may abort an overlapping write at
// SERIALIZABLE isolation. Publish effects outside the database after commit.
func (s *store) transaction(fn func(*sql.Tx) error) error {
	if s.postgres {
		return s.postgresTransaction(sql.LevelSerializable, fn)
	}
	tx, err := s.Begin()
	if err != nil {
		return err
	}
	return runTransaction(tx, fn)
}

func runTransaction(tx *sql.Tx, fn func(*sql.Tx) error) error {
	defer tx.Rollback()
	if err := fn(tx); err != nil {
		return err
	}
	return tx.Commit()
}

type identity struct {
	ID    string `json:"id"`
	Name  string `json:"name"`
	Guest bool   `json:"guest"`
}

type session struct {
	identity
	expires time.Time
	digest  [32]byte
}

type ticket struct {
	identity
	Username string `json:"username,omitempty"`
	Email    string `json:"email,omitempty"`
	Token    string `json:"token,omitempty"`
	evicted  []byte
}

func randomID(n int) string {
	b := make([]byte, n)
	rand.Read(b)
	return base64.RawURLEncoding.EncodeToString(b)
}

var errTaken = errors.New("username or email already registered")
var errCredentials = errors.New("account credentials changed")

type accountRecord struct {
	identity
	username, email string
	salt, hash      []byte
}

// Persist a hashed bearer token, never the secret returned to the caller.
func (s *store) issue(user accountRecord, create bool, now time.Time) (ticket, error) {
	var t ticket
	err := s.transaction(func(tx *sql.Tx) error { return issueIn(tx, &t, user, create, now) })
	return t, err
}

func issueIn(tx *sql.Tx, t *ticket, user accountRecord, create bool, now time.Time) error {
	*t = ticket{identity: user.identity, Username: user.username, Email: user.email, Token: randomID(32)}
	digest := sha256.Sum256([]byte(t.Token))
	if create {
		res, err := tx.Exec("INSERT INTO accounts(id,username,name,salt,password_hash) VALUES($1,$2,$3,$4,$5) ON CONFLICT(username) DO NOTHING", user.ID, user.username, user.Name, user.salt, user.hash)
		if err != nil {
			return err
		}
		if n, _ := res.RowsAffected(); n == 0 {
			return errTaken
		}
		if user.email != "" {
			if err := attachEmail(tx, user.ID, user.email); err != nil {
				return err
			}
		}
	} else {
		// A reset or legacy migration may have completed during password hashing.
		var ok bool
		if err := tx.QueryRow(`SELECT EXISTS (SELECT 1 FROM accounts a LEFT JOIN account_emails e ON e.account=a.id
				WHERE a.id=$1 AND a.password_hash=$2 AND coalesce(e.email,'')=$3)`, user.ID, user.hash, user.email).Scan(&ok); err != nil {
			return err
		}
		if !ok {
			return errCredentials
		}
	}
	err := tx.QueryRow("DELETE FROM sessions WHERE account=$1 AND digest NOT IN (SELECT digest FROM sessions WHERE account=$2 ORDER BY expires DESC, rowid DESC LIMIT 7) RETURNING digest", user.ID, user.ID).Scan(&t.evicted)
	if err != nil && !errors.Is(err, sql.ErrNoRows) {
		return err
	}
	_, err = tx.Exec("INSERT INTO sessions(digest,account,expires) VALUES($1,$2,$3)", digest[:], user.ID, now.Add(30*24*time.Hour).Unix())
	return err
}

func attachEmail(tx *sql.Tx, id, email string) error {
	res, err := tx.Exec("INSERT INTO account_emails(account,email) VALUES($1,$2) ON CONFLICT DO NOTHING", id, email)
	if err != nil {
		return err
	}
	if n, _ := res.RowsAffected(); n == 0 {
		return errTaken
	}
	return nil
}

// Disconnect live rides only after the account change commits.
func revokeSessionsIn(tx *sql.Tx, account string) ([][32]byte, error) {
	rows, err := tx.Query("DELETE FROM sessions WHERE account=$1 RETURNING digest", account)
	if err != nil {
		return nil, err
	}
	defer rows.Close()
	var revoked [][32]byte
	for rows.Next() {
		var digest []byte
		if err := rows.Scan(&digest); err != nil {
			return nil, err
		}
		revoked = append(revoked, [32]byte(digest))
	}
	return revoked, rows.Err()
}

func (s *store) lookup(digest [32]byte, now time.Time) (session, error) {
	v := session{digest: digest}
	var expires int64
	err := s.QueryRow(`SELECT a.id,a.name,s.expires FROM sessions s JOIN accounts a ON s.account=a.id WHERE s.digest=$1 AND s.expires>$2`, digest[:], now.Unix()).Scan(&v.ID, &v.Name, &expires)
	v.expires = time.Unix(expires, 0)
	return v, err
}

type stats struct {
	ID           string  `json:"id"`
	Username     string  `json:"username"`
	Email        string  `json:"email"`
	Guest        bool    `json:"guest"`
	Name         string  `json:"name"`
	Meters       float64 `json:"meters"`
	Ascent       float64 `json:"ascent"`
	Seconds      int     `json:"seconds"`
	Rides        int     `json:"rides"`
	Wins         int     `json:"wins"`
	DistanceRank int     `json:"distanceRank"`
	SprintRank   int     `json:"sprintRank"`
}

func (s *store) stats(user identity, world string) (stats, error) {
	v := stats{ID: user.ID, Name: user.Name, Guest: user.Guest}
	if user.Guest {
		return v, nil
	}
	// PostgreSQL rounds on a float-to-integer cast. Report whole elapsed
	// seconds consistently across databases.
	var seconds float64
	err := s.QueryRow(`SELECT a.username,coalesce(e.email,''),a.meters,a.ascent,a.seconds,a.rides,a.wins,
	CASE WHEN a.meters>0 THEN 1+(SELECT count(*) FROM accounts b WHERE b.meters>a.meters) ELSE 0 END,
	CASE WHEN r.best>0 THEN 1+(SELECT count(*) FROM sprints t WHERE t.world=r.world AND t.best<r.best) ELSE 0 END
	FROM accounts a LEFT JOIN account_emails e ON e.account=a.id LEFT JOIN sprints r ON r.account=a.id AND r.world=$1 WHERE a.id=$2`, world, user.ID).
		Scan(&v.Username, &v.Email, &v.Meters, &v.Ascent, &seconds, &v.Rides, &v.Wins, &v.DistanceRank, &v.SprintRank)
	v.Seconds = int(seconds)
	return v, err
}

type rank struct {
	Name  string  `json:"name"`
	Value float64 `json:"value"`
}

func (s *store) leaders(world string) (map[string][]rank, error) {
	results := map[string][]rank{"distance": {}, "sprint": {}}
	rows, err := s.Query(`SELECT * FROM (SELECT 'distance',name,meters FROM accounts WHERE meters>0 ORDER BY meters DESC,id LIMIT 25) d
	UNION ALL SELECT * FROM (SELECT 'sprint',a.name,best FROM sprints r JOIN accounts a ON r.account=a.id WHERE r.world=$1 ORDER BY best,account LIMIT 25) s`, world)
	if err != nil {
		return nil, err
	}
	defer rows.Close()
	for rows.Next() {
		var k string
		var r rank
		if err := rows.Scan(&k, &r.Name, &r.Value); err != nil {
			return nil, err
		}
		results[k] = append(results[k], r)
	}
	return results, rows.Err()
}

type credit struct {
	id, world                     string
	meters, ascent, seconds, best float64
	rides, wins                   int
}

func (s *store) save(batch []credit) error {
	// Every change is an atomic increment or conditional upsert.
	apply := func(tx *sql.Tx) error {
		for _, c := range batch {
			_, err := tx.Exec(`UPDATE accounts SET meters=meters+$1,ascent=ascent+$2,seconds=seconds+$3,rides=rides+$4,wins=wins+$5 WHERE id=$6`, c.meters, c.ascent, c.seconds, c.rides, c.wins, c.id)
			if err != nil {
				return err
			}
			if c.best > 0 {
				_, err = tx.Exec(`INSERT INTO sprints(account,world,best) VALUES($1,$2,$3)
				ON CONFLICT(account,world) DO UPDATE SET best=excluded.best WHERE excluded.best<sprints.best`, c.id, c.world, c.best)
				if err != nil {
					return err
				}
			}
		}
		return nil
	}
	if s.postgres {
		return s.postgresTransaction(sql.LevelReadCommitted, apply)
	}
	return s.transaction(apply)
}
