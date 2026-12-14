package main

import (
	"bytes"
	"encoding/base64"
	"encoding/json"
	"strconv"
	"strings"
	"testing"
)

func testMap() map[string]any {
	return map[string]any{
		"version": 1, "style": "game", "x": 8646, "y": 5300, "credit": "Example · CC0",
		"heights": make([]float64, 4225),
		"objects": []any{
			map[string]any{"kind": "building", "points": [][]float64{{0, 0}, {0, 1}, {1, 0}}, "height": 20, "color": "#aabbCC"},
			map[string]any{"kind": "road", "points": [][]float64{{0, 0}, {1, 1}}},
			map[string]any{"kind": "tree", "points": [][]float64{{0.1, 0.2}}},
		},
	}
}

func TestMapReview(t *testing.T) {
	key := randomID(32)
	t.Setenv("OPENBALLERN_MAP_REVIEW_TOKEN", key)
	f := local(t)
	var user, guest ticket
	f.api(t, "/v1/register", credentials{Username: "mapper", Password: "fixture password", Name: "Private name", Email: "mapper@example.invalid"}, "", 200, &user)
	f.api(t, "/v1/guest", struct{}{}, "", 200, &guest)
	const maps, reviews = "/v1/maps", "/v1/map-reviews"
	const game, realistic, auto = maps + "/game/8646/5300", maps + "/realistic/8646/5300", maps + "/auto/8646/5300"
	tile := testMap()
	f.api(t, maps, tile, "", 401, nil)
	f.api(t, maps, tile, guest.Token, 403, nil)
	f.api(t, reviews, nil, "", 403, nil)
	f.api(t, reviews, nil, user.Token, 403, nil)
	f.api(t, reviews, nil, key, 204, nil)
	f.api(t, reviews+"?after=-1", nil, key, 400, nil)
	f.api(t, maps, tile, user.Token, 202, nil)
	f.api(t, maps, tile, user.Token, 202, nil)
	f.api(t, game, nil, "", 404, nil)
	f.api(t, auto, nil, "", 404, nil)
	var first mapComparison
	f.api(t, reviews, nil, key, 200, &first)
	if first.ID == 0 || first.CurrentID != 0 || string(first.Current) != "null" ||
		!bytes.Contains(first.Candidate, []byte("CC0")) || bytes.Contains(first.Candidate, []byte(user.ID)) ||
		bytes.Contains(first.Candidate, []byte("mapper@example.invalid")) {
		t.Fatal("wrong initial map pair")
	}
	next := reviews + "?after=" + strconv.FormatInt(first.ID, 10)
	f.api(t, next, nil, key, 204, nil) // duplicate did not create an extra review
	tile["credit"] = "Example B"
	f.api(t, maps, tile, user.Token, 202, nil)
	var second mapComparison
	f.api(t, next, nil, key, 200, &second)
	if second.ID <= first.ID || second.CurrentID != 0 {
		t.Fatal("missing second candidate")
	}
	approve := func(pair mapComparison) map[string]any {
		return map[string]any{"id": pair.ID, "currentID": pair.CurrentID, "decision": "approve"}
	}
	f.api(t, reviews, approve(first), user.Token, 403, nil)
	f.api(t, reviews, approve(first), key, 200, nil)
	f.api(t, reviews, approve(first), key, 409, nil)
	f.api(t, reviews, approve(second), key, 409, nil) // baseline changed
	f.api(t, reviews, nil, key, 200, &second)
	if second.CurrentID != first.ID || !bytes.Equal(second.Current, first.Candidate) {
		t.Fatal("missing approved baseline")
	}
	check := func(path string, expected json.RawMessage) {
		t.Helper()
		var out json.RawMessage
		f.api(t, path, nil, "", 200, &out)
		if !bytes.Equal(out, expected) {
			t.Fatal("unexpected public map")
		}
	}
	check(game, first.Candidate)
	check(auto, first.Candidate)
	f.api(t, realistic, nil, "", 404, nil)
	f.api(t, maps+"/game/8646/5301", nil, "", 404, nil)
	f.api(t, maps+"/game/8646/invalid", nil, "", 404, nil)
	f.api(t, reviews, approve(second), key, 200, nil)
	check(game, second.Candidate)
	f.api(t, maps, tile, user.Token, 202, nil)
	f.api(t, reviews, nil, key, 204, nil) // approved duplicate
	tile["credit"] = "Example C"
	f.api(t, maps, tile, user.Token, 202, nil)
	var third mapComparison
	f.api(t, reviews, nil, key, 200, &third)
	reject := approve(third)
	reject["decision"] = "reject"
	f.api(t, reviews, reject, key, 200, nil)
	f.api(t, reviews, nil, key, 204, nil)
	check(game, second.Candidate)
	var total, private int
	if err := f.app.db.QueryRow("SELECT COUNT(*),COUNT(uploader) FROM map_tiles").Scan(&total, &private); err != nil || total != 1 || private != 0 {
		t.Fatal("stale versions or account links persisted", err)
	}
}

func TestMapAutoStyle(t *testing.T) {
	key := randomID(32)
	t.Setenv("OPENBALLERN_MAP_REVIEW_TOKEN", key)
	f := local(t)
	var user ticket
	f.api(t, "/v1/register", credentials{Username: "mapper", Password: "fixture password", Email: "mapper@example.invalid"}, "", 200, &user)
	check := func(want string) {
		var got mapTile
		f.api(t, "/v1/maps/auto/8646/5300", nil, "", 200, &got)
		if got.Style != want {
			t.Fatalf("got %s, expected %s", got.Style, want)
		}
	}
	for _, style := range []string{"realistic", "game"} {
		tile := testMap()
		tile["style"] = style
		if style == "realistic" {
			tile["photo"] = base64.StdEncoding.EncodeToString(make([]byte, 256*256*3))
		}
		f.api(t, "/v1/maps", tile, user.Token, 202, nil)
		var pair mapComparison
		f.api(t, "/v1/map-reviews", nil, key, 200, &pair)
		if pair.CurrentID != 0 {
			t.Fatal("map matched across styles")
		}
		f.api(t, "/v1/map-reviews", map[string]any{"id": pair.ID, "currentID": 0, "decision": "approve"}, key, 200, nil)
		check(style)
	}
	f.api(t, "/v1/maps/realistic/8646/5300", nil, "", 200, nil)
}

func TestMapUnavailable(t *testing.T) {
	t.Setenv("OPENBALLERN_MAP_REVIEW_TOKEN", "")
	f := local(t)
	var user ticket
	f.api(t, "/v1/register", credentials{Username: "mapper", Password: "fixture password", Email: "mapper@example.invalid"}, "", 200, &user)
	f.api(t, "/v1/maps", testMap(), user.Token, 503, nil)
	f.api(t, "/v1/map-reviews", nil, "", 403, nil)

	// Turning off review must keep the approved map available to riders.
	tile, err := json.Marshal(testMap())
	if err != nil {
		t.Fatal(err)
	}
	if _, err := f.app.db.Exec("INSERT INTO map_tiles(style,x,y,digest,tile) VALUES('game',8646,5300,$1,$2)", []byte(randomID(24)), tile); err != nil {
		t.Fatal(err)
	}
	f.api(t, "/v1/maps/auto/8646/5300", nil, "", 200, nil)
}

func TestMapValidation(t *testing.T) {
	key := randomID(32)
	t.Setenv("OPENBALLERN_MAP_REVIEW_TOKEN", key)
	f := local(t)
	var user ticket
	f.api(t, "/v1/register", credentials{Username: "mapper", Password: "fixture password", Email: "mapper@example.invalid"}, "", 200, &user)
	for _, change := range []map[string]any{
		{"version": 2}, {"style": "auto"}, {"style": "realistic"}, {"x": -1}, {"y": 16384},
		{"x": nil}, {"credit": "Name\nOther"}, {"credit": strings.Repeat("ü", 121)}, {"photo": "garbage"},
		{"heights": []int{1, 2}}, {"objects": nil}, {"gpx": "unexpected"},
		{"objects": []any{map[string]any{"kind": "tree", "points": [][]any{{nil, 0}}}}},
		{"objects": []any{map[string]any{"kind": "road", "points": [][]int{{0, 0, 0}, {1, 1}}}}},
		{"objects": []any{map[string]any{"kind": "water", "points": [][]int{{0, 0}, {0, 1}, {0, 0}}}}},
		{"objects": []any{map[string]any{"kind": "tree", "points": [][]int{{0, 0}}, "url": "forbidden"}}},
		{"objects": []any{map[string]any{"kind": "building", "points": [][]int{{0, 0}, {1, 0}, {0, 1}}}}},
		{"credit": strings.Repeat("x", maxMapBytes)},
	} {
		tile := testMap()
		for k, v := range change {
			tile[k] = v
		}
		f.api(t, "/v1/maps", tile, user.Token, 400, nil)
	}
	f.api(t, "/v1/map-reviews", nil, key, 204, nil)
}

func TestMapQueueQuota(t *testing.T) {
	key := randomID(32)
	t.Setenv("OPENBALLERN_MAP_REVIEW_TOKEN", key)
	f := local(t)
	var user ticket
	f.api(t, "/v1/register", credentials{Username: "mapper", Password: "fixture password", Email: "mapper@example.invalid"}, "", 200, &user)
	for i := 1; i <= 128; i++ {
		if _, err := f.app.db.Exec("INSERT INTO map_tiles(style,x,y,digest,tile,uploader) VALUES('game',$1,0,$2,$3,$4)",
			i, []byte(randomID(24)), []byte("{}"), user.ID); err != nil {
			t.Fatal(err)
		}
	}
	f.api(t, "/v1/maps", testMap(), user.Token, 429, nil)
}
