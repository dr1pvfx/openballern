package main

import (
	"net/http"
	"testing"
)

func TestRejectedProviderGrants(t *testing.T) {
	for _, test := range []struct{ id, fields string }{
		{"intervals", `"athlete":{"id":"i4"},"scope":"ACTIVITY:READ"`},
		{"intervals", `"athlete":{"id":"i4"}`},
		{"ridewithgps", `"scope":"user"`},
		{"strava", `"athlete":{"id":42},"expires_at":4102444800,"refresh_token":"example","scope":"activity:read"`},
		{"strava", `"athlete":{"id":42},"expires_at":4102444800`},
	} {
		c := newConnections()
		p, _ := c.find(test.id)
		c.client.Transport = fakeService(func(*http.Request) (int, string) {
			return 200, `{"token_type":"Bearer","access_token":"fake",` + test.fields + "}"
		})
		if _, err := c.exchange(t.Context(), p, "code", "verifier", ""); err == nil {
			t.Errorf("%s accepted an invalid grant", test.id)
		}
	}
}

func TestUploadReceiptMustMatchJob(t *testing.T) {
	c := newConnections()
	p, _ := c.find("strava")
	req, _ := http.NewRequestWithContext(t.Context(), "GET", p.base+"/api/v3/uploads/42", nil)
	c.client.Transport = fakeService(func(*http.Request) (int, string) { return 200, `{"id":99,"activity_id":10}` })
	if _, err := c.uploadResponse(req, p, "42"); err != badProvider {
		t.Fatal("accepted a different job")
	}
	c.client.Transport = fakeService(func(*http.Request) (int, string) {
		return 200, `{"id":42,"error":"ride.fit duplicate of activity 123"}`
	})
	if out, err := c.uploadResponse(req, p, "42"); err != nil || out.Status != "duplicate" {
		t.Fatal("missed duplicate")
	}
}

func TestDisconnectCannotRaceUpload(t *testing.T) {
	f := withConnections(t, func(*http.Request) (int, string) { t.Fatal("unexpected external request"); return 500, "" })
	m := f.member(t, "rider")
	addLink(t, f, m, "intervals")
	release, ok := f.app.links.acquire(m.ID, "intervals")
	if !ok {
		t.Fatal("provider busy")
	}
	defer release()
	f.api(t, "/v1/connections/intervals/disconnect", struct{}{}, m.Token, 429, nil)
	postFIT(t, f, m, "intervals", "123", sampleFIT(), 429)
	if release, ok := f.app.links.acquire(m.ID, "strava"); !ok {
		t.Fatal("unrelated connection blocked")
	} else {
		release()
	}
}
