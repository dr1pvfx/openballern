package main

import (
	"crypto/aes"
	"crypto/cipher"
	"crypto/sha256"
	"database/sql"
	"encoding/base64"
	"encoding/json"
	"errors"
	"net/http"
	"net/url"
	"strings"
	"sync"
	"time"
)

const connectionSchema = `
CREATE TABLE IF NOT EXISTS link_attempts (
 account TEXT NOT NULL REFERENCES accounts(id) ON DELETE CASCADE,
 provider TEXT NOT NULL, session BLOB NOT NULL REFERENCES sessions(digest) ON DELETE CASCADE,
 proof BLOB NOT NULL UNIQUE, expires INTEGER NOT NULL, PRIMARY KEY(account,provider)
);
CREATE INDEX IF NOT EXISTS attempt_expiry ON link_attempts(expires);
CREATE TABLE IF NOT EXISTS connections (
 account TEXT NOT NULL REFERENCES accounts(id) ON DELETE CASCADE,
 provider TEXT NOT NULL, athlete TEXT NOT NULL, credentials BLOB NOT NULL,
 PRIMARY KEY(account,provider), UNIQUE(provider,athlete)
);
CREATE TABLE IF NOT EXISTS upload_receipts (
 account TEXT NOT NULL, provider TEXT NOT NULL, fingerprint BLOB NOT NULL,
 upload TEXT, result TEXT NOT NULL, expires INTEGER NOT NULL,
 FOREIGN KEY(account,provider) REFERENCES connections(account,provider) ON DELETE CASCADE,
 PRIMARY KEY(account,provider,fingerprint), UNIQUE(account,provider,upload)
);
CREATE INDEX IF NOT EXISTS receipt_expiry ON upload_receipts(expires);
`

type connections struct {
	origin    string
	box       cipher.AEAD
	providers []provider
	client    *http.Client
	slots     chan struct{}
	active    sync.Map
}

func newConnections() *connections {
	return &connections{
		providers: []provider{
			{id: "strava", name: "Strava", base: "https://www.strava.com", scope: "activity:write"},
			{id: "intervals", name: "Intervals.icu", base: "https://intervals.icu", scope: "ACTIVITY:WRITE"},
			{id: "ridewithgps", name: "Ride with GPS", base: "https://ridewithgps.com", scope: "user"},
		},
		slots: make(chan struct{}, 4),
		client: &http.Client{Timeout: 12 * time.Second, CheckRedirect: func(*http.Request, []*http.Request) error {
			return http.ErrUseLastResponse
		}},
	}
}

// An optional feature. Never infer the public callback origin from request headers.
func (c *connections) configure(env func(string) string) error {
	configured := false
	for i := range c.providers {
		p := &c.providers[i]
		prefix := "OPENBALLERN_" + strings.ToUpper(p.id)
		p.clientID, p.secret = env(prefix+"_CLIENT_ID"), env(prefix+"_CLIENT_SECRET")
		if (p.clientID == "") != (p.secret == "") {
			return errors.New("set both client ID and secret for " + p.name)
		}
		configured = configured || p.clientID != ""
	}
	if !configured {
		return nil
	}
	u, err := url.Parse(env("OPENBALLERN_ORIGIN"))
	if err != nil || u.Hostname() == "" || u.User != nil || u.RawQuery != "" || u.ForceQuery || u.Fragment != "" ||
		(u.Path != "" && u.Path != "/") || (u.Scheme != "https" && !(u.Scheme == "http" &&
		(u.Hostname() == "localhost" || u.Hostname() == "127.0.0.1" || u.Hostname() == "::1"))) {
		return errors.New("set OPENBALLERN_ORIGIN to the public HTTPS origin")
	}
	c.origin = u.Scheme + "://" + u.Host
	key, err := base64.StdEncoding.DecodeString(env("OPENBALLERN_CONNECTION_KEY"))
	if err != nil || len(key) != 32 {
		return errors.New("set OPENBALLERN_CONNECTION_KEY to 32 random bytes in standard base64")
	}
	block, err := aes.NewCipher(key)
	if err != nil {
		return err
	}
	c.box, err = cipher.NewGCMWithRandomNonce(block)
	return err
}

func (a *app) connectionRoutes() {
	a.HandleFunc("GET /v1/connections", a.auth(a.listConnections))
	a.HandleFunc("POST /v1/connections/{provider}/connect", a.auth(a.useProvider(a.connect)))
	a.HandleFunc("GET /v1/connections/{provider}/callback", a.callback)
	a.HandleFunc("GET /connections/result", connectionResult)
	a.HandleFunc("POST /v1/connections/{provider}/disconnect", a.auth(a.useProvider(a.disconnect)))
	a.HandleFunc("POST /v1/connections/{provider}/rides", a.auth(a.useProvider(a.stravaRides)))
	a.HandleFunc("POST /v1/connections/{provider}/auto-upload", a.auth(a.useProvider(a.setAutoUpload)))
	a.HandleFunc("POST /v1/connections/{provider}/uploads", a.auth(a.useProvider(a.sendRide)))
	a.HandleFunc("GET /v1/connections/{provider}/uploads/{upload}", a.auth(a.useProvider(a.checkRide)))
}

type linkStatus struct {
	ID         string `json:"id"`
	Name       string `json:"name"`
	Available  bool   `json:"available"`
	Connected  bool   `json:"connected"`
	Account    string `json:"account"`
	ReadRides  bool   `json:"readRides,omitempty"`
	ImportOnly bool   `json:"importOnly,omitempty"`
	AutoUpload *bool  `json:"autoUploadWithMap,omitempty"`
}

func (a *app) listConnections(w http.ResponseWriter, _ *http.Request, s session) {
	if s.Guest {
		fail(w, 403, "Sign in to manage connections.")
		return
	}
	var out []linkStatus
	for _, p := range a.links.providers {
		var athlete string
		err := a.db.QueryRow("SELECT athlete FROM connections WHERE account=$1 AND provider=$2", s.ID, p.id).Scan(&athlete)
		if err != nil && !errors.Is(err, sql.ErrNoRows) {
			unavailable(w)
			return
		}
		status := linkStatus{ID: p.id, Name: p.name, Available: p.clientID != "", Connected: athlete != "", Account: athlete}
		if p.id == "strava" && status.Available && status.Connected {
			t, err := a.credentials(s.ID, p)
			if err == nil && t.Athlete == athlete {
				status.ReadRides, status.ImportOnly = t.ReadRides, t.ImportOnly
				if !t.ImportOnly {
					status.AutoUpload = &t.AutoUpload
				}
			}
		}
		out = append(out, status)
	}
	reply(w, 200, map[string]any{"providers": out})
}

// Keep consent with the encrypted grant. A new authorization always starts
// with uploads off, even if the same athlete reconnects. useProvider serializes
// this update with token rotation, disconnects and upload submissions.
func (a *app) setAutoUpload(w http.ResponseWriter, r *http.Request, s session, p provider) {
	var input struct {
		Account    string `json:"account"`
		Enabled    *bool  `json:"enabled"`
		IncludeMap bool   `json:"includeMap"`
	}
	if !decode(w, r, &input) {
		return
	}
	if input.Enabled == nil || p.id != "strava" || (*input.Enabled && !input.IncludeMap) {
		fail(w, 400, "Choose a Strava upload setting.")
		return
	}
	t, err := a.credentials(s.ID, p)
	if err != nil {
		socialReply(w, nil, err)
		return
	}
	if input.Account != t.Athlete {
		fail(w, 409, "Linked account changed. Refresh connections first.")
		return
	}
	if t.ImportOnly {
		fail(w, 403, "Reconnect Strava with upload access.")
		return
	}
	t.AutoUpload = *input.Enabled
	res, err := a.db.Exec("UPDATE connections SET credentials=$1 WHERE account=$2 AND provider=$3 AND athlete=$4",
		a.links.seal(s.ID, p, t), s.ID, p.id, t.Athlete)
	if err != nil {
		unavailable(w)
		return
	}
	if n, err := res.RowsAffected(); err != nil || n != 1 {
		unavailable(w)
		return
	}
	reply(w, 200, map[string]bool{"autoUploadWithMap": t.AutoUpload})
}

func (c *connections) find(id string) (provider, bool) {
	for _, p := range c.providers {
		if p.id == id {
			return p, true
		}
	}
	return provider{}, false
}

// One operation per account and destination, including refresh token rotation.
// Never hold the database connection while waiting for an external service.
func (c *connections) acquire(id, provider string) (func(), bool) {
	key := id + "/" + provider
	select {
	case c.slots <- struct{}{}:
		if _, busy := c.active.LoadOrStore(key, struct{}{}); !busy {
			return func() { c.active.Delete(key); <-c.slots }, true
		}
		<-c.slots
	default:
	}
	return nil, false
}

func (a *app) useProvider(next func(http.ResponseWriter, *http.Request, session, provider)) func(http.ResponseWriter, *http.Request, session) {
	return func(w http.ResponseWriter, r *http.Request, s session) {
		if s.Guest {
			fail(w, 403, "Sign in to manage connections.")
			return
		}
		p, ok := a.links.find(r.PathValue("provider"))
		if !ok {
			fail(w, 404, "Unknown provider.")
			return
		}
		if p.clientID == "" && !strings.HasSuffix(r.URL.Path, "/disconnect") {
			fail(w, 503, "This service is not configured on this server.")
			return
		}
		release, ok := a.links.acquire(s.ID, p.id)
		if !ok {
			fail(w, 429, "A connection is busy. Please wait.")
			return
		}
		defer release()
		_ = http.NewResponseController(w).SetWriteDeadline(time.Now().Add(40 * time.Second))
		next(w, r, s, p)
	}
}

func (c *connections) callbackURL(p provider) string {
	return c.origin + "/v1/connections/" + p.id + "/callback"
}

func (c *connections) cookie(p provider) *http.Cookie {
	secure := strings.HasPrefix(c.origin, "https://")
	name := "openballern-" + p.id
	if secure {
		name = "__Host-" + name
	}
	return &http.Cookie{Name: name, Path: "/", HttpOnly: true, SameSite: http.SameSiteLaxMode, Secure: secure, MaxAge: 600}
}

func (c *connections) matchesHost(r *http.Request) bool {
	u, err := url.Parse(c.origin)
	return err == nil && strings.EqualFold(u.Host, r.Host)
}

func (a *app) connect(w http.ResponseWriter, r *http.Request, s session, p provider) {
	var options struct {
		ReadRides bool `json:"readRides"`
	}
	if !decode(w, r, &options) || !a.allow(w, "link:"+s.ID, 6, 1.0/60) {
		return
	}
	if !a.links.matchesHost(r) {
		fail(w, 400, "Visit the configured website to connect.")
		return
	}
	var exists bool
	if err := a.db.QueryRow("SELECT EXISTS(SELECT 1 FROM connections WHERE account=$1 AND provider=$2)", s.ID, p.id).Scan(&exists); err != nil {
		unavailable(w)
		return
	}
	if exists {
		fail(w, 409, "Disconnect the existing account first.")
		return
	}
	state := randomID(32)
	cookie := a.links.cookie(p)
	cookie.Value = randomID(32)
	proof := sha256.Sum256([]byte(state + cookie.Value))
	_, err := a.db.Exec(`INSERT INTO link_attempts(account,provider,session,proof,expires) VALUES ($1,$2,$3,$4,$5)
		ON CONFLICT(account,provider) DO UPDATE SET session=excluded.session,proof=excluded.proof,expires=excluded.expires`,
		s.ID, p.id, s.digest[:], proof[:], time.Now().Unix()+int64(cookie.MaxAge))
	if err != nil {
		unavailable(w)
		return
	}
	http.SetCookie(w, cookie)
	if p.id == "strava" && options.ReadRides {
		p.scope += ",activity:read"
	}
	reply(w, 200, map[string]string{"url": p.authorize(a.links.callbackURL(p), state, cookie.Value)})
}

func (a *app) callback(w http.ResponseWriter, r *http.Request) {
	if r.Method != "GET" {
		w.WriteHeader(http.StatusMethodNotAllowed)
		return
	}
	if !a.allow(w, "callback:"+a.source(r), 24, 0.5) {
		return
	}
	result := func(value string) { http.Redirect(w, r, "/connections/result?status="+value, http.StatusSeeOther) }
	p, ok := a.links.find(r.PathValue("provider"))
	if !ok || p.clientID == "" || !a.links.matchesHost(r) {
		result("invalid")
		return
	}
	cookie := a.links.cookie(p)
	sent, err := r.Cookie(cookie.Name)
	q, parseErr := url.ParseQuery(r.URL.RawQuery)
	if err != nil || parseErr != nil || len(sent.Value) != 43 || len(q["state"]) != 1 || len(q.Get("state")) != 43 {
		result("invalid")
		return
	}
	proof := sha256.Sum256([]byte(q.Get("state") + sent.Value))
	var account string
	if err := a.db.QueryRow("SELECT account FROM link_attempts WHERE provider=$1 AND proof=$2", p.id, proof[:]).Scan(&account); err != nil {
		result("invalid")
		return
	}
	release, ok := a.links.acquire(account, p.id)
	if !ok {
		result("busy")
		return
	}
	defer release()
	var digest []byte
	err = a.db.QueryRow(`DELETE FROM link_attempts WHERE proof=$1 AND provider=$2 AND expires>$3 RETURNING session`,
		proof[:], p.id, time.Now().Unix()).Scan(&digest)
	if err != nil {
		result("invalid")
		return
	}
	cookie.MaxAge = -1
	http.SetCookie(w, cookie)
	// A rider can decline uploads and still connect to re-ride.
	if p.id == "strava" && !p.permitted(q.Get("scope")) && canReadRides(q.Get("scope")) {
		p.scope = "activity:read"
	}
	if q.Has("error") || len(q["code"]) != 1 || q.Get("code") == "" ||
		(p.id == "strava" && (len(q["scope"]) != 1 || !p.permitted(q.Get("scope")))) {
		result("denied")
		return
	}
	if len(digest) != sha256.Size {
		result("invalid")
		return
	}
	if _, err := a.db.lookup([32]byte(digest), time.Now()); err != nil {
		result("invalid")
		return
	}
	_ = http.NewResponseController(w).SetWriteDeadline(time.Now().Add(18 * time.Second))
	token, err := a.links.exchange(r.Context(), p, q.Get("code"), sent.Value, "")
	if err != nil {
		result("failed")
		return
	}
	if p.id == "strava" {
		token.ImportOnly = p.scope == "activity:read"
		token.ReadRides = canReadRides(q.Get("scope")) && (token.Scope == "" || canReadRides(token.Scope))
	}
	// Logout or session eviction during the exchange also cancels the link.
	sealed := a.links.seal(account, p, token)
	res, err := a.db.Exec(`INSERT INTO connections(account,provider,athlete,credentials)
		SELECT account,$1,$2,$3 FROM sessions WHERE account=$4 AND digest=$5 AND expires>$6 ON CONFLICT DO NOTHING`,
		p.id, token.Athlete, sealed, account, digest, time.Now().Unix())
	if err != nil {
		result("failed")
		return
	}
	if n, _ := res.RowsAffected(); n != 1 {
		result("conflict")
		return
	}
	result("connected")
}

func connectionResult(w http.ResponseWriter, r *http.Request) {
	msg := map[string]string{
		"connected": "Account connected. You can close this tab and return to Connections.",
		"denied":    "Activity access was not granted. Return to Connections to try again.",
		"conflict":  "The account could not be linked. Check for an existing connection and sign in again.",
		"failed":    "Could not finish connecting. Check provider access and try again from Connections.",
		"busy":      "Server busy. Start again from Connections.",
	}[r.URL.Query().Get("status")]
	if msg == "" {
		msg = "This connection request is invalid or has expired. Start again from Connections."
	}
	w.Header().Set("Content-Security-Policy", siteCSP)
	w.Header().Set("Content-Type", "text/html; charset=utf-8")
	w.Write([]byte(`<!doctype html>
<html lang="en">
<head>
  <meta charset="utf-8">
  <meta name="viewport" content="width=device-width, initial-scale=1">
  <title>Connections — openballern</title>
  <link rel="stylesheet" href="/style.css">
  <link rel="stylesheet" href="/assets/connections.css">
</head>
<body>
  <header>
    <div class="wrap top">
      <a class="brand" href="/"><img src="/assets/mark.svg" alt="" width="47" height="37">openballern</a>
    </div>
    <div class="wrap headline">
      <div class="label"><i class="stripes"></i> Online account</div>
      <h1>Connections.</h1>
      <p>` + msg + `</p>
    </div>
  </header>
  <main class="wrap controls"><a href="/connections">Sign in again</a></main>
</body>
</html>`))
}

type providerToken struct {
	Athlete    string
	Access     string
	Refresh    string
	Expires    int64
	ReadRides  bool `json:",omitempty"`
	ImportOnly bool `json:",omitempty"`
	// The previous AutoUpload grant covered coordinate-free files only.
	AutoUpload bool   `json:"MappedAutoUpload,omitempty"`
	Scope      string `json:"-"` // Only used to check the exchange response.
}

func (c *connections) seal(id string, p provider, t providerToken) []byte {
	data, _ := json.Marshal(t)
	return c.box.Seal(nil, nil, data, []byte(id+"/"+p.id+"/"+t.Athlete))
}

func (a *app) credentials(id string, p provider) (providerToken, error) {
	var t providerToken
	var athlete string
	var sealed []byte
	err := a.db.QueryRow("SELECT athlete,credentials FROM connections WHERE account=$1 AND provider=$2", id, p.id).Scan(&athlete, &sealed)
	if errors.Is(err, sql.ErrNoRows) {
		return t, problem{409, "Connect your account on the website first."}
	}
	if err != nil || a.links.box == nil {
		return t, problem{503, "Connection unavailable."}
	}
	data, err := a.links.box.Open(nil, nil, sealed, []byte(id+"/"+p.id+"/"+athlete))
	if err != nil || json.Unmarshal(data, &t) != nil || t.Athlete != athlete {
		return t, problem{503, "Unable to unlock this connection. Contact the server operator."}
	}
	return t, nil
}

func (a *app) disconnect(w http.ResponseWriter, r *http.Request, s session, p provider) {
	if !decode(w, r, &struct{}{}) {
		return
	}
	t, err := a.credentials(s.ID, p)
	// Local deletion always works, even after key loss or disabling the provider.
	if err := a.db.transaction(func(tx *sql.Tx) error {
		if _, err := tx.Exec("DELETE FROM link_attempts WHERE account=$1 AND provider=$2", s.ID, p.id); err != nil {
			return err
		}
		_, err := tx.Exec("DELETE FROM connections WHERE account=$1 AND provider=$2", s.ID, p.id)
		return err
	}); err != nil {
		unavailable(w)
		return
	}
	revoked := err == nil && p.clientID != "" && a.links.revoke(r.Context(), p, t)
	reply(w, 200, map[string]bool{"ok": true, "revoked": revoked})
}
