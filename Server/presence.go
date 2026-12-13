package main

import (
	"errors"
	"time"
)

// Inspect the live peers on their owning goroutine. These closures only
// touch in-memory data. Complete DB work before waiting on the room loop.
func (h *hub) inspect(fn func()) error {
	done := make(chan struct{})
	e := event{kind: "inspect", inspect: func() { fn(); close(done) }}
	select {
	case h.events <- e:
	case <-h.done:
		return errors.New("hub stopped")
	}
	select {
	case <-done:
		return nil
	case <-h.done:
		return errors.New("hub stopped")
	}
}

type eviction struct {
	ride    string
	account string // empty evicts the whole cancelled ride
}

func (h *hub) evict(list []eviction) error {
	if len(list) == 0 {
		return nil
	}
	return h.inspect(func() {
		now := time.Now()
		for _, e := range list {
			if r := h.scheduled[e.ride]; r != nil {
				for _, p := range r.peers {
					if e.account == "" || p.ID == e.account {
						h.detach(p, now, nil)
					}
				}
			}
		}
	})
}

func (p *peer) joinable(now time.Time) bool {
	return p != nil && !p.Guest && p.active(now) && now.Before(p.expires)
}

// A planned ride can start without the host. Once underway use the host's
// current distance, or the earliest active participant if the host is away.
func (h *hub) eventLeader(ride, host string, now time.Time) *peer {
	r := h.scheduled[ride]
	if r == nil {
		return nil
	}
	if p := r.peers[host]; p.joinable(now) {
		return p
	}
	var first *peer
	for _, p := range r.peers {
		if p.joinable(now) && (first == nil || p.joined.Before(first.joined) || p.joined.Equal(first.joined) && p.ID < first.ID) {
			first = p
		}
	}
	return first
}

func (out *socialView) addPresence(h *hub, now time.Time) {
	visible := make(map[string]bool, len(out.Rides))
	for i := range out.Rides {
		ride := &out.Rides[i]
		visible[ride.ID] = true
		ride.Live = h.eventLeader(ride.ID, "", now) != nil
	}
	for i := range out.Friends {
		f := &out.Friends[i]
		p := h.users[f.id]
		if f.Status == "friend" && p.joinable(now) && p.friends && (p.schedule == "" || visible[p.schedule]) {
			f.Live = true
			f.LiveWorld = p.key.world
			f.LiveDemo = p.demo
		}
	}
}

func (h *hub) friendTarget(id string) (joinTarget, string, error) {
	var t joinTarget
	var schedule string
	err := h.inspect(func() {
		p := h.users[id]
		if p.joinable(time.Now()) && p.friends {
			t = joinTarget{World: p.key.world, Room: p.key.code, Band: p.band, Distance: p.previous.Distance, Demo: p.demo}
			schedule = p.schedule
		}
	})
	if err == nil && t.World == "" {
		err = unavailableFriend
	}
	return t, schedule, err
}
