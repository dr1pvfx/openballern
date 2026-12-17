package main

import (
	"encoding/json"
	"testing"
	"time"
)

func TestDemandOnlyForOptedInRealMovement(t *testing.T) {
	for _, mode := range []string{"public", "demo", "guest", "room", "virtual", "paused", "bad-jump", "no-consent", "no-fix", "stopped", "revoked", "short", "disabled"} {
		t.Run(mode, func(t *testing.T) {
			h := newHub(nil)
			if mode != "disabled" {
				h.demand = make(chan int, 8)
			}
			p := &peer{key: roomKey{world: "gpx-abc"}, frames: make(chan []byte, 1)}
			p.ID = "test"
			p.expires = time.Now().Add(time.Hour)
			p.Guest = mode == "guest"
			p.demo = mode == "demo"
			if mode == "room" {
				p.key.code = "PRIVATE"
			}
			if mode == "virtual" {
				p.key.world = "azure"
			}
			now := time.Now()
			h.apply(event{kind: "join", p: p, when: now})
			for i := 0; i <= 10; i++ {
				m := markerTick(float64(i * 10))
				m.LiveMap = true
				m.PublicRide = mode == "no-consent"
				m.MapDemand = mode != "no-consent"
				if mode == "short" && i > 2 || mode == "revoked" && i%3 == 2 {
					m.MapDemand = false
				}
				if mode == "no-fix" {
					m.Latitude, m.Longitude = nil, nil
				}
				if mode == "bad-jump" {
					m.Distance *= 10
				}
				if mode == "paused" {
					m.Paused = true
				}
				if mode == "stopped" {
					m.Speed = 0
					m.Distance = 0
				}
				h.apply(event{kind: "tick", p: p, when: now.Add(time.Duration(i) * time.Second), msg: m})
			}
			if mode == "public" {
				if len(h.demand) != 1 || <-h.demand != 8192*16384+8192 {
					t.Fatal("expected one vote for the entire visit")
				}
				h.rooms[p.key].publish(now, 0)
				var state struct{ MapDemand bool }
				if json.Unmarshal(<-p.frames, &state) != nil || !state.MapDemand {
					t.Fatal("missing capability")
				}
			} else if len(h.demand) != 0 {
				t.Fatal("unexpected contribution")
			}
		})
	}
}

func TestDemandGridAndReentry(t *testing.T) {
	m := markerTick(5)
	m.LiveMap, m.MapDemand = true, true
	n := markerTick(6)
	n.LiveMap, n.MapDemand = true, true
	*n.Longitude = 180
	q := make(chan int, 5)
	v := tileVotes{enabled: true}
	v.observe(m, m, 25, q)
	v.observe(m, n, 50, q)
	v.observe(n, n, 30, q)
	v.observe(n, m, 10, q)
	v.observe(m, m, 30, q)
	if len(q) != 2 || <-q != 8192*16384+8192 || <-q != 8192 {
		t.Fatal("duplicate vote or incorrect dateline")
	}
	*n.Latitude = 89
	if _, ok := demandCell(n); ok {
		t.Fatal("out of range")
	}
}

func TestDemandPriorityAndCompletion(t *testing.T) {
	key := randomID(32)
	t.Setenv("OPENBALLERN_MAP_REVIEW_TOKEN", key)
	f := local(t)
	const path = "/v1/map-demand"
	f.api(t, path, nil, "", 403, nil)
	f.api(t, path, map[string]int{"x": 0, "y": 1, "visits": 1}, "", 403, nil)
	h := newHub(f.app.db)
	h.demand = make(chan int, 4)
	for _, cell := range []int{1, 2, 2, 2} {
		h.demand <- cell
	}
	close(h.demand)
	h.collectDemand(make(chan struct{}))
	var items []enhancement
	f.api(t, path, nil, key, 200, &items)
	if len(items) != 2 || items[0] != (enhancement{0, 2, 3, 3}) || items[1].Pending != 1 {
		t.Fatal(items)
	}
	if err := h.db.addDemand(map[int]int{2: 1}); err != nil {
		t.Fatal(err)
	}
	complete := map[string]int{"x": 0, "y": 2, "visits": 3}
	f.api(t, path, complete, key, 200, nil)
	f.api(t, path, complete, key, 409, nil)
	f.api(t, path, map[string]int{"y": 2, "visits": 4}, key, 400, nil)
	f.api(t, path, nil, key, 200, &items)
	if len(items) != 2 || items[1] != (enhancement{0, 2, 4, 1}) {
		t.Fatal(items)
	}
	complete["visits"] = 4
	f.api(t, path, complete, key, 200, nil)
	f.api(t, path, nil, key, 200, &items)
	if len(items) != 1 || items[0].Y != 1 {
		t.Fatal(items)
	}
}
