package main

import (
	"database/sql"
	_ "embed"
	"encoding/base64"
	"encoding/binary"
	"encoding/json"
	"math"
	"regexp"
	"slices"
	"strconv"
	"strings"
)

//go:embed catalog.json
var designCatalogJSON []byte

type designField struct {
	Key, Kind string
	Options   []string
	MaxLength int
}

var (
	uuidPattern  = regexp.MustCompile(`(?i)^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$`)
	hexColor     = regexp.MustCompile(`(?i)^#[0-9a-f]{6}$`)
	designFields = func() map[string]designField {
		var catalog struct{ Fields []designField }
		if err := json.Unmarshal(designCatalogJSON, &catalog); err != nil {
			panic(err)
		}
		fields := make(map[string]designField, len(catalog.Fields))
		for _, field := range catalog.Fields {
			fields[field.Key] = field
		}
		return fields
	}()
)

func (f designField) valid(value string) bool {
	// Empty values clear overrides on the Mac.
	if f.Key == "" || value == "" {
		return f.Key != ""
	}
	switch f.Kind {
	case "text":
		return len(value) <= 72 && validLabel(value, f.MaxLength)
	case "color":
		return hexColor.MatchString(value)
	case "choice", "logo":
		if f.Kind == "logo" && len(value) == 177 && strings.HasPrefix(value, "mask:") {
			data, err := base64.StdEncoding.DecodeString(value[5:])
			return err == nil && len(data) == 128
		}
		return slices.Contains(f.Options, value)
	}
	return false
}

type riderProfile struct {
	Name           string  `json:"name"`
	Weight         float64 `json:"weight"`
	Height         int     `json:"height"`
	FTP            int     `json:"ftp"`
	WeeklyMinutes  int     `json:"weeklyMinutes"`
	TrafficEnabled bool    `json:"trafficEnabled"`
	HornMuted      bool    `json:"hornMuted"`
	PreferredWorld string  `json:"preferredWorld"`
}

type intervalBlock struct {
	ID       string `json:"id"`
	Name     string `json:"name"`
	Seconds  int    `json:"seconds"`
	Percent  int    `json:"percent"`
	Absolute bool   `json:"absolute"`
}

type customWorkout struct {
	ID     string          `json:"id"`
	Name   string          `json:"name"`
	Blocks []intervalBlock `json:"blocks"`
}

func named(value string, length int) bool {
	return strings.TrimSpace(value) != "" && validLabel(value, length)
}

func (workout customWorkout) valid() bool {
	if !uuidPattern.MatchString(workout.ID) || !named(workout.Name, 40) ||
		len(workout.Blocks) == 0 || len(workout.Blocks) > 100 {
		return false
	}
	seen := map[string]bool{}
	for _, block := range workout.Blocks {
		low, high := 20, 250
		if block.Absolute {
			low, high = 30, 800
		}
		key := strings.ToLower(block.ID)
		if !uuidPattern.MatchString(key) || seen[key] || !named(block.Name, 28) ||
			block.Seconds < 5 || block.Seconds > 10800 || block.Percent < low || block.Percent > high {
			return false
		}
		seen[key] = true
	}
	return true
}

type trainingSession struct {
	StartsAt  int64  `json:"startsAt"`
	WorkoutID string `json:"workoutID"`
	World     string `json:"world"`
}

type workoutPlan struct {
	ID       string            `json:"id"`
	Name     string            `json:"name"`
	Sessions []trainingSession `json:"sessions"`
}

func (p workoutPlan) checkReferences(tx *sql.Tx, account string) error {
	check := func(kind, id string) error {
		var found bool
		if err := tx.QueryRow("SELECT EXISTS(SELECT 1 FROM companion WHERE account=$1 AND kind=$2 AND lower(id)=lower($3))",
			account, kind, id).Scan(&found); err != nil {
			return err
		}
		if !found {
			return problem{409, "Save each workout and route to your library before adding them to a plan."}
		}
		return nil
	}
	for _, entry := range p.Sessions {
		if entry.StartsAt <= 0 || entry.StartsAt > 253402300799 || !uuidPattern.MatchString(entry.WorkoutID) {
			return badRequest
		}
		if err := check("workouts", entry.WorkoutID); err != nil {
			return err
		}
		if laps[entry.World] == 0 {
			if !scheduledTrack.MatchString(entry.World) {
				return badRequest
			}
			if err := check("routes", entry.World[4:]); err != nil {
				return err
			}
		}
	}
	return nil
}

type savedRoute struct {
	ID       string  `json:"id"`
	Name     string  `json:"name"`
	Distance float64 `json:"distance"`
	Ascent   int     `json:"ascent"`
	GPX      string  `json:"gpx,omitempty"`
}

type rideSummary struct {
	ID             string  `json:"id"`
	Date           int64   `json:"date"`
	Title          string  `json:"title"`
	Duration       int     `json:"duration"`
	Distance       float64 `json:"distance"`
	Ascent         float64 `json:"ascent"`
	Average        int     `json:"average"`
	Peak           int     `json:"peak"`
	Kilojoules     int     `json:"kilojoules"`
	Input          string  `json:"input"`
	Mode           string  `json:"mode"`
	CourseName     string  `json:"courseName"`
	TrafficReports int     `json:"trafficReports"`
	HasFit         bool    `json:"hasFit"`
	HasCsv         bool    `json:"hasCsv"`
}

func (ride rideSummary) valid() bool {
	return uuidPattern.MatchString(ride.ID) && ride.Date > 0 && ride.Date <= 253402300799 &&
		named(ride.Title, 160) && validLabel(ride.CourseName, 100) &&
		validLabel(ride.Input, 32) && validLabel(ride.Mode, 64) &&
		ride.Duration > 0 && ride.Duration <= 4294967 &&
		ride.Distance >= 0 && ride.Distance <= 1e8 && ride.Ascent >= 0 && ride.Ascent <= 1e7 &&
		ride.Average >= 0 && ride.Average <= 65535 && ride.Peak >= 0 && ride.Peak <= 65535 &&
		ride.Kilojoules >= 0 && ride.Kilojoules <= 1e9 && ride.TrafficReports >= 0 && ride.TrafficReports <= 1e7
}

func readItem(kind string, decoder *json.Decoder) (libraryItem, error) {
	var item libraryItem
	switch kind {
	case "profile":
		p := riderProfile{PreferredWorld: "azure", WeeklyMinutes: 90}
		if err := decoder.Decode(&p); err != nil {
			return item, err
		}
		p.Name = strings.TrimSpace(p.Name)
		if _, ok := displayName(p.Name); !ok || p.Name == "" {
			return item, problem{400, "Choose a display name up to 30 characters without an email address."}
		}
		if p.Weight < 25 || p.Weight > 250 || p.Height < 120 || p.Height > 225 || p.FTP < 40 || p.FTP > 600 ||
			p.WeeklyMinutes < 5 || p.WeeklyMinutes > 10080 || laps[p.PreferredWorld] == 0 {
			return item, problem{400, "Check your weight, height, FTP, weekly goal and preferred world."}
		}
		item.record = p
	case "garage":
		var kit map[string]string
		if err := decoder.Decode(&kit); err != nil {
			return item, err
		}
		if kit == nil {
			return item, badRequest
		}
		for key, value := range kit {
			if !designFields[key].valid(value) {
				return item, problem{400, "Choose a valid option from the garage catalog."}
			}
		}
		item.record = kit
	case "workouts":
		var workout customWorkout
		if err := decoder.Decode(&workout); err != nil {
			return item, err
		}
		if !workout.valid() {
			return item, problem{400, "Check interval names, durations and power targets. Use 1–100 intervals."}
		}
		item.id, item.record = workout.ID, workout
	case "plans":
		var plan workoutPlan
		if err := decoder.Decode(&plan); err != nil {
			return item, err
		}
		if !uuidPattern.MatchString(plan.ID) || !named(plan.Name, 60) || len(plan.Sessions) == 0 || len(plan.Sessions) > 100 {
			return item, problem{400, "Enter a plan name and 1–100 training sessions."}
		}
		item.id, item.record = plan.ID, plan
	case "routes":
		var upload struct{ Name, GPX string }
		if err := decoder.Decode(&upload); err != nil {
			return item, err
		}
		name := strings.TrimSpace(upload.Name)
		if !named(name, 80) {
			return item, problem{400, "Choose a route name up to 80 characters."}
		}
		if len(upload.GPX) > maxFileBytes {
			return item, problem{413, "Choose a GPX file up to 8 MiB."}
		}
		route, clean, err := importGPX(name, upload.GPX)
		if err != nil {
			return item, err
		}
		item.id, item.record, item.gpx = route.ID, route, clean
	case "rides":
		var upload struct {
			rideSummary
			CSV string `json:"csv"`
			Fit []byte `json:"fit"`
		}
		if err := decoder.Decode(&upload); err != nil {
			return item, err
		}
		upload.HasFit, upload.HasCsv = len(upload.Fit) > 0, len(upload.CSV) > 0
		if len(upload.Fit)+len(upload.CSV) > maxFileBytes {
			return item, problem{413, "Ride exports cannot exceed 8 MiB combined."}
		}
		if !upload.valid() || (upload.HasCsv && !validRideCSV(upload.CSV)) || (upload.HasFit && !validFIT(upload.Fit)) {
			return item, problem{400, "Check the ride summary and original app exports."}
		}
		item.id, item.record, item.csv, item.fit = upload.ID, upload.rideSummary, upload.CSV, upload.Fit
	default:
		return item, missingItem
	}
	return item, nil
}

const rideCSVHeader = "time_s,power_W,cadence_rpm,heart_rate_bpm,distance_m,speed_kph,grade_percent,gear,target_W"

// Preserve numeric samples exactly as exported. Reject text and formulas
// before making a file downloadable as a spreadsheet.
func validRideCSV(data string) bool {
	header, rows, ok := strings.Cut(data, "\n")
	if !ok || strings.TrimSuffix(header, "\r") != rideCSVHeader {
		return false
	}
	for line := range strings.SplitSeq(strings.TrimSuffix(rows, "\n"), "\n") {
		line = strings.TrimSuffix(line, "\r")
		if len(line) > 256 || strings.Count(line, ",") != 8 {
			return false
		}
		for i, field := range strings.Split(line, ",") {
			if field == "" && (i == 2 || i == 3 || i == 7 || i == 8) {
				continue
			}
			n, err := strconv.ParseFloat(field, 64)
			if err != nil || math.IsNaN(n) || math.IsInf(n, 0) {
				return false
			}
		}
	}
	return true
}

func validFIT(file []byte) bool {
	return len(file) > 16 && (file[0] == 12 || file[0] == 14) && string(file[8:12]) == ".FIT" &&
		uint64(binary.LittleEndian.Uint32(file[4:8]))+uint64(file[0])+2 == uint64(len(file))
}
