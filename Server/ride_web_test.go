package main

import (
	"context"
	"net/http"
	"strings"
	"testing"
	"time"

	"github.com/coder/websocket"
	"github.com/coder/websocket/wsjson"
)

func TestWebRideSession(t *testing.T) {
	f := local(t)
	rider := f.member(t, "browser")
	native := f.member(t, "native")
	ctx, cancel := context.WithTimeout(t.Context(), 10*time.Second)
	defer cancel()
	proto := webRideProtocol + rider.ID
	measured := measuredProtocol + rider.ID
	const q = "world=azure&room=TOGETHER&demo=1"
	dial := func(origin, protocol, query, token string) (*websocket.Conn, error) {
		header := http.Header{"Cookie": {"openballern_dev=" + token}}
		if origin != "" {
			header.Set("Origin", origin)
		}
		var protocols []string
		if protocol != "" {
			protocols = []string{protocol}
		}
		c, _, err := websocket.Dial(ctx, "ws"+strings.TrimPrefix(f.URL, "http")+"/v1/ride?"+query, &websocket.DialOptions{
			HTTPClient: f.Client(), HTTPHeader: header, Subprotocols: protocols,
		})
		return c, err
	}
	for _, tt := range [][4]string{
		{f.URL, measured, q, rider.Token}, {f.URL, measured, "world=azure", rider.Token},
		{f.URL, measured, "world=azure&demo=0", native.Token}, {f.URL, proto, "world=azure&demo=0", rider.Token},
		{f.URL, measured, "world=azure&demo=0&demo=1", rider.Token},
		{"", proto, q, rider.Token}, {"https://example.org", proto, q, rider.Token},
		{"https" + f.URL[4:], proto, q, rider.Token}, {f.URL, "", q, rider.Token},
		{f.URL, proto, q, ""}, {f.URL, proto, q, native.Token},
		{f.URL, proto, "world=gpx-abcd&demo=1", rider.Token},
		{f.URL, measured, "world=gpx-abcd&demo=0", rider.Token},
		{f.URL, measured, "world=" + gridWorld + "&space=atlas&demo=0", rider.Token},
		{f.URL, proto, "world=" + gridWorld + "&space=grid&space=grid&demo=1", rider.Token},
		{f.URL, proto, "world=azure", rider.Token}, {f.URL, proto, q + "&demo=0", rider.Token},
	} {
		if c, err := dial(tt[0], tt[1], tt[2], tt[3]); err == nil {
			c.CloseNow()
			t.Fatal("accepted invalid browser handshake")
		}
	}
	for _, route := range []string{"gpx-0123456789abcdef0123456789abcdef", atlasWorld + "&space=atlas", gridWorld + "&space=grid"} {
		c, err := dial(f.URL, measured, "world="+route+"&demo=0", rider.Token)
		if err != nil {
			t.Fatal(err)
		}
		if c.Subprotocol() != measured {
			t.Fatal("measured route subprotocol missing")
		}
		c.CloseNow()
	}
	other, err := f.dial(ctx, native.Token, "world=azure&room=TOGETHER")
	if err != nil {
		t.Fatal(err)
	}
	defer other.CloseNow()
	join := func() *websocket.Conn {
		c, err := dial(f.URL, proto, q, rider.Token)
		if err != nil {
			t.Fatal(err)
		}
		t.Cleanup(func() { c.CloseNow() })
		if c.Subprotocol() != proto {
			t.Fatal("missing web protocol")
		}
		return c
	}
	send := func(c *websocket.Conn, distance float64) {
		if err := wsjson.Write(ctx, c, sample(distance)); err != nil {
			t.Fatal(err)
		}
	}
	see := func(c *websocket.Conn, id string, demo bool) {
		for {
			var frame struct {
				Count  int
				Riders []publicRider
			}
			if err := wsjson.Read(ctx, c, &frame); err != nil {
				t.Fatal(err)
			}
			if len(frame.Riders) == 0 || frame.Riders[0].Watts == 0 {
				continue
			}
			if frame.Count != 2 || len(frame.Riders) != 1 || frame.Riders[0].ID != id || frame.Riders[0].Demo != demo {
				t.Fatal("wrong nearby rider or class")
			}
			return
		}
	}
	meter, err := dial(f.URL, measured, "world=azure&room=TOGETHER&demo=0", rider.Token)
	if err != nil {
		t.Fatal(err)
	}
	if meter.Subprotocol() != measured {
		t.Fatal("missing measured protocol")
	}
	send(other, 7)
	send(meter, 9)
	see(other, rider.ID, false)
	meter.CloseNow()
	// Drain queued frames by starting a fresh observer.
	other.CloseNow()
	other, err = f.dial(ctx, native.Token, "world=azure&room=TOGETHER")
	if err != nil {
		t.Fatal(err)
	}
	defer other.CloseNow()
	web := join()
	send(other, 8)
	send(web, 10)
	see(web, native.ID, false)
	see(other, rider.ID, true)
	web.CloseNow()
	again := join()
	send(again, 15)
	see(again, native.ID, false)
	f.api(t, "/v1/logout", struct{}{}, rider.Token, 200, nil)
	for {
		if _, _, err := again.Read(ctx); err != nil {
			break
		}
	}
	if ctx.Err() != nil {
		t.Fatal("browser session not revoked")
	}
	if c, err := dial(f.URL, proto, q, rider.Token); err == nil {
		c.CloseNow()
		t.Fatal("revoked session reconnected")
	}
}
