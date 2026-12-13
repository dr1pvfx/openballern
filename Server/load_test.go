package main

import (
	"bytes"
	"context"
	"encoding/base64"
	"net/http"
	"os"
	"strconv"
	"sync"
	"sync/atomic"
	"testing"
	"time"

	"github.com/coder/websocket"
	"github.com/coder/websocket/wsjson"
)

// A closed simulation with no option to target a remote listener. Only guest
// minting is in-process to avoid exhausting the public one-IP signup budget.
// All authorizations, ticks and snapshots run over real loopback sockets.
func TestLoopbackScale(t *testing.T) {
	size := os.Getenv("OZ_LOAD_RIDERS")
	if size == "" {
		t.Skip("set OZ_LOAD_RIDERS to run the local load simulation")
	}
	n, err := strconv.Atoi(size)
	if err != nil || n < 1 || n > 10000 {
		t.Fatal("choose 1–10000 local riders")
	}
	var design *string
	if os.Getenv("OZ_LOAD_DESIGNS") == "1" {
		// A custom kit with badges, sent once per connection like the Mac client.
		mark := "mask:" + base64.StdEncoding.EncodeToString(bytes.Repeat([]byte{0x55}, 128))
		data := `{"clubBike":"terraRace","jerseyName":"TEST","jerseyLogo":"` + mark + `","frameLogo":"` + mark + `","sleeveLogo":"` + mark + `","helmetLogo":"` + mark + `","frontWheel":"Zipp 404","rearWheel":"Zipp 858"}`
		value := base64.StdEncoding.EncodeToString([]byte(data))
		design = &value
		t.Logf("sharing %d bytes of cosmetics per rider", len(value))
	}
	f := local(t, func(a *app) {
		a.maxRiders = n
		a.trustProxy = true
	})
	ctx, cancel := context.WithTimeout(t.Context(), 70*time.Second)
	var workers sync.WaitGroup
	defer func() { cancel(); workers.Wait() }()
	var sampleWindow atomic.Bool
	var errors, frames, sent, totalBytes atomic.Int64
	counts := make([]atomic.Int64, n)
	slots := make(chan struct{}, 48)
	var dials sync.WaitGroup
	var first sync.Once
	report := func(err error) {
		if ctx.Err() != nil {
			return
		}
		errors.Add(1)
		first.Do(func() { t.Errorf("first transport error: %v", err) })
	}
	started := time.Now()
	for i := range n {
		slots <- struct{}{}
		dials.Add(1)
		workers.Go(func() {
			ticket, ok := f.app.makeGuest()
			if !ok {
				t.Error("could not mint test guest")
				<-slots
				dials.Done()
				return
			}
			dialCtx, stop := context.WithTimeout(ctx, 6*time.Second)
			// Simulate different loopback-proxied users with documentation
			// prefixes, exercising production limits without disabling them.
			ip := "2001:db8:" + strconv.FormatInt(int64(i), 16) + "::1"
			headers := http.Header{"Authorization": {"Bearer " + ticket.Token}, "X-Forwarded-For": {ip}}
			c, _, err := websocket.Dial(dialCtx, "ws"+f.URL[4:]+"/v1/ride?world=azure&band=1", &websocket.DialOptions{HTTPClient: f.Client(), HTTPHeader: headers})
			stop()
			<-slots
			dials.Done()
			if err != nil {
				report(err)
				return
			}
			defer c.CloseNow()
			workers.Go(func() {
				ticker := time.NewTicker(broadcastInterval)
				defer ticker.Stop()
				start := time.Now()
				initial := design
				for {
					m := sample(float64(i%1000)*0.1 + 10*time.Since(start).Seconds())
					m.Design, initial = initial, nil
					if err := wsjson.Write(ctx, c, m); err != nil {
						report(err)
						return
					}
					if sampleWindow.Load() {
						sent.Add(1)
					}
					select {
					case <-ctx.Done():
						return
					case <-ticker.C:
					}
				}
			})
			for {
				typ, b, err := c.Read(ctx)
				if err != nil {
					report(err)
					return
				}
				if typ != websocket.MessageText || !bytes.Contains(b, []byte(`"type":"state"`)) {
					t.Error("unexpected frame")
					return
				}
				if sampleWindow.Load() {
					frames.Add(1)
					totalBytes.Add(int64(len(b)))
					counts[i].Add(1)
				}
			}
		})
	}
	dials.Wait()
	time.Sleep(time.Second)
	if online := f.app.hub.online.Load(); online != int64(n) {
		t.Fatalf("joined %d of %d clients", online, n)
	}
	t.Logf("%d synthetic riders joined in %.2fs incl. 1s warmup", n, time.Since(started).Seconds())
	start := time.Now()
	sampleWindow.Store(true)
	time.Sleep(8 * time.Second)
	sampleWindow.Store(false)
	duration := time.Since(start).Seconds()
	active := 0
	for i := range counts {
		if counts[i].Load() > 0 {
			active++
		}
	}
	perRider := float64(frames.Load()) / duration / float64(n)
	t.Logf("over %.2fs: %d/%d clients received snapshots, %d ticks, %d frames, %.2f updates/s/client, %.1f MB/s JSON out, %d transport errors",
		duration, active, n, sent.Load(), frames.Load(), perRider, float64(totalBytes.Load())/1e6/duration, errors.Load())
	if active != n || perRider < 2 || errors.Load() > 0 || f.app.hub.online.Load() != int64(n) {
		t.Fatal("load acceptance bounds missed")
	}
}
