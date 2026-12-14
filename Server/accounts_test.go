package main

import (
	"bytes"
	"crypto/sha256"
	"encoding/json"
	"errors"
	"io"
	"net/http"
	"net/http/httptest"
	"strings"
	"testing"
	"time"
)

type testEnvelope struct {
	address, action, token, code string
}

func mailFixture(t *testing.T) (*fixture, func(string) testEnvelope) {
	t.Helper()
	emails := make(chan testEnvelope, 8)
	f := local(t, func(a *app) {
		a.sendCode = func(address, action, token, code string) error {
			emails <- testEnvelope{address, action, token, code}
			return nil
		}
	})
	return f, func(action string) testEnvelope {
		t.Helper()
		select {
		case m := <-emails:
			if m.action != action || len(m.code) != 6 || len(m.token) != 43 {
				t.Fatal("wrong message")
			}
			return m
		case <-time.After(3 * time.Second):
			t.Fatal("email missing")
			return testEnvelope{}
		}
	}
}

func TestEmailVerification(t *testing.T) {
	f, receive := mailFixture(t)
	for _, address := range []string{"", "rider", "x@y", "x@domain..org", "x@example.org\r\nTo:other@example.org",
		"x@example.org,b@example.org", "Name <a@example.org>", "wrong..dots@rider.com", "x@-abc.com"} {
		if normalizeEmail(address) != "" {
			t.Errorf("accepted invalid email %q", address)
		}
	}
	signup := credentials{Username: "Some_Rider", Password: "sample password", Name: "Alex"}
	f.api(t, "/v1/register", signup, "", 400, nil)
	signup.Email = " Some+Test@Example.com "
	var state struct {
		VerificationRequired bool
		Email                string
		Token                string
	}
	f.api(t, "/v1/register", signup, "", 202, &state)
	if !state.VerificationRequired || state.Email != "some+test@example.com" || state.Token != "" {
		t.Fatal("expected verification")
	}
	first := receive("signup")
	var n int
	if err := f.app.db.QueryRow("SELECT count(*) FROM accounts").Scan(&n); err != nil || n != 0 {
		t.Fatal("unverified account created")
	}
	f.api(t, "/v1/login", credentials{Email: state.Email, Password: signup.Password}, "", 202, nil)
	f.api(t, "/v1/login", credentials{Email: state.Email, Password: "wrong password"}, "", 401, nil)
	f.api(t, "/v1/resend", map[string]string{"email": state.Email}, "", 200, nil)
	second := receive("signup")
	if second.token == first.token || first.address != state.Email {
		t.Fatal("wrong resend")
	}
	// Resending keeps the original unexpired link active. Reset and signup
	// links must not be interchangeable.
	f.api(t, "/v1/reset", map[string]string{"token": first.token, "password": "other password"}, "", 400, nil)
	var user ticket
	f.api(t, "/v1/verify", confirmation{Token: first.token}, "", 400, nil)
	f.api(t, "/v1/verify", confirmation{Token: first.token, Password: "unrelated password"}, "", 400, nil)
	f.api(t, "/v1/verify", confirmation{Token: first.token, Password: signup.Password}, "", 200, &user)
	if user.Email != state.Email || user.Username != "some_rider" || user.Token == "" {
		t.Fatal("missing account fields")
	}
	f.api(t, "/v1/verify", confirmation{Token: second.token, Password: signup.Password}, "", 400, nil)
	f.api(t, "/v1/verify", confirmation{Email: state.Email, Code: first.code, Password: signup.Password}, "", 400, nil)
	f.api(t, "/v1/login", credentials{Username: signup.Username, Password: signup.Password}, "", 401, nil)
	f.api(t, "/v1/login", credentials{Email: signup.Email, Password: signup.Password}, "", 200, nil)
	signup.Username = "another"
	f.api(t, "/v1/register", signup, "", 409, nil)
	signup.Username, signup.Email = "SOME_RIDER", "another@example.org"
	f.api(t, "/v1/register", signup, "", 409, nil)
}

func TestCodesAndReset(t *testing.T) {
	f, receive := mailFixture(t)
	c := credentials{Username: "rider", Email: "rider@example.com", Password: "old sample password"}
	f.api(t, "/v1/register", c, "", 202, nil)
	m := receive("signup")
	var user, second ticket
	f.api(t, "/v1/verify", confirmation{Email: c.Email, Code: m.code}, "", 400, nil)
	f.api(t, "/v1/verify", confirmation{Email: c.Email, Code: m.code, Password: c.Password}, "", 200, &user)
	f.api(t, "/v1/login", c, "", 200, &second)
	if user.ID != second.ID {
		t.Fatal("wrong account")
	}
	f.api(t, "/v1/forgot", map[string]string{"email": "nobody@example.org"}, "", 200, nil)
	f.api(t, "/v1/forgot", map[string]string{"email": c.Email}, "", 200, nil)
	firstReset := receive("reset")
	f.api(t, "/v1/forgot", map[string]string{"email": c.Email}, "", 200, nil)
	reset := receive("reset")
	f.api(t, "/v1/verify", confirmation{Token: reset.token, Password: c.Password}, "", 400, nil)
	newPass := "new sample password"
	f.api(t, "/v1/reset", map[string]string{"token": firstReset.token, "password": newPass}, "", 400, nil)
	f.api(t, "/v1/reset", map[string]string{"email": c.Email, "code": reset.code, "password": "short"}, "", 400, nil)
	f.api(t, "/v1/reset", map[string]string{"email": c.Email, "code": reset.code, "password": newPass}, "", 200, nil)
	f.api(t, "/v1/reset", map[string]string{"token": reset.token, "password": newPass}, "", 400, nil)
	f.api(t, "/v1/me", nil, user.Token, 401, nil)
	f.api(t, "/v1/me", nil, second.Token, 401, nil)
	f.api(t, "/v1/login", c, "", 401, nil)
	c.Password = newPass
	f.api(t, "/v1/login", c, "", 200, nil)
}

func TestLegacyEmailMigration(t *testing.T) {
	f, receive := mailFixture(t)
	legacy := accountRecord{identity: identity{ID: randomID(16), Name: "Nova"}, username: "legacy"}
	old := credentials{Username: "legacy", Password: "éééé"}
	legacy.salt, legacy.hash = freshPassword(old.Password)
	other, err := f.app.db.issue(legacy, true, time.Now())
	if err != nil {
		t.Fatal(err)
	}
	if err = f.app.db.save([]credit{{id: legacy.ID, world: "azure", meters: 500, rides: 1}}); err != nil {
		t.Fatal(err)
	}
	var before, after ticket
	f.api(t, "/v1/login", old, "", 200, &before)
	address := "legacy@example.com"
	f.api(t, "/v1/email", map[string]string{"email": address}, before.Token, 202, nil)
	m := receive("link")
	code := confirmation{Email: address, Code: m.code}
	f.api(t, "/v1/verify", code, before.Token, 400, nil)
	code.Password = "wrong password"
	f.api(t, "/v1/verify", code, before.Token, 400, nil)
	f.api(t, "/v1/me", nil, other.Token, 200, nil)
	code.Password = old.Password
	f.api(t, "/v1/verify", code, "", 401, nil)
	f.api(t, "/v1/verify", code, other.Token, 401, nil)
	f.api(t, "/v1/verify", code, before.Token, 200, &after)
	if after.ID != legacy.ID || after.Email != address || after.Token == "" || after.Token == before.Token {
		t.Fatal("expected a fresh session after linking")
	}
	f.api(t, "/v1/me", nil, before.Token, 401, nil)
	f.api(t, "/v1/me", nil, other.Token, 401, nil)
	f.api(t, "/v1/login", old, "", 401, nil)
	f.api(t, "/v1/login", credentials{Email: address, Password: old.Password}, "", 200, nil)
	var s stats
	f.api(t, "/v1/me", nil, after.Token, 200, &s)
	if s.ID != legacy.ID || s.Rides != 1 || s.Meters != 500 || s.Username != "legacy" || s.Email != address {
		t.Fatal("lost legacy data")
	}
	f.api(t, "/v1/email", map[string]string{"email": "new@example.com"}, after.Token, 409, nil)
}

func TestLegacyLinkRechecksCredentials(t *testing.T) {
	f, receive := mailFixture(t)
	user := accountRecord{identity: identity{ID: randomID(16), Name: "Nova"}, username: "legacy"}
	user.salt, user.hash = freshPassword("old-pass")
	before, err := f.app.db.issue(user, true, time.Now())
	if err != nil {
		t.Fatal(err)
	}
	user.email = "nova@example.org"
	f.api(t, "/v1/email", map[string]string{"email": user.email}, before.Token, 202, nil)
	m := receive("link")
	digest := sha256.Sum256([]byte(m.token))
	session := sha256.Sum256([]byte(before.Token))
	c := challenge{accountRecord: user, action: "link", session: session[:], digest: digest[:]}
	// Simulate credentials changing while password hashing runs outside SQL.
	salt, hash := freshPassword("changed password")
	if _, err := f.app.db.Exec("UPDATE accounts SET salt=$1,password_hash=$2 WHERE id=$3", salt, hash, user.ID); err != nil {
		t.Fatal(err)
	}
	if _, err := f.app.completeRegistration(c); !errors.Is(err, errCredentials) {
		t.Fatalf("stale hash accepted or unexpected error: %v", err)
	}
	var profile stats
	f.api(t, "/v1/me", nil, before.Token, 200, &profile)
	if profile.Email != "" {
		t.Fatal("partial migration left an email attached")
	}
	f.api(t, "/v1/verify", confirmation{Email: user.email, Code: m.code, Password: "changed password"}, before.Token, 200, nil)
}

func TestWebCookie(t *testing.T) {
	f := local(t)
	call := func(path string, data any, cookie *http.Cookie, companion bool, want int, rider ...string) (*http.Cookie, []byte) {
		t.Helper()
		method := "GET"
		var reader io.Reader
		if data != nil {
			b, err := json.Marshal(data)
			if err != nil {
				t.Fatal(err)
			}
			reader = bytes.NewReader(b)
			method = "POST"
		}
		r, err := http.NewRequestWithContext(t.Context(), method, f.URL+path, reader)
		if err != nil {
			t.Fatal(err)
		}
		if companion {
			r.Header.Set("X-Companion", "web")
		}
		if len(rider) > 0 {
			r.Header.Set("X-Rider-ID", rider[0])
		}
		if cookie != nil {
			r.AddCookie(cookie)
		}
		resp, err := f.Client().Do(r)
		if err != nil {
			t.Fatal(err)
		}
		defer resp.Body.Close()
		if resp.StatusCode != want {
			t.Fatalf("%s HTTP %d want %d", path, resp.StatusCode, want)
		}
		body, err := io.ReadAll(resp.Body)
		if err != nil {
			t.Fatal(err)
		}
		if len(resp.Cookies()) > 0 {
			return resp.Cookies()[0], body
		}
		return nil, body
	}
	c := credentials{Username: "test", Password: "sample password", Email: "test@example.com"}
	_, guest := call("/v1/session", nil, nil, true, 200)
	if !bytes.Contains(guest, []byte(`"guest":true`)) {
		t.Fatal("expected anonymous session")
	}
	cookie, raw := call("/v1/register", c, nil, true, 200)
	if cookie == nil || !cookie.HttpOnly || cookie.SameSite != http.SameSiteLaxMode || cookie.Path != "/" || bytes.Contains(raw, []byte("token")) {
		t.Fatal("cookie or JSON exposure")
	}
	call("/v1/me", nil, cookie, false, 401)
	_, raw = call("/v1/me", nil, cookie, true, 200)
	var s stats
	if err := json.Unmarshal(raw, &s); err != nil || s.Username != c.Username || s.Email != c.Email || s.ID == "" {
		t.Fatal("missing private identity")
	}
	call("/v1/session", nil, cookie, true, 200, s.ID)
	call("/v1/session", nil, cookie, true, 401, "other-rider")
	call("/v1/companion", nil, cookie, true, 401, "other-rider")
	call("/v1/logout", struct{}{}, cookie, true, 401, "other-rider")
	loggedOut, _ := call("/v1/logout", struct{}{}, cookie, true, 200)
	if loggedOut == nil || loggedOut.MaxAge != -1 || loggedOut.Value != "" {
		t.Fatal("cookie not cleared")
	}
	call("/v1/me", nil, cookie, true, 401)
	r := httptest.NewRequest("GET", "http://ballern.finn.wtf/", nil)
	record := httptest.NewRecorder()
	setSession(record, r, "test")
	public := record.Result().Cookies()[0]
	if !public.Secure || !public.HttpOnly || !strings.HasPrefix(public.Name, "__Host-") {
		t.Fatal("public cookie must be secure")
	}
}

func TestAuthDeliveryConstraints(t *testing.T) {
	c := credentials{Username: "rider", Password: "sample password", Email: "test@example.com"}
	f := local(t, func(a *app) { a.trustProxy = true })
	f.api(t, "/v1/register", c, "", 503, nil)
	f.api(t, "/v1/forgot", map[string]string{"email": c.Email}, "", 503, nil)
	f = local(t, func(a *app) {
		a.sendCode = func(string, string, string, string) error { return errors.New("delivery unavailable") }
	})
	f.api(t, "/v1/register", c, "", 503, nil)
	var n int
	if err := f.app.db.QueryRow("SELECT count(*) FROM auth_challenges").Scan(&n); err != nil || n != 0 {
		t.Fatal("undelivered challenge retained")
	}
}

func TestCodeAttemptsAndExpiry(t *testing.T) {
	f, receive := mailFixture(t)
	c := credentials{Username: "rider", Password: "sample password", Email: "test@example.com"}
	f.api(t, "/v1/register", c, "", 202, nil)
	m := receive("signup")
	for range 5 {
		f.api(t, "/v1/verify", confirmation{Email: c.Email, Code: "xxxxxx", Password: c.Password}, "", 400, nil)
	}
	f.api(t, "/v1/verify", confirmation{Email: c.Email, Code: m.code, Password: c.Password}, "", 400, nil)
	f.api(t, "/v1/verify", confirmation{Token: m.token, Password: c.Password}, "", 400, nil)
	f.api(t, "/v1/resend", map[string]string{"email": c.Email}, "", 200, nil)
	m = receive("signup")
	if _, err := f.app.db.Exec("UPDATE auth_challenges SET expires=0"); err != nil {
		t.Fatal(err)
	}
	f.api(t, "/v1/verify", confirmation{Token: m.token, Password: c.Password}, "", 400, nil)
}

func TestVerificationPasswordAttempts(t *testing.T) {
	f, receive := mailFixture(t)
	c := credentials{Username: "rider", Password: "sample password", Email: "test@example.com"}
	f.api(t, "/v1/register", c, "", 202, nil)
	m := receive("signup")
	for range 5 {
		f.api(t, "/v1/verify", confirmation{Token: m.token, Password: "wrong password"}, "", 400, nil)
	}
	f.api(t, "/v1/verify", confirmation{Token: m.token, Password: c.Password}, "", 400, nil)
	f.api(t, "/v1/verify", confirmation{Email: c.Email, Code: m.code, Password: c.Password}, "", 400, nil)
	f.api(t, "/v1/resend", map[string]string{"email": c.Email}, "", 200, nil)
	m = receive("signup")
	f.api(t, "/v1/verify", confirmation{Token: m.token, Password: c.Password}, "", 200, nil)
}

func TestSupersededSignup(t *testing.T) {
	f, receive := mailFixture(t)
	first := credentials{Username: "rider", Password: "first password", Email: "test@example.com"}
	second := credentials{Username: "rider2", Password: "second password", Email: first.Email}
	f.api(t, "/v1/register", first, "", 202, nil)
	old := receive("signup")
	f.api(t, "/v1/register", second, "", 202, nil)
	latest := receive("signup")
	f.api(t, "/v1/verify", confirmation{Token: old.token, Password: first.Password}, "", 400, nil)
	f.api(t, "/v1/verify", confirmation{Token: latest.token, Password: first.Password}, "", 400, nil)
	f.api(t, "/v1/verify", confirmation{Email: first.Email, Code: latest.code, Password: first.Password}, "", 400, nil)
	var user ticket
	f.api(t, "/v1/verify", confirmation{Token: latest.token, Password: second.Password}, "", 200, &user)
	if user.Username != second.Username {
		t.Fatal("verified a different signup")
	}
}

func TestMailConfiguration(t *testing.T) {
	login := mailLogin{User: "test@example.com", Password: "dummy"}
	t.Setenv("SMTP_FROM", "openballern <test@example.com>")
	t.Setenv("APP_URL", "http://example.com")
	if _, err := mailSender(login); err == nil {
		t.Fatal("insecure origin accepted")
	}
	t.Setenv("APP_URL", "https://example.com")
	if _, err := mailSender(login); err != nil {
		t.Fatal(err)
	}
	for _, action := range []string{"signup", "reset", "link"} {
		_, body := authMessage("https://example.com", action, "example-token", "012345")
		if !strings.Contains(body, "012345") || (action == "link") == strings.Contains(body, "#token=example-token") {
			t.Fatal("wrong message body")
		}
	}
}
