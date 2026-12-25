package main

import (
	"math"
	"math/rand/v2"
	"time"
)

// The first rider sets a steady effort. The rest of the group follows that
// wheel, with independent cadence, small changes of spacing and shared hills.
type paceGroup []*rideBot

func (p *botPack) addGroups(seed uint64, rng *rand.Rand, start float64, count int, reserve []int) {
	solos := len(p.order)
	for i := range count {
		// Put the first group in view, then scatter the others at irregular
		// intervals. They cross paths naturally as their different speeds
		// carry them around the course. Never spawn a new group per viewer.
		index := 0
		if i > 0 {
			index = int((float64(i) + 0.6*rng.Float64() - 0.3) * float64(solos) / float64(count))
		}
		lead := p.order[index]
		if i == 0 {
			lead.position = math.Mod(start+26+9*rng.Float64(), p.lap)
		}
		lead.Distance = p.lap + lead.position // leave space behind it at lap zero
		lead.Pacer, lead.Color = true, 0xffdc27
		lead.work, lead.recovery = 0, 0
		lead.baseWatts = 125 + 45*float64(rng.IntN(4))
		group := paceGroup{lead}
		size := 4 + rng.IntN(3)
		if p.lap <= 400 {
			size = 4
		}
		for range size - 1 {
			b := newRideBot(seed, reserve[0], rng.Float64()*900)
			reserve = reserve[1:]
			b.following = true
			b.work, b.recovery = 0, 0
			b.baseWatts = lead.baseWatts * (0.78 + 0.16*rng.Float64())
			group = append(group, b)
			p.order = append(p.order, b)
		}
		p.groups = append(p.groups, group)
	}
}

func (g paceGroup) follow(p *botPack, dt float64) {
	lead := g[0]
	for i, b := range g[1:] {
		// Keep wheels separated even at the extremes of the small surges.
		s, c := math.Sincos((b.seconds + dt) / 6)
		b.Distance = lead.Distance - 3.4*float64(i+1) - 0.45*s
		b.position = math.Mod(b.Distance, p.lap)
		b.Speed = lead.Speed - 0.45*c/6
		b.pedal(p.rise(b.position), dt)
		b.frame = nil
	}
}

type pacerOffer struct {
	ID     string  `json:"id"`
	Name   string  `json:"name"`
	Speed  float64 `json:"speed"`
	Gap    float64 `json:"gap"`
	Size   int     `json:"size"`
	Joined bool    `json:"joined"`
}

// Only the lead of an actual nearby group can be followed. Keep the rider's
// choice as two groups pass each other, with some slack through sprint gates.
// An expired choice never transfers automatically to a different leader.
func (p *botPack) offer(me *peer, now time.Time) (paceGroup, *pacerOffer) {
	if me.band || now.Sub(me.at) >= 3*time.Second {
		return nil, nil
	}
	var closest paceGroup
	var offer pacerOffer
	for _, g := range p.groups {
		lead := g[0]
		gap := math.Remainder(lead.position-me.position, p.lap)
		joined := me.previous.PacerID == lead.ID
		if joined {
			if math.Abs(gap) > 160 {
				continue
			}
		} else if gap < -40 || gap > 100 || closest != nil && math.Abs(gap) >= math.Abs(offer.Gap) {
			continue
		}
		closest = g
		offer = pacerOffer{lead.ID, lead.Name, lead.Speed, gap, len(g), joined}
		if joined {
			break
		}
	}
	if closest == nil {
		return nil, nil
	}
	return closest, &offer
}

// Ease into the group as the rider pedals. This is a target speed for the
// normal band physics. The rider follows without a jump in course distance.
func (o *pacerOffer) pace(me *peer, lap float64, now time.Time) float64 {
	m := me.previous
	if !o.Joined || !me.active(now) || m.Speed <= 0.1 || m.Watts <= 0 || m.RPM <= 0 || inSprintZone(me.position, lap) {
		return 0
	}
	// Aim for the gap between the first two followers.
	correction := max(-2.5, min(2.5, (o.Gap-5.1)*0.16))
	return max(1, min(24, o.Speed+correction))
}
