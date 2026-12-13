package main

import (
	"bytes"
	"crypto/hmac"
	"crypto/rand"
	"crypto/sha256"
	"database/sql"
	"errors"
	"fmt"
	"log"
	"math/big"
	"net/http"
	"time"
)

// Keep pending registrations out of accounts and friend lookups. A verification
// link survives a restart. Short codes also require this process's random key.
const verificationSchema = `
CREATE TABLE IF NOT EXISTS auth_challenges (
 digest BLOB PRIMARY KEY, email TEXT NOT NULL, action TEXT NOT NULL,
 created INTEGER NOT NULL, expires INTEGER NOT NULL, code_hash BLOB NOT NULL,
 attempts INTEGER NOT NULL DEFAULT 0,
 owner TEXT NOT NULL, username TEXT NOT NULL, name TEXT NOT NULL,
 salt BLOB, password_hash BLOB, session BLOB REFERENCES sessions(digest) ON DELETE CASCADE
);
CREATE INDEX IF NOT EXISTS auth_email ON auth_challenges(email,action);
CREATE INDEX IF NOT EXISTS auth_expiry ON auth_challenges(expires);
`

type challenge struct {
	accountRecord
	action          string
	digest, session []byte
}

type confirmation struct {
	Email    string `json:"email"`
	Token    string `json:"token"`
	Code     string `json:"code"`
	Password string `json:"password"`
}

var errCode = errors.New("Invalid or expired link or code. Request a new one.")

func verificationRequired(w http.ResponseWriter, email string) {
	reply(w, 202, map[string]any{"verificationRequired": true, "email": email})
}

func (a *app) beginVerification(w http.ResponseWriter, r *http.Request, c challenge) {
	var exists bool
	if err := a.db.QueryRow(`SELECT EXISTS(SELECT 1 FROM account_emails WHERE email=$1 OR account=$2)
		OR EXISTS(SELECT 1 FROM accounts WHERE username=$3 AND id<>$4)`, c.email, c.ID, c.username, c.ID).Scan(&exists); err != nil {
		unavailable(w)
		return
	}
	if exists {
		fail(w, 409, "That username or email is already in use.")
		return
	}
	if a.sendCode == nil {
		if a.trustProxy || !localAddress(r) {
			fail(w, 503, "Email confirmation is unavailable on this server.")
			return
		}
		a.confirmRegistration(w, r, c, "")
		return
	}
	if !a.emailBudget(w, r, c.email) {
		return
	}
	defer func() { <-a.mailWorkers }()
	if !a.deliver(c, false) {
		fail(w, 503, "Unable to send email. Please try again later.")
		return
	}
	verificationRequired(w, c.email)
}

func (a *app) emailBudget(w http.ResponseWriter, r *http.Request, email string) bool {
	if !a.allow(w, "mail:"+a.source(r), 8, 1.0/60) || !a.allow(w, "mail-to:"+email, 3, 1.0/180) {
		return false
	}
	select {
	case a.mailWorkers <- struct{}{}:
		return true
	default:
		fail(w, 429, "Email is busy. Please try again shortly.")
		return false
	}
}

func (a *app) codeDigest(digest []byte, code string) []byte {
	mac := hmac.New(sha256.New, a.codeKey[:])
	mac.Write(digest)
	mac.Write([]byte(code))
	return mac.Sum(nil)
}

func (a *app) deliver(c challenge, resend bool) bool {
	token := randomID(32)
	digest := sha256.Sum256([]byte(token))
	n, err := rand.Int(rand.Reader, big.NewInt(1000000))
	if err != nil {
		return false
	}
	code := fmt.Sprintf("%06d", n)
	now := time.Now()
	ttl := 24 * time.Hour
	if c.action == "reset" {
		ttl = time.Hour
	}
	err = a.db.transaction(func(tx *sql.Tx) error {
		if resend {
			// Do not resurrect a request consumed while /resend was in flight.
			if err := validChallenge(tx, c.digest); err != nil {
				return err
			}
		} else {
			if _, err := tx.Exec("DELETE FROM auth_challenges WHERE email=$1 AND action=$2", c.email, c.action); err != nil {
				return err
			}
		}
		_, err := tx.Exec(`INSERT INTO auth_challenges(digest,email,action,created,expires,code_hash,owner,username,name,salt,password_hash,session)
			VALUES ($1,$2,$3,$4,$5,$6,$7,$8,$9,$10,$11,$12)`, digest[:], c.email, c.action, now.Unix(), now.Add(ttl).Unix(), a.codeDigest(digest[:], code), c.ID, c.username, c.Name, c.salt, c.hash, c.session)
		return err
	})
	if err != nil {
		return false
	}
	if err = a.sendCode(c.email, c.action, token, code); err != nil {
		log.Print("Account email delivery failed")
		a.db.Exec("DELETE FROM auth_challenges WHERE digest=$1", digest[:])
		return false
	}
	return true
}

func (a *app) requestCode(w http.ResponseWriter, r *http.Request) {
	var req struct {
		Email string `json:"email"`
	}
	if !decode(w, r, &req) {
		return
	}
	email := normalizeEmail(req.Email)
	if email == "" {
		fail(w, 400, "Enter a valid email address.")
		return
	}
	if a.sendCode == nil {
		fail(w, 503, "Email is unavailable on this server.")
		return
	}
	if !a.emailBudget(w, r, email) {
		return
	}
	// Use a uniform response for unknown addresses, including SMTP latency.
	resend := r.URL.Path == "/v1/resend"
	a.mailWG.Add(1)
	go func() {
		defer a.mailWG.Done()
		defer func() { <-a.mailWorkers }()
		c := challenge{action: "reset"}
		c.email = email
		var err error
		if resend {
			err = a.db.QueryRow(`SELECT digest,action,owner,username,name,salt,password_hash,session
				FROM auth_challenges WHERE email=$1 AND action<>'reset' AND expires>$2 ORDER BY rowid DESC LIMIT 1`,
				email, time.Now().Unix()).Scan(&c.digest, &c.action, &c.ID, &c.username, &c.Name, &c.salt, &c.hash, &c.session)
		} else {
			err = a.db.QueryRow("SELECT account FROM account_emails WHERE email=$1", email).Scan(&c.ID)
		}
		if err == nil {
			a.deliver(c, resend)
		}
	}()
	reply(w, 200, map[string]bool{"ok": true})
}

func (a *app) findChallenge(w http.ResponseWriter, r *http.Request, req confirmation, reset bool) (challenge, bool) {
	var c challenge
	const query = `SELECT digest,email,action,owner,username,name,salt,password_hash,session,code_hash
		FROM auth_challenges WHERE (action='reset')=$1 AND expires>$2 AND `
	var row *sql.Row
	var codeHash []byte
	now := time.Now().Unix()
	if len(req.Token) == 43 && req.Code == "" && req.Email == "" {
		digest := sha256.Sum256([]byte(req.Token))
		row = a.db.QueryRow(query+"digest=$3", reset, now, digest[:])
	} else if email := normalizeEmail(req.Email); email != "" && len(req.Code) == 6 && req.Token == "" {
		if !a.allow(w, "code:"+email, 8, 1.0/60) {
			return c, false
		}
		row = a.db.QueryRow(query+`email=$3 AND created>$4 ORDER BY rowid DESC LIMIT 1`, reset, now, email, now-900)
	} else {
		fail(w, 400, errCode.Error())
		return c, false
	}
	err := row.Scan(&c.digest, &c.email, &c.action, &c.ID, &c.username, &c.Name, &c.salt, &c.hash, &c.session, &codeHash)
	// Reserve an attempt before comparing either the code or the password.
	// A confirmation link and its corresponding code share this budget.
	if err == nil && (req.Code != "" || !reset) {
		res, updateErr := a.db.Exec("UPDATE auth_challenges SET attempts=attempts+1 WHERE digest=$1 AND attempts<5", c.digest)
		if updateErr != nil {
			unavailable(w)
			return c, false
		}
		if n, _ := res.RowsAffected(); n != 1 || (req.Code != "" && !hmac.Equal(codeHash, a.codeDigest(c.digest, req.Code))) {
			err = errCode
		}
	}
	if err != nil {
		if errors.Is(err, sql.ErrNoRows) || errors.Is(err, errCode) {
			fail(w, 400, errCode.Error())
		} else {
			unavailable(w)
		}
		return c, false
	}
	return c, true
}

func validChallenge(tx *sql.Tx, digest []byte) error {
	var ok bool
	err := tx.QueryRow("SELECT EXISTS(SELECT 1 FROM auth_challenges WHERE digest=$1 AND expires>$2)", digest, time.Now().Unix()).Scan(&ok)
	if err != nil {
		return err
	}
	if !ok {
		return errCode
	}
	return nil
}

// Check and consume in the same transaction as the account change.
func (c challenge) consume(tx *sql.Tx) error {
	if c.digest != nil {
		if err := validChallenge(tx, c.digest); err != nil {
			return err
		}
	}
	_, err := tx.Exec("DELETE FROM auth_challenges WHERE email=$1", c.email)
	return err
}

func (a *app) confirmRegistration(w http.ResponseWriter, r *http.Request, c challenge, password string) {
	if c.action == "link" {
		digest := sha256.Sum256([]byte(sessionToken(r)))
		if !bytes.Equal(c.session, digest[:]) {
			fail(w, 401, "Please finish linking in the original session.")
			return
		}
		// Link challenges refer to the existing rider. Keep their password
		// hash in accounts and read it just before the comparison.
		if err := a.db.QueryRow("SELECT salt,password_hash FROM accounts WHERE id=$1", c.ID).Scan(&c.salt, &c.hash); err != nil {
			unavailable(w)
			return
		}
	}
	// Only direct loopback development without an email provider skips this step.
	if c.digest != nil {
		if !a.allow(w, "confirm:"+c.ID, 8, 1.0/15) || !a.hashSlot(w) {
			return
		}
		matches := c.acceptsPassword(password)
		<-a.workers
		if !matches {
			fail(w, 400, "The password doesn't match this account. Check it and try again.")
			return
		}
	}
	t, err := a.completeRegistration(c)
	a.issueReply(w, r, t, err)
}

func (a *app) completeRegistration(c challenge) (ticket, error) {
	var t ticket
	var revoked [][32]byte
	err := a.db.transaction(func(tx *sql.Tx) error {
		if err := c.consume(tx); err != nil {
			return err
		}
		if c.action == "link" {
			var ok bool
			if err := tx.QueryRow("SELECT EXISTS(SELECT 1 FROM sessions WHERE account=$1 AND digest=$2 AND expires>$3)", c.ID, c.session, time.Now().Unix()).Scan(&ok); err != nil {
				return err
			}
			if !ok {
				return errCredentials
			}
			if err := attachEmail(tx, c.ID, c.email); err != nil {
				return err
			}
			var err error
			revoked, err = revokeSessionsIn(tx, c.ID)
			if err != nil {
				return err
			}
			// issueIn rechecks the verified password hash in this transaction.
			return issueIn(tx, &t, c.accountRecord, false, time.Now())
		}
		return issueIn(tx, &t, c.accountRecord, true, time.Now())
	})
	if err == nil {
		for _, digest := range revoked {
			a.hub.revoke(c.ID, digest)
		}
	}
	return t, err
}

func (a *app) verify(w http.ResponseWriter, r *http.Request) {
	var req confirmation
	if !a.allow(w, "verify:"+a.source(r), 15, 0.2) || !decode(w, r, &req) {
		return
	}
	c, ok := a.findChallenge(w, r, req, false)
	if !ok {
		return
	}
	a.confirmRegistration(w, r, c, req.Password)
}

func (a *app) reset(w http.ResponseWriter, r *http.Request) {
	var req confirmation
	if !a.allow(w, "verify:"+a.source(r), 15, 0.2) || !decode(w, r, &req) || !validPassword(w, req.Password) {
		return
	}
	c, ok := a.findChallenge(w, r, req, true)
	if !ok || !a.hashSlot(w) {
		return
	}
	salt, hash := freshPassword(req.Password)
	<-a.workers
	var revoked [][32]byte
	err := a.db.transaction(func(tx *sql.Tx) error {
		if err := c.consume(tx); err != nil {
			return err
		}
		if _, err := tx.Exec("UPDATE accounts SET salt=$1,password_hash=$2 WHERE id=$3", salt, hash, c.ID); err != nil {
			return err
		}
		var err error
		revoked, err = revokeSessionsIn(tx, c.ID)
		return err
	})
	if err != nil {
		a.issueReply(w, r, ticket{}, err)
		return
	}
	for _, digest := range revoked {
		a.hub.revoke(c.ID, digest)
	}
	reply(w, 200, map[string]bool{"ok": true})
}
