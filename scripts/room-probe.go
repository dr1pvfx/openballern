// Run from Server with go run ../scripts/room-probe.go URL ROOM.
// One disposable guest on an independent machine, paired with the Swift test.
package main

import (
	"context"
	"encoding/json"
	"errors"
	"fmt"
	"io"
	"log"
	"net/http"
	"net/netip"
	"net/url"
	"os"
	"regexp"
	"strings"
	"time"

	"github.com/coder/websocket"
	"github.com/coder/websocket/wsjson"
)

func main() {
	if len(os.Args) != 3 {
		log.Fatal("Usage: room-probe SERVER_URL ROOM")
	}
	base, err := url.Parse(os.Args[1])
	room := strings.ToUpper(os.Args[2])
	if err != nil || base.Hostname() == "" || base.User != nil || base.RawQuery != "" || base.Fragment != "" ||
		(base.Path != "" && base.Path != "/") || !regexp.MustCompile("^[A-Z0-9]{1,16}$").MatchString(room) {
		log.Fatal("Supply a server origin and a 1–16 character alphanumeric room")
	}
	ip, _ := netip.ParseAddr(base.Hostname())
	if base.Scheme != "https" && !(base.Scheme == "http" && (ip.IsLoopback() || strings.EqualFold(base.Hostname(), "localhost"))) {
		log.Fatal("Use HTTPS or a local loopback URL")
	}
	if err := probe(base, room); err != nil {
		log.Fatal(err)
	}
}

func probe(base *url.URL, room string) error {
	ctx, cancel := context.WithTimeout(context.Background(), 55*time.Second)
	defer cancel()
	client := &http.Client{CheckRedirect: func(*http.Request, []*http.Request) error { return http.ErrUseLastResponse }}
	req, err := http.NewRequestWithContext(ctx, "POST", base.JoinPath("v1/guest").String(), strings.NewReader("{}"))
	if err != nil {
		return errors.New("invalid guest request")
	}
	req.Header.Set("Content-Type", "application/json")
	r, err := client.Do(req)
	if err != nil {
		return errors.New("could not connect to the server")
	}
	var auth struct{ Token string }
	err = json.NewDecoder(io.LimitReader(r.Body, 4096)).Decode(&auth)
	r.Body.Close()
	if err != nil || r.StatusCode != 200 || len(auth.Token) != 43 {
		return errors.New("guest signup failed")
	}
	headers := http.Header{"Authorization": {"Bearer " + auth.Token}}
	defer func() {
		end, stop := context.WithTimeout(context.Background(), 5*time.Second)
		defer stop()
		req, err := http.NewRequestWithContext(end, "POST", base.JoinPath("v1/logout").String(), nil)
		if err != nil {
			return
		}
		req.Header = headers
		if res, err := client.Do(req); err == nil {
			res.Body.Close()
		}
	}()
	u := base.JoinPath("v1/ride")
	u.Scheme = "ws" + strings.TrimPrefix(u.Scheme, "http")
	u.RawQuery = url.Values{"world": {"azure"}, "demo": {"1"}, "band": {"1"}, "room": {room}}.Encode()
	ws, _, err := websocket.Dial(ctx, u.String(), &websocket.DialOptions{HTTPClient: client, HTTPHeader: headers})
	if err != nil {
		return errors.New("guest ride upgrade failed")
	}
	defer ws.CloseNow()
	if err := wsjson.Write(ctx, ws, map[string]any{"type": "tick", "distance": 150, "ascent": 1.0, "bike": "brff"}); err != nil {
		return errors.New("could not start guest ride")
	}
	fmt.Println("guest ready")
	start := time.Time{}
	seen, cheered, gotCheer, band, green := false, false, false, false, false
	best := 0.0
	for {
		var evt struct {
			Type   string
			Count  int
			Riders []struct {
				ID   string
				Bike string
			}
			Green            bool
			Best, Last, Pace float64
		}
		if err := wsjson.Read(ctx, ws, &evt); err != nil {
			return errors.New("guest ride closed before the test completed")
		}
		if evt.Type == "cheer" {
			gotCheer = true
			continue
		}
		if len(evt.Riders) > 0 && evt.Count == 2 {
			if !seen {
				start = time.Now()
				seen = true
				fmt.Println("both present, peer bike", evt.Riders[0].Bike)
			}
			if !cheered && time.Since(start) > 1*time.Second {
				if err := wsjson.Write(ctx, ws, map[string]any{"type": "cheer", "id": evt.Riders[0].ID}); err != nil {
					return errors.New("guest cheer failed")
				}
				cheered = true
			}
		}
		if evt.Green {
			green = true
		}
		if evt.Pace > 0 {
			band = true
		}
		if evt.Last > 0 {
			best = evt.Last
		}
		d, speed := 150.0, 0.0
		if seen {
			speed = 18
			d += time.Since(start).Seconds() * speed
		}
		if err := wsjson.Write(ctx, ws, map[string]any{"type": "tick", "distance": d, "speed": speed, "watts": 270, "rpm": 92, "ascent": 1.0, "bike": "brff", "color": 12345, "paused": false}); err != nil {
			return errors.New("guest tick failed")
		}
		if seen && time.Since(start) > 23*time.Second {
			break
		}
	}
	fmt.Printf("saw native=%t cheered=%t received=%t band=%t sprint=%.2fs green=%t\n", seen, cheered, gotCheer, band, best, green)
	wsjson.Write(ctx, ws, map[string]any{"type": "finish"})
	ws.Close(websocket.StatusNormalClosure, "")
	if !seen || !cheered || !gotCheer || !band || !green || best <= 0 {
		return errors.New("not all room checks completed")
	}
	return nil
}
