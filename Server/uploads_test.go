package main

import (
	"bytes"
	"encoding/hex"
	"encoding/json"
	"io"
	"mime/multipart"
	"net/http"
	"net/http/httptest"
	"strings"
	"sync/atomic"
	"testing"
)

func sampleFIT() []byte {
	// Header, one file_id definition, activity file type and both CRCs.
	b, _ := hex.DecodeString("0e2000000b0000002e464954dd364000000000010001000004542f")
	return b
}

func postFIT(t *testing.T, f *fixture, m ticket, dest, account string, data []byte, want int, automatic ...bool) uploadResult {
	t.Helper()
	var body bytes.Buffer
	form := multipart.NewWriter(&body)
	form.WriteField("name", "Climb & descend")
	form.WriteField("account", account)
	part, err := form.CreateFormFile("file", "personal-name.fit")
	if err != nil {
		t.Fatal(err)
	}
	part.Write(data)
	form.Close()
	r := httptest.NewRequest("POST", "/v1/connections/"+dest+"/uploads", &body)
	r.Header.Set("Authorization", "Bearer "+m.Token)
	r.Header.Set("Content-Type", form.FormDataContentType())
	if len(automatic) > 0 && automatic[0] {
		r.Header.Set("X-Openballern-Auto-Upload", "1")
	}
	w := httptest.NewRecorder()
	f.app.ServeHTTP(w, r)
	if w.Code != want || strings.Contains(w.Body.String(), "private-") || w.Header().Get("Cache-Control") != "no-store" {
		t.Fatalf("unexpected FIT response HTTP %d, want %d", w.Code, want)
	}
	var out uploadResult
	if json.Unmarshal(w.Body.Bytes(), &out) != nil {
		t.Fatal("bad FIT response")
	}
	return out
}

func addLink(t *testing.T, f *fixture, m ticket, id string) provider {
	t.Helper()
	p, _ := f.app.links.find(id)
	creds := providerToken{Athlete: "123", Access: "private-access", Refresh: "private-refresh", Expires: 1}
	if _, err := f.app.db.Exec("INSERT INTO connections(account,provider,athlete,credentials) VALUES ($1,$2,$3,$4)", m.ID, p.id, creds.Athlete, f.app.links.seal(m.ID, p, creds)); err != nil {
		t.Fatal(err)
	}
	return p
}

func checkStravaUpload(t *testing.T, r *http.Request) {
	t.Helper()
	const description = "Recorded with openballern · https://ballern.finn.wtf\nVirtual Ride. Speed and distance are simulated from recorded power."
	if r.FormValue("description") != description {
		t.Error("missing Strava recording credit or virtual ride description")
	}
	if r.FormValue("sport_type") != "VirtualRide" || r.Form.Has("trainer") ||
		r.FormValue("visibility") != "only_me" || r.FormValue("data_type") != "fit" {
		t.Error("unexpected stationary override, sport or privacy fields")
	}
}

func TestUploadAndResume(t *testing.T) {
	for _, test := range []struct{ id, path, job, activity string }{
		{"strava", "/api/v3/uploads", "/api/v3/uploads/888", "https://www.strava.com/activities/42"},
		{"intervals", "/api/v1/athlete/0/activities", "", "https://intervals.icu/activities/i42"},
		{"ridewithgps", "/api/v1/trips.json", "/api/v1/tasks/888.json", "https://ridewithgps.com/trips/42"},
	} {
		t.Run(test.id, func(t *testing.T) {
			var posts atomic.Int32
			f := withConnections(t, func(r *http.Request) (int, string) {
				if r.URL.Path == "/oauth/token" {
					if test.id != "strava" || r.FormValue("grant_type") != "refresh_token" || r.FormValue("refresh_token") != "private-refresh" {
						t.Error("bad refresh request")
					}
					return 200, `{"access_token":"private-rotated","refresh_token":"private-replacement","expires_at":4102444800,"token_type":"Bearer"}`
				}
				want := "Bearer private-access"
				if test.id == "strava" {
					want = "Bearer private-rotated"
				}
				if r.Header.Get("Authorization") != want {
					t.Error("incorrect provider authorization")
				}
				if r.Method == "POST" && r.URL.Path == test.path {
					posts.Add(1)
					file, head, err := r.FormFile("file")
					if err != nil {
						t.Error(err)
						return 400, ""
					}
					defer file.Close()
					b, _ := io.ReadAll(file)
					if !bytes.Equal(b, sampleFIT()) || head.Filename != "ride.fit" || r.FormValue("name") != "Climb & descend" || r.FormValue("account") != "" {
						t.Error("bad provider payload")
					}
					if test.id != "strava" && (r.FormValue("sport_type") != "" ||
						r.FormValue("description") != "Indoor trainer ride in openballern. Any route and elevation are simulated.") {
						t.Error("unexpected Strava metadata on another provider")
					}
					switch test.id {
					case "intervals":
						return 201, `{"activities":[{"id":"i42"}]}`
					case "strava":
						checkStravaUpload(t, r)
						return 201, `{"id_str":"888","id":888,"error":null,"activity_id":null}`
					case "ridewithgps":
						return 202, `{"task":{"id":888,"status":"pending","url":"https://elsewhere.test"}}`
					}
				}
				if r.Method == "GET" && r.URL.Path == test.job {
					if test.id == "strava" {
						return 200, `{"id":888,"activity_id":42}`
					}
					return 200, `{"task":{"id":888,"status":"completed","items":[{"item_type":"trip","item_id":42}]}}`
				}
				t.Error("unexpected provider request")
				return 500, ""
			})
			m, other := f.member(t, "alice"), f.member(t, "bob")
			p := addLink(t, f, m, test.id)
			postFIT(t, f, m, test.id, "999", sampleFIT(), 409)
			postFIT(t, f, other, test.id, "123", sampleFIT(), 409)
			out := postFIT(t, f, m, test.id, "123", sampleFIT(), 200)
			if test.job != "" {
				if out.Status != "processing" || out.Upload != "888" {
					t.Fatal("missing async receipt")
				}
				if retry := postFIT(t, f, m, test.id, "123", sampleFIT(), 200); retry != out {
					t.Fatal("lost pending job")
				}
				path := "/v1/connections/" + test.id + "/uploads/888"
				f.api(t, path, nil, other.Token, 404, nil)
				f.api(t, path, nil, m.Token, 200, &out)
			}
			if out.Activity != test.activity || out.Status != "complete" {
				t.Fatal("expected activity link")
			}
			if retry := postFIT(t, f, m, test.id, "123", sampleFIT(), 200); retry.Status != "duplicate" || retry.Activity != test.activity || posts.Load() != 1 {
				t.Fatal("duplicate sent")
			}
			if test.id == "strava" {
				creds, err := f.app.credentials(m.ID, p)
				if err != nil || creds.Refresh != "private-replacement" {
					t.Fatal("lost rotated token")
				}
			}
			if _, err := f.app.db.Exec("DELETE FROM connections WHERE account=$1", m.ID); err != nil {
				t.Fatal(err)
			}
			var n int
			if err := f.app.db.QueryRow("SELECT count(*) FROM upload_receipts").Scan(&n); err != nil || n != 0 {
				t.Fatal("receipt survived unlink")
			}
		})
	}
}

func TestFITBoundariesAndLinkIntegrity(t *testing.T) {
	f := withConnections(t, func(*http.Request) (int, string) { t.Fatal("unexpected upload"); return 500, "" })
	m := f.member(t, "sam")
	p := addLink(t, f, m, "intervals")
	for _, offset := range []int{0, 4, 8, 12, 16, 24} {
		data := sampleFIT()
		data[offset] ^= 1
		postFIT(t, f, m, p.id, "123", data, 400)
	}
	postFIT(t, f, m, p.id, "123", make([]byte, maxFIT+1), 413)
	if _, err := f.app.db.Exec("UPDATE connections SET athlete='other'"); err != nil {
		t.Fatal(err)
	}
	postFIT(t, f, m, p.id, "other", sampleFIT(), 503)
	var reply struct{ Ok, Revoked bool }
	f.api(t, "/v1/connections/intervals/disconnect", struct{}{}, m.Token, 200, &reply)
	if !reply.Ok || reply.Revoked {
		t.Fatal("broken credentials should be removable locally")
	}
}

func TestProviderErrorHandling(t *testing.T) {
	for _, test := range []struct {
		id     string
		code   int
		body   string
		want   int
		status string
	}{
		{"intervals", 307, "", 502, ""},
		{"intervals", 401, "private-token", 409, ""},
		{"intervals", 429, "", 429, ""},
		{"intervals", 200, `{"id":"i42"}`, 200, "duplicate"},
		{"intervals", 201, `{"id":"https://elsewhere.test"}`, 502, ""},
		{"ridewithgps", 202, `{"task":{"id":12,"status":"completed","errors":[{"code":"duplicate"}]}}`, 200, "duplicate"},
		{"ridewithgps", 202, `{"task":{"id":12,"status":"completed","errors":[{"code":"no_tracks","message":"private-request"}]}}`, 422, ""},
	} {
		f := withConnections(t, func(r *http.Request) (int, string) {
			if r.URL.Host == "elsewhere.test" {
				t.Error("followed provider redirect")
			}
			return test.code, test.body
		})
		m := f.member(t, "rider")
		addLink(t, f, m, test.id)
		if got := postFIT(t, f, m, test.id, "123", sampleFIT(), test.want); got.Status != test.status {
			t.Errorf("wrong status %s", got.Status)
		}
	}
}

func TestOnlyTerminalProviderErrorsClearPendingReceipt(t *testing.T) {
	var posts, polls atomic.Int32
	f := withConnections(t, func(r *http.Request) (int, string) {
		if r.Method == "POST" {
			posts.Add(1)
			return 202, `{"task":{"id":12,"status":"pending"}}`
		}
		if polls.Add(1) == 1 {
			return 429, ""
		}
		return 404, ""
	})
	m := f.member(t, "rider")
	addLink(t, f, m, "ridewithgps")
	for i, want := range []int32{1, 1, 2} {
		postFIT(t, f, m, "ridewithgps", "123", sampleFIT(), 200)
		if posts.Load() != want {
			t.Fatalf("unexpected provider POST at step %d", i)
		}
		if i < 2 {
			f.api(t, "/v1/connections/ridewithgps/uploads/12", nil, m.Token, []int{429, 404}[i], nil)
		}
	}
}
