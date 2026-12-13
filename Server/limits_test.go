package main

import (
	"context"
	"net/http"
	"net/http/httptest"
	"strings"
	"testing"
	"time"
)

func TestProxyTrustBoundary(t *testing.T) {
	for _, row := range []struct {
		proxy   bool
		from    string
		headers []string
		want    string
	}{
		{false, "127.0.0.1:99", []string{"192.0.2.1"}, "127.0.0.1"},
		{true, "192.0.2.10:99", []string{"192.0.2.2"}, "192.0.2.10"},
		{true, "127.0.0.1:99", []string{"192.0.2.1, 192.0.2.2"}, "192.0.2.2"},
		{true, "[::1]:99", []string{"192.0.2.1", "192.0.2.2, ::ffff:192.0.2.3"}, "192.0.2.3"},
		{true, "[::1]:99", []string{"192.0.2.1, unknown"}, "::1"},
		{true, "127.0.0.1:99", []string{"2001:db8:1:2::3"}, "2001:db8:1:2::/64"},
		{true, "[2001:db8:1:2::4]:99", nil, "2001:db8:1:2::/64"},
	} {
		a := app{trustProxy: row.proxy}
		r := httptest.NewRequest("GET", "/health", nil)
		r.RemoteAddr = row.from
		for _, v := range row.headers {
			r.Header.Add("X-Forwarded-For", v)
		}
		if got := a.source(r); got != row.want {
			t.Errorf("got %q, want %q", got, row.want)
		}
	}
}

func TestGuestAndMemberShareSourceBudget(t *testing.T) {
	f := local(t, func(a *app) { a.trustProxy = true })
	g, _ := f.app.makeGuest()
	member := f.member(t, "member")
	f.app.mu.Lock()
	f.app.rates["api:192.0.2.3"] = bucket{last: time.Now()}
	f.app.mu.Unlock()
	for _, token := range []string{g.Token, member.Token} {
		for ip, status := range map[string]int{"192.0.2.3": 429, "192.0.2.4": 200} {
			r := httptest.NewRequest("GET", "/v1/leaders", nil)
			r.RemoteAddr = "127.0.0.1:17"
			r.Header.Set("X-Forwarded-For", "192.0.2.5, "+ip)
			r.Header.Set("Authorization", "Bearer "+token)
			w := httptest.NewRecorder()
			f.app.ServeHTTP(w, r)
			if w.Code != status {
				t.Fatalf("incorrect source rate key, got HTTP %d", w.Code)
			}
		}
	}
}

func TestSocketAdmissionAndCleanup(t *testing.T) {
	f := local(t, func(a *app) { a.maxPerIP = 1 })
	g, _ := f.app.makeGuest()
	for _, q := range []string{"room=ONE&room=TWO", "room=%ZZ", "ROOM=MYGROUP", "world=azure;room=GROUP"} {
		f.api(t, "/v1/ride?"+q, nil, g.Token, 400, nil)
	}
	ctx, cancel := context.WithTimeout(t.Context(), 4*time.Second)
	defer cancel()
	conn, err := f.dial(ctx, g.Token, "world=azure")
	if err != nil {
		t.Fatal(err)
	}
	defer conn.CloseNow()
	f.api(t, "/v1/ride", nil, g.Token, 429, nil)
	f.api(t, "/health", nil, "", 200, nil)
	conn.CloseNow()
	for ctx.Err() == nil {
		f.app.mu.Lock()
		free := len(f.app.sockets) == 0 && f.app.connections == 0
		f.app.mu.Unlock()
		if free {
			return
		}
		time.Sleep(10 * time.Millisecond)
	}
	t.Fatal("abandoned socket slot retained")
}

func TestNoBrowserSignupOrAccountDiscoveryViaOtherActions(t *testing.T) {
	f := local(t)
	r := httptest.NewRequest("POST", "/v1/guest", strings.NewReader("{}"))
	r.Header.Set("Sec-Fetch-Site", "cross-site")
	w := httptest.NewRecorder()
	f.app.ServeHTTP(w, r)
	if w.Code != http.StatusForbidden {
		t.Fatal("cross-origin guest creation")
	}
	a, b := f.member(t, "alpha"), f.member(t, "beta")
	for _, target := range []ticket{b, {identity: identity{Name: "Nonmember"}}} {
		f.friendship(t, a, target, "accept", 409)
		f.friendship(t, a, target, "decline", 409)
		f.friendship(t, a, target, "remove", 409)
		f.friendship(t, a, target, "unknown", 400)
	}
}
