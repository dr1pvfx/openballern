package main

import (
	"crypto/sha256"
	"encoding/binary"
	"encoding/hex"
	"encoding/xml"
	"io"
	"math"
	"slices"
	"strconv"
	"strings"
)

// Mirror GPXReader and TrackLine.fingerprint. A calendar invite made before
// opening the game must point at the same room as the imported native track.
type gpxPoint struct{ lat, lon, height float64 }

func (p gpxPoint) distance(q gpxPoint) float64 {
	const rad = math.Pi / 180
	a, b := math.Sin((p.lat-q.lat)*rad/2), math.Sin((p.lon-q.lon)*rad/2)
	h := a*a + math.Cos(p.lat*rad)*math.Cos(q.lat*rad)*b*b
	return 12742017.6 * math.Asin(math.Sqrt(min(1, max(0, h))))
}

type gpxSegment struct {
	points []gpxPoint
	meters float64
}

func (s *gpxSegment) finish(best *gpxSegment) {
	if s.meters > best.meters {
		*best = *s
	}
	*s = gpxSegment{}
}

func (s *gpxSegment) appendPoint(p gpxPoint, best *gpxSegment, restart, track bool) {
	if n := len(s.points); n > 0 {
		prev := &s.points[n-1]
		step := p.distance(*prev)
		if step < 0.25 {
			if math.IsNaN(prev.height) {
				prev.height = p.height
			}
			return
		}
		gap := n > 2 && step > 5000 && step > 40*s.meters/float64(n-1)
		if track && ((restart && step > 15) || gap) {
			s.finish(best)
		} else {
			s.meters += step
		}
	}
	s.points = append(s.points, p)
}

var (
	invalidGPX     = problem{400, "Choose a UTF-8 GPX track or route without a document type."}
	trackPointPath = []string{"gpx", "trk", "trkseg", "trkpt"}
	routePointPath = []string{"gpx", "rte", "rtept"}
)

func importGPX(name, source string) (savedRoute, string, error) {
	return importMappedGPX(name, source, false)
}
func importMappedGPX(name, source string, mapping bool) (savedRoute, string, error) {
	var empty savedRoute
	var stack []string
	var namespace string
	var root, restart bool
	var point gpxPoint
	var elevation string
	var current, track, route gpxSegment
	var total int

	decoder := xml.NewDecoder(strings.NewReader(strings.TrimPrefix(source, "\ufeff")))
	for {
		token, err := decoder.Token()
		if err == io.EOF {
			break
		}
		if err != nil {
			return empty, "", invalidGPX
		}
		switch t := token.(type) {
		case xml.Directive:
			return empty, "", invalidGPX
		case xml.StartElement:
			if len(stack) >= 48 || len(t.Attr) > 128 {
				return empty, "", invalidGPX
			}
			if len(stack) == 0 {
				if root || t.Name.Local != "gpx" {
					return empty, "", invalidGPX
				}
				root, namespace = true, t.Name.Space
			}
			local := t.Name.Local
			if t.Name.Space != namespace {
				local = ""
			}
			stack = append(stack, local)
			if slices.Equal(stack, trackPointPath) || slices.Equal(stack, routePointPath) {
				total++
				if total > 250000 {
					return empty, "", problem{400, "Use a GPX file with up to 250,000 points."}
				}
				point = gpxPoint{math.NaN(), math.NaN(), math.NaN()}
				for _, attr := range t.Attr {
					if attr.Name.Space != "" {
						continue
					}
					switch attr.Name.Local {
					case "lat":
						point.lat, err = strconv.ParseFloat(attr.Value, 64)
					case "lon":
						point.lon, err = strconv.ParseFloat(attr.Value, 64)
					}
					if err != nil {
						return empty, "", invalidGPX
					}
				}
				if !(math.Abs(point.lat) <= 90 && math.Abs(point.lon) <= 180) {
					return empty, "", problem{400, "Invalid GPX coordinates."}
				}
			} else if local == "ele" {
				elevation = ""
			}
		case xml.CharData:
			if len(stack) == 0 && strings.TrimSpace(string(t)) != "" {
				return empty, "", invalidGPX
			}
			if n := len(stack); n > 0 && stack[n-1] == "ele" &&
				(slices.Equal(stack[:n-1], trackPointPath) || slices.Equal(stack[:n-1], routePointPath)) {
				if len(elevation)+len(t) > 80 {
					return empty, "", invalidGPX
				}
				elevation += string(t)
			}
		case xml.EndElement:
			parent := stack[:len(stack)-1]
			switch {
			case stack[len(parent)] == "ele" && (slices.Equal(parent, trackPointPath) || slices.Equal(parent, routePointPath)):
				if h, err := strconv.ParseFloat(strings.TrimSpace(elevation), 64); err == nil && h >= -500 && h <= 9000 {
					point.height = h
				}
			case slices.Equal(stack, trackPointPath), slices.Equal(stack, routePointPath):
				current.appendPoint(point, &track, restart, stack[1] == "trk")
				restart = false
			case slices.Equal(stack, trackPointPath[:3]):
				restart = true
			case slices.Equal(stack, trackPointPath[:2]):
				current.finish(&track)
				restart = false
			case slices.Equal(stack, routePointPath[:2]):
				current.finish(&route)
			}
			stack = parent
		}
	}
	if !root || len(stack) != 0 {
		return empty, "", invalidGPX
	}
	best := track
	isRoute := track.meters < 20 && route.meters > 0
	if isRoute {
		best = route
	}
	if best.meters < 20 || best.meters > 500000 {
		return empty, "", problem{400, "Choose a continuous GPX track or route between 20 m and 500 km."}
	}
	saved, clean, err := best.export(name, isRoute)
	if err == nil && mapping {
		saved.Atlas, err = atlasFootprint(best.points)
	}
	return saved, clean, err
}

// Rebuild an entirely new GPX from the selected geometry. Never store the
// uploaded activity's timestamps, device, waypoints, extensions or other XML.
func (s gpxSegment) export(name string, isRoute bool) (savedRoute, string, error) {
	start, tag, end := "<trk><trkseg>", "trkpt", "</trkseg></trk>"
	if isRoute {
		start, tag, end = "<rte>", "rtept", "</rte>"
	}
	var out strings.Builder
	out.WriteString(`<gpx version="1.1" creator="openballern" xmlns="http://www.topografix.com/GPX/1/1">` + start)
	digest := sha256.New()
	last, gain := math.NaN(), 0.0
	number := func(n float64) string { return strconv.FormatFloat(n, 'g', -1, 64) }
	for _, p := range s.points {
		var words [12]byte
		binary.LittleEndian.PutUint32(words[:], uint32(int32(math.Round(p.lat*1e7))))
		binary.LittleEndian.PutUint32(words[4:], uint32(int32(math.Round(p.lon*1e7))))
		height := int32(math.MinInt32)
		out.WriteString("<" + tag + ` lat="` + number(p.lat) + `" lon="` + number(p.lon) + `">`)
		if !math.IsNaN(p.height) {
			height = int32(math.Round(p.height * 1000))
			out.WriteString("<ele>" + number(p.height) + "</ele>")
			if p.height > last {
				gain += p.height - last
			}
			last = p.height
		}
		out.WriteString("</" + tag + ">")
		binary.LittleEndian.PutUint32(words[8:], uint32(height))
		digest.Write(words[:])
	}
	out.WriteString(end + "</gpx>")
	if out.Len() > maxStoredBytes {
		return savedRoute{}, "", problem{413, "Simplify this route before importing."}
	}
	id := hex.EncodeToString(digest.Sum(nil)[:16])
	return savedRoute{ID: id, Name: name, Distance: s.meters, Ascent: int(math.Round(gain))}, out.String(), nil
}
