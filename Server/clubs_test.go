package main

import (
	"crypto/sha256"
	"io"
	"net/http"
	"strings"
	"testing"
	"time"
)

func (f *fixture) clubChange(t *testing.T, who ticket, change clubChange, want int) clubChangeResult {
	t.Helper()
	var result clubChangeResult
	f.api(t, "/v1/clubs", change, who.Token, want, &result)
	if want == 200 && !result.OK {
		t.Fatal("missing change acknowledgement")
	}
	return result
}

func (f *fixture) clubsView(t *testing.T, who ticket) clubsView {
	t.Helper()
	var out clubsView
	f.api(t, "/v1/clubs", nil, who.Token, 200, &out)
	if out.Clubs == nil || out.Invitations == nil {
		t.Fatal("missing club lists")
	}
	return out
}

func TestClubsUsernameInvitation(t *testing.T) {
	f := local(t)
	owner, rider, stranger := f.member(t, "Owner"), f.member(t, "Rider"), f.member(t, "Stranger")
	var guest ticket
	f.api(t, "/v1/guest", struct{}{}, "", 200, &guest)
	f.api(t, "/v1/clubs", nil, "", 401, nil)
	f.api(t, "/v1/clubs", nil, guest.Token, 403, nil)
	f.clubChange(t, guest, clubChange{Action: "create", Name: "Monday Club"}, 403)
	f.clubChange(t, owner, clubChange{Action: "create", Name: "Bad\nname"}, 400)
	club := f.clubChange(t, owner, clubChange{Action: "create", Name: "  Monday Club  "}, 200).ID
	view := f.clubsView(t, owner)
	if len(view.Clubs) != 1 || view.Clubs[0] != (clubSummary{club, "Monday Club", "owner", true, 1}) {
		t.Fatalf("unexpected owner clubs: %+v", view)
	}
	f.api(t, "/v1/clubs/"+club, nil, stranger.Token, 404, nil)
	f.clubChange(t, stranger, clubChange{Action: "invite", ID: club, Username: "rider"}, 404)
	f.clubChange(t, owner, clubChange{Action: "invite", ID: club, Username: "missing"}, 404)
	f.clubChange(t, owner, clubChange{Action: "invite", ID: club, Username: " @RiDeR "}, 200)
	f.clubChange(t, owner, clubChange{Action: "invite", ID: club, Username: "rider"}, 200)
	if view := f.clubsView(t, rider); len(view.Clubs) != 0 || len(view.Invitations) != 1 || view.Invitations[0].ID != club {
		t.Fatalf("unexpected rider invitations: %+v", view)
	}
	f.clubChange(t, stranger, clubChange{Action: "accept", ID: club}, 404)
	f.clubChange(t, rider, clubChange{Action: "decline", ID: club}, 200)
	f.clubChange(t, rider, clubChange{Action: "accept", ID: club}, 404)
	f.clubChange(t, owner, clubChange{Action: "invite", ID: club, Username: "rider"}, 200)
	f.clubChange(t, rider, clubChange{Action: "accept", ID: club}, 200)
	var roster clubDetails
	f.api(t, "/v1/clubs/"+club, nil, rider.Token, 200, &roster)
	if roster.Owned || roster.MemberCount != 2 || len(roster.Members) != 2 || roster.Members[1].Username != "rider" {
		t.Fatalf("unexpected roster: %+v", roster)
	}
	f.clubChange(t, rider, clubChange{Action: "share", ID: club}, 404)
	f.clubChange(t, owner, clubChange{Action: "leave", ID: club}, 404)
	f.clubChange(t, rider, clubChange{Action: "leave", ID: club}, 200)
	f.api(t, "/v1/clubs/"+club, nil, rider.Token, 404, nil)
}

func TestClubsShareAndEmailLinks(t *testing.T) {
	f := local(t)
	owner, first, second, third := f.member(t, "Owner"), f.member(t, "First"), f.member(t, "Second"), f.member(t, "Third")
	club := f.clubChange(t, owner, clubChange{Action: "create", Name: "Weekend"}, 200).ID
	share := f.clubChange(t, owner, clubChange{Action: "share", ID: club}, 200).Token
	email := f.clubChange(t, owner, clubChange{Action: "email", ID: club}, 200).Token
	for _, path := range []string{"/club-invite", "/club-invite.js", "/club-invite.css"} {
		resp, err := f.Client().Get(f.URL + path)
		if err != nil {
			t.Fatal(err)
		}
		body, err := io.ReadAll(resp.Body)
		resp.Body.Close()
		if err != nil || len(body) == 0 || resp.StatusCode != http.StatusOK ||
			resp.Header.Get("Content-Security-Policy") == "" || resp.Header.Get("Cache-Control") != "no-store" {
			t.Fatalf("unexpected invitation asset response for %s: %v %v", path, resp.StatusCode, err)
		}
	}
	var invite map[string]string
	f.api(t, "/v1/club-invite", map[string]string{"token": email}, "", 200, &invite)
	if invite["name"] != "Weekend" {
		t.Fatal(invite)
	}
	digest := sha256.Sum256([]byte(email))
	var saved []byte
	if err := f.app.db.QueryRow("SELECT digest FROM club_links WHERE digest=$1", digest[:]).Scan(&saved); err != nil || len(saved) != 32 {
		t.Fatalf("email key digest missing: %v", err)
	}
	f.clubChange(t, first, clubChange{Action: "join", Token: email}, 200)
	f.clubChange(t, first, clubChange{Action: "join", Token: email}, 200)
	f.clubChange(t, second, clubChange{Action: "join", Token: email}, 404)
	f.api(t, "/v1/club-invite", map[string]string{"token": email}, "", 404, nil)
	f.clubChange(t, second, clubChange{Action: "join", Token: share}, 200)
	f.clubChange(t, third, clubChange{Action: "join", Token: share}, 200)
	f.clubChange(t, third, clubChange{Action: "revoke", ID: club}, 404)
	f.clubChange(t, owner, clubChange{Action: "revoke", ID: club}, 200)
	f.clubChange(t, second, clubChange{Action: "join", Token: share}, 404)
	expired := f.clubChange(t, owner, clubChange{Action: "email", ID: club}, 200).Token
	if _, err := f.app.db.Exec("UPDATE club_links SET expires=$1", time.Now().Add(-time.Hour).Unix()); err != nil {
		t.Fatal(err)
	}
	f.api(t, "/v1/club-invite", map[string]string{"token": expired}, "", 404, nil)
	f.clubChange(t, second, clubChange{Action: "join", Token: expired}, 404)
	f.clubChange(t, second, clubChange{Action: "join", Token: strings.Repeat("!", 43)}, 404)
}

func TestClubsSingleUseConcurrentRedemption(t *testing.T) {
	f := local(t)
	owner, first, second := f.member(t, "Owner"), f.member(t, "First"), f.member(t, "Second")
	club := f.clubChange(t, owner, clubChange{Action: "create", Name: "Weekend"}, 200).ID
	key := f.clubChange(t, owner, clubChange{Action: "email", ID: club}, 200).Token
	results := make(chan int, 2)
	for _, rider := range []ticket{first, second} {
		go func() {
			body := strings.NewReader(`{"action":"join","token":"` + key + `"}`)
			req, err := http.NewRequestWithContext(t.Context(), http.MethodPost, f.URL+"/v1/clubs", body)
			if err != nil {
				results <- 0
				return
			}
			req.Header.Set("Authorization", "Bearer "+rider.Token)
			resp, err := f.Client().Do(req)
			if err != nil {
				results <- 0
				return
			}
			defer resp.Body.Close()
			results <- resp.StatusCode
		}()
	}
	a, b := <-results, <-results
	if min(a, b) != 200 || max(a, b) != 404 {
		t.Fatalf("want exactly one winner, got %d and %d", a, b)
	}
}
