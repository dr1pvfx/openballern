package main

import (
	"crypto/sha256"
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

// Stored garages and older clients used component display names as values.
var legacyBikeOptions = map[string]string{
	"Zipp 303":                "Kivaro D40",
	"Zipp 404":                "Kivaro D58",
	"Zipp 858":                "Kivaro Wave 85",
	"Zipp Super-9":            "Kivaro Solid",
	"ENVE SES 3.4":            "Velune Arc 39/43",
	"ENVE SES 4.5":            "Velune Arc 50/56",
	"ENVE SES 6.7":            "Velune Arc 60/67",
	"Roval Rapide CLX II":     "Orivane Sprint 51/60",
	"Roval Alpinist":          "Orivane Ascent 34",
	"DT Swiss ARC 1100":       "Tervik Aero 62/80",
	"DT Swiss ERC 1400":       "Tervik Enduro 45",
	"Campagnolo Bora Ultra":   "Montelume Gale 55",
	"Campagnolo Shamal":       "Montelume Drift 35/40",
	"HED Jet":                 "Halvik Deep 60/90",
	"HED H3":                  "Halvik Tri 55",
	"HED Jet Disc":            "Halvik Solid 77",
	"Shimano Dura-Ace C50":    "Baniyes Aero 50",
	"Vision Metron 60":        "Solvane Pace 60",
	"Mavic Cosmic":            "Auvren Orbit 45",
	"Mavic Ellipse":           "Auvren Track 30",
	"Lightweight Meilenstein": "Neralith Carbon 48",
	"Cadex Aero":              "Cerivon Aero 65",
	"FFWD Five":               "Veyrik Five 60",
	"Princeton Wake":          "Islemere Tide 58/64",
	"Reserve 52/63":           "Talvero Flux 52/63",
	"Hunt 48":                 "Brinken Road 48",
	"Continental GP 5000":     "Veldran Road 28",
	"Vittoria Corsa":          "Cervelle Race 30",
	"Pirelli P Zero":          "Pavero Sprint 26",
	"Schwalbe Pro One":        "Torven Road 32",
	"Michelin Power":          "Mirevan Grip 28",
	"Specialized Turbo":       "Serevik Speed 30",
	"Panaracer GravelKing":    "Ravelle Gravel 38",
	"Schwalbe G-One":          "Torven Gravel 42",
	"WTB Riddler":             "Durvek Ridge 45",
	"Maxxis Rambler":          "Tanvyr Trail 47",
	"Shimano Dura-Ace Di2":    "Baniyes Pura-Base",
	"Shimano Ultegra Di2":     "Baniyes Strata",
	"Shimano 105":             "Baniyes Tempo 11",
	"Shimano GRX":             "Baniyes Gravel 12",
	"SRAM RED AXS":            "Larm Blue",
	"SRAM Force AXS":          "Larm Pulse",
	"SRAM Rival AXS":          "Larm Current",
	"SRAM XPLR":               "Larm Range",
	"Campagnolo Super Record": "Montelume Canto E",
	"Campagnolo Record":       "Montelume Aria",
	"Campagnolo Ekar":         "Montelume Terra 13",
	"FSA K-Force":             "Asterfold Five",
	"Sugino 75":               "Norigra Track",
	"Chris King":              "Crownline 72",
	"DT Swiss 240":            "Tervik Star 36",
	"Hope Pro 5":              "Echoforge 108",
	"Onyx Vesper":             "Nightglass Silent",
	"Phil Wood":               "Ironbark 40",
	"Look Keo":                "Pavero Road Clip",
	"Shimano SPD-SL":          "Baniyes Wide Clip",
	"Shimano SPD":             "Baniyes Trail Clip",
	"Wahoo Speedplay":         "Nimvale Round Clip",
	"Race Face Chester":       "Ridgeform Flat",
	"Fizik Argo":              "Faron Short",
	"Selle Italia SLR":        "Cervelle Slim",
	"Specialized Power":       "Serevik Wide",
	"Brooks B17":              "Bracken Leather",
	"Prologo Dimension":       "Solvane Compact",
	"Garmin Edge":             "Navirun Tour",
	"Wahoo ELEMNT":            "Nimvale Mono",
	"Hammerhead Karoo":        "Cartovale Color",
}

func canonicalGarageOption(key, value string) string {
	if designFields[key].Kind == "logo" {
		if value == "Bolt" || isRetiredGarageMask(value) {
			return "OpenBallern"
		}
		return value
	}
	switch key {
	case "frontWheel", "rearWheel", "tyres", "groupset", "crankset", "derailleur",
		"hubs", "pedals", "saddle", "computer":
		if replacement, ok := legacyBikeOptions[value]; ok {
			return replacement
		}
	}
	return value
}

func isRetiredGarageMask(value string) bool {
	if len(value) != 177 || !strings.HasPrefix(value, "mask:") {
		return false
	}
	data, err := base64.StdEncoding.DecodeString(value[5:])
	if err != nil {
		return false
	}
	// Match copies of the old decal without keeping its artwork in the catalog.
	const retiredMask = "XExt6jCmcPWYL3zpuM6AbFMR/IrnMloHm69LjDmWacw="
	digest := sha256.Sum256(data)
	return base64.StdEncoding.EncodeToString(digest[:]) == retiredMask
}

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

type speedSettings struct {
	Position string   `json:"position"`
	Surface  string   `json:"surface"`
	Meter    string   `json:"meter"`
	BikeKg   *float64 `json:"bikeKg,omitempty"`
	CdA      *float64 `json:"cda,omitempty"`
	Crr      *float64 `json:"crr,omitempty"`
}

func (s speedSettings) valid() bool {
	within := func(n *float64, low, high float64) bool {
		return n == nil || (*n >= low && *n <= high)
	}
	return slices.Contains([]string{"Auto", "Upright", "Hoods", "Drops", "Aero"}, s.Position) &&
		slices.Contains([]string{"paved", "hardpack", "loose"}, s.Surface) &&
		(s.Meter == "Trainer / hub" || s.Meter == "Pedals / crank") &&
		within(s.BikeKg, 4, 60) && within(s.CdA, 0.12, 1.20) && within(s.Crr, 0.001, 0.080)
}

type riderProfile struct {
	SpeedSettings  *speedSettings `json:"speedSettings,omitempty"`
	ShowGhost      *bool          `json:"showGhost,omitempty"`
	Name           string         `json:"name"`
	Weight         float64        `json:"weight"`
	Height         int            `json:"height"`
	FTP            int            `json:"ftp"`
	WeeklyMinutes  int            `json:"weeklyMinutes"`
	TrafficEnabled bool           `json:"trafficEnabled"`
	HornMuted      bool           `json:"hornMuted"`
	PreferredWorld string         `json:"preferredWorld"`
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
	Atlas    string  `json:"atlas,omitempty"`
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
		if p.SpeedSettings != nil && !p.SpeedSettings.valid() {
			return item, problem{400, "Check the riding position, surface, power meter and calibration values."}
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
			kit[key] = canonicalGarageOption(key, value)
			if !designFields[key].valid(kit[key]) {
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
		var upload struct {
			Name, GPX string
			Map       bool
		}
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
		route, clean, err := importMappedGPX(name, upload.GPX, upload.Map)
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
