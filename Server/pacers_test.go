package main

import (
	"context"
	"encoding/json"
	"fmt"
	"math"
	"testing"
	"time"

	"github.com/coder/websocket/wsjson"
)

type pacerFrame struct {
	testFrame
	Pacer *pacerOffer
}

func TestPacerFormation(t *testing.T) {
	now := time.Unix(1750000000, 0)
	for _, world := range []string{"glenmore", "azure", "summitpass", "desertstraight"} {
		t.Run(world, func(t *testing.T) {
			lap := laps[world]
			p := newBotPack(world, lap, lap-32, now)
			if len(p.groups) == 0 || lap >= 8000 && len(p.groups) < 4 {
				t.Fatal("missing groups")
			}
			for i := range 241 {
				p.advance(now.Add(time.Duration(i) * broadcastInterval))
				for _, g := range p.groups {
					lead := g[0]
					if len(g) < 4 || len(g) > 6 || !lead.Pacer || !lead.Bot || lead.work != 0 {
						t.Fatal("invalid pacer", lead.publicRider)
					}
					last := lead
					for _, b := range g[1:] {
						gap := last.Distance - b.Distance
						if gap < 2 || gap > 5 || math.Abs(lead.Speed-b.Speed) > 0.1 || b.Pacer || !b.Bot ||
							b.Distance < 0 || b.position < 0 || b.position >= lap {
							t.Fatal("broken formation", gap, b.publicRider)
						}
						last = b
					}
				}
			}
		})
	}
}

func TestPacerSelectionAndRelease(t *testing.T) {
	now := time.Unix(1750000000, 0)
	h := newHub(nil)
	key := roomKey{world: "azure"}
	join := func(id string) *peer {
		p := testPeer(id, key)
		p.band = false
		h.apply(event{kind: "join", p: p, when: now})
		return p
	}
	a, b := join("one"), join("two")
	r := h.rooms[key]
	read := func(p *peer) pacerFrame {
		t.Helper()
		var frame pacerFrame
		if len(p.frames) == 0 || json.Unmarshal(<-p.frames, &frame) != nil {
			t.Fatal("invalid frame")
		}
		return frame
	}
	tick := func(m message) pacerFrame {
		t.Helper()
		h.apply(event{kind: "tick", p: a, when: now, msg: m})
		h.apply(event{kind: "tick", p: b, when: now, msg: sample(7999)})
		r.publish(now, 8000)
		other := read(b)
		if other.Pace != 0 || other.Pacer == nil || other.Pacer.Joined {
			t.Fatal("bystander affected", other)
		}
		return read(a)
	}
	m := sample(7999)
	first := tick(m)
	if first.Count != 2 || len(first.Riders) < 3 || first.Pace != 0 || first.Pacer == nil || first.Pacer.Joined || first.Pacer.Gap < 25 || first.Pacer.Gap > 36 ||
		first.Riders[0].ID != b.ID || first.Riders[1].ID != first.Pacer.ID || !first.Riders[1].Pacer {
		t.Fatal("missing public offer across lap seam", first)
	}
	m.PacerID = first.Riders[2].ID
	if v := tick(m); v.Pace != 0 || v.Pacer == nil || v.Pacer.Joined {
		t.Fatal("accepted a follower")
	}
	m.PacerID = first.Pacer.ID
	if !m.valid() {
		t.Fatal("invalid pacer ID")
	}
	v := tick(m)
	if v.Pacer == nil || !v.Pacer.Joined || v.Pace <= v.Pacer.Speed || v.Pace > v.Pacer.Speed+2.51 || a.band || a.position != 7999 || a.pending.meters != 0 {
		t.Fatal("pacer did not engage cleanly", v)
	}
	for _, change := range []func(*message){
		func(x *message) { x.Paused = true }, func(x *message) { x.Speed = 0 }, func(x *message) { x.Watts = 0 }, func(x *message) { x.RPM = 0 },
	} {
		stopped := m
		change(&stopped)
		if f := tick(stopped); f.Pace != 0 {
			t.Fatal("assisted an idle rider")
		}
	}
	m.Distance = 8040
	if v := tick(m); v.Pacer == nil || v.Pace <= 0 || v.Pace >= v.Pacer.Speed {
		t.Fatal("failed to ease off when ahead", v)
	}
	m.PacerID = ""
	if v := tick(m); v.Pace != 0 || v.Pacer == nil || v.Pacer.Joined {
		t.Fatal("still pacing after leave", v)
	}
	a.band = true
	if v := tick(m); v.Pacer != nil {
		t.Fatal("pacer interfered with Stay together")
	}
	a.band = false
	for i := range maxNearby - 1 {
		p := join(fmt.Sprint(i))
		h.apply(event{kind: "tick", p: p, when: now, msg: sample(8041)})
	}
	m.PacerID = first.Pacer.ID
	h.apply(event{kind: "tick", p: a, when: now, msg: m})
	r.publish(now, 8000)
	full := read(a)
	if full.Pace != 0 || full.Pacer != nil || len(full.Riders) != maxNearby {
		t.Fatal("phantom pack", full)
	}
	for _, x := range full.Riders {
		if x.Bot {
			t.Fatal("displaced a person")
		}
	}
}

func TestPacerSprintAndRange(t *testing.T) {
	now := time.Unix(1750000000, 0)
	for _, world := range []string{"azure", "glenmore"} {
		lap := laps[world]
		pack := newBotPack(world, lap, 0, now)
		p := testPeer("one", roomKey{world: world})
		p.band = false
		m := sample(0)
		m.PacerID = pack.groups[0][0].ID
		p.advance(m, now, lap)
		for _, pos := range []float64{sprintStart(lap) - 50, sprintStart(lap), sprintStart(lap) + 199} {
			p.position = pos
			pack.groups[0][0].position = math.Mod(pos+10, lap)
			_, o := pack.offer(p, now)
			if o == nil || !o.Joined || o.pace(p, lap, now) != 0 {
				t.Fatal("assistance in sprint", world, pos)
			}
		}
		p.position = 0
		pack.groups[0][0].position = 50
		_, o := pack.offer(p, now)
		if o == nil || o.pace(p, lap, now) == 0 {
			t.Fatal("pace did not resume after sprint")
		}
		if _, o := pack.offer(p, now.Add(3*time.Second)); o != nil {
			t.Fatal("offered stale rider a pacer")
		}
		pack.groups[0][0].position = 170
		if _, o := pack.offer(p, now); o != nil {
			t.Fatal("followed a distant group")
		}
	}
}

func TestPacerSocket(t *testing.T) {
	f := local(t)
	var guest ticket
	f.api(t, "/v1/guest", struct{}{}, "", 200, &guest)
	m := sample(0)
	ctx, cancel := context.WithTimeout(t.Context(), 5*time.Second)
	defer cancel()
	c, err := f.dial(ctx, guest.Token, "world=azure&demo=1")
	if err != nil {
		t.Fatal(err)
	}
	defer c.CloseNow()
	receive := func(joined bool) pacerFrame {
		t.Helper()
		if err := wsjson.Write(ctx, c, m); err != nil {
			t.Fatal(err)
		}
		for {
			var frame pacerFrame
			if err := wsjson.Read(ctx, c, &frame); err != nil {
				t.Fatal(err)
			}
			if frame.Count != 1 || len(frame.Riders) == 0 || frame.Pacer == nil || frame.Pacer.ID != frame.Riders[0].ID {
				t.Fatal(frame)
			}
			if frame.Pacer.Joined == joined {
				if (frame.Pace > 0) != joined {
					t.Fatal("unexpected target", frame)
				}
				return frame
			}
		}
	}
	m.PacerID = receive(false).Pacer.ID
	receive(true)
	m.PacerID = ""
	receive(false)
}

func TestPacerPassingGroups(t *testing.T) {
	now := time.Unix(1750000000, 0)
	pack := newBotPack("azure", 8000, 0, now)
	p := testPeer("one", roomKey{world: "azure"})
	p.band = false
	m := sample(0)
	m.PacerID = pack.groups[0][0].ID
	p.advance(m, now, 8000)
	pack.groups[0][0].position = 145
	pack.groups[1][0].position = 1
	_, offer := pack.offer(p, now)
	if offer == nil || offer.ID != m.PacerID || !offer.Joined {
		t.Fatal("pacer changed during pass")
	}
	pack.groups[0][0].position = 161
	_, offer = pack.offer(p, now)
	if offer == nil || offer.ID != pack.groups[1][0].ID || offer.Joined || offer.pace(p, 8000, now) != 0 {
		t.Fatal("transferred to another group")
	}
	for _, bad := range []message{{Type: "finish", PacerID: m.PacerID}, {Type: "cheer", ID: "one", PacerID: m.PacerID}, {Type: "tick", Bike: "brff", PacerID: "not-a-bot"}} {
		if bad.valid() {
			t.Fatal("invalid pacer request accepted", bad)
		}
	}
}

func TestPacerRequiresPreviousOffer(t *testing.T) {
	now := time.Unix(1750000000, 0)
	h := newHub(nil)
	key := roomKey{world: "azure"}
	p := testPeer("one", key)
	p.band = false
	h.apply(event{kind: "join", p: p, when: now})
	r := h.rooms[key]
	r.bots = newBotPack(key.world, 8000, 0, now)
	lead := r.bots.groups[0][0]
	tick := func(gap float64) float64 {
		m := sample(8000 + lead.position - gap)
		m.PacerID = lead.ID
		h.apply(event{kind: "tick", p: p, when: now, msg: m})
		r.publish(now, 8000)
		return readFrame(t, p).Pace
	}
	if tick(145) != 0 || p.offeredPacer != "" {
		t.Fatal("joined outside invitation range")
	}
	if tick(30) != 0 || p.offeredPacer != lead.ID {
		t.Fatal("joined without an offer")
	}
	if tick(30) == 0 || tick(145) == 0 {
		t.Fatal("lost selection within follow range")
	}
	if tick(170) != 0 || tick(145) != 0 || tick(30) != 0 {
		t.Fatal("expired selection resumed automatically")
	}
}
