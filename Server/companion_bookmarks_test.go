package main

import (
	"fmt"
	"slices"
	"strings"
	"testing"
	"time"
)

const bookmarkPath = companionPath + "/bookmarks"

func TestCompanionBookmarks(t *testing.T) {
	f := local(t)
	first := f.member(t, "Rider")
	second, err := f.app.db.issue(fixtureAccount(first.identity, first.Username), false, time.Now())
	if err != nil {
		t.Fatal(err)
	}
	check := func(who ticket, request any, ids ...string) {
		t.Helper()
		var got workoutBookmarks
		f.api(t, bookmarkPath, request, who.Token, 200, &got)
		if got.AccountID != who.ID || got.IDs == nil || !slices.Equal(got.IDs, ids) {
			t.Fatalf("got %+v, want %s %v", got, who.ID, ids)
		}
	}
	check(first, nil)
	check(first, bookmarkDelta{AccountID: first.ID, Add: []string{strings.ToUpper(workoutUUID), workoutUUID}}, workoutUUID)
	check(second, nil, workoutUUID)
	check(second, bookmarkDelta{AccountID: second.ID, Add: []string{planUUID}}, workoutUUID, planUUID)

	// A stale client only sends the changes it made. Retrying them after a
	// lost response must also preserve the other device's addition.
	change := bookmarkDelta{AccountID: first.ID, Add: []string{blockUUID}, Remove: []string{strings.ToUpper(workoutUUID)}}
	check(first, change, blockUUID, planUUID)
	check(first, change, blockUUID, planUUID)
	check(second, nil, blockUUID, planUUID)
	check(f.member(t, "Another"), nil)
	if v := f.library(t, first); len(v.Workouts) != 0 || len(v.Versions) != 0 {
		t.Fatal("bookmarks leaked into the editable library")
	}
	check(second, bookmarkDelta{AccountID: second.ID, Remove: []string{blockUUID, planUUID}})
	check(first, nil)
}

func TestCompanionBookmarkValidation(t *testing.T) {
	f := local(t)
	a, b := f.member(t, "One"), f.member(t, "Two")
	var guest ticket
	f.api(t, "/v1/guest", struct{}{}, "", 200, &guest)
	change := bookmarkDelta{AccountID: a.ID, Add: []string{workoutUUID}}
	for _, request := range []any{nil, change} {
		f.api(t, bookmarkPath, request, "", 401, nil)
		f.api(t, bookmarkPath, request, guest.Token, 403, nil)
	}
	f.api(t, bookmarkPath, change, b.Token, 409, nil)
	for _, request := range []any{
		bookmarkDelta{Add: []string{workoutUUID}},
		bookmarkDelta{AccountID: a.ID, Add: []string{workoutUUID, "invalid"}},
		bookmarkDelta{AccountID: a.ID, Add: []string{workoutUUID}, Remove: []string{"invalid"}},
		bookmarkDelta{AccountID: a.ID, Add: []string{workoutUUID}, Remove: []string{strings.ToUpper(workoutUUID)}},
		map[string]any{"accountID": a.ID, "ids": []string{workoutUUID}},
	} {
		f.api(t, bookmarkPath, request, a.Token, 400, nil)
	}
	for _, who := range []ticket{a, b} {
		var got workoutBookmarks
		f.api(t, bookmarkPath, nil, who.Token, 200, &got)
		if len(got.IDs) != 0 {
			t.Fatal("rejected request changed bookmarks")
		}
	}
}

func TestCompanionBookmarkLimit(t *testing.T) {
	f := local(t)
	who := f.member(t, "Bulk")
	ids := make([]string, maxBookmarks)
	for i := range ids {
		ids[i] = fmt.Sprintf("507798ca-9f60-479f-bc4b-%012x", i)
	}
	f.api(t, bookmarkPath, bookmarkDelta{AccountID: who.ID, Add: ids}, who.Token, 200, nil)
	f.api(t, bookmarkPath, bookmarkDelta{AccountID: who.ID, Add: []string{workoutUUID}}, who.Token, 409, nil)
	var got workoutBookmarks
	f.api(t, bookmarkPath, nil, who.Token, 200, &got)
	if !slices.Equal(got.IDs, ids) {
		t.Fatal("overflow changed saved bookmarks")
	}
}

func TestCompanionBookmarkConcurrentWrites(t *testing.T) {
	f := local(t)
	who := f.member(t, "Rider")
	ids := []string{workoutUUID, blockUUID, planUUID}
	t.Run("edits", func(t *testing.T) {
		for _, id := range ids {
			t.Run(id, func(t *testing.T) {
				t.Parallel()
				f.api(t, bookmarkPath, bookmarkDelta{AccountID: who.ID, Add: []string{id}}, who.Token, 200, nil)
			})
		}
	})
	var got workoutBookmarks
	f.api(t, bookmarkPath, nil, who.Token, 200, &got)
	if !slices.Equal(got.IDs, ids) {
		t.Fatalf("concurrent saves lost a bookmark: %v", got.IDs)
	}
}
