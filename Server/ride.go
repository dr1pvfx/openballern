package main

import (
	"math"
	"regexp"
	"time"
)

var pacerPattern = regexp.MustCompile(`^bot-[a-f0-9]{8}-[0-9]{4}$`)
var designPattern = regexp.MustCompile(`^[a-zA-Z0-9+/=]*$`)
var bikePattern = regexp.MustCompile(`^[a-zA-Z0-9]{1,24}$`)
var trackWorld = regexp.MustCompile(`^gpx-[0-9a-f]{1,32}$`)

type message struct {
	Type       string   `json:"type"`
	ID         string   `json:"id"`
	PacerID    string   `json:"pacerID,omitempty"`
	Distance   float64  `json:"distance"`
	Speed      float64  `json:"speed"`
	SoloSpeed  float64  `json:"soloSpeed,omitempty"`
	Watts      int      `json:"watts"`
	RPM        int      `json:"rpm"`
	Ascent     float64  `json:"ascent"`
	Bike       string   `json:"bike"`
	Color      int      `json:"color"`
	Paused     bool     `json:"paused"`
	Design     *string  `json:"design,omitempty"`
	Friends    *bool    `json:"friends,omitempty"`
	Voice      bool     `json:"voice,omitempty"`
	VoiceToken bool     `json:"voiceToken,omitempty"`
	MapDemand  bool     `json:"mapDemand,omitempty"`
	LiveMap    bool     `json:"liveMap,omitempty"`
	PublicRide bool     `json:"publicRide,omitempty"`
	Latitude   *float64 `json:"latitude,omitempty"`
	Longitude  *float64 `json:"longitude,omitempty"`

	Heading      *float64 `json:"heading,omitempty"`
	GridX        *float64 `json:"gridX,omitempty"`
	GridZ        *float64 `json:"gridZ,omitempty"`
	RoamBearing  *float64 `json:"roamBearing,omitempty"`
	RouteBearing *float64 `json:"routeBearing,omitempty"`
}

func (m message) valid() bool {
	if m.PacerID != "" && (m.Type != "tick" || !pacerPattern.MatchString(m.PacerID)) {
		return false
	}
	if (m.Friends != nil || m.LiveMap || m.PublicRide) && m.Type != "tick" {
		return false
	}
	// A friend without the same GPX can start on the virtual streets at
	// this point. Only a public fixed-route tick can supply that fallback.
	if m.RouteBearing != nil && (!m.PublicRide || !m.LiveMap || m.Latitude == nil ||
		m.RoamBearing != nil || m.Heading != nil || !(*m.RouteBearing >= 0 && *m.RouteBearing <= 360)) {
		return false
	}
	// A roam join requires a position and heading from this same tick.
	// A connection's friend flag alone cannot provide a position.
	if m.RoamBearing != nil && (m.Friends == nil || !*m.Friends || m.Latitude == nil ||
		!(*m.RoamBearing >= 0 && *m.RoamBearing <= 360)) {
		return false
	}
	if m.Latitude != nil || m.Longitude != nil {
		if m.Type != "tick" || (m.Paused && !m.LiveMap) || m.Latitude == nil || m.Longitude == nil ||
			!(math.Abs(*m.Latitude) <= 90 && math.Abs(*m.Longitude) <= 180) {
			return false
		}
	}
	switch m.Type {
	case "tick":
		return m.Distance >= 0 && m.Distance <= 1e7 && m.Speed >= 0 && m.Speed <= 45 &&
			m.Ascent >= 0 && m.Ascent <= 1e6 && m.Watts >= 0 && m.Watts <= 4000 && m.RPM >= 0 && m.RPM <= 300 &&
			m.Color >= 0 && m.Color <= 0xffffff && bikePattern.MatchString(m.Bike) &&
			(m.Design == nil || len(*m.Design) <= 6144 && designPattern.MatchString(*m.Design))
	case "cheer":
		return len(m.ID) > 0 && len(m.ID) <= 32
	case "finish":
		return true
	}
	return false
}

type publicRider struct {
	ID       string  `json:"id"`
	Name     string  `json:"name"`
	Distance float64 `json:"distance"`
	Speed    float64 `json:"speed"`
	Watts    int     `json:"watts"`
	RPM      int     `json:"rpm"`
	Bike     string  `json:"bike"`
	Color    int     `json:"color"`
	Green    bool    `json:"green"`
	Demo     bool    `json:"demo"`
	Bot      bool    `json:"bot,omitempty"`
	Pacer    bool    `json:"pacer,omitempty"`
}

// Only the room loop changes a rider's live state. The first cumulative
// reading on each connection is a baseline, never credited as new activity.
type rideState struct {
	previous     message
	at           time.Time
	position     float64
	started      time.Time
	finishAt     float64
	last, best   float64
	powered      bool
	estimated    float64
	counted, won bool
	pending      credit
}

// On the 400 m velodrome the flying 200 finishes at the lap line.
// Longer road courses keep their original 250–450 m segment.
func sprintStart(lap float64) float64 {
	return min(250, lap-200)
}

func inSprintZone(position, lap float64) bool {
	start := sprintStart(lap)
	return position >= start-50 && position <= start+200
}

func (r *rideState) advance(m message, now time.Time, lap float64) (result bool) {
	p := r.previous
	before := r.at
	r.at = now
	r.previous = m
	// Imported tracks are point to point. A zero lap denotes a straight
	// course, so riders at the finish never wrap back to the start.
	r.position = m.Distance
	if lap > 0 {
		r.position = math.Mod(m.Distance, lap)
	}
	dt := now.Sub(before).Seconds()
	d := m.Distance - p.Distance
	climb := m.Ascent - p.Ascent
	expected := (m.Speed + p.Speed) * dt * 0.5
	if before.IsZero() || p.Paused || m.Paused || dt <= 0 || dt > 3 || d < 0 ||
		d > 35*dt+3 || math.Abs(d-expected) > 4+4*dt || climb < 0 || climb > d*0.35+0.1 {
		r.started = time.Time{}
		return false
	}
	if d > 0 || m.Watts > 0 {
		if !r.counted {
			r.pending.rides++
			r.counted = true
		}
		r.pending.meters += min(d, 35*dt)
		r.pending.ascent += min(climb, d*0.35)
		r.pending.seconds += dt
	}

	if lap == 0 {
		return false
	}
	// A single valid sample cannot span the entire 200 m segment. Interpolate
	// at the two gates in the server's monotonic clock, even on later laps.
	gate := math.Floor(m.Distance/lap)*lap + sprintStart(lap)
	crossing := func(at float64) time.Time {
		return before.Add(time.Duration(float64(now.Sub(before)) * (at - p.Distance) / d))
	}
	if p.Distance < gate && m.Distance >= gate {
		r.started = crossing(gate)
		r.finishAt = gate + 200
		r.powered = false
		r.estimated = 0
	}
	if r.started.IsZero() {
		return false
	}
	// A client that reports a tow inside the timed gates cannot post a
	// result. Assistance may resume on the first sample after the exit.
	if m.Distance < r.finishAt && m.SoloSpeed > 0 && m.SoloSpeed <= 45 && math.Abs(m.Speed-m.SoloSpeed) > 0.1 {
		r.started = time.Time{}
		return false
	}
	r.powered = r.powered || m.Watts > 0
	// Integrate reported speed over just the gate-to-gate portion of each
	// sample. This catches small repeated leaps hidden by network jitter.
	inside := min(m.Distance, r.finishAt) - max(p.Distance, r.finishAt-200)
	if d > 0 {
		r.estimated += expected * inside / d
	} else {
		r.estimated += expected
	}
	if m.Distance < r.finishAt {
		return false
	}
	elapsed := crossing(r.finishAt).Sub(r.started).Seconds()
	r.started = time.Time{}
	if !r.powered || elapsed < 200.0/35 || elapsed > 180 || math.Abs(r.estimated-200) > 18 {
		return false
	}
	r.last = math.Round(elapsed*1000) / 1000
	if r.best == 0 || r.last < r.best {
		r.best = r.last
		r.pending.best = r.last
		return true
	}
	return false
}

type peloton struct {
	count       int
	x, y, speed float64
}

func (b *peloton) add(p *peer, lap float64) {
	if !p.moving() {
		return
	}
	if lap == 0 {
		b.x += p.position
	} else {
		s, c := math.Sincos(p.position * 2 * math.Pi / lap)
		b.x += c
		b.y += s
	}
	// Average unassisted speed so a banded group can still accelerate
	// or ease off together. Older clients only send actual speed.
	v := p.previous.SoloSpeed
	if !(v > 0 && v <= 45) {
		v = p.previous.Speed
	}
	b.speed += v
	b.count++
}

func (b peloton) pace(p *peer, lap float64) float64 {
	if !p.moving() || b.count < 2 {
		return 0
	}
	gap := b.x/float64(b.count) - p.position
	if lap > 0 {
		if inSprintZone(p.position, lap) {
			return 0
		}
		if math.Hypot(b.x, b.y) < 0.2*float64(b.count) {
			return 0
		}
		center := math.Atan2(b.y, b.x) * lap / (2 * math.Pi)
		// Circular displacement keeps a group together across the finish line.
		gap = math.Remainder(center-p.position, lap)
	}
	correction := max(-2.5, min(2.5, gap*0.16))
	return max(1, min(24, b.speed/float64(b.count)+correction))
}
