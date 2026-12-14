package main

import (
	"cmp"
	"crypto/rand"
	"crypto/subtle"
	"database/sql"
	"errors"
	"net"
	"net/http"
	"net/mail"
	"net/netip"
	"strings"
	"time"
	"unicode/utf8"

	"golang.org/x/crypto/argon2"
)

type credentials struct {
	Username string `json:"username"`
	Password string `json:"password"`
	Name     string `json:"name"`
	Email    string `json:"email"`
}

func normalizeEmail(raw string) string {
	address := strings.ToLower(strings.TrimSpace(raw))
	local, domain, ok := strings.Cut(address, "@")
	if !ok || len(local) > 64 || len(address) > 254 || !strings.Contains(domain, ".") || strings.ContainsAny(address, "\"`[]") {
		return ""
	}
	for i := range len(address) {
		if address[i] < 33 || address[i] > 126 {
			return ""
		}
	}
	for _, label := range strings.Split(domain, ".") {
		if len(label) == 0 || len(label) > 63 || label[0] == '-' || label[len(label)-1] == '-' {
			return ""
		}
		for _, c := range label {
			if !(c >= 'a' && c <= 'z' || c >= '0' && c <= '9' || c == '-') {
				return ""
			}
		}
	}
	parsed, err := mail.ParseAddress(address)
	if err != nil || parsed.Address != address || parsed.Name != "" {
		return ""
	}
	return address
}

func webClient(r *http.Request) bool {
	return r.Header.Get("X-Companion") == "web"
}

func localAddress(r *http.Request) bool {
	host := r.Host
	if name, _, err := net.SplitHostPort(host); err == nil {
		host = name
	}
	ip, _ := netip.ParseAddr(strings.Trim(host, "[]"))
	peer, _ := netip.ParseAddrPort(r.RemoteAddr)
	return peer.Addr().IsLoopback() && (ip.IsLoopback() || host == "localhost") &&
		r.Header.Get("X-Forwarded-For") == "" && r.Header.Get("Forwarded") == "" && r.Header.Get("X-Forwarded-Proto") == ""
}

func cookieName(r *http.Request) string {
	if r.TLS == nil && localAddress(r) {
		return "openballern_dev"
	}
	return "__Host-openballern"
}

func setSession(w http.ResponseWriter, r *http.Request, token string) {
	c := http.Cookie{Name: cookieName(r), Value: token, Path: "/", HttpOnly: true,
		SameSite: http.SameSiteLaxMode, Secure: cookieName(r) == "__Host-openballern", MaxAge: 30 * 24 * 3600}
	if token == "" {
		c.MaxAge = -1
	}
	http.SetCookie(w, &c)
}

func sessionToken(r *http.Request) string {
	if webClient(r) {
		if c, err := r.Cookie(cookieName(r)); err == nil && len(r.Header.Values("Authorization")) == 0 {
			return c.Value
		}
		return ""
	}
	token, ok := strings.CutPrefix(r.Header.Get("Authorization"), "Bearer ")
	if !ok || len(r.Header.Values("Authorization")) != 1 {
		return ""
	}
	return token
}

func (a *app) issueReply(w http.ResponseWriter, r *http.Request, t ticket, err error) {
	switch {
	case errors.Is(err, errTaken):
		fail(w, 409, "That username or email is already in use.")
	case errors.Is(err, errCredentials):
		fail(w, 401, "Please sign in again.")
	case errors.Is(err, errCode):
		fail(w, 400, errCode.Error())
	case err != nil:
		unavailable(w)
	default:
		if len(t.evicted) == 32 {
			a.hub.revoke(t.ID, [32]byte(t.evicted))
		}
		if webClient(r) {
			setSession(w, r, t.Token)
			t.Token = ""
		}
		reply(w, 200, t)
	}
}

// Account hash format v1: Argon2id, random 128-bit salt, 32 MiB, 3 passes,
// one lane, 32-byte output. Bound simultaneous memory use on small hosts.
func passwordHash(password string, salt []byte) []byte {
	return argon2.IDKey([]byte(password), salt, 3, 32*1024, 1, 32)
}

func freshPassword(password string) ([]byte, []byte) {
	salt := make([]byte, 16)
	rand.Read(salt)
	return salt, passwordHash(password, salt)
}

// Existing rider passwords may be as short as eight UTF-8 bytes.
func (user accountRecord) acceptsPassword(password string) bool {
	actual := passwordHash(password, user.salt)
	return subtle.ConstantTimeCompare(actual, user.hash) == 1 && len(password) >= 8 && len(password) <= 128
}

func validPassword(w http.ResponseWriter, password string) bool {
	if utf8.RuneCountInString(password) < 12 || len(password) > 128 {
		fail(w, 400, "Use at least 12 characters and no more than 128 bytes.")
		return false
	}
	return true
}

func (a *app) hashSlot(w http.ResponseWriter) bool {
	select {
	case a.workers <- struct{}{}:
		return true
	default:
		fail(w, 429, "Sign-in busy. Try again shortly.")
		return false
	}
}

func (a *app) account(w http.ResponseWriter, r *http.Request) {
	var c credentials
	if !a.allow(w, "auth:"+a.source(r), 12, 0.2) || !decode(w, r, &c) {
		return
	}
	register := r.URL.Path == "/v1/register"
	username := strings.ToLower(c.Username)
	email := normalizeEmail(c.Email)
	if (register || c.Email != "") && email == "" {
		fail(w, 400, "Enter a valid email address.")
		return
	}
	if (register || email == "") && !usernamePattern.MatchString(c.Username) {
		fail(w, 400, "Use 3–24 letters, numbers or underscores for your username.")
		return
	}
	if !a.allow(w, "user:"+cmp.Or(email, username), 8, 1.0/15) {
		return
	}
	if register {
		name, ok := displayName(c.Name)
		if !ok {
			fail(w, 400, "Choose a display name up to 30 characters without an email address.")
			return
		}
		if !validPassword(w, c.Password) || !a.allow(w, "register:"+a.source(r), 8, 1.0/120) || !a.hashSlot(w) {
			return
		}
		user := accountRecord{identity: identity{ID: randomID(16), Name: name}, username: username, email: email}
		user.salt, user.hash = freshPassword(c.Password)
		<-a.workers // SMTP can take seconds. Leave the hash workers available for sign-ins.
		a.beginVerification(w, r, challenge{accountRecord: user, action: "signup"})
		return
	}

	// Only accounts without an attached address can use the legacy sign-in.
	if !a.hashSlot(w) {
		return
	}
	defer func() { <-a.workers }()
	var user accountRecord
	var err error
	pending := false
	if email == "" {
		err = a.db.QueryRow(`SELECT id,name,username,salt,password_hash FROM accounts
			WHERE username=$1 AND NOT EXISTS (SELECT 1 FROM account_emails WHERE account=id)`, username).
			Scan(&user.ID, &user.Name, &user.username, &user.salt, &user.hash)
	} else {
		user.email = email
		err = a.db.QueryRow(`SELECT id,name,username,salt,password_hash FROM accounts
			JOIN account_emails ON account=id WHERE email=$1`, email).
			Scan(&user.ID, &user.Name, &user.username, &user.salt, &user.hash)
		if errors.Is(err, sql.ErrNoRows) {
			err = a.db.QueryRow(`SELECT salt,password_hash FROM auth_challenges WHERE email=$1 AND action='signup'
				AND expires>$2 ORDER BY rowid DESC LIMIT 1`, email, time.Now().Unix()).Scan(&user.salt, &user.hash)
			pending = err == nil
		}
	}
	if err != nil && !errors.Is(err, sql.ErrNoRows) {
		unavailable(w)
		return
	}
	if err != nil {
		user.salt, user.hash = make([]byte, 16), make([]byte, 32)
	}
	if !user.acceptsPassword(c.Password) || err != nil {
		fail(w, 401, "Incorrect sign-in details.")
		return
	}
	if pending {
		verificationRequired(w, email)
		return
	}
	t, err := a.db.issue(user, false, time.Now())
	a.issueReply(w, r, t, err)
}

func (a *app) linkEmail(w http.ResponseWriter, r *http.Request, s session) {
	var c struct {
		Email string `json:"email"`
	}
	if !decode(w, r, &c) {
		return
	}
	user := accountRecord{identity: s.identity, email: normalizeEmail(c.Email)}
	if user.email == "" {
		fail(w, 400, "Enter a valid email address.")
		return
	}
	if err := a.db.QueryRow("SELECT username FROM accounts WHERE id=$1", s.ID).Scan(&user.username); err != nil {
		unavailable(w)
		return
	}
	a.beginVerification(w, r, challenge{accountRecord: user, action: "link", session: s.digest[:]})
}
