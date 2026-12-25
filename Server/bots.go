package main

import (
	"cmp"
	"encoding/json"
	"fmt"
	"hash/crc32"
	"math"
	"math/rand/v2"
	"slices"
	"time"
)

// Bots live only in the room's road simulation. They have no peer, socket,
// session or rideState, so cannot speak, score, join a band or earn credit.
type botPack struct {
	at    time.Time
	lap   float64
	hills []hillWave
	order []*rideBot
}

type rideBot struct {
	publicRider
	position                 float64
	mass, baseWatts, cadence float64
	seconds, work, recovery  float64
	power                    float64
	frame                    []byte
}

func newBotPack(world string, lap, start float64, now time.Time) *botPack {
	seed := uint64(crc32.ChecksumIEEE([]byte(world)))
	rng := rand.New(rand.NewPCG(seed, uint64(now.UnixNano())))
	// Stagger the field around the whole lap, with company already in
	// view of the first rider. Later arrivals join this same moving field.
	count := min(len(botNames), max(8, int(math.Round(lap/48))))
	p := &botPack{at: now, lap: lap, hills: botHills[world], order: make([]*rideBot, count)}
	spacing := lap / float64(count)
	for i, index := range rng.Perm(len(botNames))[:count] {
		// Keep the same ID and appearance when this name returns to this
		// course, including across restarts, so a local block still works.
		profile := rand.New(rand.NewPCG(seed, uint64(index)))
		b := &rideBot{
			publicRider: publicRider{
				ID:   fmt.Sprintf("bot-%08x-%04d", seed, index),
				Name: "Bot · " + botNames[index], Bot: true, Demo: true,
				Bike:  botBikes[profile.IntN(len(botBikes))],
				Color: botJerseys[profile.IntN(len(botJerseys))],
			},
			mass:      62 + profile.Float64()*36, // includes bike
			baseWatts: 100 + profile.Float64()*155,
			cadence:   77 + profile.Float64()*17,
			seconds:   rng.Float64() * 900,
		}
		switch profile.IntN(5) {
		case 0:
			b.work, b.recovery = 30, 60
		case 1:
			b.work, b.recovery = 120, 120
		}
		b.position = math.Mod(start+(float64(i)+0.22+0.46*rng.Float64())*spacing, lap)
		b.Distance = b.position
		rise := p.rise(b.position)
		b.pedal(rise, 0)
		// Start at cruising speed on the local slope, not from rest.
		lo, hi := 1.2, 23.0
		for range 12 {
			b.Speed = (lo + hi) / 2
			if b.acceleration(rise) > 0 {
				lo = b.Speed
			} else {
				hi = b.Speed
			}
		}
		b.pedal(rise, 0)
		p.order[i] = b
	}
	p.sort()
	return p
}

func (b *rideBot) pedal(rise, dt float64) {
	b.seconds += dt
	t := b.seconds
	// Vary the effort even on endurance rides. Interval riders ease into
	// their target and recover between efforts on independent clocks.
	effort := 1 + 0.05*math.Sin(t/11) + 0.03*math.Sin(t/2.7) + min(0.15, max(-0.2, rise*3))
	if b.work > 0 {
		if math.Mod(t, b.work+b.recovery) < b.work {
			effort += 0.48
		} else {
			effort -= 0.30
		}
	}
	// Separate thresholds prevent cadence flicker near coasting speed.
	if rise < -0.03 && (b.Speed > 15 || b.Watts == 0 && b.Speed > 12.5) {
		b.power, b.Watts, b.RPM = 0, 0, 0
		return
	}
	target := effort * b.baseWatts
	if dt == 0 {
		b.power = target
	} else {
		b.power += (target - b.power) * (1 - math.Exp(-dt/3))
	}
	b.Watts = int(math.Round(b.power))
	b.RPM = int(math.Round(b.cadence + 17*(b.power/b.baseWatts-1) + 3*math.Sin(t/5) - 125*max(0, rise)))
}

func (b *rideBot) acceleration(rise float64) float64 {
	// Wheel power, aerodynamic drag, rolling resistance and gravity.
	force := 0.975*float64(b.Watts)/max(1, b.Speed) - 0.196*b.Speed*b.Speed - b.mass*9.81*(0.004+rise)
	return force / (b.mass + 1.5)
}

func (p *botPack) advance(now time.Time) {
	// Bound catch-up work after a suspended process or delayed broadcast.
	dt := min(1.0, now.Sub(p.at).Seconds())
	if dt <= 0 {
		return
	}
	p.at = now
	for _, b := range p.order {
		rise := p.rise(b.position)
		b.pedal(rise, dt)
		before := b.Speed
		b.Speed = min(23, max(1.2, before+dt*b.acceleration(rise)))
		b.Distance += dt * (before + b.Speed) / 2
		b.position = math.Mod(b.Distance, p.lap)
		if b.Distance > 1e7 {
			b.Distance = b.position
		}
		b.frame = nil
	}
	p.sort()
}

func (p *botPack) sort() {
	slices.SortFunc(p.order, func(a, b *rideBot) int { return cmp.Compare(a.position, b.position) })
}

// Walk out from a binary search on the loop, including across the lap line.
// Encode each visible rider at most once per broadcast, even in a busy room.
func (p *botPack) appendNearby(buf []byte, position float64, written int) []byte {
	n := len(p.order)
	right, _ := slices.BinarySearchFunc(p.order, position, func(b *rideBot, d float64) int { return cmp.Compare(b.position, d) })
	right %= n
	left := (right + n - 1) % n
	for range min(n, maxNearby-written) {
		back := position - p.order[left].position
		ahead := p.order[right].position - position
		if back < 0 {
			back += p.lap
		}
		if ahead < 0 {
			ahead += p.lap
		}
		if min(back, ahead) > interestRange {
			break
		}
		var b *rideBot
		if back < ahead {
			b = p.order[left]
			left = (left + n - 1) % n
		} else {
			b = p.order[right]
			right = (right + 1) % n
		}
		if written > 0 {
			buf = append(buf, ',')
		}
		if b.frame == nil {
			b.frame, _ = json.Marshal(b.publicRider)
		}
		buf = append(buf, b.frame...)
		written++
	}
	return buf
}
