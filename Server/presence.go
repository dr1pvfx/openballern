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

// The server advertises this capability before clients start sending
// public ticks. Older clients may have promised their rider a private room.
func (p *peer) supportsPublicRide() bool {
	return !p.Guest && p.schedule == ""
}

func (p *peer) publicRide() bool {
	return p.supportsPublicRide() && p.previous.PublicRide
}

func (p *peer) allowsRoamJoin() bool {
	return p.supportsPublicRide() && p.space != "grid" && trackWorld.MatchString(p.key.world) &&
		(p.key.code != "" || len(p.key.world) == 36)
}

func (p *peer) routePosition(now time.Time) bool {
	return p.publicRide() && !p.roaming && p.sharing(now) && p.previous.RouteBearing != nil
}

func (p *peer) listed(now time.Time) bool {
	// A paused public ride still has a live marker. Scoring, pacing and
	// scheduled ride leaders continue to require active movement updates.
	if p != nil && p.publicRide() {
		if !p.mapFresh(now) {
			return false
		}
	} else if !p.joinable(now) || !p.friends {
		return false
	}
	if p.space == "grid" {
		return p.previous.GridX != nil && p.previous.GridZ != nil && p.previous.Heading != nil &&
			(p.publicRide() || (p.previous.Friends != nil && *p.previous.Friends))
	}
	return !p.roaming || (p.allowsRoamJoin() && p.sharing(now) && p.previous.RoamBearing != nil)
}

func (ride *plannedRide) attending(username string) bool {
	if ride.Host == username {
		return true
	}
	for _, guest := range ride.Guests {
		if guest.Username == username && guest.RSVP == "going" {
			return true
		}
	}
	return false
}

func (out *socialView) addPresence(h *hub, now time.Time) {
	// readRides only returns the viewer's own calendar. Filter declined and
	// closed entries here too, before adding any identifying friend data.
	visible := make(map[string]*plannedRide, len(out.Rides))
	for i := range out.Rides {
		ride := &out.Rides[i]
		ride.Live = ride.RSVP != "declined" && now.Unix() >= ride.StartsAt-rideEarly &&
			now.Unix() < ride.StartsAt+rideWindow && h.eventLeader(ride.ID, "", now) != nil
		if ride.Live {
			visible[ride.ID] = ride
		}
	}
	for i := range out.Friends {
		f := &out.Friends[i]
		p := h.users[f.id]
		if f.Status != "friend" || !p.listed(now) {
			continue
		}
		if p.schedule != "" {
			ride := visible[p.schedule]
			if ride == nil || ride.World != p.key.world || !ride.attending(f.Username) {
				continue
			}
			f.LiveEvent = p.schedule
		}
		f.Live = true
		f.LiveWorld = p.key.world
		f.LiveDemo = p.demo
		f.LiveBand = p.band
		f.LiveDistance = p.previous.Distance
		f.LiveRoam = p.roaming
		f.LiveRoutePosition = p.routePosition(now)
	}
}

func (h *hub) friendTarget(id string) (joinTarget, string, error) {
	var t joinTarget
	var schedule string
	err := h.inspect(func() {
		p := h.users[id]
		now := time.Now()
		if !p.listed(now) {
			return
		}
		t = joinTarget{World: p.key.world, Room: p.key.code, Band: p.band, Distance: p.previous.Distance, Demo: p.demo}
		schedule = p.schedule
		if p.space == "grid" {
			t.Distance = 0
			x, z, heading := *p.previous.GridX, *p.previous.GridZ, *p.previous.Heading
			t.GridX, t.GridZ, t.RoamBearing = &x, &z, &heading
		} else if p.roaming {
			t.Distance, t.Band = 0, false
			lat, lon, bearing := *p.previous.Latitude, *p.previous.Longitude, *p.previous.RoamBearing
			t.RoamLatitude, t.RoamLongitude, t.RoamBearing = &lat, &lon, &bearing
		} else if p.routePosition(now) {
			lat, lon, bearing := *p.previous.Latitude, *p.previous.Longitude, *p.previous.RouteBearing
			t.RouteLatitude, t.RouteLongitude, t.RouteBearing = &lat, &lon, &bearing
		}
	})
	if err == nil && t.World == "" {
		err = unavailableFriend
	}
	return t, schedule, err
}
