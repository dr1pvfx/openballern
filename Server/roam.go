package main

import (
	"cmp"
	"math"
	"slices"
	"strconv"
	"time"
)

// Stable namespaces let two independent starts join the same code. A friend
// invitation can also refer to the native app's per-ride Atlas track ID.
const (
	atlasWorld = "gpx-01a71a50000000000000000000000001"
	gridWorld  = "gpx-01a71a50000000000000000000000002"
)

func validSpace(space, world, code string, guest bool) bool {
	if space == "" {
		return world != gridWorld
	}
	if guest || reservedRoom.MatchString(code) {
		return false
	}
	switch space {
	case "grid":
		return world == gridWorld
	case "atlas":
		return world == atlasWorld || (code != "" && world != gridWorld && len(world) == 36 && trackWorld.MatchString(world))
	}
	return false
}

func (m message) validPosition(space string) bool {
	if space == "" || m.Type != "tick" {
		return m.Heading == nil && m.GridX == nil && m.GridZ == nil
	}
	if m.Heading == nil || !(*m.Heading >= 0 && *m.Heading < 360) {
		return false
	}
	if space == "grid" {
		return m.GridX != nil && m.GridZ != nil && math.Abs(*m.GridX) <= 1e7 && math.Abs(*m.GridZ) <= 1e7 &&
			m.Latitude == nil && m.Longitude == nil && !m.LiveMap && !m.MapDemand && m.RoamBearing == nil
	}
	return m.LiveMap && m.GridX == nil && m.GridZ == nil && m.Latitude != nil && m.Longitude != nil && math.Abs(*m.Latitude) <= 85
}

type point3 [3]float64
type cell3 [3]int
type location struct {
	position, forward point3
}

func (p location) cell() cell3 {
	return cell3{int(math.Floor(p.position[0] / interestRange)), int(math.Floor(p.position[1] / interestRange)), int(math.Floor(p.position[2] / interestRange))}
}
func (a location) delta(b location) (distance, along, cross, direction float64) {
	var squared float64
	for i, v := range a.position {
		d := b.position[i] - v
		squared += d * d
		along += d * a.forward[i]
		direction += a.forward[i] * b.forward[i]
	}
	return math.Sqrt(squared), along, math.Sqrt(max(0, squared-along*along)), direction
}

// Convert to Earth-centred metres once per tick. The small chord distance
// stays continuous across the date line and high latitudes.
func (p *peer) locate(now time.Time) (location, bool) {
	m := p.previous
	if p.space == "" || m.Type != "tick" || !p.active(now) || !now.Before(p.expires) || !m.validPosition(p.space) {
		return location{}, false
	}
	east, north := math.Sincos(*m.Heading * math.Pi / 180)
	if p.space == "grid" {
		return location{point3{*m.GridX, 0, *m.GridZ}, point3{east, 0, -north}}, true
	}
	const radius = 6371008.8
	s, c := math.Sincos(*m.Latitude * math.Pi / 180)
	y, x := math.Sincos(*m.Longitude * math.Pi / 180)
	return location{point3{radius * c * x, radius * c * y, radius * s}, point3{-east*y - north*s*x, east*x - north*s*y, north * c}}, true
}

type spatialRider struct {
	*peer
	location
}
type spatialIndex map[cell3][]spatialRider
type neighbor struct {
	rider                             *peer
	distance, along, cross, direction float64
}

func (idx spatialIndex) closest(me *peer, origin location) []neighbor {
	cell := origin.cell()
	nearby := make([]neighbor, 0, maxNearby)
	compare := func(a, b neighbor) int {
		if d := cmp.Compare(a.distance, b.distance); d != 0 {
			return d
		}
		return cmp.Compare(a.rider.ID, b.rider.ID)
	}
	for x := -1; x <= 1; x++ {
		for y := -1; y <= 1; y++ {
			for z := -1; z <= 1; z++ {
				for _, other := range idx[cell3{cell[0] + x, cell[1] + y, cell[2] + z}] {
					if other.peer == me || other.space != me.space {
						continue
					}
					d, along, cross, direction := origin.delta(other.location)
					if d > interestRange {
						continue
					}
					item := neighbor{other.peer, d, along, cross, direction}
					if len(nearby) == maxNearby && compare(item, nearby[maxNearby-1]) >= 0 {
						continue
					}
					i, _ := slices.BinarySearchFunc(nearby, item, compare)
					if len(nearby) < maxNearby {
						nearby = append(nearby, neighbor{})
					}
					copy(nearby[i+1:], nearby[i:])
					nearby[i] = item
				}
			}
		}
	}
	return nearby
}

func solo(p *peer) float64 {
	v := p.previous.SoloSpeed
	if v > 0 && v <= 45 {
		return v
	}
	return p.previous.Speed
}

func streetPace(me *peer, others []neighbor) float64 {
	if !me.moving() || me.previous.RPM == 0 {
		return 0
	}
	speed, gap, n := solo(me), 0.0, 1.0
	for _, o := range others {
		if !o.rider.moving() || o.rider.previous.RPM == 0 || o.rider.class() != me.class() ||
			o.distance > 80 || o.cross > 6 || o.direction < 0.92 {
			continue
		}
		speed += solo(o.rider)
		gap += o.along
		n++
	}
	if n < 2 {
		return 0
	}
	return max(1, min(24, speed/n+max(-2.5, min(2.5, gap/n*0.16))))
}

func streetRiders(b []byte, me *peer, nearby []neighbor, now time.Time) []byte {
	var visible [maxNearby]visibleDesign
	hasDesigns := false
	for i, o := range nearby {
		if i > 0 {
			b = append(b, ',')
		}
		p := o.rider
		b = append(b, p.public[:len(p.public)-1]...)
		m := p.previous
		number := func(key string, value float64) {
			b = append(b, key...)
			b = strconv.AppendFloat(b, value, 'f', -1, 64)
		}
		number(`,"heading":`, *m.Heading)
		number(`,"range":`, math.Round(o.distance*10)/10)
		if p.space == "grid" {
			number(`,"x":`, *m.GridX)
			number(`,"z":`, *m.GridZ)
		} else {
			number(`,"latitude":`, *m.Latitude)
			number(`,"longitude":`, *m.Longitude)
		}
		b = append(b, '}')
		b = appendDetails(b, me, p, o.distance, now, &visible[i])
		hasDesigns = hasDesigns || p.design != ""
	}
	me.visible, me.hasDesigns = visible, hasDesigns
	return b
}
