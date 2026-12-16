package main

import (
	"encoding/base64"
	"encoding/json"
	"fmt"
	"math"
	"net/http"
	"slices"
	"strings"
	"time"
)

func canReadRides(scope string) bool {
	scopes := strings.Fields(strings.ReplaceAll(scope, ",", " "))
	return slices.Contains(scopes, "activity:read") || slices.Contains(scopes, "activity:read_all")
}

// Seal a short-lived choice from the authenticated athlete's list. The browser
// cannot substitute an arbitrary activity ID, another account or a different title.
type rideSelection struct {
	ID      int64
	Name    string
	Expires int64
}

type stravaChoice struct {
	Name      string  `json:"name"`
	Date      string  `json:"date"`
	Distance  float64 `json:"distance"`
	Selection string  `json:"selection"`
}

type stravaPage struct {
	Rides []stravaChoice `json:"rides"`
	More  bool           `json:"more"`
}

func (a *app) stravaRides(w http.ResponseWriter, r *http.Request, s session, p provider) {
	if p.id != "strava" {
		fail(w, 404, "Ride import is available for Strava.")
		return
	}
	var input struct {
		Account, Selection string
		Page               int
	}
	if !decode(w, r, &input) || !a.allow(w, "strava-rides:"+s.ID, 12, 1.0/15) {
		return
	}
	t, err := a.credentials(s.ID, p)
	if err != nil {
		socialReply(w, nil, err)
		return
	}
	if t.Athlete != input.Account || !t.ReadRides {
		fail(w, 409, "Refresh connections and check Strava activity access.")
		return
	}
	binding := []byte("strava-rides/" + s.ID + "/" + t.Athlete)
	var choice rideSelection
	if input.Selection != "" {
		sealed, err := base64.RawURLEncoding.DecodeString(input.Selection)
		if err != nil || len(sealed) < a.links.box.Overhead() {
			fail(w, 400, "Invalid ride selection.")
			return
		}
		raw, err := a.links.box.Open(nil, nil, sealed, binding)
		if err != nil || json.Unmarshal(raw, &choice) != nil || choice.Expires <= time.Now().Unix() || input.Page != 0 {
			fail(w, 409, "Selection expired. Reload your Strava rides.")
			return
		}
	} else if input.Page < 1 || input.Page > 10000 {
		fail(w, 400, "Invalid page.")
		return
	}
	token, err := a.access(r.Context(), s.ID, p, t)
	if err != nil {
		socialReply(w, nil, err)
		return
	}
	get := func(path string, out any, limit int64) error {
		req, _ := http.NewRequestWithContext(r.Context(), "GET", p.base+"/api/v3/"+path, nil)
		req.Header.Set("Authorization", "Bearer "+token)
		code, err := a.links.callLimited(req, out, limit)
		if code == 404 {
			return problem{404, "This ride is no longer available on Strava."}
		}
		return err
	}
	if input.Selection == "" {
		var rides []stravaActivity
		const size = 30
		if err := get(fmt.Sprintf("athlete/activities?page=%d&per_page=%d", input.Page, size), &rides, 2<<20); err != nil {
			socialReply(w, nil, err)
			return
		}
		page := stravaPage{Rides: []stravaChoice{}, More: len(rides) > 0}
		for _, ride := range rides {
			if !ride.eligible() {
				continue
			}
			name := strings.TrimSpace(ride.Name)
			if !named(name, 80) {
				name = "Strava ride"
			}
			date, _ := time.Parse(time.RFC3339, ride.Date)
			day := ""
			if !date.IsZero() {
				day = date.Format(time.DateOnly)
			}
			data, _ := json.Marshal(rideSelection{ride.ID, name, time.Now().Add(20 * time.Minute).Unix()})
			sealed := a.links.box.Seal(nil, nil, data, binding)
			page.Rides = append(page.Rides, stravaChoice{name, day, ride.Distance, base64.RawURLEncoding.EncodeToString(sealed)})
		}
		reply(w, 200, page)
		return
	}
	var streams stravaStreams
	if err := get(fmt.Sprintf("activities/%d/streams?keys=latlng,altitude&key_by_type=true", choice.ID), &streams, 12<<20); err != nil {
		socialReply(w, nil, err)
		return
	}
	item, err := streams.route(choice.Name)
	if err != nil {
		socialReply(w, nil, err)
		return
	}
	a.storeItem(w, r, s, "routes", item)
}

type stravaActivity struct {
	ID              int64
	Name, Type      string
	Sport           string `json:"sport_type"`
	Date            string `json:"start_date_local"`
	Manual, Trainer bool
	Distance        float64
	Start           []float64 `json:"start_latlng"`
	Map             struct {
		Line string `json:"summary_polyline"`
	}
}

func (a stravaActivity) eligible() bool {
	sport := a.Sport
	if sport == "" {
		sport = a.Type
	}
	switch sport {
	case "Ride", "GravelRide", "MountainBikeRide", "EBikeRide", "EMountainBikeRide", "Handcycle", "Velomobile":
		return a.ID > 0 && !a.Manual && !a.Trainer && a.Distance >= 20 && a.Distance <= 500000 &&
			(len(a.Start) == 2 || a.Map.Line != "")
	}
	return false
}

type stravaStreams struct {
	Latlng   struct{ Data [][]*float64 }
	Altitude struct{ Data []*float64 }
}

func (s stravaStreams) route(name string) (libraryItem, error) {
	points, heights := s.Latlng.Data, s.Altitude.Data
	invalid := problem{422, "Choose a ride with a continuous GPS track between 20 m and 500 km."}
	if len(points) < 2 || len(points) > 250000 || heights != nil && len(heights) != len(points) {
		return libraryItem{}, invalid
	}
	var current, best gpxSegment
	for i, point := range points {
		if len(point) != 2 || point[0] == nil || point[1] == nil || math.Abs(*point[0]) > 90 || math.Abs(*point[1]) > 180 {
			return libraryItem{}, invalid
		}
		height := math.NaN()
		if heights != nil && heights[i] != nil {
			height = *heights[i]
			if height < -500 || height > 9000 {
				return libraryItem{}, invalid
			}
		}
		current.appendPoint(gpxPoint{*point[0], *point[1], height}, &best, false, true)
	}
	current.finish(&best)
	if best.meters < 20 || best.meters > 500000 {
		return libraryItem{}, invalid
	}
	route, clean, err := best.export(name, false)
	return libraryItem{id: route.ID, record: route, gpx: clean}, err
}
